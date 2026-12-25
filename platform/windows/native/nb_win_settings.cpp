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

// The measure (1 metric, 2 US, 3 UK), no temperature: Windows has no setting for
// it. Its measure has only two values, so metric in the UK is the UK system.
extern "C" int32_t nb_settings_units() {
  const auto system = info(LOCALE_IMEASURE);
  if (system.empty()) return 0;
  return system == L"1" ? 2 : info(LOCALE_SISO3166CTRYNAME) == L"GB" ? 3 : 1;
}

extern "C" int64_t nb_settings_start(int64_t handle) {
  auto *app = reinterpret_cast<NbWinAppContext *>(handle);
  if (!app || app->watch_settings) return 0;
  app->watch_settings = app->settings_dirty = true;
  return handle;
}
extern "C" int32_t nb_settings_reader(int64_t) {
  BOOL on = FALSE;
  return SystemParametersInfoW(SPI_GETSCREENREADER, 0, &on, 0) ? (on ? 1 : 0) : -1;
}
// Windows 10 keeps no value until the user turns off "Automatically hide scroll bars".
extern "C" int32_t nb_settings_scrollbars(int64_t) {
  DWORD on = 1, bytes = sizeof(on);
  const auto result = RegGetValueW(HKEY_CURRENT_USER, L"Control Panel\\Accessibility", L"DynamicScrollbars",
                                   RRF_RT_REG_DWORD, nullptr, &on, &bytes);
  if (result == ERROR_FILE_NOT_FOUND) return 1;
  return result == ERROR_SUCCESS ? on != 0 : -1;
}
extern "C" int32_t nb_settings_take(int64_t handle) {
  auto *app = reinterpret_cast<NbWinAppContext *>(handle);
  int changed = app->clock_dirty ? 2 : app->settings_dirty;
  app->clock_dirty = false;
  app->settings_dirty = false;
  return changed;
}
extern "C" void nb_settings_stop(int64_t handle) {
  reinterpret_cast<NbWinAppContext *>(handle)->watch_settings = false;
}

extern "C" int32_t nb_settings_clock(uint16_t *buf, int32_t cap) {
  std::wstring zone;
  DYNAMIC_TIME_ZONE_INFORMATION tz = {};
  static HMODULE dll = LoadLibraryExW(L"icu.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (dll) {
    using Convert = int (__cdecl *)(const wchar_t*, int, const char*, wchar_t*, int, int*);
    Convert convert = nullptr;
    static auto entry = GetProcAddress(dll, "ucal_getTimeZoneIDForWindowsID");
    std::memcpy(&convert, &entry, sizeof(convert));
    if (convert && GetDynamicTimeZoneInformation(&tz) != TIME_ZONE_ID_INVALID) {
      wchar_t id[512];
      int err = 0;
      int n = convert(tz.TimeZoneKeyName, -1, nullptr, id, 512, &err);
      if (err <= 0 && n > 0 && n < 512) zone.assign(id, n);
    }
  }
  auto text = zone + L"\n" + info(LOCALE_SSHORTDATE);
  if (cap < 0 || text.size() > static_cast<size_t>(cap)) return 0;
  std::memcpy(buf, text.data(), text.size() * sizeof(wchar_t));
  return static_cast<int32_t>(text.size());
}
