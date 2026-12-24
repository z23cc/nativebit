#include "nb_win_render_internal.h"

#include <d2d1_3.h>
#include <dwrite_3.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <memory>
#include <string>
#include <thread>

namespace {

using Microsoft::WRL::ComPtr;

// The words of nb_host_shape_styled.
constexpr uint32_t kFaceWeight = 0x3U;
constexpr uint32_t kFaceItalic = 0x4U;
constexpr uint32_t kFaceMono = 0x8U;
constexpr uint32_t kFaceMask = 0xFF000FU;
constexpr uint32_t kStyleNoWrap = 0x10U;
constexpr uint32_t kStyleEllipsis = 0x20U;
constexpr uint32_t kStyleLtr = 0x80U;
constexpr uint32_t kStyleRtl = 0x100U;
constexpr uint32_t kRunColored = 0x10U;
constexpr uint32_t kRunBox = 0x20U;
constexpr int32_t kStyleWords = 2;
constexpr int32_t kRunWords = 5;

struct PositionedGlyph {
  ComPtr<IDWriteFontFace> font;
  float em;
  // y is relative to the baseline of the line.
  D2D1_POINT_2F origin;
  uint16_t index;
  // UTF-16 offset of the cluster in the paragraph.
  int32_t position;
};

struct Line {
  int32_t start = 0;
  int32_t length = 0;
  float top = 0.0f;
  float height = 0.0f;
  float metrics[9]{};
  bool has_ink = false;
  int32_t hides = NB_LINE_WHOLE;
  // x of the 0 of the line in the layout that holds it.
  float left = 0.0f;
  // How wide the blanks at its end are.
  float blanks = 0.0f;
  std::vector<PositionedGlyph> glyphs;
  // A line that was shortened has a layout of its own, whose text begins at `start`.
  ComPtr<IDWriteTextLayout> cut;
  // A y inside this line in the layout that holds it.
  float hit_y = 0.0f;
};

struct ColorRange {
  int32_t start;
  int32_t end;
  uint32_t rgba;
};

struct Shape {
  ComPtr<IDWriteTextLayout> layout;
  uint32_t epoch = 0;
  float width = 0.0f;
  float height = 0.0f;
  std::vector<Line> lines;
  std::vector<int32_t> cluster_starts;
  // Ascending and disjoint.
  std::vector<ColorRange> colors;
};

IDWriteTextLayout *layout_of(const Shape &shape, const Line &line) {
  return line.cut ? line.cut.Get() : shape.layout.Get();
}

int32_t layout_start(const Line &line) { return line.cut ? line.start : 0; }

struct Icon {
  UINT width;
  UINT height;
  std::vector<uint8_t> pixels;
};

struct Raster {
  std::vector<uint8_t> pixels;
  float left = 0.0f;
  float top = 0.0f;
  UINT width = 0;
  UINT height = 0;
  bool color = false;
};

struct GlyphKey {
  IDWriteFontFace *face;
  float em;
  uint16_t index;
  bool ink;

  bool operator==(const GlyphKey &other) const {
    return face == other.face && em == other.em && index == other.index && ink == other.ink;
  }
};

struct GlyphHash {
  size_t operator()(const GlyphKey &key) const {
    const auto face = std::hash<IDWriteFontFace *>{}(key.face);
    const auto em = std::hash<float>{}(key.em);
    return face ^ (em << 1U) ^ (static_cast<size_t>(key.index) << 5U);
  }
};

struct CachedGlyph {
  ComPtr<IDWriteFontFace> face;
  NbWinAtlasQuad quad;
};

struct AtlasPage {
  ComPtr<ID3D11Texture2D> texture;
  ComPtr<ID3D11ShaderResourceView> view;
  UINT x = 0;
  UINT y = 0;
  UINT row_height = 0;
  uint64_t used = 0;
  std::unordered_map<GlyphKey, CachedGlyph, GlyphHash> glyphs;
  std::unordered_map<uint32_t, NbWinAtlasQuad> icons;
};

NbWinAppContext *app_from(int64_t handle) {
  return reinterpret_cast<NbWinAppContext *>(static_cast<intptr_t>(handle));
}

void next_epoch(uint32_t &epoch) {
  if (++epoch == 0) {
    epoch = 1;
  }
}

void union_ink(Line &line, float l, float t, float r, float b) {
  if (!line.has_ink) {
    line.metrics[5] = l;
    line.metrics[6] = t;
    line.metrics[7] = r;
    line.metrics[8] = b;
    line.has_ink = true;
  } else {
    line.metrics[5] = std::min(line.metrics[5], l);
    line.metrics[6] = std::min(line.metrics[6], t);
    line.metrics[7] = std::max(line.metrics[7], r);
    line.metrics[8] = std::max(line.metrics[8], b);
  }
}

class LayoutRenderer final : public IDWriteTextRenderer {
public:
  LayoutRenderer(Shape &shape, IDWriteFactory4 *factory) : shape_(shape), factory_(factory) {}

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

  ULONG STDMETHODCALLTYPE AddRef() override { return ++references_; }

  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG remaining = --references_;
    if (remaining == 0) {
      delete this;
    }
    return remaining;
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

  HRESULT STDMETHODCALLTYPE DrawGlyphRun(void *, FLOAT x, FLOAT y, DWRITE_MEASURING_MODE mode,
                                         const DWRITE_GLYPH_RUN *run,
                                         const DWRITE_GLYPH_RUN_DESCRIPTION *desc,
                                         IUnknown *) override {
    if (run->glyphCount == 0) {
      return S_OK;
    }
    try {
      return capture(x, y, mode, *run, desc);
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

private:
  HRESULT capture(float x, float y, DWRITE_MEASURING_MODE mode, const DWRITE_GLYPH_RUN &run,
                  const DWRITE_GLYPH_RUN_DESCRIPTION *desc) {
    auto &lines = shape_.lines;
    const auto it =
        desc ? std::upper_bound(lines.begin(), lines.end(), desc->textPosition,
                                [](uint32_t pos, const Line &line) {
                                  return pos < static_cast<uint32_t>(line.start);
                                })
             : std::upper_bound(lines.begin(), lines.end(), y,
                                [](float pos, const Line &line) { return pos < line.top; });
    if (it == lines.begin()) {
      return E_FAIL;
    }
    auto &line = *(it - 1);
    x -= line.left;
    const UINT count = run.glyphCount;
    std::vector<DWRITE_GLYPH_METRICS> metrics(count);
    HRESULT hr = run.fontFace->GetDesignGlyphMetrics(run.glyphIndices, count, metrics.data(),
                                                     run.isSideways);
    if (FAILED(hr)) {
      return hr;
    }
    std::vector<D2D1_POINT_2F> origins(count);
    if (factory_) {
      hr = factory_->ComputeGlyphOrigins(&run, mode, {x, y}, nullptr, origins.data());
      if (FAILED(hr)) {
        return hr;
      }
    } else {
      const bool rtl = (run.bidiLevel & 1U) != 0;
      for (UINT i = 0; i < count; ++i) {
        const float advance = run.glyphAdvances[i];
        const auto offset = run.glyphOffsets ? run.glyphOffsets[i] : DWRITE_GLYPH_OFFSET{};
        origins[i] = {rtl ? x - advance - offset.advanceOffset : x + offset.advanceOffset,
                      y - offset.ascenderOffset};
        x += rtl ? -advance : advance;
      }
    }
    DWRITE_FONT_METRICS font_metrics{};
    run.fontFace->GetMetrics(&font_metrics);
    const float unit = run.fontEmSize / static_cast<float>(font_metrics.designUnitsPerEm);
    ComPtr<IDWriteFontFace> font(run.fontFace);
    ComPtr<IDWriteFontFace2> color_font;
    const bool color = SUCCEEDED(font.As(&color_font)) && color_font->IsColorFont();
    int32_t position = desc ? static_cast<int32_t>(desc->textPosition) : line.start;
    std::vector<int32_t> positions(count, -1);
    if (desc && desc->clusterMap) {
      for (UINT i = desc->stringLength; i-- > 0;) {
        if (desc->clusterMap[i] < count) {
          positions[desc->clusterMap[i]] = position + static_cast<int32_t>(i);
        }
      }
    }
    for (UINT i = 0; i < count; ++i) {
      position = std::max(position, positions[i]);
      const auto &m = metrics[i];
      const float l = static_cast<float>(m.leftSideBearing) * unit;
      const float r =
          (static_cast<float>(m.advanceWidth) - static_cast<float>(m.rightSideBearing)) * unit;
      const float t =
          (static_cast<float>(m.topSideBearing) - static_cast<float>(m.verticalOriginY)) * unit;
      const float b =
          (static_cast<float>(m.advanceHeight) - static_cast<float>(m.bottomSideBearing) -
           static_cast<float>(m.verticalOriginY)) *
          unit;
      if ((l < r && t < b) || color) {
        const auto origin = origins[i];
        const float relative_y = origin.y - line.metrics[4];
        const float pad = color ? run.fontEmSize * 0.25f + 1.0f : 1.0f;
        union_ink(line, origin.x + l - pad, relative_y + t - pad, origin.x + r + pad,
                  relative_y + b + pad);
        line.glyphs.push_back(
            {font, run.fontEmSize, {origin.x, relative_y}, run.glyphIndices[i], position});
      }
    }
    return S_OK;
  }

  std::atomic<ULONG> references_{1};
  Shape &shape_;
  IDWriteFactory4 *factory_;
};

bool range_spans(IDWriteTextLayout *layout, uint32_t start, uint32_t length,
                 std::vector<DWRITE_HIT_TEST_METRICS> &spans) {
  spans.resize(4);
  UINT32 count = 0;
  HRESULT hr = layout->HitTestTextRange(start, length, 0.0f, 0.0f, spans.data(),
                                        static_cast<UINT32>(spans.size()), &count);
  if (hr == E_NOT_SUFFICIENT_BUFFER) {
    spans.resize(count);
    hr = layout->HitTestTextRange(start, length, 0.0f, 0.0f, spans.data(), count, &count);
  }
  spans.resize(SUCCEEDED(hr) ? count : 0U);
  return SUCCEEDED(hr);
}

// Is the first letter of `[start, end)` a right-to-left one? It gives the text its base direction.
bool reads_right_to_left(const std::wstring &text, size_t start, size_t end, uint32_t style) {
  if ((style & (kStyleLtr | kStyleRtl)) != 0U) {
    return (style & kStyleRtl) != 0U;
  }
  for (size_t i = start; i < end; ++i) {
    const wchar_t c = text[i];
    if (c < 0x80) {
      if ((c >= L'a' && c <= L'z') || (c >= L'A' && c <= L'Z')) {
        return false;
      }
      continue;
    }
    WORD type = 0;
    if (GetStringTypeW(CT_CTYPE2, &c, 1, &type) != 0 &&
        (type == C2_LEFTTORIGHT || type == C2_RIGHTTOLEFT)) {
      return type == C2_RIGHTTOLEFT;
    }
  }
  return false;
}

// `hang` when the blanks at the end of a line are not in its width.
bool line_metrics(Shape &shape, const std::wstring &text, uint32_t count, bool rtl, bool hang) {
  std::vector<DWRITE_LINE_METRICS> basic(count);
  UINT actual = 0;
  if (FAILED(shape.layout->GetLineMetrics(basic.data(), count, &actual)) || actual != count) {
    return false;
  }
  ComPtr<IDWriteTextLayout3> layout3;
  std::vector<DWRITE_LINE_METRICS1> extended;
  if (SUCCEEDED(shape.layout.As(&layout3))) {
    extended.resize(count);
    if (FAILED(layout3->GetLineMetrics(extended.data(), count, &actual)) || actual != count) {
      return false;
    }
  }
  std::vector<DWRITE_HIT_TEST_METRICS> spans;
  float top = 0.0f;
  uint32_t start = 0;
  shape.lines.resize(count);
  for (size_t i = 0; i < shape.lines.size(); ++i) {
    const auto &m = basic[i];
    auto &line = shape.lines[i];
    const uint32_t length = m.length - m.newlineLength;
    uint32_t solid = length;
    while (solid > 0 && nb_blank_hangs(static_cast<uint16_t>(text[start + solid - 1U]))) {
      --solid;
    }
    line.start = static_cast<int32_t>(start);
    line.length = static_cast<int32_t>(length);
    line.top = top;
    line.height = m.height;
    line.hit_y = top + 0.5f * m.height;
    const float lead_before = extended.empty() ? 0.0f : extended[i].leadingBefore;
    const float lead_after = extended.empty() ? 0.0f : extended[i].leadingAfter;
    line.metrics[1] = m.baseline - lead_before;
    line.metrics[2] = m.height - m.baseline - lead_after;
    line.metrics[3] = lead_before + lead_after;
    line.metrics[4] = top + m.baseline;
    if (length != 0) {
      if (!range_spans(shape.layout.Get(), start, length, spans)) {
        return false;
      }
      for (size_t k = 0; k < spans.size(); ++k) {
        line.metrics[0] += spans[k].width;
        if (rtl) {
          line.left = k == 0 ? spans[k].left : std::min(line.left, spans[k].left);
        }
      }
    }
    if (solid != length) {
      if (!range_spans(shape.layout.Get(), start + solid, length - solid, spans)) {
        return false;
      }
      for (const auto &span : spans) {
        line.blanks += span.width;
      }
    }
    if (hang) {
      line.metrics[0] -= line.blanks;
      // The blanks at the end of a right-to-left line are on its left.
      line.left += rtl ? line.blanks : 0.0f;
    }
    shape.width = std::max(shape.width, line.metrics[0]);
    start += m.length;
    top += m.height;
  }
  return true;
}

bool read_clusters(const Shape &shape, std::vector<DWRITE_CLUSTER_METRICS> &clusters) {
  UINT count = 0;
  if (shape.layout->GetClusterMetrics(nullptr, 0, &count) != E_NOT_SUFFICIENT_BUFFER) {
    return false;
  }
  clusters.resize(count);
  return SUCCEEDED(shape.layout->GetClusterMetrics(clusters.data(), count, &count));
}

bool capture_clusters(Shape &shape, size_t length) {
  if (length == 0) {
    return true;
  }
  std::vector<DWRITE_CLUSTER_METRICS> clusters;
  if (!read_clusters(shape, clusters)) {
    return false;
  }
  shape.cluster_starts.reserve(clusters.size());
  int32_t start = 0;
  for (const auto &cluster : clusters) {
    shape.cluster_starts.push_back(start);
    start += cluster.length;
  }
  return static_cast<size_t>(start) == length;
}

int32_t cluster_start(const Shape &shape, int32_t position) {
  const auto &starts = shape.cluster_starts;
  const auto next = std::upper_bound(starts.begin(), starts.end(), position);
  return next == starts.begin() ? position : *(next - 1);
}

float clamped_size(float size) {
  return std::isfinite(size) && size > 0.0f ? std::min(size, 2048.0f) : 14.0f;
}

// The fonts of a paragraph: one face and size, and the runs that differ from it.
struct Fonts {
  int64_t handle = 0;
  uint32_t face = 0;
  float size = 14.0f;
  const uint32_t *runs = nullptr;
  int32_t run_words = 0;
  int32_t stride = kRunWords;
  float spacing = 0.0f;
};

DWRITE_FONT_WEIGHT weight_of(uint32_t face) {
  constexpr DWRITE_FONT_WEIGHT weights[]{DWRITE_FONT_WEIGHT_NORMAL, DWRITE_FONT_WEIGHT_MEDIUM,
                                         DWRITE_FONT_WEIGHT_SEMI_BOLD, DWRITE_FONT_WEIGHT_BOLD};
  return weights[face & kFaceWeight];
}

DWRITE_FONT_STYLE style_of(uint32_t face) {
  return (face & kFaceItalic) != 0U ? DWRITE_FONT_STYLE_ITALIC : DWRITE_FONT_STYLE_NORMAL;
}

const wchar_t *family_of(uint32_t face) {
  return (face & kFaceMono) != 0U ? L"Consolas" : L"Segoe UI";
}

// `layout` holds the paragraph text of `[start, end)`, and a `…` after it when `cut`. The `…` has
// the font of the character before it, or of the first hidden one on a line that shows no text.
// Next to an inline box it has the font and spacing of the paragraph.
uint32_t install_cascades(int64_t handle, IDWriteTextLayout *layout);

bool apply_fonts(IDWriteFactory *factory, IDWriteTextLayout *layout, const Fonts &fonts,
                 int32_t start, int32_t end, bool cut) {
  const auto ui = install_cascades(fonts.handle, layout);
  if (ui == UINT32_MAX) return false;
  const auto resolve = [ui](uint32_t face) {
    return face >> 16 || (face & kFaceMono) ? face : face | (ui << 16);
  };
  const auto baseFace = resolve(fonts.face);
  bool base_features = false;
  ComPtr<IDWriteTypography> empty;
  const auto app_face = [&](uint32_t face, DWRITE_TEXT_RANGE range) {
    NbWinPick pick;
    if (!nb_win_pick_font(fonts.handle, face >> 16, weight_of(face), (face & kFaceItalic) != 0, pick))
      pick.name = family_of(face);
    // An explicit Ui or Mono run must also leave its paragraph's private collection.
    ComPtr<IDWriteFontCollection> system;
    if (!pick.collection) {
      if (FAILED(factory->GetSystemFontCollection(&system))) return false;
      pick.collection = system.Get();
    }
    if (face == baseFace) base_features = pick.features != nullptr;
    if (base_features && !pick.features) {
      if (!empty && FAILED(factory->CreateTypography(&empty))) return false;
      pick.features = empty.Get();
    }
    return nb_win_apply_font(layout, range, pick);
  };
  const auto length = static_cast<UINT32>(end - start + (cut ? 1 : 0));
  if ((baseFace >> 16) && length && !app_face(baseFace, {0, length})) return false;
  ComPtr<IDWriteTextLayout1> tracked;
  ComPtr<IDWriteTypography> typography;
  if (fonts.stride > kRunWords) {
    if (FAILED(layout->QueryInterface(IID_PPV_ARGS(tracked.GetAddressOf()))) ||
        FAILED(factory->CreateTypography(typography.GetAddressOf())) ||
        FAILED(typography->AddFontFeature({DWRITE_FONT_FEATURE_TAG_STANDARD_LIGATURES, 0}))) {
      return false;
    }
  }
  const auto space = [&](int32_t from, int32_t to, float gap) {
    if (from >= to || gap == 0.0f || !std::isfinite(gap)) {
      return true;
    }
    const DWRITE_TEXT_RANGE range{static_cast<UINT32>(from - start), static_cast<UINT32>(to - from)};
    ComPtr<IDWriteTypography> current, merged;
    if (FAILED(layout->GetTypography(range.startPosition, &current))) return false;
    if (current) {
      if (FAILED(factory->CreateTypography(&merged))) return false;
      for (UINT32 i = 0; i < current->GetFontFeatureCount(); ++i) {
        DWRITE_FONT_FEATURE feature{};
        if (FAILED(current->GetFontFeature(i, &feature))) return false;
        if (feature.nameTag != DWRITE_FONT_FEATURE_TAG_STANDARD_LIGATURES &&
            FAILED(merged->AddFontFeature(feature))) return false;
      }
      if (FAILED(merged->AddFontFeature({DWRITE_FONT_FEATURE_TAG_STANDARD_LIGATURES, 0}))) return false;
    }
    return SUCCEEDED(layout->SetTypography(merged ? merged.Get() : typography.Get(), range)) &&
           SUCCEEDED(tracked->SetCharacterSpacing(0.0f, gap, 0.0f, range));
  };
  struct Box {
    DWRITE_TEXT_RANGE range;
    float gap;
  };
  std::vector<Box> boxes;
  int32_t cursor = start;
  for (int32_t i = 0; i <= fonts.run_words - fonts.stride; i += fonts.stride) {
    const uint32_t *run = fonts.runs + i;
    const int32_t from = std::max(static_cast<int32_t>(run[0]), start);
    int32_t to = std::min(static_cast<int32_t>(run[1]), end);
    const bool box = tracked && (run[2] & kRunBox) != 0U;
    if (cut && !box &&
        (from < to ? to == end
                   : start == end && from == start && static_cast<int32_t>(run[1]) > start)) {
      to = end + 1;
    }
    if (from >= to) {
      continue;
    }
    const DWRITE_TEXT_RANGE range{static_cast<UINT32>(from - start),
                                  static_cast<UINT32>(to - from)};
    float gap = 0;
    if (tracked) {
      std::memcpy(&gap, run + kRunWords, sizeof(gap));
      if (!space(cursor, from, fonts.spacing)) return false;
      cursor = to;
      if (box) {
        // Typography of its own keeps the letter out of ligatures.
        if (FAILED(layout->SetTypography(typography.Get(), range))) {
          return false;
        }
        boxes.push_back({range, std::isfinite(gap) ? gap : 0.0f});
        continue;
      }
    }
    const uint32_t face = resolve(run[2] & kFaceMask);
    const uint32_t changed = face ^ baseFace;
    float scale = 1.0f;
    std::memcpy(&scale, run + 3, sizeof(scale));
    if (((changed & kFaceWeight) != 0U && FAILED(layout->SetFontWeight(weight_of(face), range))) ||
        ((changed & kFaceItalic) != 0U && FAILED(layout->SetFontStyle(style_of(face), range))) ||
        (changed && ((face | baseFace) >> 16) && !app_face(face, range)) ||
        (tracked && !space(from, to, gap)) ||
        (!((face | baseFace) >> 16) && (changed & kFaceMono) != 0U &&
         FAILED(layout->SetFontFamilyName(family_of(face), range))) ||
        (scale != 1.0f && std::isfinite(scale) && scale > 0.0f &&
         FAILED(layout->SetFontSize(clamped_size(fonts.size * scale), range)))) {
      return false;
    }
  }
  if (!space(cursor, end + (cut ? 1 : 0), fonts.spacing)) {
    return false;
  }
  // The letter that stands for a box counts as part of its width. All are measured first, because
  // each change of the layout costs a new one.
  std::vector<DWRITE_HIT_TEST_METRICS> spans;
  for (auto &box : boxes) {
    if (!range_spans(layout, box.range.startPosition, box.range.length, spans)) {
      return false;
    }
    for (const auto &span : spans) {
      box.gap -= span.width;
    }
  }
  return std::all_of(boxes.begin(), boxes.end(), [&](const Box &box) {
    return SUCCEEDED(tracked->SetCharacterSpacing(0.0f, box.gap, 0.0f, box.range));
  });
}

// Lays out the paragraph text of `[start, end)` without its glyphs. `text` can have a `…` after it.
// A negative `max_w` keeps every hard line on one line. `rtl` is the base direction, and `hang` is
// for `line_metrics`.
bool lay_out(IDWriteFactory *factory, const std::wstring &text, const Fonts &fonts, int32_t start,
             int32_t end, float max_w, bool rtl, bool hang, Shape &shape) {
  const bool wrap = max_w >= 0.0f;
  // Right-to-left text is placed from the far edge, so a large width would cost it precision.
  const float open_w = rtl ? 1.0e5f : 1.0e7f;
  ComPtr<IDWriteTextFormat> format;
  if (FAILED(factory->CreateTextFormat(family_of(fonts.face), nullptr, weight_of(fonts.face),
                                       style_of(fonts.face), DWRITE_FONT_STRETCH_NORMAL, fonts.size,
                                       L"", format.GetAddressOf())) ||
      FAILED(format->SetWordWrapping(wrap ? DWRITE_WORD_WRAPPING_WRAP
                                          : DWRITE_WORD_WRAPPING_NO_WRAP)) ||
      // The trailing edge of right-to-left text is the left one.
      (rtl && (FAILED(format->SetReadingDirection(DWRITE_READING_DIRECTION_RIGHT_TO_LEFT)) ||
               FAILED(format->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_TRAILING)))) ||
      FAILED(factory->CreateTextLayout(text.c_str(), static_cast<UINT>(text.size()), format.Get(),
                                       wrap ? std::max(max_w, 1.0e-3f) : open_w, 1.0e7f,
                                       shape.layout.GetAddressOf()))) {
    return false;
  }
  const bool cut = text.size() > static_cast<size_t>(end - start);
  DWRITE_TEXT_METRICS metrics{};
  if (!apply_fonts(factory, shape.layout.Get(), fonts, start, end, cut) ||
      FAILED(shape.layout->GetMetrics(&metrics)) || metrics.lineCount == 0 ||
      !line_metrics(shape, text, metrics.lineCount, rtl, hang)) {
    return false;
  }
  shape.height = metrics.height;
  return true;
}

bool capture_glyphs(Shape &shape, IDWriteFactory4 *factory) {
  ComPtr<IDWriteTextRenderer> renderer;
  renderer.Attach(new LayoutRenderer(shape, factory));
  return SUCCEEDED(shape.layout->Draw(nullptr, renderer.Get(), 0.0f, 0.0f));
}

// Replaces `line` by what `StyledText` keeps of a cut line: the longest start that fits `max_w`
// with a `…` in its own font, or without one when the `…` never fits. A negative `max_w` keeps the
// text up to the end of its hard line.
bool cut_line(IDWriteFactory *factory, IDWriteFactory4 *factory4, const std::wstring &text,
              const Fonts &fonts, const std::vector<DWRITE_CLUSTER_METRICS> &clusters, float max_w,
              bool hang, uint32_t style, Line &line) {
  const int32_t start = line.start;
  // The hard line around `start`.
  int32_t para_start = 0;
  int32_t end = 0;
  size_t first = 0;
  while (end < start && first < clusters.size()) {
    end += clusters[first].length;
    if (clusters[first++].isNewline) {
      para_start = end;
    }
  }
  size_t most = first;
  int32_t para_end = end;
  float width = 0.0f;
  bool fits = true;
  for (size_t i = first; i < clusters.size() && !clusters[i].isNewline; ++i) {
    width += clusters[i].width;
    para_end += clusters[i].length;
    fits = fits && (i == first || max_w < 0.0f || width <= max_w);
    if (fits) {
      most = i + 1U;
      end = para_end;
    }
  }
  const bool rtl =
      reads_right_to_left(text, static_cast<size_t>(para_start), static_cast<size_t>(para_end), style);
  Shape shown;
  int32_t hides = NB_LINE_HIDDEN;
  int32_t stop = end;
  for (size_t next = most; next > first || first == most;) {
    size_t kept = next;
    int32_t cut = stop;
    while (kept > first && clusters[kept - 1U].isWhitespace) {
      cut -= clusters[--kept].length;
    }
    Shape dotted;
    const auto visible =
        text.substr(static_cast<size_t>(start), static_cast<size_t>(cut - start)) + L'\x2026';
    if (!lay_out(factory, visible, fonts, start, cut, -1.0f, rtl, hang, dotted)) {
      return false;
    }
    if (max_w < 0.0f || dotted.width <= max_w) {
      shown = std::move(dotted);
      hides = NB_LINE_DOTTED;
      end = cut;
      break;
    }
    if (next == first) {
      break;
    }
    stop -= clusters[--next].length;
  }
  if (hides == NB_LINE_HIDDEN &&
      !lay_out(factory, text.substr(static_cast<size_t>(start), static_cast<size_t>(end - start)),
               fonts, start, end, -1.0f, rtl, hang, shown)) {
    return false;
  }
  if (!capture_glyphs(shown, factory4)) {
    return false;
  }
  const float top = line.top;
  line = std::move(shown.lines.front());
  line.cut = std::move(shown.layout);
  line.hides = hides;
  line.start = start;
  line.length = end - start;
  line.top = top;
  line.metrics[4] += top;
  for (auto &glyph : line.glyphs) {
    glyph.position += start;
  }
  return true;
}

// Drops the lines past `max_lines` (0 keeps all) and cuts the lines whose text does not fit.
bool limit_lines(IDWriteFactory *factory, IDWriteFactory4 *factory4, const std::wstring &text,
                 const Fonts &fonts, uint32_t style, uint32_t max_lines, float max_w, bool hang,
                 Shape &shape) {
  const size_t total = shape.lines.size();
  const size_t kept = max_lines != 0U ? std::min(total, static_cast<size_t>(max_lines)) : total;
  const bool hides_text =
      kept < total && static_cast<size_t>(shape.lines[kept].start) < text.size();
  const bool ellipsis = (style & kStyleEllipsis) != 0U;
  const bool may_overflow = ellipsis && (style & kStyleNoWrap) != 0U && max_w >= 0.0f;
  shape.lines.resize(kept);
  std::vector<DWRITE_CLUSTER_METRICS> clusters;
  bool changed = kept < total;
  float shift = 0.0f;
  float width = 0.0f;
  for (size_t i = 0; i < kept; ++i) {
    auto &line = shape.lines[i];
    line.top += shift;
    line.metrics[4] += shift;
    const bool hides = hides_text && i + 1U == kept;
    line.hides = hides ? NB_LINE_HIDDEN : NB_LINE_WHOLE;
    if ((ellipsis && hides) || (may_overflow && line.metrics[0] - line.blanks > max_w)) {
      const float height = line.height;
      if ((clusters.empty() && !read_clusters(shape, clusters)) ||
          !cut_line(factory, factory4, text, fonts, clusters, max_w, hang, style, line)) {
        return false;
      }
      shift += line.height - height;
      changed = true;
    }
    width = std::max(width, line.metrics[0]);
  }
  if (changed) {
    shape.width = width;
    shape.height = shape.lines.back().top + shape.lines.back().height;
  }
  return true;
}

std::vector<ColorRange> run_colors(const Fonts &fonts, int32_t length) {
  std::vector<ColorRange> colors;
  int32_t previous = 0;
  for (int32_t i = 0; i <= fonts.run_words - fonts.stride; i += fonts.stride) {
    const uint32_t *run = fonts.runs + i;
    const int32_t start = std::max(static_cast<int32_t>(run[0]), 0);
    const int32_t end = std::min(static_cast<int32_t>(run[1]), length);
    if ((run[2] & kRunColored) != 0U && start < end && start >= previous) {
      colors.push_back({start, end, run[4]});
      previous = end;
    }
  }
  return colors;
}

// Nothing is drawn for an inline box.
void drop_box_letters(Shape &shape, const Fonts &fonts) {
  for (int32_t i = 0; i <= fonts.run_words - fonts.stride; i += fonts.stride) {
    const uint32_t *run = fonts.runs + i;
    // Without a spacing word it is no box.
    if ((run[2] & kRunBox) == 0U || fonts.stride == kRunWords) {
      continue;
    }
    const auto from = static_cast<int32_t>(run[0]);
    for (auto &line : shape.lines) {
      // The `…` of a cut line has the position of the first hidden character.
      const int32_t to = std::min(static_cast<int32_t>(run[1]), line.start + line.length);
      auto &glyphs = line.glyphs;
      glyphs.erase(std::remove_if(glyphs.begin(), glyphs.end(),
                                  [&](const PositionedGlyph &glyph) {
                                    return glyph.position >= from && glyph.position < to;
                                  }),
                   glyphs.end());
    }
  }
}

// The range with a color of its own at `position`, or none.
const ColorRange *color_at(const Shape &shape, int32_t position) {
  const auto it =
      std::upper_bound(shape.colors.begin(), shape.colors.end(), position,
                       [](int32_t at, const ColorRange &range) { return at < range.end; });
  return it != shape.colors.end() && it->start <= position ? &*it : nullptr;
}

bool make_page(ID3D11Device *device, UINT dim, bool color, AtlasPage &page) {
  D3D11_TEXTURE2D_DESC desc{};
  desc.Width = dim;
  desc.Height = dim;
  desc.MipLevels = 1;
  desc.ArraySize = 1;
  desc.Format = color ? DXGI_FORMAT_B8G8R8A8_UNORM_SRGB : DXGI_FORMAT_R8_UNORM;
  desc.SampleDesc.Count = 1;
  desc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
  return SUCCEEDED(device->CreateTexture2D(&desc, nullptr, page.texture.GetAddressOf())) &&
         SUCCEEDED(device->CreateShaderResourceView(page.texture.Get(), nullptr,
                                                    page.view.GetAddressOf()));
}

bool pack(AtlasPage &page, UINT dim, UINT w, UINT h, UINT &x, UINT &y) {
  const bool new_row = page.x + w > dim;
  const UINT top = new_row ? page.y + page.row_height : page.y;
  if (top + h > dim) {
    return false;
  }
  x = new_row ? 0U : page.x;
  y = top;
  page.x = x + w;
  page.y = y;
  page.row_height = new_row ? h : std::max(page.row_height, h);
  return true;
}

uint8_t linear_premul_srgb(uint8_t premul_srgb, uint8_t alpha) {
  if (alpha == 0 || alpha == 255) {
    return alpha == 0 ? uint8_t{0} : premul_srgb;
  }
  const float srgb = std::min(1.0f, static_cast<float>(premul_srgb) / static_cast<float>(alpha));
  const float linear = srgb <= 0.04045f ? srgb / 12.92f : std::pow((srgb + 0.055f) / 1.055f, 2.4f);
  const float premul = linear * static_cast<float>(alpha) / 255.0f;
  const float encoded =
      premul <= 0.0031308f ? 12.92f * premul : 1.055f * std::pow(premul, 1.0f / 2.4f) - 0.055f;
  return static_cast<uint8_t>(std::lround(encoded * 255.0f));
}

bool raster_bounds(float l, float t, float r, float b, Raster &raster) {
  if (!std::isfinite(l) || !std::isfinite(t) || !std::isfinite(r) || !std::isfinite(b) ||
      r - l > 16382.0f || b - t > 16382.0f) {
    return false;
  }
  if (r > l && b > t) {
    raster.left = l;
    raster.top = t;
    raster.width = static_cast<UINT>(r - l);
    raster.height = static_cast<UINT>(b - t);
  }
  return true;
}

struct ColorLayer {
  ComPtr<IDWriteFontFace> face;
  std::vector<uint16_t> indices;
  std::vector<float> advances;
  std::vector<DWRITE_GLYPH_OFFSET> offsets;
  float em = 0.0f;
  uint32_t bidi = 0;
  BOOL sideways = FALSE;
  D2D1_POINT_2F origin{};
  D2D1_COLOR_F color{};
  DWRITE_GLYPH_IMAGE_FORMATS format = DWRITE_GLYPH_IMAGE_FORMATS_NONE;
  DWRITE_MEASURING_MODE measuring = DWRITE_MEASURING_MODE_NATURAL;

  DWRITE_GLYPH_RUN run() const {
    return {face.Get(),
            em,
            static_cast<UINT>(indices.size()),
            indices.data(),
            advances.empty() ? nullptr : advances.data(),
            offsets.empty() ? nullptr : offsets.data(),
            sideways,
            bidi};
  }
};

const auto kColorFormats = static_cast<DWRITE_GLYPH_IMAGE_FORMATS>(
    DWRITE_GLYPH_IMAGE_FORMATS_COLR | DWRITE_GLYPH_IMAGE_FORMATS_PNG |
    DWRITE_GLYPH_IMAGE_FORMATS_TRUETYPE | DWRITE_GLYPH_IMAGE_FORMATS_CFF);

HRESULT translate_color(IDWriteFactory4 *factory, const DWRITE_GLYPH_RUN &run,
                        std::vector<ColorLayer> &layers) {
  ComPtr<IDWriteColorGlyphRunEnumerator1> enumerator;
  HRESULT hr = factory->TranslateColorGlyphRun({0.0f, 0.0f}, &run, nullptr, kColorFormats,
                                               DWRITE_MEASURING_MODE_NATURAL, nullptr, 0,
                                               enumerator.GetAddressOf());
  if (FAILED(hr)) {
    return hr;
  }
  BOOL more = FALSE;
  while (SUCCEEDED(hr = enumerator->MoveNext(&more)) && more) {
    const DWRITE_COLOR_GLYPH_RUN1 *current = nullptr;
    hr = enumerator->GetCurrentRun(&current);
    if (FAILED(hr)) {
      return hr;
    }
    const auto &glyph = current->glyphRun;
    ColorLayer layer;
    layer.face = glyph.fontFace;
    layer.indices.assign(glyph.glyphIndices, glyph.glyphIndices + glyph.glyphCount);
    if (glyph.glyphAdvances) {
      layer.advances.assign(glyph.glyphAdvances, glyph.glyphAdvances + glyph.glyphCount);
    }
    if (glyph.glyphOffsets) {
      layer.offsets.assign(glyph.glyphOffsets, glyph.glyphOffsets + glyph.glyphCount);
    }
    layer.em = glyph.fontEmSize;
    layer.bidi = glyph.bidiLevel;
    layer.sideways = glyph.isSideways;
    layer.origin = {current->baselineOriginX, current->baselineOriginY};
    const auto color = current->runColor;
    layer.color = current->paletteIndex == 0xFFFFU
                      ? D2D1_COLOR_F{0.0f, 0.0f, 0.0f, 1.0f}
                      : D2D1_COLOR_F{color.r, color.g, color.b, color.a};
    layer.format = current->glyphImageFormat;
    layer.measuring = current->measuringMode;
    layers.push_back(std::move(layer));
  }
  return hr;
}

} // namespace

// The collection holds exactly one source. DirectWrite never substitutes a different
// file merely because two fonts have the same family name.
struct PrivateFace {
  ComPtr<IDWriteTypography> features;
  std::vector<DWRITE_FONT_AXIS_VALUE> axisValues;
  ComPtr<IDWriteFactory5> factory;
  ComPtr<IDWriteInMemoryFontFileLoader> loader;
  ComPtr<IDWriteFontCollection1> collection;
  std::vector<uint8_t> bytes;
  std::wstring family;
  std::vector<std::wstring> cascade;
  int lo = 0, hi = 0;
  bool italic = false;

  ~PrivateFace() {
    collection.Reset();
    if (loader) factory->UnregisterFontFileLoader(loader.Get());
  }

  bool prepare(IDWriteFactory *base) {
    if (!cascade.empty()) {
      ComPtr<IDWriteFontCollection> system;
      if (FAILED(base->GetSystemFontCollection(&system))) return false;
      for (const auto &name : cascade) {
        UINT32 index = 0;
        BOOL exists = FALSE;
        if (SUCCEEDED(system->FindFamilyName(name.c_str(), &index, &exists)) && exists) return true;
      }
      cascade.clear();
      family = family_of(0);
      return true;
    }
    if (!family.empty()) {
      ComPtr<IDWriteFontCollection> system;
      UINT32 index = 0;
      BOOL exists = FALSE;
      return SUCCEEDED(base->GetSystemFontCollection(&system)) &&
             SUCCEEDED(system->FindFamilyName(family.c_str(), &index, &exists)) && exists;
    }
    ComPtr<IDWriteFontFile> file;
    ComPtr<IDWriteFontSetBuilder1> builder;
    ComPtr<IDWriteFontSet> set;
    ComPtr<IDWriteFontFamily> first;
    ComPtr<IDWriteLocalizedStrings> names;
    if (FAILED(base->QueryInterface(IID_PPV_ARGS(&factory))) ||
        bytes.size() < 4) return false;
    const auto type = factory->AnalyzeContainerType(bytes.data(), static_cast<UINT32>(bytes.size()));
    if (type != DWRITE_CONTAINER_TYPE_UNKNOWN) {
      ComPtr<IDWriteFontFileStream> stream;
      UINT64 size = 0;
      if (bytes.size() < 20 || bytes[16] > 2 ||
          (bytes[16] == 2 && (bytes[17] | bytes[18] | bytes[19])) ||
          FAILED(factory->UnpackFontFile(type, bytes.data(), static_cast<UINT32>(bytes.size()), &stream)) ||
          FAILED(stream->GetFileSize(&size)) || size == 0 || size > 33554432) return false;
      const void *data = nullptr;
      void *cookie = nullptr;
      if (FAILED(stream->ReadFileFragment(&data, 0, size, &cookie))) return false;
      const auto *start = static_cast<const uint8_t *>(data);
      std::vector<uint8_t> decoded(start, start + static_cast<size_t>(size));
      stream->ReleaseFileFragment(cookie);
      bytes.swap(decoded);
    }
    if (FAILED(factory->CreateInMemoryFontFileLoader(&loader)) ||
        FAILED(factory->RegisterFontFileLoader(loader.Get())) ||
        FAILED(loader->CreateInMemoryFontFileReference(base, bytes.data(),
            static_cast<UINT32>(bytes.size()), nullptr, &file)) ||
        FAILED(factory->CreateFontSetBuilder(&builder)) ||
        FAILED(builder->AddFontFile(file.Get())) || FAILED(builder->CreateFontSet(&set)) ||
        set->GetFontCount() == 0 ||
        FAILED(static_cast<IDWriteFactory3 *>(factory.Get())->CreateFontCollectionFromFontSet(
            set.Get(), &collection)) || collection->GetFontFamilyCount() != 1 ||
        FAILED(static_cast<IDWriteFontCollection *>(collection.Get())->GetFontFamily(0, &first)) ||
        FAILED(first->GetFamilyNames(&names))) return false;
    std::vector<uint8_t>().swap(bytes);
    UINT32 length = 0;
    if (FAILED(names->GetStringLength(0, &length)) || !length || length > 1024) return false;
    family.resize(length + 1);
    if (FAILED(names->GetString(0, family.data(), length + 1))) return false;
    family.resize(length);
    if (lo == hi) return true;
    ComPtr<IDWriteFactory6> axes;
    ComPtr<IDWriteFontResource> resource;
    if (FAILED(factory.As(&axes)) || FAILED(axes->CreateFontResource(file.Get(), 0, &resource)))
      return false;
    const UINT32 n = resource->GetFontAxisCount();
    std::vector<DWRITE_FONT_AXIS_RANGE> ranges(n);
    if (FAILED(resource->GetFontAxisRanges(ranges.data(), n))) return false;
    for (const auto &r : ranges)
      if (r.axisTag == DWRITE_FONT_AXIS_TAG_WEIGHT && r.minValue <= static_cast<float>(lo) &&
          r.maxValue >= static_cast<float>(hi)) return true;
    return false;
  }
};

struct PrivateFamily {
  std::vector<std::unique_ptr<PrivateFace>> faces;
  std::atomic<int> status{0};
  std::thread worker;
  bool accepted = false;
  ~PrivateFamily() { if (worker.joinable()) worker.join(); }
};

using AppFonts = std::unordered_map<uint32_t, std::unique_ptr<PrivateFamily>>;

struct NbWinDWriteState {
  ComPtr<IDWriteFactory> factory;
  ComPtr<IDWriteFactory2> factory2;
  ComPtr<IDWriteFactory4> factory4;
  AppFonts fonts, pending;
  uint32_t defaultSlot = 0;
  ComPtr<IDWriteFontFallback> fallback;
  ComPtr<ID2D1DeviceContext> d2d;
  ComPtr<ID2D1DeviceContext4> d2d4;
  std::unordered_map<uint32_t, Shape> shapes;
  std::unordered_map<uint32_t, Icon> icons;
  std::vector<AtlasPage> mono;
  std::vector<AtlasPage> color;
  uint32_t font_epoch = 1;
  uint32_t icon_epoch = 1;
  uint32_t next_shape = 1;
  uint32_t next_icon = 1;
  uint32_t evictions = 0;
  UINT atlas_dim = 1024;
  size_t max_pages = 8;
  uint64_t use = 0;
};

namespace {
uint32_t install_cascades(int64_t handle, IDWriteTextLayout *layout) {
  if (!handle) return 0;
  auto &d = *app_from(handle)->dwrite;
  if (d.fallback) {
    ComPtr<IDWriteTextLayout2> target;
    if (FAILED(layout->QueryInterface(IID_PPV_ARGS(&target))) ||
        FAILED(target->SetFontFallback(d.fallback.Get()))) return UINT32_MAX;
  }
  return d.defaultSlot;
}

// Distinct synthetic base names let a single layout carry different mappings per run.
void rebuild_cascades(NbWinDWriteState &d) {
  if (!d.factory2) return;
  ComPtr<IDWriteFontFallbackBuilder> builder;
  const DWRITE_UNICODE_RANGE all{0, 0x10ffff};
  for (const auto &entry : d.fonts) {
    const auto &face = entry.second->faces.front();
    if (face->cascade.empty()) continue;
    if (!builder && FAILED(d.factory2->CreateFontFallbackBuilder(&builder))) return;
    const wchar_t *names[128];
    UINT32 count = 0;
    for (const auto &name : face->cascade) if (count < 128) names[count++] = name.c_str();
    if (FAILED(builder->AddMapping(&all, 1, names, count, nullptr, nullptr, face->family.c_str(), 1))) return;
  }
  ComPtr<IDWriteFontFallback> system;
  if (builder && SUCCEEDED(d.factory2->GetSystemFontFallback(&system)) &&
      SUCCEEDED(builder->AddMappings(system.Get()))) builder->CreateFontFallback(d.fallback.ReleaseAndGetAddressOf());
}


const Shape *find_shape(const NbWinDWriteState &d, uint32_t id) {
  const auto it = d.shapes.find(id);
  return it != d.shapes.end() && it->second.epoch == d.font_epoch ? &it->second : nullptr;
}

const Line *find_line(const Shape *shape, int32_t line) {
  if (!shape || line < 0 || static_cast<size_t>(line) >= shape->lines.size()) {
    return nullptr;
  }
  return &shape->lines[static_cast<size_t>(line)];
}

bool ensure_d2d(NbWinDWriteState &d, ID3D11Device *device) {
  if (d.d2d) {
    return true;
  }
  ComPtr<IDXGIDevice> dxgi;
  ComPtr<ID2D1Factory1> factory;
  ComPtr<ID2D1Device> d2d;
  if (FAILED(device->QueryInterface(IID_PPV_ARGS(dxgi.GetAddressOf()))) ||
      FAILED(D2D1CreateFactory(D2D1_FACTORY_TYPE_MULTI_THREADED, __uuidof(ID2D1Factory1), nullptr,
                               reinterpret_cast<void **>(factory.GetAddressOf()))) ||
      FAILED(factory->CreateDevice(dxgi.Get(), d2d.GetAddressOf())) ||
      FAILED(d2d->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, d.d2d.GetAddressOf()))) {
    return false;
  }
  d.d2d->SetDpi(96.0f, 96.0f);
  d.d2d->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
  d.d2d.As(&d.d2d4);
  return true;
}

bool d2d_bounds(NbWinDWriteState &d, const ColorLayer &layer, D2D1_RECT_F &bounds) {
  const auto run = layer.run();
  if (layer.format != DWRITE_GLYPH_IMAGE_FORMATS_PNG) {
    return SUCCEEDED(d.d2d->GetGlyphRunWorldBounds(layer.origin, &run, layer.measuring, &bounds));
  }
  if (!d.d2d4 || run.glyphCount != 1) {
    return false;
  }
  const auto identity = D2D1::Matrix3x2F::Identity();
  D2D1_MATRIX_3X2_F transform{};
  ComPtr<ID2D1Image> image;
  if (FAILED(d.d2d4->GetColorBitmapGlyphImage(
          layer.format, layer.origin, run.fontFace, run.fontEmSize, run.glyphIndices[0],
          run.isSideways, &identity, 96.0f, 96.0f, &transform, image.GetAddressOf())) ||
      FAILED(d.d2d->GetImageLocalBounds(image.Get(), &bounds))) {
    return false;
  }
  const auto matrix = D2D1::Matrix3x2F(transform._11, transform._12, transform._21, transform._22,
                                       transform._31, transform._32);
  const auto a = matrix.TransformPoint({bounds.left, bounds.top});
  const auto b = matrix.TransformPoint({bounds.right, bounds.top});
  const auto c = matrix.TransformPoint({bounds.left, bounds.bottom});
  const auto e = matrix.TransformPoint({bounds.right, bounds.bottom});
  bounds = {std::min({a.x, b.x, c.x, e.x}), std::min({a.y, b.y, c.y, e.y}),
            std::max({a.x, b.x, c.x, e.x}), std::max({a.y, b.y, c.y, e.y})};
  return true;
}

bool raster_d2d(NbWinDWriteState &d, ID3D11Device *device, const std::vector<ColorLayer> &layers,
                Raster &raster) {
  if (!ensure_d2d(d, device)) {
    return false;
  }
  D2D1_RECT_F bounds{};
  bool found = false;
  for (const auto &layer : layers) {
    D2D1_RECT_F next{};
    if (!d2d_bounds(d, layer, next)) {
      return false;
    }
    if (next.left >= next.right || next.top >= next.bottom) {
      continue;
    }
    bounds = found ? D2D1_RECT_F{std::min(bounds.left, next.left), std::min(bounds.top, next.top),
                                 std::max(bounds.right, next.right),
                                 std::max(bounds.bottom, next.bottom)}
                   : next;
    found = true;
  }
  if (!found) {
    return true;
  }
  if (!raster_bounds(std::floor(bounds.left) - 1.0f, std::floor(bounds.top) - 1.0f,
                     std::ceil(bounds.right) + 1.0f, std::ceil(bounds.bottom) + 1.0f, raster)) {
    return false;
  }
  const auto size = D2D1::SizeU(raster.width, raster.height);
  const auto format = D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED);
  const auto target_props =
      D2D1::BitmapProperties1(D2D1_BITMAP_OPTIONS_TARGET, format, 96.0f, 96.0f);
  const auto cpu_opts = static_cast<D2D1_BITMAP_OPTIONS>(D2D1_BITMAP_OPTIONS_CPU_READ |
                                                         D2D1_BITMAP_OPTIONS_CANNOT_DRAW);
  const auto cpu_props = D2D1::BitmapProperties1(cpu_opts, format, 96.0f, 96.0f);
  ComPtr<ID2D1Bitmap1> target;
  ComPtr<ID2D1Bitmap1> cpu;
  ComPtr<ID2D1SolidColorBrush> brush;
  if (FAILED(d.d2d->CreateBitmap(size, nullptr, 0, &target_props, target.GetAddressOf())) ||
      FAILED(d.d2d->CreateBitmap(size, nullptr, 0, &cpu_props, cpu.GetAddressOf())) ||
      FAILED(d.d2d->CreateSolidColorBrush(D2D1_COLOR_F{}, brush.GetAddressOf()))) {
    return false;
  }

  const UINT channels = raster.color ? 4U : 1U;
  raster.pixels.resize(static_cast<size_t>(raster.width) * raster.height * channels);
  d.d2d->SetTarget(target.Get());
  d.d2d->BeginDraw();
  const D2D1_COLOR_F clear{};
  d.d2d->Clear(&clear);
  for (const auto &layer : layers) {
    const auto origin = D2D1::Point2F(layer.origin.x - raster.left, layer.origin.y - raster.top);
    const auto run = layer.run();
    if (layer.format == DWRITE_GLYPH_IMAGE_FORMATS_PNG) {
      d.d2d4->DrawColorBitmapGlyphRun(layer.format, origin, &run, layer.measuring,
                                      D2D1_COLOR_BITMAP_GLYPH_SNAP_OPTION_DISABLE);
    } else {
      brush->SetColor(layer.color);
      d.d2d->DrawGlyphRun(origin, &run, brush.Get(), layer.measuring);
    }
  }
  const HRESULT hr = d.d2d->EndDraw();
  d.d2d->SetTarget(nullptr);
  if (FAILED(hr) || FAILED(cpu->CopyFromBitmap(nullptr, target.Get(), nullptr))) {
    return false;
  }
  D2D1_MAPPED_RECT map{};
  if (FAILED(cpu->Map(D2D1_MAP_OPTIONS_READ, &map))) {
    return false;
  }
  for (size_t y = 0; y < raster.height; ++y) {
    const auto *src = map.bits + y * map.pitch;
    auto *dst = raster.pixels.data() + y * raster.width * channels;
    for (size_t x = 0; x < raster.width; ++x) {
      const uint8_t alpha = src[x * 4 + 3];
      if (raster.color) {
        for (size_t c = 0; c < 3; ++c) {
          dst[x * 4 + c] = linear_premul_srgb(src[x * 4 + c], alpha);
        }
        dst[x * 4 + 3] = alpha;
      } else {
        dst[x] = alpha;
      }
    }
  }
  return SUCCEEDED(cpu->Unmap());
}

bool raster_glyph(NbWinDWriteState &d, ID3D11Device *device, const GlyphKey &glyph,
                  Raster &raster) {
  const float advance = 0.0f;
  const DWRITE_GLYPH_RUN run{glyph.face, glyph.em, 1, &glyph.index, &advance, nullptr, FALSE, 0};
  if (d.factory4) {
    std::vector<ColorLayer> layers;
    const HRESULT hr = translate_color(d.factory4.Get(), run, layers);
    if (SUCCEEDED(hr)) {
      raster.color = true;
      return raster_d2d(d, device, layers, raster);
    }
    if (hr != DWRITE_E_NOCOLOR) {
      return false;
    }
  }
  if (d.factory2) {
    ComPtr<IDWriteGlyphRunAnalysis> analysis;
    RECT bounds{};
    if (SUCCEEDED(d.factory2->CreateGlyphRunAnalysis(
            &run, nullptr, DWRITE_RENDERING_MODE_NATURAL_SYMMETRIC, DWRITE_MEASURING_MODE_NATURAL,
            DWRITE_GRID_FIT_MODE_DEFAULT, DWRITE_TEXT_ANTIALIAS_MODE_GRAYSCALE, 0.0f, 0.0f,
            analysis.GetAddressOf())) &&
        SUCCEEDED(analysis->GetAlphaTextureBounds(DWRITE_TEXTURE_ALIASED_1x1, &bounds)) &&
        bounds.right > bounds.left && bounds.bottom > bounds.top &&
        raster_bounds(static_cast<float>(bounds.left), static_cast<float>(bounds.top),
                      static_cast<float>(bounds.right), static_cast<float>(bounds.bottom),
                      raster)) {
      raster.pixels.resize(static_cast<size_t>(raster.width) * raster.height);
      if (SUCCEEDED(analysis->CreateAlphaTexture(DWRITE_TEXTURE_ALIASED_1x1, &bounds,
                                                 raster.pixels.data(),
                                                 static_cast<UINT>(raster.pixels.size())))) {
        return true;
      }
      raster = {};
    }
  }
  ColorLayer mono;
  mono.face = glyph.face;
  mono.em = glyph.em;
  mono.indices.push_back(glyph.index);
  mono.advances.push_back(0.0f);
  mono.color = {1.0f, 1.0f, 1.0f, 1.0f};
  return raster_d2d(d, device, {std::move(mono)}, raster);
}

AtlasPage *reserve_atlas(NbWinDWriteState &d, ID3D11Device *device, bool color, UINT w, UINT h,
                         UINT &x, UINT &y) {
  auto &pages = color ? d.color : d.mono;
  for (auto &page : pages) {
    if (pack(page, d.atlas_dim, w, h, x, y)) {
      page.used = ++d.use;
      return &page;
    }
  }

  AtlasPage page;
  if (!make_page(device, d.atlas_dim, color, page) || !pack(page, d.atlas_dim, w, h, x, y)) {
    return nullptr;
  }
  page.used = ++d.use;
  if (pages.size() < d.max_pages) {
    pages.push_back(std::move(page));
    return &pages.back();
  }
  const auto lru =
      std::min_element(pages.begin(), pages.end(),
                       [](const AtlasPage &a, const AtlasPage &b) { return a.used < b.used; });
  // Queued batches own their SRVs. Replacing the page leaves old atlas coordinates valid.
  *lru = std::move(page);
  ++d.evictions;
  return &*lru;
}

bool upload_raster(NbWinDWriteState &d, ID3D11Device *device, ID3D11DeviceContext *context,
                   const Raster &r, NbWinAtlasQuad &out, AtlasPage *&page) {
  out.rect[0] = r.left;
  out.rect[1] = r.top;
  out.rect[2] = static_cast<float>(r.width);
  out.rect[3] = static_cast<float>(r.height);
  out.color = r.color;

  if (r.width == 0 || r.height == 0) {
    return true;
  }
  const UINT padded_w = r.width + 2U;
  const UINT padded_h = r.height + 2U;
  const UINT channels = r.color ? 4U : 1U;
  UINT atlas_size = d.atlas_dim;
  UINT x = 0;
  UINT y = 0;
  AtlasPage standalone;
  AtlasPage *allocation = nullptr;
  if (padded_w <= atlas_size && padded_h <= atlas_size) {
    page = reserve_atlas(d, device, r.color, padded_w, padded_h, x, y);
    allocation = page;
  } else {
    atlas_size = std::max(padded_w, padded_h);
    if (atlas_size <= D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION &&
        make_page(device, atlas_size, r.color, standalone)) {
      allocation = &standalone;
    }
  }
  if (!allocation) {
    return false;
  }
  // The zero gutter keeps linear sampling from reaching adjacent atlas entries.
  const UINT pitch = padded_w * channels;
  std::vector<uint8_t> staging(static_cast<size_t>(pitch) * padded_h, 0);
  const size_t row = static_cast<size_t>(r.width) * channels;
  for (size_t i = 0; i < r.height; ++i) {
    std::memcpy(staging.data() + (i + 1U) * pitch + channels, r.pixels.data() + i * row, row);
  }
  const D3D11_BOX box{x, y, 0, x + padded_w, y + padded_h, 1};
  context->UpdateSubresource(allocation->texture.Get(), 0, &box, staging.data(), pitch, 0);

  out.view = allocation->view;
  const float inverse = 1.0f / static_cast<float>(atlas_size);
  out.uv[0] = static_cast<float>(x + 1U) * inverse;
  out.uv[1] = static_cast<float>(y + 1U) * inverse;
  out.uv[2] = static_cast<float>(x + 1U + r.width) * inverse;
  out.uv[3] = static_cast<float>(y + 1U + r.height) * inverse;
  out.texel = inverse;
  return true;
}

bool atlas_glyph(NbWinDWriteState &d, ID3D11Device *device, ID3D11DeviceContext *context,
                 const PositionedGlyph &glyph, float scale, NbWinAtlasQuad &out, bool ink) {
  const GlyphKey key{glyph.font.Get(), std::clamp(glyph.em * scale, 0.01f, 4096.0f), glyph.index, ink};
  for (auto *pages : {&d.mono, &d.color}) {
    for (auto &page : *pages) {
      const auto it = page.glyphs.find(key);
      if (it != page.glyphs.end()) {
        page.used = ++d.use;
        out = it->second.quad;
        return true;
      }
    }
  }

  Raster raster;
  AtlasPage *page = nullptr;
  if (!raster_glyph(d, device, key, raster) ||
      !upload_raster(d, device, context, raster, out, page)) {
    return false;
  }
  if (ink && out.view) {
    out.coverage = std::make_shared<std::vector<uint8_t>>();
    const size_t stride = raster.color ? 4 : 1;
    for (size_t i = stride - 1; i < raster.pixels.size(); i += stride) out.coverage->push_back(raster.pixels[i]);
  }
  if (page) {
    page->glyphs.emplace(key, CachedGlyph{glyph.font, out});
  }
  return true;
}

int32_t hit_for_x(int64_t handle, uint32_t id, int32_t line_index, float x, int32_t *out,
                  bool glyph) {
  auto *app = app_from(handle);
  if (!app || !out) {
    return 0;
  }
  NbWinSrwReadGuard lock(&app->render_lock);
  const auto *shape = find_shape(*app->dwrite, id);
  const auto *line = find_line(shape, line_index);
  if (!line) {
    return 0;
  }
  const auto end = line->start + line->length;
  if (line->length == 0 || std::isnan(x)) {
    *out = line->start;
    return 1;
  }
  BOOL trailing = FALSE;
  BOOL inside = FALSE;
  DWRITE_HIT_TEST_METRICS metrics{};
  x = std::clamp(x + line->left, -1.0e8f, 1.0e8f);
  auto *layout = layout_of(*shape, *line);
  const int32_t offset = layout_start(*line);
  if (FAILED(layout->HitTestPoint(x, line->hit_y, &trailing, &inside, &metrics))) {
    return 0;
  }
  const auto start = offset + static_cast<int32_t>(metrics.textPosition);
  if (glyph) {
    if (start >= end) {
      FLOAT px = 0.0f;
      FLOAT py = 0.0f;
      if (FAILED(layout->HitTestTextPosition(static_cast<uint32_t>(end - 1 - offset), FALSE, &px,
                                             &py, &metrics))) {
        return 0;
      }
    }
    const auto position =
        std::clamp(offset + static_cast<int32_t>(metrics.textPosition), line->start, end - 1);
    *out = std::max(line->start, cluster_start(*shape, position));
  } else {
    const auto length = static_cast<int32_t>(metrics.length);
    *out = std::clamp(start + (trailing ? length : 0), line->start, end);
  }
  return 1;
}

uint32_t adopt_shape(NbWinDWriteState &d, Shape &&shape, uint32_t *meta, float *out_size) {
  const uint32_t id = d.next_shape++;
  shape.epoch = d.font_epoch;
  meta[0] = id;
  meta[1] = d.font_epoch;
  meta[2] = static_cast<uint32_t>(shape.lines.size());
  meta[3] = 0;
  out_size[0] = shape.width;
  out_size[1] = shape.height;
  d.shapes.emplace(id, std::move(shape));
  return id;
}

// `words` is null for a paragraph in the plain interface font.
uint32_t shape_text(int64_t handle, const uint16_t *utf16, int32_t len, float size, float max_w,
                    const uint32_t *words, int32_t word_count, uint32_t reuse, uint32_t *meta,
                    float *out_size) {
  auto *app = app_from(handle);
  if (!app || !meta || !out_size) {
    return 0;
  }
  std::wstring text;
  if (utf16 && len > 0) {
    text.resize(static_cast<size_t>(len));
    static_assert(sizeof(wchar_t) == sizeof(uint16_t));
    std::memcpy(text.data(), utf16, text.size() * sizeof(wchar_t));
  }
  const auto length = static_cast<int32_t>(text.size());
  const bool styled = words && word_count >= kStyleWords;
  const uint32_t style = styled ? words[0] : 0U;
  Fonts fonts;
  fonts.handle = handle;
  fonts.size = clamped_size(size);
  if (styled) {
    fonts.face = style & kFaceMask;
    fonts.runs = words + kStyleWords;
    fonts.run_words = word_count - kStyleWords;
    if ((style & 64U) != 0U && fonts.run_words > 0) {
      std::memcpy(&fonts.spacing, fonts.runs, sizeof(fonts.spacing));
      ++fonts.runs;
      --fonts.run_words;
      ++fonts.stride;
    }
  }
  max_w = std::isfinite(max_w) && max_w >= 0.0f ? max_w : -1.0f;
  NbWinSrwWriteGuard lock(&app->render_lock);
  auto &d = *app->dwrite;
  if (d.next_shape == 0) {
    return 0;
  }
  if (styled && reuse != 0) {
    if (const auto *old = find_shape(d, reuse)) {
      Shape shape = *old;
      shape.colors = run_colors(fonts, length);
      return adopt_shape(d, std::move(shape), meta, out_size);
    }
  }
  Shape shape;
  const float wrap_w = (style & kStyleNoWrap) != 0U ? -1.0f : max_w;
  if (!lay_out(d.factory.Get(), text, fonts, 0, length, wrap_w,
               reads_right_to_left(text, 0, text.size(), style), wrap_w >= 0.0f, shape) ||
      !capture_clusters(shape, text.size()) || !capture_glyphs(shape, d.factory4.Get()) ||
      (styled && !limit_lines(d.factory.Get(), d.factory4.Get(), text, fonts, style, words[1],
                              max_w, wrap_w >= 0.0f, shape))) {
    return 0;
  }
  shape.colors = run_colors(fonts, length);
  drop_box_letters(shape, fonts);
  return adopt_shape(d, std::move(shape), meta, out_size);
}

} // namespace

extern "C" int32_t nb_win_stage_font(int64_t handle, uint32_t slot, const uint8_t *data,
    int32_t count, int32_t lo, int32_t hi, int32_t italic, const uint16_t *name, int32_t len,
    const uint32_t *settings, int32_t words, int32_t last) {
  auto *app = app_from(handle);
  if (!app || !slot || slot > 255) return 0;
  auto &d = *app->dwrite;
  try {
    auto &entry = d.pending[slot];
    if (!entry) entry = std::make_unique<PrivateFamily>();
    auto *batch = entry.get();
    auto face = std::make_unique<PrivateFace>();
    face->lo = lo;
    face->hi = hi;
    face->italic = italic != 0;
    for (int i = 0; i + 1 < words; i += 2) {
      const uint32_t tag = _byteswap_ulong(settings[i] & 0x7fffffff);
      if (settings[i] >> 31) {
        float value;
        std::memcpy(&value, settings + i + 1, sizeof(value));
        face->axisValues.push_back({static_cast<DWRITE_FONT_AXIS_TAG>(tag), value});
      } else {
        if (!face->features && FAILED(d.factory->CreateTypography(&face->features))) return 0;
        if (FAILED(face->features->AddFontFeature(
            {static_cast<DWRITE_FONT_FEATURE_TAG>(tag), settings[i + 1]}))) return 0;
      }
    }
    if (len > 0 && name[0] == 31) {
      for (int i = 1, start = 1; i <= len; ++i) {
        if (i < len && name[i] != 31) continue;
        if (i > start) face->cascade.emplace_back(reinterpret_cast<const wchar_t *>(name + start), size_t(i - start));
        start = i + 1;
      }
      face->family = L"nb-app-" + std::to_wstring(slot);
    } else if (len > 0) face->family.assign(reinterpret_cast<const wchar_t *>(name), static_cast<size_t>(len));
    else if (count > 0) face->bytes.assign(data, data + count);
    batch->faces.push_back(std::move(face));
    if (last) {
      batch->worker = std::thread([app, batch] {
        int result = 1;
        try {
          for (const auto &item : batch->faces) {
            if (!item->prepare(app->dwrite->factory.Get())) {
              result = -1;
              break;
            }
          }
        } catch (...) { result = -1; }
        batch->status.store(result);
        app->service_ready.store(true);
        nb_win_ledger_wake_ui(app);
      });
    }
    return 1;
  } catch (...) {
    d.pending.erase(slot);
    return 0;
  }
}

extern "C" int32_t nb_win_font_state(int64_t handle, uint32_t slot) {
  auto &jobs = app_from(handle)->dwrite->pending;
  const auto it = jobs.find(slot);
  if (it == jobs.end()) return -1;
  const int state = it->second->status.load();
  if (state > 0) it->second->accepted = true;
  if (state < 0) jobs.erase(it);
  return state;
}

extern "C" void nb_win_publish_fonts(int64_t handle) {
  auto &d = *app_from(handle)->dwrite;
  for (auto it = d.pending.begin(); it != d.pending.end();) {
    if (it->second->accepted) d.fonts.insert(d.pending.extract(it++));
    else ++it;
  }
  rebuild_cascades(d);
  nb_host_app_bump_font_epoch(handle);
}

extern "C" void nb_default_font(int64_t handle, uint32_t slot) {
  app_from(handle)->dwrite->defaultSlot = slot;
  nb_host_app_bump_font_epoch(handle);
}

extern "C" int nb_missing_font(int64_t handle, uint32_t, uint32_t id) {
  auto *app = app_from(handle);
  NbWinSrwReadGuard lock(&app->render_lock);
  if (auto shape = find_shape(*app->dwrite, id))
    for (const auto &line : shape->lines)
      for (const auto &glyph : line.glyphs) if (!glyph.index) return 1;
  return 0;
}

bool nb_win_pick_font(int64_t handle, uint32_t slot, int weight, bool italic, NbWinPick &pick) {
  if (!handle || !slot) return false;
  const auto &fonts = app_from(handle)->dwrite->fonts;
  const auto it = fonts.find(slot);
  if (it == fonts.end()) return false;
  int best = INT_MAX, picked = 0;
  for (const auto &f : it->second->faces) {
    const int w = std::clamp(weight, f->lo, f->hi);
    const int score = std::abs(weight - w) + (italic == f->italic ? 0 : 2000);
    if (score < best || (score == best && w < picked)) {
      best = score;
      picked = w;
      pick = {f->family.c_str(), f->collection.Get(), f->lo == f->hi ? 0 : w, f->features.Get(), &f->axisValues};
    }
  }
  return pick.name != nullptr;
}

bool nb_win_apply_font(IDWriteTextLayout *layout, DWRITE_TEXT_RANGE range, const NbWinPick &pick) {
  if (FAILED(layout->SetFontCollection(pick.collection, range)) ||
      FAILED(layout->SetFontFamilyName(pick.name, range))) return false;
  if (pick.features && FAILED(layout->SetTypography(pick.features, range))) return false;
  std::vector<DWRITE_FONT_AXIS_VALUE> values;
  if (pick.axes) values = *pick.axes;
  if (pick.axis && std::none_of(values.begin(), values.end(),
      [](const auto &v) { return v.axisTag == DWRITE_FONT_AXIS_TAG_WEIGHT; }))
    values.push_back({DWRITE_FONT_AXIS_TAG_WEIGHT, static_cast<float>(pick.axis)});
  ComPtr<IDWriteTextLayout4> axes;
  if (FAILED(layout->QueryInterface(IID_PPV_ARGS(&axes)))) return values.empty();
  return SUCCEEDED(axes->SetFontAxisValues(values.data(), static_cast<UINT32>(values.size()), range));
}

bool nb_win_dwrite_init(NbWinAppContext *app) {
  auto d = std::make_unique<NbWinDWriteState>();
  IUnknown *factory = nullptr;
  HRESULT hr = DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory4), &factory);
  if (SUCCEEDED(hr)) {
    d->factory4.Attach(static_cast<IDWriteFactory4 *>(factory));
    d->factory = d->factory4;
  } else {
    hr = DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory), &factory);
    if (FAILED(hr)) {
      return false;
    }
    d->factory.Attach(static_cast<IDWriteFactory *>(factory));
  }
  d->factory.As(&d->factory2);
  app->dwrite = d.release();
  return true;
}

void nb_win_dwrite_shutdown(NbWinAppContext *app) {
  delete app->dwrite;
  app->dwrite = nullptr;
}

void nb_win_dwrite_on_device_reset(NbWinAppContext *app) {
  if (auto *d = app->dwrite) {
    next_epoch(d->font_epoch);
    next_epoch(d->icon_epoch);
    d->shapes.clear();
    d->icons.clear();
    d->mono.clear();
    d->color.clear();
    d->d2d4.Reset();
    d->d2d.Reset();
  }
}

uint32_t nb_host_app_font_epoch(int64_t handle) {
  auto *app = app_from(handle);
  if (!app) {
    return 0;
  }
  NbWinSrwReadGuard lock(&app->render_lock);
  return app->dwrite->font_epoch;
}

uint32_t nb_host_app_bump_font_epoch(int64_t handle) {
  auto *app = app_from(handle);
  if (!app) {
    return 0;
  }
  NbWinSrwWriteGuard lock(&app->render_lock);
  auto &d = *app->dwrite;
  next_epoch(d.font_epoch);
  d.shapes.clear();
  for (auto &page : d.mono) {
    page.glyphs.clear();
  }
  d.color.clear();
  return d.font_epoch;
}

uint32_t nb_host_app_icon_epoch(int64_t handle) {
  auto *app = app_from(handle);
  if (!app) {
    return 0;
  }
  NbWinSrwReadGuard lock(&app->render_lock);
  return app->dwrite->icon_epoch;
}

uint32_t nb_host_app_bump_icon_epoch(int64_t handle) {
  auto *app = app_from(handle);
  if (!app) {
    return 0;
  }
  NbWinSrwWriteGuard lock(&app->render_lock);
  auto &d = *app->dwrite;
  next_epoch(d.icon_epoch);
  d.icons.clear();
  for (auto &page : d.mono) {
    page.icons.clear();
  }
  return d.icon_epoch;
}

int32_t nb_host_app_configure_atlas(int64_t handle, int32_t dim, int32_t pages) {
  auto *app = app_from(handle);
  if (!app || dim < 64 || dim > 4096 || pages < 1 || pages > 64) {
    return 0;
  }
  NbWinSrwWriteGuard lock(&app->render_lock);
  auto &d = *app->dwrite;
  if (!d.mono.empty() || !d.color.empty()) {
    return 0;
  }
  d.atlas_dim = static_cast<UINT>(dim);
  d.max_pages = static_cast<size_t>(pages);
  return 1;
}

void nb_win_dwrite_atlas_counts(NbWinAppContext *app, uint32_t out3[3]) {
  const auto &d = *app->dwrite;
  out3[0] = static_cast<uint32_t>(d.mono.size());
  out3[1] = static_cast<uint32_t>(d.color.size());
  out3[2] = d.evictions;
}

uint32_t nb_host_app_atlas_evictions(int64_t handle) {
  auto *app = app_from(handle);
  if (!app) {
    return 0;
  }
  NbWinSrwReadGuard lock(&app->render_lock);
  return app->dwrite->evictions;
}

int32_t nb_host_app_shape_count(int64_t handle) {
  auto *app = app_from(handle);
  if (!app) {
    return 0;
  }
  NbWinSrwReadGuard lock(&app->render_lock);
  return static_cast<int32_t>(std::min(app->dwrite->shapes.size(), static_cast<size_t>(INT32_MAX)));
}

int32_t nb_host_app_icon_count(int64_t handle) {
  auto *app = app_from(handle);
  if (!app) {
    return 0;
  }
  NbWinSrwReadGuard lock(&app->render_lock);
  return static_cast<int32_t>(std::min(app->dwrite->icons.size(), static_cast<size_t>(INT32_MAX)));
}

uint32_t nb_host_shape_paragraph(int64_t handle, const uint16_t *utf16, int32_t len, float size,
                                 float max_w, uint32_t *meta, float *out_size) {
  return shape_text(handle, utf16, len, size, max_w, nullptr, 0, 0, meta, out_size);
}

uint32_t nb_host_shape_styled(int64_t handle, const uint16_t *utf16, int32_t len, float size,
                              float max_w, const uint32_t *words, int32_t word_count,
                              uint32_t reuse_shape, uint32_t *meta, float *out_size) {
  return shape_text(handle, utf16, len, size, max_w, words, word_count, reuse_shape, meta,
                    out_size);
}

int32_t nb_host_shape_line_spans(int64_t handle, uint32_t id, int32_t line_index, int32_t start,
                                 int32_t end, float *out_spans, int32_t capacity) {
  auto *app = app_from(handle);
  if (!app || !out_spans || capacity < 0) {
    return -1;
  }
  NbWinSrwReadGuard lock(&app->render_lock);
  const auto *shape = find_shape(*app->dwrite, id);
  const auto *line = find_line(shape, line_index);
  if (!line) {
    return -1;
  }
  start = std::max(start, line->start);
  end = std::min(end, line->start + line->length);
  if (start >= end) {
    return 0;
  }
  auto *layout = layout_of(*shape, *line);
  const auto position = static_cast<UINT32>(start - layout_start(*line));
  const auto length = static_cast<UINT32>(end - start);
  std::vector<DWRITE_HIT_TEST_METRICS> spans;
  if (!range_spans(layout, position, length, spans)) {
    return -1;
  }
  std::sort(spans.begin(), spans.end(),
            [](const auto &a, const auto &b) { return a.left < b.left; });
  int32_t merged = 0;
  float left = 0.0f;
  float right = 0.0f;
  const auto close = [&] {
    if (right > left) {
      if (merged < capacity) {
        out_spans[merged * 2] = left - line->left;
        out_spans[merged * 2 + 1] = right - line->left;
      }
      ++merged;
    }
  };
  for (const auto &span : spans) {
    if (span.left - right >= 0.01f || right <= left) {
      close();
      left = span.left;
      right = left;
    }
    right = std::max(right, span.left + span.width);
  }
  close();
  return merged;
}

int32_t nb_host_shape_read_lines(int64_t handle, uint32_t id, int32_t *ints, float *floats,
                                 int32_t capacity) {
  auto *app = app_from(handle);
  if (!app || !ints || !floats || capacity < 0) {
    return -1;
  }
  NbWinSrwReadGuard lock(&app->render_lock);
  const auto *shape = find_shape(*app->dwrite, id);
  if (!shape) {
    return -1;
  }
  const size_t count = std::min(shape->lines.size(), static_cast<size_t>(capacity));
  for (size_t i = 0; i < count; ++i) {
    const auto &line = shape->lines[i];
    ints[i * 3] = line.start;
    ints[i * 3 + 1] = line.length;
    ints[i * 3 + 2] = line.hides;
    std::copy_n(line.metrics, 9, floats + i * 9);
  }
  return static_cast<int32_t>(count);
}

void nb_host_release_shape_epoch(int64_t handle, uint32_t id, uint32_t expected_epoch) {
  auto *app = app_from(handle);
  if (app) {
    NbWinSrwWriteGuard lock(&app->render_lock);
    auto &d = *app->dwrite;
    if (expected_epoch == 0 || expected_epoch == d.font_epoch) {
      d.shapes.erase(id);
    }
  }
}

void nb_host_release_shape(int64_t handle, uint32_t id) {
  nb_host_release_shape_epoch(handle, id, 0);
}

int32_t nb_host_shape_caret_x(int64_t handle, uint32_t id, int32_t line_index, int32_t abs_utf16,
                              float *out_x) {
  auto *app = app_from(handle);
  if (!app || !out_x) {
    return 0;
  }
  NbWinSrwReadGuard lock(&app->render_lock);
  const auto *shape = find_shape(*app->dwrite, id);
  const auto *line = find_line(shape, line_index);
  if (!line || abs_utf16 < line->start || abs_utf16 > line->start + line->length) {
    return 0;
  }
  if (line->length == 0) {
    *out_x = 0.0f;
    return 1;
  }
  const bool trailing = abs_utf16 == line->start + line->length;
  const auto position = static_cast<UINT>(abs_utf16 - layout_start(*line) - (trailing ? 1 : 0));
  DWRITE_HIT_TEST_METRICS metrics{};
  float y = 0.0f;
  if (FAILED(layout_of(*shape, *line)
                 ->HitTestTextPosition(position, trailing ? TRUE : FALSE, out_x, &y, &metrics))) {
    return 0;
  }
  *out_x = std::max(0.0f, *out_x - line->left);
  return 1;
}

int32_t nb_host_shape_utf16_for_x(int64_t handle, uint32_t id, int32_t line, float x,
                                  int32_t *out) {
  return hit_for_x(handle, id, line, x, out, false);
}

int32_t nb_host_shape_glyph_utf16_for_x(int64_t handle, uint32_t id, int32_t line, float x,
                                        int32_t *out) {
  return hit_for_x(handle, id, line, x, out, true);
}

uint32_t nb_host_register_r8_icon(int64_t handle, int32_t w, int32_t h, const uint8_t *pixels,
                                  int32_t len, uint32_t *out_epoch) {
  auto *app = app_from(handle);
  if (!app || !pixels || w <= 0 || h <= 0 || int64_t{w} * h != len ||
      w > static_cast<int32_t>(D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION - 2U) ||
      h > static_cast<int32_t>(D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION - 2U)) {
    return 0;
  }
  Icon icon{static_cast<UINT>(w), static_cast<UINT>(h), {pixels, pixels + len}};
  NbWinSrwWriteGuard lock(&app->render_lock);
  auto &d = *app->dwrite;
  if (d.next_icon == 0) {
    return 0;
  }
  const auto id = d.next_icon++;
  d.icons.emplace(id, std::move(icon));
  if (out_epoch) {
    *out_epoch = d.icon_epoch;
  }
  return id;
}

void nb_host_release_icon(int64_t handle, uint32_t id, uint32_t epoch) {
  auto *app = app_from(handle);
  if (app) {
    NbWinSrwWriteGuard lock(&app->render_lock);
    auto &d = *app->dwrite;
    if (epoch == d.icon_epoch && d.icons.erase(id) != 0) {
      for (auto &page : d.mono) {
        page.icons.erase(id);
      }
    }
  }
}

void nb_win_dwrite_epochs_locked(const NbWinAppContext *app, uint32_t &font, uint32_t &icon, uint32_t &atlas) {
  font = app->dwrite->font_epoch;
  icon = app->dwrite->icon_epoch;
  atlas = app->dwrite->evictions;
}

int32_t nb_win_dwrite_check_shape(const NbWinAppContext *app, const NbCmdWire &cmd) {
  const auto *shape = find_shape(*app->dwrite, cmd.w1);
  if (!shape) {
    return NB_SUBMIT_NEED_RESHAPE;
  }
  return static_cast<uint64_t>(cmd.w2) + cmd.w3 <= shape->lines.size() ? NB_SUBMIT_ACCEPTED
                                                                       : NB_SUBMIT_RETRY;
}

int32_t nb_win_dwrite_check_icon(const NbWinAppContext *app, uint32_t id, uint32_t epoch) {
  const auto &d = *app->dwrite;
  return epoch == d.icon_epoch && d.icons.find(id) != d.icons.end() ? NB_SUBMIT_ACCEPTED
                                                                    : NB_SUBMIT_NEED_ICON_REFRESH;
}

bool nb_win_dwrite_shape_quads(NbWinAppContext *app, ID3D11Device *device,
                               ID3D11DeviceContext *context, const NbCmdWire &cmd, float scale,
                               std::vector<NbWinAtlasQuad> &out, NbEffects effects, uint32_t &room,
                               std::vector<NbWinInk> &tiles, size_t &used) {
  std::vector<NbInkGlyph> ink;
  auto &d = *app->dwrite;
  const auto &shape = d.shapes.at(cmd.w1);
  float x = 0.0f;
  float y = 0.0f;
  float zoom = 1.0f;
  std::memcpy(&x, &cmd.w4, sizeof(x));
  std::memcpy(&y, &cmd.w5, sizeof(y));
  (void)nb_wire_shape_zoom(cmd.w7, &zoom);
  scale *= zoom;
  for (uint32_t i = cmd.w2; i < cmd.w2 + cmd.w3; ++i) {
    const auto &line = shape.lines[i];
    const float baseline = std::round(y + line.metrics[4] * scale);
    // A `…` has the color of the last character before it.
    const int32_t last = line.start + std::max(line.length - 1, 0);
    for (const auto &glyph : line.glyphs) {
      NbWinAtlasQuad quad;
      if (!atlas_glyph(d, device, context, glyph, scale, quad, effects.n != 0)) {
        return false;
      }
      if (quad.view) {
        const float factor = std::max(1.0f, glyph.em * scale / 4096.0f);
        quad.rect[0] = std::round(x + glyph.origin.x * scale) + quad.rect[0] * factor;
        quad.rect[1] = baseline + std::round(glyph.origin.y * scale) + quad.rect[1] * factor;
        if (quad.coverage) ink.push_back({quad.coverage->data(), static_cast<int>(quad.rect[2]),
            static_cast<int>(quad.rect[3]), static_cast<uint32_t>(std::min(glyph.position,last)), quad.rect[0], quad.rect[1]});
        quad.rect[2] *= factor;
        quad.rect[3] *= factor;
        const auto *own = color_at(shape, std::min(glyph.position, last));
        quad.tint = own ? own->rgba : cmd.w6;
        quad.own_tint = own != nullptr;
        out.push_back(std::move(quad));
      }
    }
  }
  for (uint32_t j=0; j<effects.n; ++j) {
    NbVisual e = nb_effect(effects,j);
    auto t = nb_ink_tile(e,ink.data(),ink.size(),&room);
    if (!t.pixels) continue;
    D3D11_TEXTURE2D_DESC desc{};
    desc.Width = static_cast<UINT>(t.w); desc.Height = static_cast<UINT>(t.h);
    desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
    desc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    desc.Format = DXGI_FORMAT_R8_UNORM;
    if (used == tiles.size()) tiles.emplace_back();
    auto &slot = tiles[used++];
    if (slot.w != t.w || slot.h != t.h) {
      slot = {};
      if (FAILED(device->CreateTexture2D(&desc,nullptr,slot.tex.GetAddressOf())) ||
          FAILED(device->CreateShaderResourceView(slot.tex.Get(),nullptr,slot.view.GetAddressOf()))) {
        free(t.pixels);
        continue;
      }
      slot.w=t.w; slot.h=t.h;
    }
    context->UpdateSubresource(slot.tex.Get(),0,nullptr,t.pixels,desc.Width,0);
    free(t.pixels);
    NbWinAtlasQuad q;
    q.view=slot.view;
    q.rect[0]=t.x; q.rect[1]=t.y; q.rect[2]=t.width; q.rect[3]=t.height;
    q.uv[2]=q.uv[3]=1; q.tint=e.color; q.own_tint=q.shadow=true;
    out.insert(out.begin(),std::move(q));
  }
  return true;
}

bool nb_win_dwrite_icon_quad(NbWinAppContext *app, ID3D11Device *device,
                             ID3D11DeviceContext *context, uint32_t id, NbWinAtlasQuad &out) {
  auto &d = *app->dwrite;
  for (auto &page : d.mono) {
    const auto it = page.icons.find(id);
    if (it != page.icons.end()) {
      page.used = ++d.use;
      out = it->second;
      return true;
    }
  }
  const auto &icon = d.icons.at(id);
  Raster r;
  r.width = icon.width;
  r.height = icon.height;
  r.pixels = icon.pixels;
  AtlasPage *page = nullptr;
  if (!upload_raster(d, device, context, r, out, page)) {
    return false;
  }
  if (page) {
    page->icons.emplace(id, out);
  }
  return true;
}
