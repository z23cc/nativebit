#pragma once
struct GlyphRun {
  unsigned first, count;
  GLuint texture;
};

struct GlyphCache {
  struct Page {
    GLuint texture = 0;
    int x = 0, y = 0, bottom = 0;
  };
  struct Entry {
    NbQuad quad{};
    GLuint texture = 0;
  };
  using Key = std::tuple<PangoFont *, uint32_t, float>;
  std::map<Key, Entry> entries;
  std::map<PangoFont *, std::shared_ptr<PangoFont>> fonts;
  std::vector<Page> pages;
  int dim = 1024, maxPages = 8;
  unsigned evictions = 0;

  void reset(bool release) {
    if (release) for (auto p : pages) glDeleteTextures(1, &p.texture);
    entries.clear();
    pages.clear();
    fonts.clear();
  }

  bool raster(PangoFont *font, PangoGlyphInfo glyph, float scale, Entry &entry, bool spill) {
    PangoRectangle ink;
    pango_font_get_glyph_extents(font, glyph.glyph, &ink, nullptr);
    if (!ink.width || !ink.height || glyph.glyph == PANGO_GLYPH_EMPTY) return true;
    auto &q = entry.quad;
    q.x = std::floor(ink.x / pt * scale) - 1;
    q.y = std::floor(ink.y / pt * scale) - 1;
    q.w = std::ceil((ink.x + ink.width) / pt * scale) - q.x + 1;
    q.h = std::ceil((ink.y + ink.height) / pt * scale) - q.y + 1;
    if (!(q.w > 0 && q.h > 0) || !std::isfinite(q.w+q.h)) return false;
    float factor = std::min(1.f,dim/std::max(q.w,q.h));
    int w = std::clamp(int(std::ceil(q.w*factor)),1,dim);
    int h = std::clamp(int(std::ceil(q.h*factor)),1,dim);
    if (!pages.empty() && pages.back().x + w > dim) {
      pages.back().x = 0;
      pages.back().y = pages.back().bottom;
    }
    if (pages.empty() || pages.back().y + h > dim) {
      if (!spill && int(pages.size()) >= maxPages) return false;
      pages.emplace_back();
      glGenTextures(1, &pages.back().texture);
      glBindTexture(GL_TEXTURE_2D, pages.back().texture);
      glTexStorage2D(GL_TEXTURE_2D, 1, GL_RGBA8, dim, dim);
      glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    }
    auto &p = pages.back();
    std::vector<uint8_t> pixels(w*h*4);
    auto image = cairo_image_surface_create_for_data(pixels.data(), CAIRO_FORMAT_ARGB32, w, h, w*4);
    auto cr = cairo_create(image);
    cairo_scale(cr, w/q.w, h/q.h);
    cairo_translate(cr, -q.x, -q.y);
    cairo_scale(cr, scale, scale);
    cairo_set_source_rgb(cr, 1, 1, 1);
    glyph.geometry.x_offset = glyph.geometry.y_offset = 0;
    int cluster = 0;
    PangoGlyphString one{1, &glyph, &cluster, 1};
    cairo_move_to(cr, 0, 0);
    pango_cairo_show_glyph_string(cr, font, &one);
    bool ok = cairo_status(cr) == CAIRO_STATUS_SUCCESS;
    cairo_destroy(cr);
    cairo_surface_flush(image);
    cairo_surface_destroy(image);
    if (!ok) return false;
    glBindTexture(GL_TEXTURE_2D, p.texture);
    glTexSubImage2D(GL_TEXTURE_2D, 0, p.x, p.y, w, h, GL_RGBA, GL_UNSIGNED_BYTE, pixels.data());
    if (glGetError() != GL_NO_ERROR) return false;
    q.r_tl = p.x;
    q.r_tr = p.y;
    q.r_br = w;
    q.r_bl = h;
    q.border_rgba = glyph.attr.is_color ? 2 : 0;
    p.x += w;
    p.bottom = std::max(p.bottom, p.y+h);
    entry.texture = p.texture;
    return true;
  }

  bool append(const Shape &shape, const NbCmdWire &c, float scale, std::vector<NbQuad> &out,
              std::vector<GlyphRun> &runs, Rect *ink, const nb_damage::Frame &frame, bool spill) {
    float zoom;
    nb_wire_shape_zoom(c.w7, &zoom);
    scale *= zoom;
    if (!std::isfinite(scale)) return false;
    for (unsigned i = c.w2; i < c.w2+c.w3; ++i) {
      auto &line = shape.lines[i];
      auto row = pango_layout_get_line_readonly(line.layout.get(), 0);
      float x = line.shift, y = std::round(read_wire<float>(&c.w5) + line.metrics[4] * scale);
      for (auto *it = row->runs; it; it = it->next) {
        auto *run = static_cast<PangoLayoutRun *>(it->data);
        auto &analysis = run->item->analysis;
        auto font = analysis.font;
        bool own = false, box = false;
        uint32_t color = c.w6;
        for (auto *a = analysis.extra_attrs; a; a = a->next) {
          auto *attr = static_cast<PangoAttribute *>(a->data);
          switch (attr->klass->type) {
          case PANGO_ATTR_SHAPE: box = true; break;
          case PANGO_ATTR_FOREGROUND: {
            auto rgb = reinterpret_cast<PangoAttrColor *>(attr)->color;
            color = (color & 0xff000000U) | (rgb.red>>8) | (rgb.green & 0xff00) | ((rgb.blue>>8)<<16);
            own = true;
            break;
          }
          case PANGO_ATTR_FOREGROUND_ALPHA:
            color = (color & 0xffffffU) | (uint32_t(reinterpret_cast<PangoAttrInt *>(attr)->value >> 8) << 24);
            break;
          default: break;
          }
        }
        if (!fonts.count(font)) fonts.emplace(font, std::shared_ptr<PangoFont>(
            static_cast<PangoFont *>(g_object_ref(font)), g_object_unref));
        for (int j = 0; j < run->glyphs->num_glyphs; ++j) {
          auto g = run->glyphs->glyphs[j];
          float pos = x + g.geometry.x_offset / pt;
          x += g.geometry.width / pt;
          if (box) continue;
          auto [at, fresh] = entries.try_emplace(Key{font, g.glyph, scale});
          auto &entry = at->second;
          if (fresh && !raster(font, g, scale, entry, spill)) return false;
          if (!entry.texture) continue;
          auto q = entry.quad;
          q.x += std::round(read_wire<float>(&c.w4) + pos * scale);
          q.y += y + std::round(g.geometry.y_offset / pt * scale);
          q.fill_rgba = color;
          q.border_rgba |= own;
          q.border_width = (c.w7 & 65535) / 65535.f;
          if (ink) ink->include(frame.bounds(q));
          if (runs.empty() || runs.back().texture != entry.texture)
            runs.push_back({unsigned(out.size()), 0, entry.texture});
          ++runs.back().count;
          out.push_back(q);
        }
      }
    }
    return true;
  }
};
