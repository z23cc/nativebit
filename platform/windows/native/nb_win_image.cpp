// Image files decoded by WIC on the system thread pool (`docs/images.md`).
//
// Every entry point runs on the UI thread. A job owns its copy of the file and its pixels; a
// decode reaches the app only through `Waker`, which `nb_win_image_shutdown` cuts.

#include "nb_win_internal.h"

#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <cstring>
#include <memory>
#include <new>
#include <unordered_map>
#include <utility>
#include <vector>

namespace {

using Microsoft::WRL::ComPtr;

struct Picture {
  std::vector<uint8_t> bytes; // premultiplied BGRA8, rows of `w * 4`
  uint32_t w = 0;
  uint32_t h = 0;
  // The size before it was scaled down.
  uint32_t full_w = 0;
  uint32_t full_h = 0;
};

struct Waker {
  SRWLOCK lock = SRWLOCK_INIT;
  NbWinAppContext *app = nullptr;
};

// The picture a GIF has built up so far. A frame is disposed of when the next one is drawn, so
// `canvas` always shows frame `drawn - 1`.
struct GifState {
  Picture canvas;
  std::vector<uint8_t> undo;
  uint32_t drawn = 0;
  uint32_t disposal = 0;
  uint32_t x = 0;
  uint32_t y = 0;
  uint32_t w = 0;
  uint32_t h = 0;
};

struct Job {
  std::vector<uint8_t> file;
  // Held for a whole decode: one at a time per file, in any order.
  SRWLOCK decode_lock = SRWLOCK_INIT;
  GifState gif;
  SRWLOCK lock = SRWLOCK_INIT;
  // Guarded by `lock`.
  uint64_t asked = 0;
  int32_t state = NB_IMAGE_PENDING;
  Picture picture;
};

struct Task {
  std::shared_ptr<Job> job;
  std::shared_ptr<Waker> waker;
  uint64_t asked;
  uint32_t frame;
  uint32_t max_side;
};

struct ComApartment {
  HRESULT result = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  ~ComApartment() {
    if (SUCCEEDED(result)) {
      CoUninitialize();
    }
  }
};

NbWinAppContext *app_from(int64_t handle) {
  return reinterpret_cast<NbWinAppContext *>(static_cast<intptr_t>(handle));
}

int32_t failure(HRESULT hr) {
  return hr == E_OUTOFMEMORY ? NB_IMAGE_OUT_OF_MEMORY : NB_IMAGE_CORRUPT;
}

bool fits_upload(uint32_t w, uint32_t h) {
  return static_cast<uint64_t>(w) * h * 4U <= static_cast<uint64_t>(INT32_MAX);
}

uint32_t scaled_side(uint32_t side, uint32_t longest, uint32_t max_side) {
  const uint64_t scaled = (static_cast<uint64_t>(side) * max_side + longest / 2U) / longest;
  return std::max(1U, static_cast<uint32_t>(scaled));
}

uint32_t number(IWICMetadataQueryReader *reader, const wchar_t *path, uint32_t fallback) {
  PROPVARIANT value;
  PropVariantInit(&value);
  uint32_t result = fallback;
  if (reader != nullptr && SUCCEEDED(reader->GetMetadataByName(path, &value))) {
    if (value.vt == VT_UI1) {
      result = value.bVal;
    } else if (value.vt == VT_UI2) {
      result = value.uiVal;
    }
  }
  PropVariantClear(&value);
  return result;
}

HRESULT to_pbgra(const ComPtr<IWICBitmapSource> &source, ComPtr<IWICBitmapSource> &out) {
  return WICConvertBitmapSource(GUID_WICPixelFormat32bppPBGRA, source.Get(),
                                out.ReleaseAndGetAddressOf());
}

// Copies `source` out as premultiplied BGRA8, no wider or higher than `max_side`. A JPEG has no
// alpha, and its codec decodes at a fraction of the size when the scaler reads it directly;
// anything else is premultiplied before it is scaled.
int32_t copy_scaled(IWICImagingFactory *factory, ComPtr<IWICBitmapSource> source, bool scale_first,
                    uint32_t max_side, Picture &out) {
  UINT w = 0;
  UINT h = 0;
  HRESULT hr = source->GetSize(&w, &h);
  if (FAILED(hr) || w == 0 || h == 0) {
    return NB_IMAGE_CORRUPT;
  }
  const uint32_t longest = std::max(w, h);
  const bool scales = longest > max_side;
  out.full_w = w;
  out.full_h = h;
  out.w = scales ? scaled_side(w, longest, max_side) : w;
  out.h = scales ? scaled_side(h, longest, max_side) : h;
  if (!fits_upload(out.w, out.h)) {
    return NB_IMAGE_OUT_OF_MEMORY;
  }
  ComPtr<IWICBitmapSource> step;
  if (!scales || !scale_first) {
    hr = to_pbgra(source, step);
    source = step;
  }
  if (SUCCEEDED(hr) && scales) {
    ComPtr<IWICBitmapScaler> scaler;
    hr = factory->CreateBitmapScaler(scaler.GetAddressOf());
    if (SUCCEEDED(hr)) {
      hr = scaler->Initialize(source.Get(), out.w, out.h, WICBitmapInterpolationModeFant);
    }
    source = scaler;
    if (SUCCEEDED(hr) && scale_first) {
      hr = to_pbgra(source, step);
      source = step;
    }
  }
  if (SUCCEEDED(hr)) {
    out.bytes.resize(static_cast<size_t>(out.w) * out.h * 4U);
    hr = source->CopyPixels(nullptr, out.w * 4U, static_cast<UINT>(out.bytes.size()),
                            out.bytes.data());
  }
  return SUCCEEDED(hr) ? NB_IMAGE_READY : failure(hr);
}

// Turns the picture upright, as EXIF orientation 2 to 8 says it was stored.
void turn(Picture &picture, uint32_t orientation) {
  if (orientation < 2U || orientation > 8U) {
    return;
  }
  const uint32_t w = picture.w;
  const uint32_t h = picture.h;
  const bool sideways = orientation >= 5U;
  const bool from_right = orientation == 2U || orientation == 3U || orientation >= 7U;
  const bool from_bottom = orientation == 3U || orientation == 4U || orientation == 6U ||
                           orientation == 7U;
  Picture out;
  out.w = sideways ? h : w;
  out.h = sideways ? w : h;
  out.full_w = sideways ? picture.full_h : picture.full_w;
  out.full_h = sideways ? picture.full_w : picture.full_h;
  out.bytes.resize(picture.bytes.size());
  uint8_t *to = out.bytes.data();
  for (uint32_t y = 0; y < out.h; ++y) {
    for (uint32_t x = 0; x < out.w; ++x, to += 4) {
      const uint32_t across = sideways ? y : x;
      const uint32_t down = sideways ? x : y;
      const uint32_t sx = from_right ? w - 1U - across : across;
      const uint32_t sy = from_bottom ? h - 1U - down : down;
      std::memcpy(to, picture.bytes.data() + (static_cast<size_t>(sy) * w + sx) * 4U, 4U);
    }
  }
  picture = std::move(out);
}

int32_t draw_gif_frame(IWICBitmapDecoder *decoder, GifState &gif) {
  ComPtr<IWICBitmapFrameDecode> frame;
  ComPtr<IWICMetadataQueryReader> meta;
  ComPtr<IWICBitmapSource> pixels;
  UINT w = 0;
  UINT h = 0;
  HRESULT hr = decoder->GetFrame(gif.drawn, frame.GetAddressOf());
  if (SUCCEEDED(hr)) {
    hr = frame->GetSize(&w, &h);
  }
  if (SUCCEEDED(hr)) {
    hr = to_pbgra(frame, pixels);
  }
  if (FAILED(hr)) {
    return failure(hr);
  }
  (void)frame->GetMetadataQueryReader(meta.GetAddressOf());
  Picture &canvas = gif.canvas;
  const size_t row = static_cast<size_t>(canvas.w) * 4U;
  if (gif.disposal == 2U) {
    for (uint32_t y = 0; y < gif.h; ++y) {
      std::memset(canvas.bytes.data() + (gif.y + y) * row + gif.x * size_t{4}, 0,
                  gif.w * size_t{4});
    }
  } else if (gif.disposal == 3U) {
    canvas.bytes.swap(gif.undo);
  }
  gif.x = std::min(number(meta.Get(), L"/imgdesc/Left", 0U), canvas.w);
  gif.y = std::min(number(meta.Get(), L"/imgdesc/Top", 0U), canvas.h);
  gif.w = std::min<uint32_t>(w, canvas.w - gif.x);
  gif.h = std::min<uint32_t>(h, canvas.h - gif.y);
  gif.disposal = number(meta.Get(), L"/grctlext/Disposal", 0U);
  if (gif.disposal == 3U) {
    gif.undo = canvas.bytes;
  }
  gif.drawn += 1U;
  if (gif.w == 0U || gif.h == 0U) {
    return NB_IMAGE_READY;
  }
  std::vector<uint8_t> part(static_cast<size_t>(gif.w) * gif.h * 4U);
  const WICRect area{0, 0, static_cast<INT>(gif.w), static_cast<INT>(gif.h)};
  hr = pixels->CopyPixels(&area, gif.w * 4U, static_cast<UINT>(part.size()), part.data());
  if (FAILED(hr)) {
    return failure(hr);
  }
  const uint8_t *from = part.data();
  for (uint32_t y = 0; y < gif.h; ++y) {
    uint8_t *to = canvas.bytes.data() + (gif.y + y) * row + gif.x * size_t{4};
    for (uint32_t x = 0; x < gif.w; ++x, from += 4, to += 4) {
      if (from[3] != 0U) {
        std::memcpy(to, from, 4U);
      }
    }
  }
  return NB_IMAGE_READY;
}

int32_t decode_gif(IWICImagingFactory *factory, IWICBitmapDecoder *decoder, Job &job,
                   uint32_t index, uint32_t max_side, Picture &out) {
  GifState &gif = job.gif;
  if (job.file.size() < 10U) {
    return NB_IMAGE_CORRUPT;
  }
  if (gif.drawn == 0U || index + 1U < gif.drawn) {
    gif = GifState{};
    gif.canvas.w = job.file[6] | (static_cast<uint32_t>(job.file[7]) << 8U);
    gif.canvas.h = job.file[8] | (static_cast<uint32_t>(job.file[9]) << 8U);
    if (gif.canvas.w == 0U || gif.canvas.h == 0U) {
      return NB_IMAGE_CORRUPT;
    }
    if (!fits_upload(gif.canvas.w, gif.canvas.h)) {
      return NB_IMAGE_OUT_OF_MEMORY;
    }
    gif.canvas.bytes.resize(static_cast<size_t>(gif.canvas.w) * gif.canvas.h * 4U);
  }
  while (gif.drawn <= index) {
    const int32_t state = draw_gif_frame(decoder, gif);
    if (state != NB_IMAGE_READY) {
      gif = GifState{};
      return state;
    }
  }
  ComPtr<IWICBitmap> bitmap;
  const HRESULT hr = factory->CreateBitmapFromMemory(
      gif.canvas.w, gif.canvas.h, GUID_WICPixelFormat32bppPBGRA, gif.canvas.w * 4U,
      static_cast<UINT>(gif.canvas.bytes.size()), gif.canvas.bytes.data(), bitmap.GetAddressOf());
  return SUCCEEDED(hr) ? copy_scaled(factory, bitmap, false, max_side, out) : failure(hr);
}

int32_t decode(Job &job, uint32_t index, uint32_t max_side, Picture &out) {
  ComPtr<IWICImagingFactory> factory;
  ComPtr<IWICStream> stream;
  ComPtr<IWICBitmapDecoder> decoder;
  ComPtr<IWICBitmapFrameDecode> frame;
  ComPtr<IWICMetadataQueryReader> meta;
  GUID container{};
  HRESULT hr = CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(factory.GetAddressOf()));
  if (FAILED(hr)) {
    return NB_IMAGE_UNSUPPORTED;
  }
  hr = factory->CreateStream(stream.GetAddressOf());
  if (SUCCEEDED(hr)) {
    hr = stream->InitializeFromMemory(job.file.data(), static_cast<DWORD>(job.file.size()));
  }
  if (SUCCEEDED(hr)) {
    hr = factory->CreateDecoderFromStream(stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand,
                                          decoder.GetAddressOf());
    // WebP is the one format whose codec Windows may lack; for the others this is a bad file.
    // Windows Server registers a WebP decoder that fails to start without the store extension.
    if ((hr == WINCODEC_ERR_COMPONENTNOTFOUND || hr == WINCODEC_ERR_COMPONENTINITIALIZEFAILURE) &&
        job.file[0] == 'R') {
      return NB_IMAGE_UNSUPPORTED;
    }
  }
  if (SUCCEEDED(hr)) {
    hr = decoder->GetContainerFormat(&container);
  }
  if (FAILED(hr)) {
    return failure(hr);
  }
  if (IsEqualGUID(container, GUID_ContainerFormatGif)) {
    return decode_gif(factory.Get(), decoder.Get(), job, index, max_side, out);
  }
  hr = decoder->GetFrame(index, frame.GetAddressOf());
  if (FAILED(hr)) {
    return failure(hr);
  }
  (void)frame->GetMetadataQueryReader(meta.GetAddressOf());
  const bool jpeg = IsEqualGUID(container, GUID_ContainerFormatJpeg) != 0;
  const int32_t state = copy_scaled(factory.Get(), frame, jpeg, max_side, out);
  if (state == NB_IMAGE_READY) {
    turn(out, number(meta.Get(), L"System.Photo.Orientation", 1U));
  }
  return state;
}

void run(const Task &task) {
  Job &job = *task.job;
  NbWinSrwWriteGuard decoding(&job.decode_lock);
  {
    NbWinSrwReadGuard guard(&job.lock);
    if (job.asked != task.asked) {
      return;
    }
  }
  Picture picture;
  int32_t state = NB_IMAGE_OUT_OF_MEMORY;
  try {
    const ComApartment apartment;
    state = decode(job, task.frame, task.max_side, picture);
  } catch (const std::bad_alloc &) {
    job.gif = GifState{};
  }
  NbWinSrwWriteGuard guard(&job.lock);
  if (job.asked == task.asked) {
    job.state = state;
    job.picture = std::move(picture);
  }
}

void CALLBACK run_task(PTP_CALLBACK_INSTANCE, void *context) {
  const std::unique_ptr<Task> task(static_cast<Task *>(context));
  run(*task);
  NbWinSrwReadGuard guard(&task->waker->lock);
  if (task->waker->app != nullptr) {
    nb_win_window_notify_surface_changed(task->waker->app);
  }
}

} // namespace

struct NbWinImageState {
  std::unordered_map<int32_t, std::shared_ptr<Job>> jobs;
  std::shared_ptr<Waker> waker = std::make_shared<Waker>();
  int32_t next_ticket = 0;
};

namespace {

std::shared_ptr<Job> job_from(int64_t app_handle, int32_t ticket) {
  const auto *app = app_from(app_handle);
  if (app == nullptr || app->images == nullptr) {
    return nullptr;
  }
  const auto it = app->images->jobs.find(ticket);
  return it == app->images->jobs.end() ? nullptr : it->second;
}

} // namespace

void nb_win_image_shutdown(NbWinAppContext *app) {
  if (app->images != nullptr) {
    {
      NbWinSrwWriteGuard guard(&app->images->waker->lock);
      app->images->waker->app = nullptr;
    }
    for (const auto &entry : app->images->jobs) {
      NbWinSrwWriteGuard guard(&entry.second->lock);
      entry.second->asked += 1U;
    }
    delete app->images;
    app->images = nullptr;
  }
}

int32_t nb_host_image_open(int64_t app_handle, const uint8_t *bytes, int32_t len) {
  auto *app = app_from(app_handle);
  if (app == nullptr || bytes == nullptr || len <= 0) {
    return 0;
  }
  try {
    if (app->images == nullptr) {
      app->images = new NbWinImageState();
      app->images->waker->app = app;
    }
    NbWinImageState &images = *app->images;
    if (images.next_ticket == INT32_MAX) {
      return 0;
    }
    auto job = std::make_shared<Job>();
    job->file.assign(bytes, bytes + len);
    images.jobs.emplace(images.next_ticket + 1, std::move(job));
    images.next_ticket += 1;
    return images.next_ticket;
  } catch (const std::bad_alloc &) {
    return 0;
  }
}

void nb_host_image_decode(int64_t app_handle, int32_t ticket, int32_t frame, int32_t max_side) {
  const auto job = job_from(app_handle, ticket);
  if (!job || frame < 0 || max_side <= 0) {
    return;
  }
  uint64_t asked = 0;
  {
    NbWinSrwWriteGuard guard(&job->lock);
    asked = ++job->asked;
    job->state = NB_IMAGE_PENDING;
    job->picture = Picture{};
  }
  auto *task = new (std::nothrow) Task{job, app_from(app_handle)->images->waker, asked,
                                       static_cast<uint32_t>(frame),
                                       static_cast<uint32_t>(max_side)};
  if (task == nullptr || !TrySubmitThreadpoolCallback(run_task, task, nullptr)) {
    delete task;
    NbWinSrwWriteGuard guard(&job->lock);
    job->state = NB_IMAGE_OUT_OF_MEMORY;
  }
}

int32_t nb_host_image_poll(int64_t app_handle, int32_t ticket, int32_t *out_wh4) {
  const auto job = job_from(app_handle, ticket);
  if (!job || out_wh4 == nullptr) {
    return NB_IMAGE_CORRUPT;
  }
  NbWinSrwReadGuard guard(&job->lock);
  out_wh4[0] = static_cast<int32_t>(job->picture.w);
  out_wh4[1] = static_cast<int32_t>(job->picture.h);
  out_wh4[2] = static_cast<int32_t>(job->picture.full_w);
  out_wh4[3] = static_cast<int32_t>(job->picture.full_h);
  return job->state;
}

int32_t nb_host_image_read(int64_t app_handle, int32_t ticket, uint8_t *out, int32_t len) {
  const auto job = job_from(app_handle, ticket);
  if (!job || out == nullptr || len <= 0) {
    return 0;
  }
  NbWinSrwReadGuard guard(&job->lock);
  if (job->state != NB_IMAGE_READY || job->picture.bytes.size() != static_cast<size_t>(len)) {
    return 0;
  }
  std::memcpy(out, job->picture.bytes.data(), static_cast<size_t>(len));
  return 1;
}

int32_t nb_host_image_place(int64_t app_handle, int32_t ticket, uint32_t surface_id,
                            uint32_t surface_gen) {
  const auto job = job_from(app_handle, ticket);
  if (!job) {
    return 0;
  }
  {
    NbWinSrwReadGuard guard(&job->lock);
    if (job->state != NB_IMAGE_READY) {
      return 0;
    }
  }
  // Nothing on the pool writes the picture of a finished job, and only this thread starts another
  // decode or closes it, so no lock is held under the render lock.
  const auto w = static_cast<int32_t>(job->picture.w);
  const auto h = static_cast<int32_t>(job->picture.h);
  int32_t size[2]{};
  if (nb_host_surface_size_px(app_handle, surface_id, surface_gen, size) != 1 || size[0] != w ||
      size[1] != h) {
    return 0;
  }
  return nb_host_surface_upload_pixels(app_handle, surface_id, surface_gen,
                                       job->picture.bytes.data(), w * h * 4, 0, w * 4, 0, 0, w, h);
}

void nb_host_image_close(int64_t app_handle, int32_t ticket) {
  const auto job = job_from(app_handle, ticket);
  if (!job) {
    return;
  }
  {
    NbWinSrwWriteGuard guard(&job->lock);
    job->asked += 1U;
  }
  app_from(app_handle)->images->jobs.erase(ticket);
}

int32_t nb_host_image_open_count(int64_t app_handle) {
  const auto *app = app_from(app_handle);
  return app == nullptr || app->images == nullptr
             ? 0
             : static_cast<int32_t>(app->images->jobs.size());
}
