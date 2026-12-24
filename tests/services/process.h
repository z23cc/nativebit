#pragma once
#include "../../platform/common/nb_services.h"
#include <cassert>
#include <cstdio>
#include <cstdlib>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <string>
#include <thread>
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#include <windows.h>
#else
#include <unistd.h>
#include <signal.h>
#endif

extern "C" {
int nb_proc_absolute(const char16_t*);
int64_t nb_proc_start(const char16_t*, int, int, int, int64_t);
void nb_proc_next(int64_t, int64_t, int);
int nb_proc_result(int64_t, char*);
int nb_proc_input(int64_t, const char*, int);
void nb_proc_drop(int64_t);
}

namespace proc_test {
namespace fs = std::filesystem;
using namespace std::chrono_literals;
static int helper(int argc, char **argv) {
#ifdef _WIN32
  _setmode(_fileno(stdin),_O_BINARY);
  _setmode(_fileno(stdout),_O_BINARY);
  _setmode(_fileno(stderr),_O_BINARY);
#endif
  if (argc < 3) return 11;
  std::string mode = argv[2];
  if (mode == "echo") {
    if (argc != 7 || std::string(argv[3]) != "" || std::string(argv[4]) != "a & b" ||
        std::string(argv[5]) != "a\\\"c" || std::string(argv[6]) != "trailing \\") return 12;
    auto value = std::getenv("NB_PROBE");
    if (!value || std::string(value) != "yes=ok" || !fs::exists("here")) return 13;
#ifdef _WIN32
    DWORD written;
    if (!WriteFile(GetStdHandle(STD_OUTPUT_HANDLE),"",0,&written,nullptr)) return 16;
#endif
    std::fwrite("a\0b",1,3,stderr);
    for (int c; (c = std::getc(stdin)) != EOF; ) std::putc(c,stdout);
    return 37;
  }
  if (mode == "flood") {
    std::string data(4096, 'z');
    for (int i = 0; i < 1024; ++i) std::fwrite(data.data(),1,data.size(),stdout);
    std::fflush(stdout);
    std::ofstream("finished") << "yes";
    return 0;
  }
  if (mode == "tree") {
#ifdef _WIN32
    wchar_t name[32768];
    if (!GetModuleFileNameW(nullptr,name,32768)) return 14;
    std::wstring cmd = L"child proc-helper sleep";
    STARTUPINFOW si{};
    si.cb = sizeof(si);
    PROCESS_INFORMATION pi{};
    if (!CreateProcessW(name,cmd.data(),nullptr,nullptr,FALSE,CREATE_NO_WINDOW,
                        nullptr,nullptr,&si,&pi)) return 15;
    std::printf("%lu\n",pi.dwProcessId);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
#else
    pid_t grandchild = fork();
    if (grandchild < 0) return 14;
    if (!grandchild) { sleep(15); _exit(0); }
    std::printf("%d\n",grandchild);
#endif
    std::fflush(stdout);
  }
  std::this_thread::sleep_for(15s);
  return 0;
}

static void verify(const fs::path &exe, const fs::path &dir) {
  fs::create_directory(dir);
  std::ofstream(dir / "here") << "here";
  auto bus = nb_services_new(0);
  assert(bus);
  int64_t id = 0;
  auto start = [&](std::u16string mode, int64_t limit) {
    std::u16string block;
    auto add = [&](const std::u16string &field) { block += field; block += u'\0'; };
    add(dir.u16string());
    add(mode == u"missing" ? (dir / "missing").u16string() : exe.u16string());
    add(u"proc-helper");
    add(mode);
    bool echo = mode == u"echo";
    if (echo) {
      add(u""); add(u"a & b"); add(u"a\\\"c"); add(u"trailing \\");
      add(u"NB_PROBE=yes=ok");
    }
    id = nb_proc_start(block.data(),int(block.size()),echo ? 7 : 3,!echo,limit);
    assert(id);
  };
  auto next = [&] {
    nb_proc_next(id,bus,42);
    int code = 0;
    for (int n = 0; n < 5000; ++n) {
      if (nb_services_take(bus,&code)) return code;
      std::this_thread::sleep_for(1ms);
    }
    return 0;
  };
  auto bytes = [&] {
    char data[65536];
    auto n = nb_proc_result(id,data);
    assert(n > 0 && n <= int(sizeof data));
    return std::string(data,size_t(n));
  };
  assert(!nb_proc_absolute(u"\0relative\0"));
#ifdef _WIN32
  assert(nb_proc_absolute(u"\0C:\\app.exe\0"));
  assert(nb_proc_absolute(u"\0\\\\server\\share\\app.exe\0"));
  assert(!nb_proc_absolute(u"\0C:app.exe\0"));
  assert(!nb_proc_absolute(u"\0/app.exe\0"));
  for (auto file : {"probe.cmd", "probe.BaT"}) {
    auto script = dir / file;
    std::ofstream(script) << "@echo ran > unexpected.txt\n";
    for (auto suffix : {u"", u". "}) {
      auto block = dir.u16string() + u'\0' + script.u16string() + suffix + u'\0';
      block += u"\"&";
      block += u'\0';
      id = nb_proc_start(block.data(),int(block.size()),2,1,1000);
      assert(id && next() == -1 && !fs::exists(dir/"unexpected.txt"));
      nb_proc_drop(id);
    }
  }
#else
  assert(nb_proc_absolute(u"\0/app\0"));
  assert(!nb_proc_absolute(u"\0C:\\app\0"));
#endif
  start(u"missing",1);
  assert(next() == -1);
  nb_proc_drop(id);

  std::string data(65536,'x');
  data.replace(0,4,"\0\r\n\x1a",4);
  start(u"echo",int64_t(data.size())+4);
  assert(!nb_proc_input(id,data.data(),65537));
  assert(nb_proc_input(id,data.data(),65536));
  std::string out, err;
  bool writable = false;
  for (;;) {
    int code = next();
    if (code == 4) break;
    if (code == 1) out += bytes();
    else if (code == 2) err += bytes();
    else {
      assert(code == 3);
      if (writable) continue;
      writable = true;
      assert(nb_proc_input(id,"!",1));
      assert(nb_proc_input(id,"",-1));
      assert(!nb_proc_input(id,"!",1));
    }
  }
  assert(writable && out == data+"!" && err == std::string("a\0b",3));
  assert(nb_proc_result(id,nullptr) == 37);
  nb_proc_drop(id);

  start(u"flood",32769);
  assert(next() == 1);
  out = bytes();
  std::this_thread::sleep_for(100ms);
  assert(!fs::exists(dir/"finished") && out == bytes());
  int code;
  while ((code = next()) == 1) out += bytes();
  assert(code == -2 && out == std::string(32769,'z'));
  nb_proc_drop(id);

  start(u"tree",100);
  assert(next() == 1);
  int pid = std::stoi(bytes());
  assert(pid > 0);
#ifdef _WIN32
  auto h = OpenProcess(SYNCHRONIZE,FALSE,DWORD(pid));
  assert(h && WaitForSingleObject(h,0) == WAIT_TIMEOUT);
#else
  assert(kill(pid,0) == 0);
#endif
  assert(nb_proc_input(id,"",-2));
  assert(next() == 4 && nb_proc_result(id,nullptr) != 0);
#ifdef _WIN32
  assert(WaitForSingleObject(h,3000) == WAIT_OBJECT_0);
  CloseHandle(h);
#elif defined(__linux__)
  // The Linux test executable adopts the orphan so this also works under a non-reaping PID 1.
  int status;
  for (int n=0;n<3000 && waitpid(pid,&status,WNOHANG)==0;++n) std::this_thread::sleep_for(1ms);
  assert(kill(pid,0) != 0 && WIFSIGNALED(status));
#else
  for (int n=0; n<3000 && kill(pid,0)==0; ++n) std::this_thread::sleep_for(1ms);
  assert(kill(pid,0) != 0);
#endif
  nb_proc_drop(id);
  nb_services_close(bus);
  std::puts("PROCESS_ARGV_STREAM_LIMIT_TREE_PASS");
}
}
