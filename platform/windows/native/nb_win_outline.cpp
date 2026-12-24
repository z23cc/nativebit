#ifndef NOMINMAX
#define NOMINMAX
#endif

#include "../../common/nb_outline.h"

#include <d2d1.h>
#include <dwrite_2.h>
#include <windows.h>
#include <wrl/client.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <iterator>
#include <new>
#include <string>
#include <vector>

namespace {

using Microsoft::WRL::ComPtr;

using Numbers = std::vector<double>;

// The glyphs of one direction, in the order of their places from left to right.
struct Run {
  double left;
  Numbers numbers;
};

template <typename Base>
class Counted : public Base {
public:
  virtual ~Counted() = default;

  ULONG STDMETHODCALLTYPE AddRef() override { return ++references_; }

  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG remaining = --references_;
    if (remaining == 0) {
      delete this;
    }
    return remaining;
  }

private:
  std::atomic<ULONG> references_{1};
};

class OutlineSink final : public Counted<ID2D1SimplifiedGeometrySink> {
public:
  explicit OutlineSink(Numbers &out) : out_(out) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void **out) override {
    if (!out) {
      return E_POINTER;
    }
    *out = nullptr;
    if (iid == __uuidof(IUnknown) || iid == __uuidof(ID2D1SimplifiedGeometrySink)) {
      *out = static_cast<ID2D1SimplifiedGeometrySink *>(this);
      AddRef();
      return S_OK;
    }
    return E_NOINTERFACE;
  }

  void STDMETHODCALLTYPE SetFillMode(D2D1_FILL_MODE) override {}
  void STDMETHODCALLTYPE SetSegmentFlags(D2D1_PATH_SEGMENT) override {}

  void STDMETHODCALLTYPE BeginFigure(D2D1_POINT_2F start, D2D1_FIGURE_BEGIN) override {
    command(0, {start});
  }

  void STDMETHODCALLTYPE AddLines(const D2D1_POINT_2F *points, UINT32 count) override {
    for (UINT32 i = 0; i < count; ++i) {
      command(1, {points[i]});
    }
  }

  void STDMETHODCALLTYPE AddBeziers(const D2D1_BEZIER_SEGMENT *curves, UINT32 count) override {
    for (UINT32 i = 0; i < count; ++i) {
      command(3, {curves[i].point1, curves[i].point2, curves[i].point3});
    }
  }

  void STDMETHODCALLTYPE EndFigure(D2D1_FIGURE_END) override { command(4, {}); }

  HRESULT STDMETHODCALLTYPE Close() override { return failed_ ? E_OUTOFMEMORY : S_OK; }

  int32_t commands = 0;

private:
  void command(int32_t kind, std::initializer_list<D2D1_POINT_2F> points) noexcept {
    try {
      out_.push_back(kind);
      for (const auto &p : points) {
        out_.push_back(p.x);
        out_.push_back(p.y);
      }
      ++commands;
    } catch (const std::bad_alloc &) {
      failed_ = true;
    }
  }

  Numbers &out_;
  bool failed_ = false;
};

class RunReader final : public Counted<IDWriteTextRenderer> {
public:
  explicit RunReader(std::vector<Run> &runs) : runs_(runs) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void **out) override {
    if (!out) {
      return E_POINTER;
    }
    *out = nullptr;
    if (iid == __uuidof(IUnknown) || iid == __uuidof(IDWriteTextRenderer) ||
        iid == __uuidof(IDWritePixelSnapping)) {
      *out = static_cast<IDWriteTextRenderer *>(this);
      AddRef();
      return S_OK;
    }
    return E_NOINTERFACE;
  }

  HRESULT STDMETHODCALLTYPE IsPixelSnappingDisabled(void *, BOOL *disabled) override {
    *disabled = TRUE;
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE GetCurrentTransform(void *, DWRITE_MATRIX *matrix) override {
    *matrix = {1.0f, 0.0f, 0.0f, 1.0f, 0.0f, 0.0f};
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE GetPixelsPerDip(void *, FLOAT *pixels) override {
    *pixels = 1.0f;
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE DrawGlyphRun(void *, FLOAT x, FLOAT, DWRITE_MEASURING_MODE,
                                         const DWRITE_GLYPH_RUN *run,
                                         const DWRITE_GLYPH_RUN_DESCRIPTION *desc,
                                         IUnknown *) override {
    try {
      return read(x, *run, desc);
    } catch (const std::bad_alloc &) {
      return E_OUTOFMEMORY;
    }
  }

  HRESULT STDMETHODCALLTYPE DrawUnderline(void *, FLOAT, FLOAT, const DWRITE_UNDERLINE *,
                                          IUnknown *) override {
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE DrawStrikethrough(void *, FLOAT, FLOAT, const DWRITE_STRIKETHROUGH *,
                                              IUnknown *) override {
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE DrawInlineObject(void *, FLOAT, FLOAT, IDWriteInlineObject *, BOOL,
                                             BOOL, IUnknown *) override {
    return S_OK;
  }

  int32_t glyphs = 0;

private:
  HRESULT read(double x, const DWRITE_GLYPH_RUN &run, const DWRITE_GLYPH_RUN_DESCRIPTION *desc) {
    const UINT32 count = run.glyphCount;
    const bool rtl = (run.bidiLevel & 1U) != 0;
    ComPtr<IDWriteFontFace> face(run.fontFace);
    ComPtr<IDWriteFontFace2> color_face;
    const bool color = SUCCEEDED(face.As(&color_face)) && color_face->IsColorFont();
    std::vector<int32_t> clusters(count, -1);
    int32_t position = desc ? static_cast<int32_t>(desc->textPosition) : 0;
    if (desc && desc->clusterMap) {
      for (UINT32 i = desc->stringLength; i-- > 0;) {
        if (desc->clusterMap[i] < count) {
          clusters[desc->clusterMap[i]] = position + static_cast<int32_t>(i);
        }
      }
    }
    std::vector<Numbers> parts(count);
    for (UINT32 i = 0; i < count; ++i) {
      position = std::max(position, clusters[i]);
      const double advance = run.glyphAdvances[i];
      const auto offset = run.glyphOffsets ? run.glyphOffsets[i] : DWRITE_GLYPH_OFFSET{};
      const double left = rtl ? x - advance - offset.advanceOffset : x + offset.advanceOffset;
      x += rtl ? -advance : advance;
      auto &part = parts[i];
      part = {static_cast<double>(position), left, -static_cast<double>(offset.ascenderOffset),
              color ? 1.0 : 0.0, 0.0};
      ComPtr<OutlineSink> sink;
      sink.Attach(new OutlineSink(part));
      const HRESULT hr = run.fontFace->GetGlyphRunOutline(
          run.fontEmSize, &run.glyphIndices[i], nullptr, nullptr, 1, run.isSideways, FALSE,
          sink.Get());
      if (FAILED(hr) || FAILED(sink->Close())) {
        return FAILED(hr) ? hr : E_OUTOFMEMORY;
      }
      part[4] = sink->commands;
    }
    if (rtl) {
      std::reverse(parts.begin(), parts.end());
    }
    Run out{count == 0 ? x : parts[0][1], {}};
    for (const auto &part : parts) {
      out.numbers.insert(out.numbers.end(), part.begin(), part.end());
    }
    runs_.push_back(std::move(out));
    glyphs += static_cast<int32_t>(count);
    return S_OK;
  }

  std::vector<Run> &runs_;
};

HRESULT system_fonts(ComPtr<IDWriteFactory> &factory, ComPtr<IDWriteFontCollection> &fonts) {
  ComPtr<IUnknown> unknown;
  HRESULT hr = DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory), &unknown);
  if (SUCCEEDED(hr)) {
    hr = unknown.As(&factory);
  }
  if (SUCCEEDED(hr)) {
    hr = factory->GetSystemFontCollection(&fonts, FALSE);
  }
  return hr;
}

// The first family of the list that is installed, or an empty name.
std::wstring installed_family(IDWriteFontCollection *fonts, const std::wstring &families) {
  static const wchar_t *const generic[][2] = {
      {L"serif", L"Times New Roman"}, {L"sans-serif", L"Arial"},     {L"monospace", L"Consolas"},
      {L"cursive", L"Comic Sans MS"}, {L"fantasy", L"Impact"},       {L"system-ui", L"Segoe UI"},
      {L"ui-sans-serif", L"Segoe UI"}, {L"-apple-system", L"Segoe UI"},
      {L"BlinkMacSystemFont", L"Segoe UI"},
  };
  for (size_t start = 0; start < families.size();) {
    const size_t end = std::min(families.find(L'\n', start), families.size());
    std::wstring name = families.substr(start, end - start);
    start = end + 1;
    for (const auto &entry : generic) {
      if (name == entry[0]) {
        name = entry[1];
        break;
      }
    }
    UINT32 index = 0;
    BOOL exists = FALSE;
    if (!name.empty() && SUCCEEDED(fonts->FindFamilyName(name.c_str(), &index, &exists)) && exists) {
      return name;
    }
  }
  return {};
}

HRESULT put_metrics(Numbers &out, IDWriteFontCollection *fonts, const std::wstring &family,
                    double size, DWRITE_FONT_WEIGHT weight, DWRITE_FONT_STYLE style) {
  UINT32 index = 0;
  BOOL exists = FALSE;
  ComPtr<IDWriteFontFamily> found;
  ComPtr<IDWriteFont> font;
  ComPtr<IDWriteFontFace> face;
  HRESULT hr = fonts->FindFamilyName(family.c_str(), &index, &exists);
  if (SUCCEEDED(hr) && !exists) {
    hr = E_FAIL;
  }
  if (SUCCEEDED(hr)) {
    hr = fonts->GetFontFamily(index, &found);
  }
  if (SUCCEEDED(hr)) {
    hr = found->GetFirstMatchingFont(weight, DWRITE_FONT_STRETCH_NORMAL, style, &font);
  }
  if (SUCCEEDED(hr)) {
    hr = font->CreateFontFace(&face);
  }
  if (FAILED(hr)) {
    return hr;
  }
  DWRITE_FONT_METRICS m{};
  face->GetMetrics(&m);
  const double unit = size / m.designUnitsPerEm;
  double sub = size * 0.14;
  double up = size * 0.4;
  ComPtr<IDWriteFontFace1> face1;
  if (SUCCEEDED(face.As(&face1))) {
    DWRITE_FONT_METRICS1 more{};
    face1->GetMetrics(&more);
    sub = std::abs(static_cast<double>(more.subscriptPositionY)) * unit;
    up = std::abs(static_cast<double>(more.superscriptPositionY)) * unit;
  }
  out.insert(out.end(), {m.ascent * unit, m.descent * unit, m.xHeight * unit,
                         -m.underlinePosition * unit, m.strikethroughPosition * unit,
                         std::max(m.underlineThickness * unit, size / 100.0), sub, up});
  return S_OK;
}

HRESULT split_ligatures(IDWriteFactory *factory, IDWriteTextLayout *layout,
                        DWRITE_TEXT_RANGE range) {
  ComPtr<IDWriteTypography> typography;
  HRESULT hr = factory->CreateTypography(&typography);
  for (const auto tag : {DWRITE_FONT_FEATURE_TAG_STANDARD_LIGATURES,
                         DWRITE_FONT_FEATURE_TAG_CONTEXTUAL_LIGATURES}) {
    if (SUCCEEDED(hr)) {
      hr = typography->AddFontFeature({tag, 0});
    }
  }
  return SUCCEEDED(hr) ? layout->SetTypography(typography.Get(), range) : hr;
}

HRESULT outline(Numbers &out, const std::wstring &text, const std::wstring &families,
                const double *spans, int32_t spans_len, bool rtl) {
  ComPtr<IDWriteFactory> factory;
  ComPtr<IDWriteFontCollection> fonts;
  ComPtr<IDWriteTextFormat> format;
  ComPtr<IDWriteTextLayout> layout;
  HRESULT hr = system_fonts(factory, fonts);
  if (FAILED(hr)) {
    return hr;
  }
  hr = factory->CreateTextFormat(L"Times New Roman", fonts.Get(), DWRITE_FONT_WEIGHT_NORMAL,
                                 DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, 16.0f, L"",
                                 &format);
  if (SUCCEEDED(hr)) {
    hr = format->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP);
  }
  if (SUCCEEDED(hr) && rtl) {
    hr = format->SetReadingDirection(DWRITE_READING_DIRECTION_RIGHT_TO_LEFT);
  }
  if (SUCCEEDED(hr)) {
    hr = factory->CreateTextLayout(text.c_str(), static_cast<UINT32>(text.size()), format.Get(),
                                   0.0f, 0.0f, &layout);
  }
  out.push_back(0.0);
  UINT32 start = 0;
  size_t names_start = 0;
  for (int32_t i = 0; SUCCEEDED(hr) && i < spans_len; i += NB_OUTLINE_SPAN) {
    const auto end = static_cast<UINT32>(spans[i]);
    const auto names_end = static_cast<size_t>(spans[i + 1]);
    const double size = spans[i + 2];
    const auto weight = static_cast<DWRITE_FONT_WEIGHT>(std::clamp(spans[i + 3], 1.0, 999.0));
    const auto flags = static_cast<int32_t>(spans[i + 4]);
    const auto style =
        (flags & NB_OUTLINE_ITALIC) != 0 ? DWRITE_FONT_STYLE_ITALIC : DWRITE_FONT_STYLE_NORMAL;
    std::wstring family =
        installed_family(fonts.Get(), families.substr(names_start, names_end - names_start));
    if (family.empty()) {
      family = L"Times New Roman";
    }
    const DWRITE_TEXT_RANGE range{start, end - start};
    hr = layout->SetFontFamilyName(family.c_str(), range);
    if (SUCCEEDED(hr)) {
      hr = layout->SetFontSize(static_cast<float>(size), range);
    }
    if (SUCCEEDED(hr)) {
      hr = layout->SetFontWeight(weight, range);
    }
    if (SUCCEEDED(hr)) {
      hr = layout->SetFontStyle(style, range);
    }
    if (SUCCEEDED(hr) && (flags & NB_OUTLINE_NO_LIGATURES) != 0) {
      hr = split_ligatures(factory.Get(), layout.Get(), range);
    }
    if (SUCCEEDED(hr)) {
      hr = put_metrics(out, fonts.Get(), family, size, weight, style);
    }
    start = end;
    names_start = names_end;
  }
  DWRITE_TEXT_METRICS metrics{};
  if (SUCCEEDED(hr)) {
    hr = layout->GetMetrics(&metrics);
  }
  std::vector<Run> runs;
  ComPtr<RunReader> reader;
  reader.Attach(new RunReader(runs));
  if (SUCCEEDED(hr)) {
    hr = layout->Draw(nullptr, reader.Get(), 0.0f, 0.0f);
  }
  if (FAILED(hr)) {
    return hr;
  }
  std::stable_sort(runs.begin(), runs.end(),
                   [](const Run &a, const Run &b) { return a.left < b.left; });
  // A line that reads from the right ends at 0, not begins there.
  const double left = metrics.left;
  out[0] = metrics.widthIncludingTrailingWhitespace;
  out.push_back(reader->glyphs);
  for (auto &run : runs) {
    for (size_t i = 0; i < run.numbers.size();) {
      run.numbers[i + 1] -= left;
      const int commands = static_cast<int>(run.numbers[i + 4]);
      i += 5;
      for (int k = 0; k < commands; ++k) {
        const int kind = static_cast<int>(run.numbers[i]);
        i += kind == 4 ? 1U : kind == 3 ? 7U : 3U;
      }
    }
    out.insert(out.end(), run.numbers.begin(), run.numbers.end());
  }
  return S_OK;
}

std::wstring wide(const uint16_t *text, int32_t len) {
  std::wstring out;
  out.reserve(static_cast<size_t>(len));
  std::transform(text, text + len, std::back_inserter(out),
                 [](uint16_t c) { return static_cast<wchar_t>(c); });
  return out;
}

} // namespace

int32_t nb_host_text_outline(
    const uint16_t *text, int32_t len, const uint16_t *families, int32_t families_len,
    const double *spans, int32_t spans_len, int32_t rtl, double *out, int32_t capacity) {
  const bool asks = len == 0 && families && families_len > 0;
  if (!asks &&
      (!text || len <= 0 || !nb_outline_spans_fit(spans, spans_len, len, families_len))) {
    return 0;
  }
  try {
    if (asks) {
      ComPtr<IDWriteFactory> factory;
      ComPtr<IDWriteFontCollection> fonts;
      return SUCCEEDED(system_fonts(factory, fonts)) &&
             !installed_family(fonts.Get(), wide(families, families_len)).empty();
    }
    Numbers numbers;
    if (FAILED(outline(numbers, wide(text, len), wide(families, families_len), spans, spans_len,
                       rtl != 0)) ||
        numbers.size() > INT32_MAX) {
      return 0;
    }
    const auto count = static_cast<int32_t>(numbers.size());
    if (count <= capacity) {
      std::copy(numbers.begin(), numbers.end(), out);
    }
    return count;
  } catch (const std::bad_alloc &) {
    return 0;
  }
}
