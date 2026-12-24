#define NOMINMAX
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Storage.Streams.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Data.Pdf.h>
#include "../../common/nb_pdf_worker.h"
#pragma comment(lib, "windowsapp.lib")
namespace {
using namespace winrt::Windows::Data::Pdf;
using namespace winrt::Windows::Storage::Streams;
using namespace winrt::Windows::Graphics::Imaging;
struct NativePdf {
  PdfDocument doc{nullptr};
  NativePdf() { winrt::init_apartment(winrt::apartment_type::multi_threaded); }
  ~NativePdf() {
    doc = nullptr;
    winrt::uninit_apartment();
  }
  void open(Answer &a, std::vector<uint8_t> &bytes, const std::string &secret) {
    InMemoryRandomAccessStream stream;
    DataWriter writer(stream);
    writer.WriteBytes(winrt::array_view<const uint8_t>(bytes));
    (void)writer.StoreAsync().get();
    (void)writer.DetachStream();
    stream.Seek(0);
    try {
      doc = PdfDocument::LoadFromStreamAsync(stream, winrt::to_hstring(secret)).get();
    } catch (const winrt::hresult_error &e) {
      if (e.code().value == HRESULT_FROM_WIN32(ERROR_WRONG_PASSWORD)) throw -1;
      throw;
    }
    if (!doc.PageCount()) throw -2;
    if (doc.PageCount() > 10000) throw -3;
    // The system reader has no permission flags for an encrypted file.
    a.header(int(doc.PageCount()), doc.IsPasswordProtected() ? 0 : 2);
    for (uint32_t i = 0; i < doc.PageCount(); i++) {
      if (a.cancelled) throw -2;
      auto page = doc.GetPage(i);
      auto size = page.Size();
      page.Close();
      a.size(size.Width * 0.75, size.Height * 0.75);
    }
  }
  void layer(int, Answer &) {}
  void draw(int index, int w, int h, uint8_t *dst) {
    auto page = doc.GetPage(static_cast<uint32_t>(index));
    InMemoryRandomAccessStream stream;
    PdfPageRenderOptions options;
    options.DestinationWidth(static_cast<uint32_t>(w));
    options.DestinationHeight(static_cast<uint32_t>(h));
    page.RenderToStreamAsync(stream, options).get();
    page.Close();
    stream.Seek(0);
    auto decoder = BitmapDecoder::CreateAsync(stream).get();
    BitmapTransform transform;
    transform.ScaledWidth(static_cast<uint32_t>(w));
    transform.ScaledHeight(static_cast<uint32_t>(h));
    auto data = decoder
                    .GetPixelDataAsync(BitmapPixelFormat::Bgra8, BitmapAlphaMode::Premultiplied, transform,
                                       ExifOrientationMode::IgnoreExifOrientation,
                                       ColorManagementMode::DoNotColorManage)
                    .get()
                    .DetachPixelData();
    if (data.size() != static_cast<uint32_t>(w * h * 4)) throw -2;
    memcpy(dst, data.data(), data.size());
  }
};
} // namespace

extern "C" int64_t nb_pdf_open(const uint8_t *data, int32_t n, const uint8_t *secret, int32_t length) {
  return start_pdf<NativePdf>(data, n, secret, length);
}
