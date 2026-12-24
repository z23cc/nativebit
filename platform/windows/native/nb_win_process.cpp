#define NOMINMAX
#include <windows.h>
#include <algorithm>
#include <string>
#include <filesystem>
#include <vector>

namespace nbproc {
static std::wstring quote(const std::wstring &s) {
  std::wstring word = L"\"";
  size_t slashes = 0;
  for (auto ch : s) {
    if (ch == L'\\') { ++slashes; continue; }
    word.append(ch == L'"' ? slashes * 2 + 1 : slashes, L'\\');
    slashes = 0;
    word += ch;
  }
  return word.append(slashes*2,L'\\') + L"\"";
}
struct Native {
  HANDLE pipe[3]{}, job = nullptr, process = nullptr;
  ~Native() {
    for (auto h : pipe) if (h) CloseHandle(h);
    if (process) CloseHandle(process);
    if (job) CloseHandle(job);
  }
  bool start(const std::vector<std::u16string> &args, int argc, bool inherit) {
    std::vector<std::wstring> raw;
    for (auto &s : args) raw.emplace_back(s.begin(),s.end());
    // CreateProcess can delegate batch files to cmd, which has different quoting.
    auto end = raw[1].find_last_not_of(L" .");
    if (end != std::wstring::npos && end >= 3) {
      auto ext = raw[1].substr(end - 3, 4);
      if (!_wcsicmp(ext.c_str(),L".cmd") || !_wcsicmp(ext.c_str(),L".bat")) return false;
    }
    auto first = raw.begin() + 1 + argc;
    std::sort(first,raw.end(),[](auto &a, auto &b){ return _wcsicmp(a.c_str(),b.c_str()) < 0; });
    std::wstring cmd = quote(raw[1]), env;
    for (int i = 2; i <= argc; ++i) cmd += L" " + quote(raw[i]);
    for (; first != raw.end(); ++first) env += *first + L'\0';
    env += L'\0';
    job = CreateJobObjectW(nullptr,nullptr);
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
    limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (!job || !SetInformationJobObject(job,JobObjectExtendedLimitInformation,&limits,sizeof limits)) return false;
    SECURITY_ATTRIBUTES sa{sizeof(sa),nullptr,TRUE};
    struct Ends {
      HANDLE h[3]{};
      ~Ends() { for (auto e : h) if (e) CloseHandle(e); }
    } ends;
    for (int i=0; i<3; ++i) {
      if (!CreatePipe(i ? &pipe[i] : &ends.h[i], i ? &ends.h[i] : &pipe[i], &sa,0) ||
          !SetHandleInformation(pipe[i],HANDLE_FLAG_INHERIT,0)) return false;
    }
    STARTUPINFOEXW si{};
    si.StartupInfo.cb = sizeof(si);
    si.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
    si.StartupInfo.hStdInput = ends.h[0];
    si.StartupInfo.hStdOutput = ends.h[1];
    si.StartupInfo.hStdError = ends.h[2];
    SIZE_T n = 0;
    InitializeProcThreadAttributeList(nullptr,1,0,&n);
    std::vector<BYTE> attrs(n);
    si.lpAttributeList = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(attrs.data());
    if (!InitializeProcThreadAttributeList(si.lpAttributeList,1,0,&n)) return false;
    PROCESS_INFORMATION pi{};
    bool ok = UpdateProcThreadAttribute(si.lpAttributeList,0,PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
               ends.h,sizeof ends.h,nullptr,nullptr) &&
      CreateProcessW(raw[1].c_str(),cmd.data(),nullptr,nullptr,TRUE,
        CREATE_SUSPENDED | EXTENDED_STARTUPINFO_PRESENT | CREATE_NO_WINDOW | CREATE_UNICODE_ENVIRONMENT,
        inherit ? nullptr : env.data(),raw[0].empty() ? nullptr : raw[0].c_str(),&si.StartupInfo,&pi);
    DeleteProcThreadAttributeList(si.lpAttributeList);
    if (!ok) return false;
    process = pi.hProcess;
    ok = AssignProcessToJobObject(job,process) && ResumeThread(pi.hThread) != DWORD(-1);
    CloseHandle(pi.hThread);
    if (!ok) TerminateProcess(process,1);
    return ok;
  }
  int read(int i, char *data, int n) {
    DWORD count;
    while (ReadFile(pipe[i],data,DWORD(n),&count,nullptr)) {
      if (count) return int(count);
    }
    return GetLastError() == ERROR_BROKEN_PIPE ? 0 : -1;
  }
  bool write(const char *data, int n) {
    DWORD count;
    return WriteFile(pipe[0],data,DWORD(n),&count,nullptr) && count == DWORD(n);
  }
  void close_input() { CloseHandle(pipe[0]); pipe[0] = nullptr; }
  void kill() { TerminateJobObject(job,1); }
  void wait() { WaitForSingleObject(process,INFINITE); }
  int reap() { DWORD code = 0; GetExitCodeProcess(process,&code); return int(code); }
};
}
#include "../../common/nb_process.h"
