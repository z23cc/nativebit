#pragma once

constexpr float pt = PANGO_SCALE;
static int units(float v) {
  return std::isfinite(v) ? int(std::clamp(v, -1000000.f, 1000000.f) * pt) : 0;
}
using Layout = std::shared_ptr<PangoLayout>;

struct Line {
  Layout layout;
  int start, end, cut;
  float metrics[9]{};
  float shift = 0, extra = 0;
  bool rtl = false;
  int boundary = -1;

  int width() const {
    int w;
    pango_layout_get_size(layout.get(), &w, nullptr);
    return w;
  }

  float edge(int x) const {
    if (x == boundary) return rtl ? 0 : metrics[0];
    return x / pt + shift + (x == 0 ? 0 : x == width() ? extra : extra * 0.5f);
  }
};

struct Shape {
  std::vector<Line> lines;
  std::vector<int> bytes;
  std::string text;
  float w = 0, h = 0;

  int index(int byte) const {
    auto at = std::lower_bound(bytes.begin(), bytes.end(), byte);
    return int(at - bytes.begin());
  }
};

struct Book : Fonts {
  uint32_t epoch = 1, next = 1;
  std::unordered_map<uint32_t, Shape> shapes;
};

struct Paragraph {
  Book &book;
  Shape &shape;
  const uint16_t *text;
  int n;
  const uint32_t *words;
  int count;
  float size, limit;
  std::shared_ptr<PangoContext> context{pango_font_map_create_context(book.map), g_object_unref};

  Layout layout(int from, int to, bool wrap, bool dots = false) {
    const auto &bytes = shape.bytes;
    Layout l(pango_layout_new(context.get()), g_object_unref);
    auto *p = l.get();
    auto str = shape.text.substr(bytes[from], bytes[to] - bytes[from]);
    if (dots) str += "…";
    pango_layout_set_text(p, str.data(), int(str.size()));
    if (wrap) {
      pango_layout_set_wrap(p, PANGO_WRAP_WORD_CHAR);
      pango_layout_set_width(p, units(limit));
    }
    if (words[0] & 384) pango_layout_set_auto_dir(p, false);
    auto attrs = pango_attr_list_new();
    pango_attr_list_insert(attrs, pango_attr_insert_hyphens_new(false));
    bool spaced = words[0] & 64;
    auto run = [&](int a, int b, uint32_t face, float scale, float gap, uint32_t color, bool base) {
      auto put = [&](PangoAttribute *attr) {
        attr->start_index = bytes[a] - bytes[from];
        attr->end_index = base ? G_MAXUINT : unsigned(bytes[b] - bytes[from]);
        pango_attr_list_change(attrs, attr);
      };
      if (!base && (face & 32)) {
        PangoRectangle logical{0, 0, units(gap), 0}, ink{};
        put(pango_attr_shape_new(&ink, &logical));
        return;
      }
      PangoFontDescription *font = pango_font_description_new();
      unsigned slot = (face >> 16) & 255;
      if (!slot && !(face & 8)) slot = book.defaultSlot;
      std::string family = slot ? "nb-app-" + std::to_string(slot) : face & 8 ? "monospace" : "sans";
      auto features = book.describe(font, family, 400 + (face & 3)*100, face & 4);
      if (!features.empty()) put(pango_attr_font_features_new(features.c_str()));
      pango_font_description_set_absolute_size(font, std::clamp(units(size * scale), 1, 4096 * PANGO_SCALE));
      if (base) pango_layout_set_font_description(p, font);
      else put(pango_attr_font_desc_new(font));
      pango_font_description_free(font);
      if (spaced) put(pango_attr_letter_spacing_new(units(gap)));
      if (!base && (face & 16)) {
        put(pango_attr_foreground_new((color & 255)*257, ((color>>8)&255)*257, ((color>>16)&255)*257));
        put(pango_attr_foreground_alpha_new((color >> 24)*257));
      }
    };
    run(from, to, words[0], 1, spaced ? read_wire<float>(words+2) : 0, 0, true);
    int stride = spaced ? 6 : 5;
    int first = spaced ? 3 : 2;
    int low = 0, high = (count - first) / stride;
    while (low < high) {
      int mid = (low + high) / 2;
      if (words[first + stride*mid + 1] <= unsigned(from)) low = mid + 1;
      else high = mid;
    }
    for (int i = first + low*stride; i <= count - stride && words[i] < unsigned(to); i += stride) {
      auto r = words + i;
      int a = std::max(int(r[0]), from), b = std::min(int(r[1]), to);
      if (a < b) run(a, b, r[2], read_wire<float>(r+3), spaced ? read_wire<float>(r+5) : 0, r[4], false);
    }
    pango_layout_set_attributes(p, attrs);
    pango_attr_list_unref(attrs);
    return l;
  }

  void compose() {
    if (words[0] & 384)
      pango_context_set_base_dir(context.get(), words[0] & 256 ? PANGO_DIRECTION_RTL : PANGO_DIRECTION_LTR);
    const bool wrap = limit >= 0 && !(words[0] & 16);
    auto &bytes = shape.bytes;
    for (int i = 0; i < n; ++i) {
      bytes.push_back(int(shape.text.size()));
      uint32_t cp = text[i];
      if (cp >= 0xd800 && cp <= 0xdbff && i+1 < n && (text[i+1] & 0xfc00) == 0xdc00) {
        bytes.push_back(bytes.back());
        cp = 0x10000 + ((cp - 0xd800) << 10) + text[++i] - 0xdc00;
      }
      char buf[6];
      int len = g_unichar_to_utf8(cp && g_unichar_validate(cp) ? cp : 0xfffd, buf);
      shape.text.append(buf, len);
    }
    bytes.push_back(int(shape.text.size()));
    auto full = layout(0, n, wrap);
    int consumed = 0;
    for (auto *at = pango_layout_get_lines_readonly(full.get()); at; at = at->next) {
      auto *row = static_cast<PangoLayoutLine *>(at->data);
      int start = std::max(consumed, shape.index(row->start_index));
      int end = shape.index(row->start_index + row->length);
      if (start > end || (start == end && row->length)) continue;
      // Pango collapses a break space. Reshape the line without wrapping to retain its hit area.
      if (wrap) while (end < n && nb_blank_hangs(text[end]) && text[end] != '\n' && text[end] != '\r') ++end;
      consumed = end;
      int trim = end;
      while (trim > start && nb_blank_hangs(text[trim-1])) --trim;
      auto width = [](const Layout &l) {
        int w;
        pango_layout_get_size(l.get(), &w, nullptr);
        return w / pt;
      };
      float gap = words[0] & 64 ? units(read_wire<float>(words+2)) / pt : 0;
      // Extra spaces can push the preceding word to the next Pango row.
      // Admit it if its visible prefix fits, keeping the trailing spaces selectable.
      while (wrap && at->next) {
        auto *next = static_cast<PangoLayoutLine *>(at->next->data);
        if (next->is_paragraph_start) break;
        int candidate = shape.index(next->start_index + next->length);
        int tail = candidate;
        while (tail > start && nb_blank_hangs(text[tail-1])) --tail;
        if (tail > trim) {
          if (tail == candidate || (candidate - tail == 1 && !gap)) break;
          if (width(layout(start, tail, false)) + gap > limit) break;
        }
        end = std::max(end, candidate);
        trim = std::max(trim, tail);
        consumed = end;
        at = at->next;
      }
      Line line{layout(start, end, false), start, end, NB_LINE_WHOLE};
      float visible = width(line.layout) + gap;
      if (trim == start) visible = 0;
      else if (trim < end) {
        auto *r = pango_layout_get_line_readonly(line.layout.get(), 0);
        int pos = 0;
        pango_layout_line_index_to_x(r, bytes[trim] - bytes[start], false, &pos);
        int distance = r->resolved_dir == PANGO_DIRECTION_RTL ? line.width() - pos : pos;
        float spacing = r->resolved_dir == PANGO_DIRECTION_RTL ? std::floor(gap / 2) : std::ceil(gap / 2);
        visible = distance / pt + (distance == line.width() ? gap : spacing);
      }
      bool last = shape.lines.size() + 1 == words[1];
      bool hidden = last && at->next && end < n;
      if (hidden) line.cut = NB_LINE_HIDDEN;
      if ((words[0] & 32) && limit >= 0 && (hidden || (!wrap && visible > limit))) {
        int lo = start, hi = trim;
        while (lo < hi) {
          int mid = (lo + hi + 1) / 2;
          if (width(layout(start, mid, false, true)) + gap <= limit) lo = mid;
          else hi = mid - 1;
        }
        line.end = shape.index(bytes[lo]);
        line.layout = layout(start, line.end, false, true);
        line.cut = NB_LINE_DOTTED;
        visible = width(line.layout) + gap;
      }
      PangoRectangle ink, box;
      auto l = line.layout.get();
      pango_layout_get_extents(l, &ink, &box);
      line.rtl = pango_layout_get_line_readonly(l, 0)->resolved_dir == PANGO_DIRECTION_RTL;
      line.extra = line.width() ? gap : 0;
      float total = line.width() / pt + line.extra;
      auto m = line.metrics;
      m[0] = std::max(0.f, wrap ? visible : total);
      line.shift = line.rtl ? m[0] - total : 0;
      if (wrap && trim > start && trim < end && line.cut != NB_LINE_DOTTED)
        pango_layout_line_index_to_x(pango_layout_get_line_readonly(l, 0), bytes[trim] - bytes[start],
                                     false, &line.boundary);
      m[1] = pango_layout_get_baseline(l) / pt;
      m[2] = box.height / pt - m[1];
      m[4] = shape.h + m[1];
      m[5] = ink.x / pt + line.shift;
      m[6] = ink.y / pt + shape.h;
      m[7] = m[5] + ink.width / pt;
      m[8] = m[6] + ink.height / pt;
      shape.h += box.height / pt;
      shape.w = std::max(shape.w, m[0]);
      shape.lines.push_back(std::move(line));
      if (last) break;
    }
  }
};
