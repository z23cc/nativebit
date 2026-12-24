#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#include "nb_win_internal.h"
#include <cstring>
#include <cstdlib>
#include <cwchar>
#include <string>
#include <vector>

static std::wstring info(LCTYPE key) {
  wchar_t value[LOCALE_NAME_MAX_LENGTH] = {};
  GetLocaleInfoEx(LOCALE_NAME_USER_DEFAULT, key, value, LOCALE_NAME_MAX_LENGTH);
  return value;
}

extern "C" int32_t nb_settings_read(uint16_t *buf, int32_t cap) {
  ULONG count = 0, size = 0;
  std::wstring tags;
  if (GetUserPreferredUILanguages(MUI_LANGUAGE_NAME, &count, nullptr, &size) && size > 1) {
    std::vector<wchar_t> names(size);
    if (GetUserPreferredUILanguages(MUI_LANGUAGE_NAME, &count, names.data(), &size)) {
      for (const wchar_t *tag = names.data(); *tag; tag += wcslen(tag) + 1) {
        if (!tags.empty()) tags += L",";
        tags += tag;
      }
    }
  }
  if (tags.empty()) tags = info(LOCALE_SNAME);
  DWORD scale = 100, bytes = sizeof(scale);
  if (RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Accessibility", L"TextScaleFactor",
                   RRF_RT_REG_DWORD, nullptr, &scale, &bytes) != ERROR_SUCCESS || !scale) scale = 100;
  HIGHCONTRASTW hc = {};
  hc.cbSize = sizeof(hc);
  const bool contrast = SystemParametersInfoW(SPI_GETHIGHCONTRAST, hc.cbSize, &hc, 0)
                        && (hc.dwFlags & HCF_HIGHCONTRASTON);
  auto text = tags + L"\n" + info(LOCALE_SISO3166CTRYNAME) + L"\n" +
      std::to_wstring(_wtoi(info(LOCALE_IFIRSTDAYOFWEEK).c_str()) + 1) + L"\n" +
      info(LOCALE_ITIME) + L"\n" + std::to_wstring(scale) + L"\n" +
      std::to_wstring(nb_host_prefers_reduced_motion()) + L"\n" + (contrast ? L"1" : L"0");
  if (cap < 0 || text.size() > static_cast<size_t>(cap)) return 0;
  memcpy(buf, text.data(), text.size() * sizeof(wchar_t));
  return static_cast<int32_t>(text.size());
}

extern "C" int64_t nb_settings_start(int64_t handle) {
  auto *app = reinterpret_cast<NbWinAppContext *>(handle);
  if (!app || app->watch_settings) return 0;
  app->watch_settings = app->settings_dirty = true;
  return handle;
}
extern "C" int32_t nb_settings_take(int64_t handle) {
  auto *app = reinterpret_cast<NbWinAppContext *>(handle);
  bool changed = app->settings_dirty;
  app->settings_dirty = false;
  return changed;
}
extern "C" void nb_settings_stop(int64_t handle) {
  reinterpret_cast<NbWinAppContext *>(handle)->watch_settings = false;
}
