static Book *bookFor(int64_t app) {
  return app ? &reinterpret_cast<App *>(app)->book : nullptr;
}

uint32_t nb_host_app_font_epoch(int64_t app) { return app ? bookFor(app)->epoch : 0; }
uint32_t nb_host_app_bump_font_epoch(int64_t app) {
  auto book = bookFor(app);
  if (!book) return 0;
  book->shapes.clear();
  return ++book->epoch;
}
int32_t nb_host_app_shape_count(int64_t app) { return app ? int(bookFor(app)->shapes.size()) : 0; }

static Shape *shapeFor(int64_t app, uint32_t id) {
  auto book = bookFor(app);
  if (!book) return nullptr;
  auto it = book->shapes.find(id);
  return it == book->shapes.end() ? nullptr : &it->second;
}

uint32_t nb_host_shape_styled(int64_t app, const uint16_t *text, int n, float size, float limit,
                              const uint32_t *words, int count, uint32_t, uint32_t *meta, float *bounds) {
  auto book = bookFor(app);
  if (!book || !book->next || n < 0 || (!text && n) || !words || count < 2 ||
      ((words[0] & 64) && count < 3) || !meta || !bounds) return 0;
  try {
    Shape shape;
    if (!std::isfinite(limit)) limit = -1;
    Paragraph{*book, shape, text, n, words, count, size, limit}.compose();
    meta[0] = book->next++;
    meta[1] = book->epoch;
    meta[2] = shape.lines.size();
    meta[3] = 0;
    bounds[0] = shape.w;
    bounds[1] = shape.h;
    book->shapes.emplace(meta[0], std::move(shape));
    return meta[0];
  } catch (const std::bad_alloc &) { return 0; }
}

uint32_t nb_host_shape_paragraph(int64_t app, const uint16_t *text, int n, float size, float width,
                                 uint32_t *meta, float *bounds) {
  const uint32_t words[2]{};
  return nb_host_shape_styled(app, text, n, size, width, words, 2, 0, meta, bounds);
}

void nb_host_release_shape_epoch(int64_t app, uint32_t id, uint32_t epoch) {
  if (app && (!epoch || bookFor(app)->epoch == epoch)) bookFor(app)->shapes.erase(id);
}
void nb_host_release_shape(int64_t app, uint32_t id) { nb_host_release_shape_epoch(app, id, 0); }

int nb_host_shape_read_lines(int64_t app, uint32_t id, int *ints, float *floats, int cap) {
  auto s = shapeFor(app, id);
  if (!s || !ints || !floats || cap < 0) return -1;
  int n = std::min(cap, int(s->lines.size()));
  for (int i = 0; i < n; ++i) {
    auto &l = s->lines[i];
    ints[i*3] = l.start;
    ints[i*3+1] = l.end - l.start;
    ints[i*3+2] = l.cut;
    std::copy_n(l.metrics, 9, floats + 9*i);
  }
  return n;
}

int nb_host_shape_caret_x(int64_t app, uint32_t id, int index, int offset, float *out) {
  auto s = shapeFor(app, id);
  if (!s || !out || unsigned(index) >= s->lines.size()) return 0;
  auto &l = s->lines[index];
  if (offset < l.start || offset > l.end) return 0;
  if (offset == l.end) {
    *out = l.rtl ? 0.f : l.edge(l.width());
    return 1;
  }
  int x = 0;
  pango_layout_line_index_to_x(pango_layout_get_line_readonly(l.layout.get(), 0),
                               s->bytes[offset] - s->bytes[l.start], false, &x);
  *out = std::max(0.f, l.edge(x));
  return 1;
}

static int hit(int64_t app, uint32_t id, int index, float x, int *out, bool glyph) {
  auto s = shapeFor(app, id);
  if (!s || !out || !std::isfinite(x) || unsigned(index) >= s->lines.size()) return 0;
  auto &l = s->lines[index];
  int byte = 0, trailing = 0;
  pango_layout_line_x_to_index(pango_layout_get_line_readonly(l.layout.get(), 0),
                               units(x - l.shift), &byte, &trailing);
  int i = s->index(s->bytes[l.start] + byte);
  if (!glyph) while (trailing-- > 0 && i < l.end) {
    ++i;
    while (i < l.end && s->bytes[i] == s->bytes[i-1]) ++i;
  }
  *out = std::min(i, l.end);
  return 1;
}

int nb_host_shape_utf16_for_x(int64_t app, uint32_t id, int index, float x, int *out) {
  return hit(app, id, index, x, out, false);
}
int nb_host_shape_glyph_utf16_for_x(int64_t app, uint32_t id, int index, float x, int *out) {
  return hit(app, id, index, x, out, true);
}

int nb_host_shape_line_spans(int64_t app, uint32_t id, int index, int a, int b, float *out, int cap) {
  auto s = shapeFor(app, id);
  if (!s || unsigned(index) >= s->lines.size() || cap < 0 || (!out && cap)) return -1;
  auto &l = s->lines[index];
  a = std::max(a, l.start);
  b = std::min(b, l.end);
  if (a >= b) return 0;
  int n = 0, *pairs = nullptr;
  pango_layout_line_get_x_ranges(pango_layout_get_line_readonly(l.layout.get(), 0),
      s->bytes[a] - s->bytes[l.start], s->bytes[b] - s->bytes[l.start], &pairs, &n);
  int count = 0;
  float last = 0;
  for (int i = 0; i < n; ++i) {
    float left = l.edge(pairs[i*2]), right = l.edge(pairs[i*2+1]);
    if (right <= left) continue;
    if (!count || left > last) {
      if (count < cap) out[count*2] = left;
      ++count;
    }
    last = right;
    if (count <= cap) out[count*2-1] = right;
  }
  g_free(pairs);
  return count;
}

int nb_linux_stage_font(int64_t app, uint32_t slot, const uint8_t *data, int n, int lo, int hi,
                        int italic, const uint16_t *name, int len, const uint32_t *settings, int words) {
  auto b = bookFor(app);
  if (!b || !slot || slot > 255 || lo < 1 || hi < lo || hi > 1000 || words < 0 || words > 128 ||
      (words && !settings) || words % 2) return 0;
  try {
    auto key = "nb-app-" + std::to_string(slot);
    Face f{lo, hi, italic != 0, utf8(name,len), {}, {}, {}};
    for (int i = 0; i < words; i += 2) {
      auto tag = GUINT32_TO_BE(settings[i] & 0x7fffffff);
      bool axis = settings[i] >> 31;
      auto &s = axis ? f.axes : f.features;
      if (!s.empty()) s += ",";
      s.append(reinterpret_cast<char *>(&tag),4);
      s += "=" + (axis ? std::to_string(read_wire<float>(settings+i+1)) : std::to_string(settings[i+1]));
    }
    if (!b->stage(f, data, n)) { b->pending.erase(key); return 0; }
    b->pending[key].push_back(std::move(f));
    return 1;
  } catch (const std::bad_alloc &) { return 0; }
}

void nb_linux_publish_fonts(int64_t app) {
  auto b = bookFor(app);
  if (!b || b->pending.empty()) return;
  b->active.merge(b->pending);
  pango_fc_font_map_config_changed(PANGO_FC_FONT_MAP(b->map));
  nb_host_app_bump_font_epoch(app);
}
