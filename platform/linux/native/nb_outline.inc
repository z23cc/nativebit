static int outline(Fonts &fonts, const uint16_t *text, int n, const uint16_t *names, int len,
                   const double *spans, int count, int rtl, double *out, int capacity) {
  if (!names || len <= 0) return 0;
  if (!n) return fonts.installed(utf8(names, len));
  if (!text || n < 0 || !nb_outline_spans_fit(spans, count, n, len)) return 0;
  auto str = utf8(text, n);
  if (str.empty()) return 0;
  std::shared_ptr<PangoContext> context(pango_font_map_create_context(fonts.map), g_object_unref);
  pango_context_set_base_dir(context.get(), rtl ? PANGO_DIRECTION_RTL : PANGO_DIRECTION_LTR);
  pango_context_set_round_glyph_positions(context.get(), false);
  Layout layout(pango_layout_new(context.get()), g_object_unref);
  pango_layout_set_auto_dir(layout.get(), false);
  pango_layout_set_text(layout.get(), str.data(), str.size());
  std::shared_ptr<PangoAttrList> attrs(pango_attr_list_new(), pango_attr_list_unref);
  std::vector<double> data{0};
  int start = 0, family = 0, byte = 0;
  for (int i = 0; i < count; i += NB_OUTLINE_SPAN) {
    auto s = spans+i;
    if (s[0] != int(s[0]) || s[1] != int(s[1]) || !(s[3] >= 1 && s[3] <= 1000 && s[4] >= 0 && s[4] <= 3)) return 0;
    auto name = utf8(names+family, int(s[1])-family);
    if (!fonts.installed(name)) return 0;
    family = int(s[1]);
    int end = byte + int(utf8(text+start, int(s[0])-start).size());
    auto put = [&](PangoAttribute *a) {
      a->start_index = byte;
      a->end_index = end;
      pango_attr_list_insert(attrs.get(), a);
    };
    auto desc = pango_font_description_new();
    auto features = fonts.describe(desc, name, int(s[3]), int(s[4]) & NB_OUTLINE_ITALIC);
    pango_font_description_set_absolute_size(desc, s[2]*pt);
    if (int(s[4]) & NB_OUTLINE_NO_LIGATURES) features += features.empty() ? "liga=0" : ",liga=0";
    if (!features.empty()) put(pango_attr_font_features_new(features.c_str()));
    put(pango_attr_font_desc_new(desc));
    std::shared_ptr<PangoFont> font(pango_context_load_font(context.get(), desc), g_object_unref);
    pango_font_description_free(desc);
    if (!font) return 0;
    auto hb = pango_font_get_hb_font(font.get());
    auto metric = [&](hb_ot_metrics_tag_t tag) {
      hb_position_t v;
      hb_ot_metrics_get_position_with_fallback(hb, tag, &v);
      return std::abs(double(v) / pt);
    };
    data.insert(data.end(), {metric(HB_OT_METRICS_TAG_HORIZONTAL_ASCENDER),
        metric(HB_OT_METRICS_TAG_HORIZONTAL_DESCENDER), metric(HB_OT_METRICS_TAG_X_HEIGHT),
        metric(HB_OT_METRICS_TAG_UNDERLINE_OFFSET), metric(HB_OT_METRICS_TAG_STRIKEOUT_OFFSET),
        metric(HB_OT_METRICS_TAG_UNDERLINE_SIZE), metric(HB_OT_METRICS_TAG_SUBSCRIPT_EM_Y_OFFSET),
        metric(HB_OT_METRICS_TAG_SUPERSCRIPT_EM_Y_OFFSET)});
    start = int(s[0]);
    byte = end;
  }
  pango_layout_set_attributes(layout.get(), attrs.get());
  auto total = data.size();
  data.push_back(0);
  auto surf = cairo_recording_surface_create(CAIRO_CONTENT_ALPHA, nullptr);
  std::shared_ptr<cairo_t> cr(cairo_create(surf), cairo_destroy);
  cairo_surface_destroy(surf);
  std::vector<int> offsets(str.size()+1);
  for (int i = 0, b = 0; b < int(str.size()); b = g_utf8_next_char(str.data()+b) - str.data()) {
    offsets[b] = i;
    i += g_utf8_get_char(str.data()+b) > 65535 ? 2 : 1;
  }
  for (auto it = pango_layout_get_line_readonly(layout.get(), 0)->runs; it; it = it->next) {
    auto run = static_cast<PangoLayoutRun *>(it->data);
    for (int i = 0; i < run->glyphs->num_glyphs; ++i) {
      auto g = run->glyphs->glyphs[i];
      int cluster = run->item->offset + run->glyphs->log_clusters[i];
      ++data[total];
      data.insert(data.end(), {double(offsets[cluster]), data[0]+g.geometry.x_offset/pt,
                  -g.geometry.y_offset/pt, double(g.attr.is_color), 0});
      data[0] += g.geometry.width/pt;
      if (g.attr.is_color) continue;
      auto commands = data.size()-1;
      g.geometry = {};
      PangoGlyphString one{1, &g, &cluster, 1};
      cairo_new_path(cr.get());
      pango_cairo_glyph_string_path(cr.get(), run->item->analysis.font, &one);
      std::shared_ptr<cairo_path_t> path(cairo_copy_path(cr.get()), cairo_path_destroy);
      for (int j = 0; j < path->num_data; j += path->data[j].header.length) {
        auto cmd = path->data+j;
        ++data[commands];
        data.push_back(cmd->header.type == CAIRO_PATH_CLOSE_PATH ? 4 :
                       cmd->header.type == CAIRO_PATH_CURVE_TO ? 3 : int(cmd->header.type));
        for (int k = 1; k < cmd->header.length; ++k) data.insert(data.end(), {cmd[k].point.x,cmd[k].point.y});
      }
    }
  }
  if (out && capacity >= int(data.size())) std::copy(data.begin(),data.end(),out);
  return int(data.size());
}

int nb_linux_app_outline(int64_t app, const uint16_t *text, int n, const uint16_t *names, int len,
                         const double *spans, int count, int rtl, double *out, int cap) {
  try {
    Fonts system;
    return outline(app ? *bookFor(app) : system, text, n, names, len, spans, count, rtl, out, cap);
  } catch (const std::bad_alloc &) { return 0; }
}
int nb_host_text_outline(const uint16_t *text, int n, const uint16_t *names, int len,
                         const double *spans, int count, int rtl, double *out, int cap) {
  return nb_linux_app_outline(0, text, n, names, len, spans, count, rtl, out, cap);
}
