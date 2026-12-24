#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <dwrite.h>
#include <wrl/client.h>
#include "../../common/nb_families.h"

namespace nb_families {
static void enumerate(List &out) {
  using Microsoft::WRL::ComPtr;
  ComPtr<IDWriteFactory> factory;
  ComPtr<IDWriteFontCollection> fonts;
  if (FAILED(DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
      reinterpret_cast<IUnknown **>(factory.GetAddressOf()))) ||
      FAILED(factory->GetSystemFontCollection(&fonts, TRUE))) return;
  wchar_t locale[LOCALE_NAME_MAX_LENGTH]{};
  GetUserDefaultLocaleName(locale, LOCALE_NAME_MAX_LENGTH);
  for (UINT32 i = 0; i < fonts->GetFontFamilyCount(); ++i) {
    ComPtr<IDWriteFontFamily> family;
    ComPtr<IDWriteLocalizedStrings> names;
    if (FAILED(fonts->GetFontFamily(i, &family)) || FAILED(family->GetFamilyNames(&names))) continue;
    auto get = [&](const wchar_t *language) -> std::string {
      BOOL found = FALSE;
      UINT32 index = 0;
      wchar_t name[256];
      char text[1024];
      if (FAILED(names->FindLocaleName(language, &index, &found)) || !found) index = 0;
      if (FAILED(names->GetString(index, name, 256)) ||
          !WideCharToMultiByte(CP_UTF8, 0, name, -1, text, 1024, nullptr, nullptr)) return {};
      return text;
    };
    out.add(get(L"en-us"), get(locale));
  }
}
static void observe(bool) {}
}
void nb_win_fonts_changed() { nb_families::changed(); }
