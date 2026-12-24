#include "../nb_win_notify.cpp"
#include <cassert>
#include <cstdio>

extern "C" void nb_services_hold(int64_t) { abort(); }
extern "C" void nb_services_done(int64_t, int, int) { abort(); }

int main() {
  using namespace std::string_literals;
  winrt::init_apartment(winrt::apartment_type::single_threaded);
  auto note = L"id\0title\0body"s;
  assert(content(note,true).SelectSingleNode(L"//audio[@silent='true']"));
  assert(!content(note,false).SelectSingleNode(L"//audio"));
  assert(!content(note+L"\0b\0open\0Read"s,true));
  assert(nb_notify_develop(L"bad/name",8) == -2);
  wchar_t runner[64];
  if (GetEnvironmentVariableW(L"RUNNER_ENVIRONMENT",runner,64) == 13 && !wcscmp(runner,L"github-hosted")) {
    const auto name = std::to_wstring(GetCurrentProcessId());
    assert(nb_notify_develop(name.c_str(),static_cast<int>(name.size())) == 1);
    auto file = shortcut;
    assert(!file.empty() && GetFileAttributesW(file.c_str()) != INVALID_FILE_ATTRIBUTES);
    assert(nb_notify_develop(L"another",7) == -3);
    auto link = shell_link();
    winrt::check_hresult(link.as<IPersistFile>()->Load(file.c_str(), STGM_READ));
    PROPVARIANT id{};
    winrt::check_hresult(link.as<IPropertyStore>()->GetValue(PKEY_AppUserModel_ID, &id));
    assert(id.vt == VT_LPWSTR && identity == id.pwszVal);
    PropVariantClear(&id);
    link = nullptr;
    nb_notify_close();
    assert(GetFileAttributesW(file.c_str()) == INVALID_FILE_ATTRIBUTES);
  }
  winrt::uninit_apartment();
  puts("WIN_NOTIFY_PASS");
}
