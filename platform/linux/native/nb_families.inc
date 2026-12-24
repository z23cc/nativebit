#include "../../common/nb_families.h"
namespace nb_families {
static void enumerate(List &out) {
  FcConfig *config = FcInitLoadConfigAndFonts();
  if (!config) return;
  FcFontSet *set = FcConfigGetFonts(config, FcSetSystem);
  std::set<std::string> seen;
  std::string lang = g_get_language_names()[0];
  lang.resize(lang.find_first_of("_.@") == std::string::npos ? lang.size() : lang.find_first_of("_.@"));
  for (int i = 0; set && i < set->nfont; ++i) {
    auto font = set->fonts[i];
    FcChar8 *name, *tag;
    std::string canonical, label;
    for (int j = 0; FcPatternGetString(font, FC_FAMILY, j, &name) == FcResultMatch; ++j) {
      std::string value(reinterpret_cast<char *>(name));
      if (!j) canonical = value;
      if (FcPatternGetString(font, FC_FAMILYLANG, j, &tag) != FcResultMatch) continue;
      std::string locale(reinterpret_cast<char *>(tag));
      if (locale == "en") canonical = value;
      if (locale == lang || locale.find(lang + "-") == 0) label = value;
    }
    if (seen.insert(canonical).second) out.add(canonical, label);
  }
  FcConfigDestroy(config);
}
static void observe(bool start) {
  static gulong id;
  auto settings = gtk_settings_get_default();
  if (!settings) return;
  if (start) id = g_signal_connect(settings, "notify::gtk-fontconfig-timestamp",
      G_CALLBACK(+[](GObject *, GParamSpec *, gpointer) { changed(); }), nullptr);
  else if (id) g_signal_handler_disconnect(settings, id);
}
}
