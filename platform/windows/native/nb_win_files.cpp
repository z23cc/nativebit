#define NOMINMAX
#include <windows.h>
#include <shlobj.h>
#include <winioctl.h>
#include <vector>
#include <filesystem>
#include <functional>
#include <memory>
namespace nbfiles {
using Directory = std::unique_ptr<std::filesystem::directory_iterator>;
using Watch = HANDLE;
static int64_t modified(const std::filesystem::path &p) {
  return std::filesystem::last_write_time(p).time_since_epoch().count() / 10000 - 11644473600000LL;
}
}
#include "../../common/nb_files.h"

namespace nbfiles {
static void serial(std::function<void()> task) {
  static std::mutex lock;
  static std::deque<std::function<void()>> jobs;
  std::lock_guard<std::mutex> hold(lock);
  jobs.push_back(std::move(task));
  if (jobs.size() == 1) std::thread([] {
    for (;;) {
      std::unique_lock<std::mutex> guard(lock);
      auto run = std::move(jobs.front());
      guard.unlock();
      run();
      guard.lock();
      jobs.pop_front();
      if (jobs.empty()) break;
    }
  }).detach();
}
static void win(bool ok) {
  if (!ok) throw std::system_error(int(GetLastError()), std::system_category());
}
static Path absolute_path(Text s) {
  std::wstring path(s.begin(),s.end());
  if (path.compare(0,4,L"\\\\?\\") == 0) return path;
  std::wstring full(32768,0);
  DWORD n = GetFullPathNameW(path.c_str(),32768,full.data(),nullptr);
  win(n > 0 && n < 32768);
  full.resize(n);
  return full.compare(0,2,L"\\\\") == 0 ? L"\\\\?\\UNC\\" + full.substr(2) : L"\\\\?\\" + full;
}
// REPARSE_DATA_BUFFER is a driver header. Both kinds start with four 16-bit
// fields at 8, and a symbolic link has 4 bytes of flags before the names.
static int link_target(const Path &p, Text &out) {
  HANDLE f = CreateFileW(p.c_str(),FILE_READ_ATTRIBUTES,7,nullptr,OPEN_EXISTING,
                         FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
  win(f != INVALID_HANDLE_VALUE);
  std::vector<BYTE> data(MAXIMUM_REPARSE_DATA_BUFFER_SIZE);
  DWORD n = 0;
  bool ok = DeviceIoControl(f,FSCTL_GET_REPARSE_POINT,nullptr,0,data.data(),DWORD(data.size()),&n,nullptr) != 0;
  DWORD error = ok ? 0 : GetLastError();
  CloseHandle(f);
  if (error == ERROR_NOT_A_REPARSE_POINT) return -1;
  if (error) throw std::system_error(int(error),std::system_category());
  DWORD tag = 0;
  WORD field[4] = {};
  if (n < 16) return -11;
  memcpy(&tag,data.data(),sizeof tag);
  memcpy(field,data.data()+8,sizeof field);
  // Placeholders of cloud folders and app aliases are reparse points too.
  if (tag != IO_REPARSE_TAG_SYMLINK && tag != IO_REPARSE_TAG_MOUNT_POINT) return -1;
  // The system follows the substitute name. The print name is only for show and can say anything.
  const size_t at = (tag == IO_REPARSE_TAG_SYMLINK ? 20 : 16) + field[0], size = field[1];
  if (at + size > n) return -11;
  out.resize(size/2);
  memcpy(out.data(),data.data()+at,out.size()*2);
  if (out.compare(0,8,u"\\??\\UNC\\") == 0) out.replace(0,8,u"\\\\");
  else if (out.compare(0,4,u"\\??\\") == 0) out.erase(0,4);
  return 0;
}
static void replace(const Path &p, const std::string &data) {
  Path target = p;
  HANDLE old = CreateFileW(p.c_str(),FILE_READ_ATTRIBUTES,7,nullptr,OPEN_EXISTING,0,nullptr);
  bool exists = old != INVALID_HANDLE_VALUE;
  if (exists) {
    std::wstring full(32768,0);
    DWORD n = GetFinalPathNameByHandleW(old,full.data(),32768,0);
    CloseHandle(old);
    win(n > 0 && n < 32768);
    target = full.substr(0,n);
  } else win(GetLastError() == ERROR_FILE_NOT_FOUND);
  auto tmp = target.parent_path() / (L".nb-" + std::to_wstring(GetCurrentProcessId()) + L"-" + std::to_wstring(GetTickCount64()));
  HANDLE f = CreateFileW(tmp.c_str(),GENERIC_WRITE,0,nullptr,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,nullptr);
  win(f != INVALID_HANDLE_VALUE);
  DWORD n;
  bool ok = WriteFile(f,data.data(),DWORD(data.size()),&n,nullptr) && n == data.size() && FlushFileBuffers(f);
  if (!CloseHandle(f) || !ok || !(exists ?
      (SetFileAttributesW(tmp.c_str(),GetFileAttributesW(target.c_str())) &&
       ReplaceFileW(target.c_str(),tmp.c_str(),nullptr,0,nullptr,nullptr)) :
       MoveFileExW(tmp.c_str(),target.c_str(),MOVEFILE_WRITE_THROUGH))) {
    DWORD error = GetLastError();
    SetFileAttributesW(tmp.c_str(),FILE_ATTRIBUTE_NORMAL);
    DeleteFileW(tmp.c_str());
    throw std::system_error(int(error),std::system_category());
  }
}
int Job::list(Path p) {
  if (!other.empty()) return -10;
  if (!dir) dir = std::make_unique<fs::directory_iterator>(p);
  int budget = limit;
  text.clear();
  for (int i = 0; i < count && *dir != fs::directory_iterator{} && !closed; ++i, ++*dir) {
    auto namePart = (**dir).path().filename();
    budget -= int(namePart.u8string().size());
    if (budget < 0) return -7;
    if (i) text += u'\0';
    text += kind((**dir).symlink_status());
    text += namePart.u16string();
  }
  return *dir == fs::directory_iterator{} ? 0 : 1;
}
static void start_watch(Held j) {
  auto path = absolute_path(j->name);
  j->watch = CreateEventW(nullptr,TRUE,FALSE,nullptr);
  win(j->watch != nullptr);
  std::thread([j,path] {
    HANDLE dir = CreateFileW(path.c_str(),FILE_LIST_DIRECTORY,7,nullptr,OPEN_EXISTING,
                             FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OVERLAPPED,nullptr);
    OVERLAPPED ov{};
    ov.hEvent = CreateEventW(nullptr,TRUE,FALSE,nullptr);
    HANDLE waits[] = {j->watch,ov.hEvent};
    alignas(FILE_NOTIFY_INFORMATION) BYTE data[65536];
    bool first = true;
    while (dir != INVALID_HANDLE_VALUE && ov.hEvent && !j->closed) {
      ResetEvent(ov.hEvent);
      if (!ReadDirectoryChangesW(dir,data,sizeof data,TRUE,FILE_NOTIFY_CHANGE_FILE_NAME |
          FILE_NOTIFY_CHANGE_DIR_NAME | FILE_NOTIFY_CHANGE_SIZE | FILE_NOTIFY_CHANGE_LAST_WRITE,
          nullptr,&ov,nullptr)) break;
      if (first) { j->event(); first = false; }
      DWORD length;
      if (WaitForMultipleObjects(2,waits,FALSE,INFINITE) != WAIT_OBJECT_0+1) {
        CancelIoEx(dir,&ov);
        GetOverlappedResult(dir,&ov,&length,TRUE);
        break;
      }
      if (!GetOverlappedResult(dir,&ov,&length,TRUE)) break;
      Text names;
      for (DWORD off = 0; off < length;) {
        auto e = reinterpret_cast<FILE_NOTIFY_INFORMATION *>(data+off);
        if (off) names += u'\0';
        names += (path / std::wstring(e->FileName,e->FileNameLength/2)).u16string();
        if (!e->NextEntryOffset) break;
        off += e->NextEntryOffset;
      }
      j->event(std::move(names));
    }
    if (dir != INVALID_HANDLE_VALUE) CloseHandle(dir);
    if (ov.hEvent) CloseHandle(ov.hEvent);
    j->event({},-11);
  }).detach();
}
static void stop_watch(Held j) { if (j->watch) SetEvent(j->watch); }
}
