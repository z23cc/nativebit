#pragma once
static std::string utf8(const uint16_t *p, int n) {
  if (!p || n <= 0) return {};
  std::unique_ptr<char, decltype(&g_free)> s(g_utf16_to_utf8(p, n, nullptr, nullptr, nullptr), g_free);
  return s ? s.get() : "";
}

// Bound both transformed and reconstructed tables before fontconfig hands bytes to FreeType.
static bool boundedFont(const uint8_t *data, int n) {
  constexpr uint32_t max = 32u << 20;
  if (!data || n < 12 || unsigned(n) > max) return false;
  auto word = [&](int i) { return GUINT32_FROM_BE(read_wire<uint32_t>(data+i)); };
  bool second = word(0) == 0x774f4632;
  if (!second && word(0) != 0x774f4646) return word(0) == 0x00010000 || word(0) == 0x4f54544f;
  int at = second ? 48 : 44;
  if (n < at || word(8) != unsigned(n) || word(16) > max || word(at-12) > max ||
      (word(4) != 0x00010000 && word(4) != 0x4f54544f)) return false;
  int count = data[12]*256 + data[13];
  uint64_t raw = 12 + count*16, stream = 0;
  auto base128 = [&]() {
    uint32_t value = 0;
    while (at < n && value <= max/128) {
      uint8_t v = data[at++];
      value = value*128 + (v & 127);
      if (v < 128) return value;
    }
    return max+1;
  };
  if (!count || count > 4095) return false;
  for (int i = 0; i < count; ++i) {
    uint32_t len;
    if (second) {
      if (at >= n) return false;
      uint8_t flags = data[at++], tag = flags & 63;
      bool outline = tag == 10 || tag == 11;
      if (tag == 63) {
        if (at+4 > n) return false;
        outline = word(at) == 0x676c7966 || word(at) == 0x6c6f6361;
        at += 4;
      }
      len = base128();
      stream += (outline ? flags>>6 != 3 : flags>>6 != 0) ? base128() : len;
    } else {
      if (at+20 > n) return false;
      len = word(at+12);
      at += 20;
    }
    raw += (uint64_t(len)+3) & ~uint64_t(3);
    if (raw > max || stream > max) return false;
  }
  return second ? word(20) <= unsigned(n-at) : raw == word(16);
}

struct Face {
  int lo, hi;
  bool italic;
  std::string name, axes, features;
  std::shared_ptr<FILE> file;
};

struct Fonts {
  uint32_t defaultSlot = 0;
  uint64_t serial = 0;
  std::map<std::string, std::vector<Face>> pending, active;
  std::shared_ptr<FcConfig> config;
  std::shared_ptr<PangoFontMap> owned;
  PangoFontMap *map = pango_cairo_font_map_get_default();

  bool installed(const std::string &name) const {
    if (active.count(name)) return true;
    for (auto generic : {"sans", "sans-serif", "serif", "system-ui", "monospace", "cursive", "fantasy"})
      if (name == generic) return true;
    return pango_font_map_get_family(map, name.c_str()) != nullptr;
  }

  bool stage(Face &face, const uint8_t *bytes, int n) {
    if (!face.name.empty() && face.name[0] == 31) {
      face.name.erase(0, 1);
      std::replace(face.name.begin(), face.name.end(), char(31), ',');
      face.name += ",sans";
      face.lo = 1; face.hi = 1000;
      return true;
    }
    if (!face.name.empty()) return installed(face.name);
    if (!boundedFont(bytes, n)) return false;
    if (!config) {
      config.reset(FcInitLoadConfigAndFonts(), FcConfigDestroy);
      owned.reset(pango_cairo_font_map_new(), g_object_unref);
      if (!config || !owned) return false;
      map = owned.get();
      pango_fc_font_map_set_config(PANGO_FC_FONT_MAP(map), config.get());
    }
    // Pango's HarfBuzz backend maps the file itself. Give it FreeType's decoded sfnt.
    FT_Library ft;
    if (FT_Init_FreeType(&ft)) return false;
    std::unique_ptr<FT_LibraryRec_, decltype(&FT_Done_FreeType)> library(ft, FT_Done_FreeType);
    FT_Face f;
    if (FT_New_Memory_Face(ft, bytes, n, 0, &f)) return false;
    std::unique_ptr<FT_FaceRec_, decltype(&FT_Done_Face)> loaded(f, FT_Done_Face);
    if (face.hi != face.lo) {
      FT_MM_Var *vars;
      if (FT_Get_MM_Var(f, &vars)) return false;
      bool found = false;
      for (unsigned i = 0; i < vars->num_axis; ++i) {
        auto &a = vars->axis[i];
        if (a.tag == 0x77676874 && a.minimum <= face.lo*65536 && a.maximum >= face.hi*65536) found = true;
      }
      FT_Done_MM_Var(ft, vars);
      if (!found) return false;
    }
    FT_ULong size = 0;
    if (FT_Load_Sfnt_Table(f, 0, 0, nullptr, &size) || !size || size > (32u<<20)) return false;
    std::vector<uint8_t> sfnt(size);
    if (FT_Load_Sfnt_Table(f, 0, 0, sfnt.data(), &size)) return false;
    // A rejected family can leave patterns in the private config. Never reuse its file or family.
    char *path = nullptr;
    int fd = g_file_open_tmp("nativebit-XXXXXX", &path, nullptr);
    if (fd < 0) return false;
    face.file.reset(fdopen(fd, "wb"), [fd,path](FILE *f) {
      if (f) std::fclose(f); else close(fd);
      std::remove(path);
      g_free(path);
    });
    if (!face.file || std::fwrite(sfnt.data(),1,size,face.file.get()) != size || std::fflush(face.file.get()))
      return false;
    auto *file = reinterpret_cast<const FcChar8 *>(path);
    if (!FcConfigAppFontAddFile(config.get(), file)) return false;
    auto set = FcConfigGetFonts(config.get(), FcSetApplication);
    face.name = "NativeBitFace" + std::to_string(++serial);
    for (int i = 0; i < set->nfont; ++i) {
      auto pattern = set->fonts[i];
      FcChar8 *filename = nullptr;
      if (FcPatternGetString(pattern, FC_FILE, 0, &filename) != FcResultMatch || FcStrCmp(file,filename)) continue;
      FcPatternDel(pattern, FC_FAMILY);
      FcPatternAddString(pattern, FC_FAMILY, reinterpret_cast<const FcChar8 *>(face.name.c_str()));
    }
    return true;
  }

  std::string describe(PangoFontDescription *font, const std::string &name, int weight, bool italic) {
    auto it = active.find(name);
    auto set = [&](const char *family) {
      pango_font_description_set_family(font, family);
      pango_font_description_set_weight(font, PangoWeight(weight));
      pango_font_description_set_style(font, italic ? PANGO_STYLE_ITALIC : PANGO_STYLE_NORMAL);
    };
    if (it == active.end()) {
      set(name == "system-ui" || name == "sans-serif" ? "sans" : name.c_str());
      return {};
    }
    auto rank = [&](const Face &f) {
      return std::make_tuple(f.italic != italic, std::abs(weight - std::clamp(weight,f.lo,f.hi)), f.lo);
    };
    auto &faces = it->second;
    auto &f = *std::min_element(faces.begin(), faces.end(), [&](auto &a, auto &b) { return rank(a) < rank(b); });
    if (f.name.find(',') != std::string::npos) { set(f.name.c_str()); return {}; }
    weight = std::clamp(weight, f.lo, f.hi);
    italic = f.italic;
    set(f.name.c_str());
    auto axes = f.axes;
    if (f.hi != f.lo) axes += std::string(axes.empty() ? "" : ",") + "wght=" + std::to_string(weight);
    if (!axes.empty()) pango_font_description_set_variations(font, axes.c_str());
    return f.features;
  }
};
