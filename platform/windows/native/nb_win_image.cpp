// Image files decoded by WIC on the system thread pool (`docs/images.md`).
//
// Every entry point runs on the UI thread. A job owns its copy of the file and its pixels; a
// decode reaches the app only through `Waker`, which `nb_win_image_shutdown` cuts.

#include "nb_win_internal.h"

#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <chrono>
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

// The picture an animation has built up so far. A frame is disposed of when the next one is drawn, so
// `canvas` always shows frame `drawn - 1`.
struct Composite {
  Picture canvas;
  std::vector<uint8_t> undo;
  uint32_t drawn = 0;
  uint32_t disposal = 0;
  uint32_t x = 0;
  uint32_t y = 0;
  uint32_t w = 0;
  uint32_t h = 0;
};

using Data = std::vector<uint8_t>;
struct Part {
  uint32_t x, y, w, h, disposal;
  bool over;
  size_t begin, end;
};
struct Animation {
  bool png = false;
  uint32_t w = 0, h = 0;
  std::vector<Part> frames;
  Data shared;
};

uint32_t be(const uint8_t *p) {
  return uint32_t{p[0]} << 24 | uint32_t{p[1]} << 16 | uint32_t{p[2]} << 8 | p[3];
}
uint32_t le24(const uint8_t *p) { return p[0] | uint32_t{p[1]} << 8 | uint32_t{p[2]} << 16; }
void put(Data &out, uint32_t v) {
  for (int i = 24; i >= 0; i -= 8)
    out.push_back(static_cast<uint8_t>(v >> i));
}
uint32_t checksum(const uint8_t *p, size_t n) {
  uint32_t crc = ~0U;
  for (; n; --n) {
    crc ^= *p++;
    for (int i = 0; i < 8; ++i)
      crc = (crc >> 1) ^ ((crc & 1) ? 0xedb88320U : 0U);
  }
  return ~crc;
}

// Only offsets are kept per frame. Reading a patch never copies any other frame's pixels.
bool index_frames(const Data &b, Animation &a) {
  if (b.size() < 33) return true;
  a.png = !memcmp(b.data(), "\x89PNG\r\n\x1a\n", 8);
  if (a.png) {
    a.w = be(&b[16]);
    a.h = be(&b[20]);
  } else {
    if (memcmp(b.data(), "RIFF", 4) || memcmp(&b[8], "WEBPVP8X", 8) || !(b[20] & 2)) return true;
    a.w = le24(&b[24]) + 1;
    a.h = le24(&b[27]) + 1;
  }
  size_t at = a.png ? 33 : 30;
  bool active = !a.png;
  size_t end = b.size();
  if (!a.png) {
    end = 8ULL + (le24(&b[4]) | (uint32_t{b[7]} << 24));
    if (end < at || end > b.size()) return false;
  }
  uint32_t count = 0, sequence = 0;
  while (end - at >= 8) {
    const uint8_t *tag = &b[at] + (a.png ? 4 : 0);
    const uint32_t n = a.png ? be(&b[at]) : le24(tag + 4) | (uint32_t{tag[7]} << 24);
    const size_t next = at + 8 + size_t{n} + (a.png ? 4 : n & 1U);
    if (next > end) return false;
    const uint8_t *p = b.data() + at + 8;
    if (a.png && !memcmp(tag, "IDAT", 4) && !active) return true;
    if (a.png && !memcmp(tag, "IEND", 4)) {
      end = at;
      if (n || a.frames.size() != count) return false;
      break;
    }
    if (a.png && !memcmp(tag, "acTL", 4)) {
      if (n != 8 || active) return false;
      active = true;
      count = be(p);
    }
    if (a.png && (!memcmp(tag, "fcTL", 4) || !memcmp(tag, "fdAT", 4)) &&
        (n < 4 || be(p) != sequence++)) return false;
    if (a.png && active && checksum(tag, n + 4) != be(p + n)) return false;
    if (a.png && !memcmp(tag, "fcTL", 4)) {
      if (!active || n != 26 || p[24] > 2 || p[25] > 1) return false;
      a.frames.push_back(
          {be(p + 12), be(p + 16), be(p + 4), be(p + 8), p[24] + 1U, p[25] != 0, next, next});
    } else if (!a.png && !memcmp(tag, "ANMF", 4)) {
      if (n < 24) return false;
      a.frames.push_back({2 * le24(p), 2 * le24(p + 3), le24(p + 6) + 1, le24(p + 9) + 1,
                          1U + (p[15] & 1U), !(p[15] & 2), at + 24, at + 8 + n});
    } else if (a.png && (!memcmp(tag, "IDAT", 4) || !memcmp(tag, "fdAT", 4))) {
      if (!a.frames.empty()) a.frames.back().end = next;
    } else if (a.png &&
               (!memcmp(tag, "PLTE", 4) || !memcmp(tag, "tRNS", 4) || !memcmp(tag, "iCCP", 4))) {
      a.shared.insert(a.shared.end(), b.data() + at, b.data() + next);
    }
    if (a.frames.size() > 10000) return false;
    at = next;
  }
  if (!active) return true;
  for (const auto &f : a.frames) {
    if (!f.w || !f.h || f.w > a.w || f.h > a.h || f.x > a.w - f.w || f.y > a.h - f.h ||
        f.end <= f.begin)
      return false;
  }
  return !a.frames.empty() && at == end && uint64_t{a.w} * a.h <= 67108864;
}

Data patch(const Data &b, const Animation &a, const Part &f) {
  if (!a.png) {
    Data out{'R', 'I', 'F', 'F', 0, 0, 0, 0, 'W', 'E', 'B', 'P'};
    if (!memcmp(&b[f.begin], "ALPH", 4)) {
      out.insert(out.end(), {'V', 'P', '8', 'X', 10, 0, 0, 0, 16, 0, 0, 0});
      for (uint32_t side : {f.w, f.h})
        for (int i = 0; i < 24; i += 8)
          out.push_back(static_cast<uint8_t>((side - 1) >> i));
    }
    out.insert(out.end(), b.data() + f.begin, b.data() + f.end);
    const auto size = static_cast<uint32_t>(out.size() - 8);
    memcpy(out.data() + 4, &size, 4);
    return out;
  }
  Data out(b.begin(), b.begin() + 16);
  put(out, f.w);
  put(out, f.h);
  out.insert(out.end(), b.begin() + 24, b.begin() + 29);
  put(out, checksum(&out[12], 17));
  out.insert(out.end(), a.shared.begin(), a.shared.end());
  for (size_t i = f.begin; i < f.end;) {
    const uint32_t n = be(&b[i]);
    const uint8_t *tag = &b[i + 4];
    if (!memcmp(tag, "IDAT", 4)) out.insert(out.end(), b.data() + i, b.data() + i + n + 12);
    if (!memcmp(tag, "fdAT", 4)) {
      if (n < 4) return {};
      put(out, n - 4);
      out.insert(out.end(), {'I', 'D', 'A', 'T'});
      out.insert(out.end(), tag + 8, tag + 4 + n);
      put(out, checksum(out.data() + out.size() - n, n));
    }
    i += n + 12;
  }
  put(out, 0);
  put(out, 0x49454e44);
  put(out, 0xae426082);
  return out;
}

struct Job {
  Animation animation;
  bool indexed = false;
  int64_t retained = 0;
  std::vector<uint8_t> file;
  // Held for a whole decode: one at a time per file, in any order.
  SRWLOCK decode_lock = SRWLOCK_INIT;
  Composite gif;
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

// WIC may return initialized EXIF contexts as well as embedded profiles.
ComPtr<IWICBitmapSource> srgb(IWICImagingFactory *factory, IWICBitmapFrameDecode *frame) {
  UINT count = 0;
  ComPtr<IWICColorContext> src, dst;
  ComPtr<IWICColorTransform> transform;
  if (FAILED(frame->GetColorContexts(0, nullptr, &count)) || !count ||
      FAILED(factory->CreateColorContext(&src)) ||
      FAILED(frame->GetColorContexts(1, src.GetAddressOf(), &count)))
    return {};
  UINT size = 0;
  if (FAILED(src->GetProfileBytes(0, nullptr, &size)) || size < 132 || size > 4194304) return {};
  Data profile(size);
  if (FAILED(src->GetProfileBytes(size, profile.data(), &size)) || be(profile.data()) != size ||
      memcmp(&profile[36], "acsp", 4) || !memcmp(&profile[12], "nmcl", 4) ||
      (memcmp(&profile[16], "RGB ", 4) && memcmp(&profile[16], "CMYK", 4) &&
       memcmp(&profile[16], "GRAY", 4)))
    return {};
  if (FAILED(factory->CreateColorContext(&dst)) || FAILED(dst->InitializeFromExifColorSpace(1)) ||
      FAILED(factory->CreateColorTransformer(&transform)) ||
      FAILED(transform->Initialize(frame, src.Get(), dst.Get(), GUID_WICPixelFormat32bppBGRA)))
    return {};
  return transform;
}

int32_t open_decoder(IWICImagingFactory *factory, Data &bytes, ComPtr<IWICBitmapDecoder> &decoder) {
  if (bytes.empty()) return NB_IMAGE_CORRUPT;
  ComPtr<IWICStream> stream;
  HRESULT hr = factory->CreateStream(&stream);
  if (SUCCEEDED(hr))
    hr = stream->InitializeFromMemory(bytes.data(), static_cast<DWORD>(bytes.size()));
  if (SUCCEEDED(hr))
    hr = factory->CreateDecoderFromStream(stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand,
                                          &decoder);
  // A registered store extension can be unavailable on Windows Server.
  if (hr == WINCODEC_ERR_COMPONENTNOTFOUND || hr == WINCODEC_ERR_COMPONENTINITIALIZEFAILURE ||
      hr == WINCODEC_ERR_UNKNOWNIMAGEFORMAT) {
    if (bytes[0] == 'R' ||
        (bytes.size() >= 12 && (!memcmp(&bytes[4], "ftyp", 4) || !memcmp(&bytes[4], "JXL ", 4) ||
                                (bytes[0] == 255 && bytes[1] == 10))))
      return NB_IMAGE_UNSUPPORTED;
  }
  return SUCCEEDED(hr) ? NB_IMAGE_READY : failure(hr);
}

int32_t draw_frame(IWICImagingFactory *factory, IWICBitmapDecoder *decoder, Composite &gif,
                   const Part *part) {
  ComPtr<IWICBitmapFrameDecode> frame;
  ComPtr<IWICMetadataQueryReader> meta;
  ComPtr<IWICBitmapSource> pixels;
  UINT w = 0;
  UINT h = 0;
  HRESULT hr = decoder->GetFrame(part ? 0 : gif.drawn, frame.GetAddressOf());
  if (SUCCEEDED(hr)) {
    hr = frame->GetSize(&w, &h);
  }
  if (SUCCEEDED(hr)) {
    if (part && (w != part->w || h != part->h)) return NB_IMAGE_CORRUPT;
    auto color = part ? srgb(factory, frame.Get()) : ComPtr<IWICBitmapSource>{};
    hr = to_pbgra(color ? color.Get() : frame.Get(), pixels);
  }
  if (FAILED(hr)) {
    return failure(hr);
  }
  (void)frame->GetMetadataQueryReader(meta.GetAddressOf());
  Picture &canvas = gif.canvas;
  const size_t row = static_cast<size_t>(canvas.w) * 4U;
  if (gif.disposal == 2U) {
    for (uint32_t y = 0; y < gif.h; ++y) {
      std::memset(canvas.bytes.data() + (gif.y + y) * row + gif.x * size_t{4}, 0, gif.w * size_t{4});
    }
  } else if (gif.disposal == 3U) {
    canvas.bytes.swap(gif.undo);
  }
  gif.x = part ? part->x : std::min(number(meta.Get(), L"/imgdesc/Left", 0U), canvas.w);
  gif.y = part ? part->y : std::min(number(meta.Get(), L"/imgdesc/Top", 0U), canvas.h);
  gif.w = std::min<uint32_t>(w, canvas.w - gif.x);
  gif.h = std::min<uint32_t>(h, canvas.h - gif.y);
  gif.disposal = part ? part->disposal : number(meta.Get(), L"/grctlext/Disposal", 0U);
  if (gif.disposal == 3U) {
    gif.undo = canvas.bytes;
  }
  gif.drawn += 1U;
  if (gif.w == 0U || gif.h == 0U) {
    return NB_IMAGE_READY;
  }
  std::vector<uint8_t> buffer(static_cast<size_t>(gif.w) * gif.h * 4U);
  const WICRect area{0, 0, static_cast<INT>(gif.w), static_cast<INT>(gif.h)};
  hr = pixels->CopyPixels(&area, gif.w * 4U, static_cast<UINT>(buffer.size()), buffer.data());
  if (FAILED(hr)) {
    return failure(hr);
  }
  const uint8_t *from = buffer.data();
  for (uint32_t y = 0; y < gif.h; ++y) {
    uint8_t *to = canvas.bytes.data() + (gif.y + y) * row + gif.x * size_t{4};
    for (uint32_t x = 0; x < gif.w; ++x, from += 4, to += 4) {
      if (from[3] == 255 || (part && !part->over)) {
        std::memcpy(to, from, 4U);
      } else if (from[3]) {
        for (int c = 0; c < 4; ++c)
          to[c] =
              static_cast<uint8_t>(std::min(255, from[c] + (to[c] * (255 - from[3]) + 127) / 255));
      }
    }
  }
  return NB_IMAGE_READY;
}

int32_t composite_frames(IWICImagingFactory *factory, IWICBitmapDecoder *decoder, Job &job,
                         uint32_t index, uint32_t max_side, Picture &out) {
  Composite &gif = job.gif;
  if (job.file.size() < 10U) {
    return NB_IMAGE_CORRUPT;
  }
  const auto &a = job.animation;
  uint32_t first = 0;
  if (!a.frames.empty()) {
    if (index >= a.frames.size()) return NB_IMAGE_CORRUPT;
    // A full source frame is independent unless disposing it needs the old canvas.
    first = index;
    while (first) {
      const Part &f = a.frames[first];
      if (f.w == a.w && f.h == a.h && !f.over && f.disposal != 3) break;
      if (first == gif.drawn) break;
      --first;
    }
  }
  if (!gif.drawn || index + 1U < gif.drawn || first > gif.drawn) {
    gif = Composite{};
    gif.canvas.w = job.file[6] | (static_cast<uint32_t>(job.file[7]) << 8U);
    gif.canvas.h = job.file[8] | (static_cast<uint32_t>(job.file[9]) << 8U);
    if (!a.frames.empty()) {
      gif.canvas.w = a.w;
      gif.canvas.h = a.h;
      gif.drawn = first;
    }
    if (gif.canvas.w == 0U || gif.canvas.h == 0U) {
      return NB_IMAGE_CORRUPT;
    }
    if (!fits_upload(gif.canvas.w, gif.canvas.h)) {
      return NB_IMAGE_OUT_OF_MEMORY;
    }
    gif.canvas.bytes.resize(static_cast<size_t>(gif.canvas.w) * gif.canvas.h * 4U);
  }
  using Clock = std::chrono::steady_clock;
  const auto until = Clock::now() + std::chrono::milliseconds(6);
  while (gif.drawn <= index) {
    int32_t state;
    if (a.frames.empty())
      state = draw_frame(factory, decoder, gif, nullptr);
    else {
      const auto &part = a.frames[gif.drawn];
      Data bytes = patch(job.file, a, part);
      ComPtr<IWICBitmapDecoder> sub;
      state = open_decoder(factory, bytes, sub);
      if (state == NB_IMAGE_READY) state = draw_frame(factory, sub.Get(), gif, &part);
    }
    if (state != NB_IMAGE_READY) {
      gif = Composite{};
      return state;
    }
    if (gif.drawn <= index && Clock::now() >= until) return NB_IMAGE_PENDING;
  }
  ComPtr<IWICBitmap> bitmap;
  const HRESULT hr = factory->CreateBitmapFromMemory(
      gif.canvas.w, gif.canvas.h, GUID_WICPixelFormat32bppPBGRA, gif.canvas.w * 4U,
      static_cast<UINT>(gif.canvas.bytes.size()), gif.canvas.bytes.data(), bitmap.GetAddressOf());
  return SUCCEEDED(hr) ? copy_scaled(factory, bitmap, false, max_side, out) : failure(hr);
}

int32_t decode(Job &job, uint32_t index, uint32_t max_side, Picture &out) {
  ComPtr<IWICImagingFactory> factory;
  ComPtr<IWICBitmapDecoder> decoder;
  ComPtr<IWICBitmapFrameDecode> frame;
  ComPtr<IWICMetadataQueryReader> meta;
  GUID container{};
  HRESULT hr = CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(factory.GetAddressOf()));
  if (FAILED(hr)) {
    return NB_IMAGE_UNSUPPORTED;
  }
  if (!job.indexed) {
    job.animation = Animation{};
    if (!index_frames(job.file, job.animation)) {
      if (!job.animation.png) return NB_IMAGE_CORRUPT;
      job.animation = Animation{}; // WIC can still decode the default PNG.
    }
    job.indexed = true;
  }
  if (!job.animation.frames.empty())
    return composite_frames(factory.Get(), nullptr, job, index, max_side, out);
  const int32_t opened = open_decoder(factory.Get(), job.file, decoder);
  if (opened != NB_IMAGE_READY) return opened;
  hr = decoder->GetContainerFormat(&container);
  if (FAILED(hr)) {
    return failure(hr);
  }
  if (IsEqualGUID(container, GUID_ContainerFormatGif)) {
    return composite_frames(factory.Get(), decoder.Get(), job, index, max_side, out);
  }
  hr = decoder->GetFrame(index, frame.GetAddressOf());
  if (FAILED(hr)) {
    return failure(hr);
  }
  (void)frame->GetMetadataQueryReader(meta.GetAddressOf());
  const bool jpeg = IsEqualGUID(container, GUID_ContainerFormatJpeg) != 0;
  auto color = srgb(factory.Get(), frame.Get());
  int32_t state = color ? copy_scaled(factory.Get(), color, false, max_side, out) : NB_IMAGE_CORRUPT;
  if (state == NB_IMAGE_CORRUPT) state = copy_scaled(factory.Get(), frame, jpeg, max_side, out);
  if (state == NB_IMAGE_READY) {
    turn(out, number(meta.Get(), L"System.Photo.Orientation", 1U));
  }
  return state;
}

void CALLBACK run_task(PTP_CALLBACK_INSTANCE, void *context);

bool run(const Task &task) {
  Job &job = *task.job;
  NbWinSrwWriteGuard decoding(&job.decode_lock);
  {
    NbWinSrwReadGuard guard(&job.lock);
    if (job.asked != task.asked) {
      return false;
    }
  }
  Picture picture;
  int32_t state = NB_IMAGE_OUT_OF_MEMORY;
  try {
    const ComApartment apartment;
    state = decode(job, task.frame, task.max_side, picture);
  } catch (const std::bad_alloc &) {
    job.gif = Composite{};
  }
  NbWinSrwWriteGuard guard(&job.lock);
  if (job.asked == task.asked) {
    job.retained = static_cast<int64_t>(job.gif.canvas.bytes.capacity() + job.gif.undo.capacity() +
                                        job.animation.frames.capacity() * sizeof(Part) +
                                        job.animation.shared.capacity());
    if (state == NB_IMAGE_PENDING) {
      auto *next = new (std::nothrow) Task(task);
      if (next && TrySubmitThreadpoolCallback(run_task, next, nullptr)) return false;
      delete next;
      state = NB_IMAGE_OUT_OF_MEMORY;
    }
    job.state = state;
    job.picture = std::move(picture);
  }
  return true;
}

void CALLBACK run_task(PTP_CALLBACK_INSTANCE, void *context) {
  const std::unique_ptr<Task> task(static_cast<Task *>(context));
  if (!run(*task)) return;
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

extern "C" int64_t nb_win_image_kept(int64_t app_handle, int32_t ticket) {
  const auto job = job_from(app_handle, ticket);
  if (!job) return 0;
  NbWinSrwReadGuard guard(&job->lock);
  return job->retained;
}
