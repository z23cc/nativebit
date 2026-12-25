#pragma once
#include "../../platform/common/nb_services.h"
#include <cassert>
#include <cstring>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <set>
#include <thread>
#include <vector>
#ifdef _WIN32
#include <windows.h>
#else
#include <sys/stat.h>
#endif

extern "C" {
int64_t nb_files_create(const char16_t *, const char16_t *, const char16_t *, const char *, int, int, int, int64_t);
void nb_files_pull(int64_t, int64_t, int);
int nb_files_result(int64_t, unsigned char *, int);
void nb_files_drop(int64_t);
}

namespace file_test {
using namespace std::chrono_literals;
namespace fs = std::filesystem;
using S = std::u16string;
using P = fs::path;
struct Request {
  int64_t id;
  Request(S op, P path, P other = {}, std::string data = {}, int cap = 4096, int count = 13, int64_t start = 0)
    : id(nb_files_create(op.c_str(),path.u16string().c_str(),other.u16string().c_str(),data.data(),
                         int(data.size()),cap,count,start)) {}
  ~Request() { nb_files_drop(id); }
  std::string result() {
    int n = nb_files_result(id,nullptr,0);
    assert(n >= 0);
    std::string out(n,'\0');
    assert(nb_files_result(id,reinterpret_cast<unsigned char *>(out.data()),n) == n);
    return out;
  }
  S text() {
    auto data = result();
    S out(data.size()/2,0);
    memcpy(out.data(),data.data(),data.size());
    return out;
  }
  int pull(int64_t bus) {
    nb_files_pull(id,bus,7);
    auto deadline = std::chrono::steady_clock::now() + 5s;
    int code;
    while (!nb_services_take(bus,&code)) {
      assert(std::chrono::steady_clock::now() < deadline);
      std::this_thread::sleep_for(1ms);
    }
    return code;
  }
};
static void verify(const P &root) {
  auto bus = nb_services_new(0);
  assert(bus);
  P p = root/u"notes-\u6587\U0001F30A";
  assert(Request(u"mkdir",root).pull(bus)==0);
  assert(Request(u"mkdir",root).pull(bus)==-3);
  Request watch(u"watch",root);
  assert(watch.pull(bus)==1);
  const std::string data("a\0b\xff",4);
#ifndef _WIN32
  mode_t old_mask = umask(0027);
#endif
  assert(Request(u"write",p,{},data).pull(bus)==0);
#ifndef _WIN32
  umask(old_mask);
  struct stat fresh;
  assert(!stat(p.c_str(),&fresh) && (fresh.st_mode & 0777)==0640);
#endif
  assert(watch.pull(bus)==1);
  assert(Request(u"read",p,{},{},3).pull(bus)==-7);
  Request range(u"range",p,{},{},2,1,1);
  assert(range.pull(bus)==0 && range.result()==data.substr(1,2));
  Request eof(u"range",p,{},{},2,1,1LL<<33);
  assert(eof.pull(bus)==0 && eof.result().empty());
  auto alias = root/"link";
#ifdef _WIN32
  assert(SetFileAttributesW(p.c_str(),FILE_ATTRIBUTE_HIDDEN));
  bool linked = CreateSymbolicLinkW(alias.c_str(),p.c_str(),2) || CreateSymbolicLinkW(alias.c_str(),p.c_str(),0);
  if (!linked) std::puts("FILE_LINK_NO_PRIVILEGE");
#else
  assert(!chmod(p.c_str(),0751));
  fs::create_symlink(p.filename(),alias);
  bool linked = true;
#endif
  assert(Request(u"write",linked ? alias : p,{},"old").pull(bus)==0);
  if (linked) {
    assert(fs::is_symlink(alias));
    assert(Request(u"remove",alias).pull(bus)==0);
    assert(fs::exists(p));
  }
#ifdef _WIN32
  assert((GetFileAttributesW(p.c_str()) & FILE_ATTRIBUTE_HIDDEN) != 0);
  HANDLE locked = CreateFileW(p.c_str(),GENERIC_READ,FILE_SHARE_READ|FILE_SHARE_WRITE,nullptr,OPEN_EXISTING,0,nullptr);
  assert(locked != INVALID_HANDLE_VALUE);
#else
  struct stat info;
  assert(!stat(p.c_str(),&info) && (info.st_mode & 0777)==0751);
#ifdef __linux__
  struct rlimit previous;
  assert(!getrlimit(RLIMIT_FSIZE,&previous));
  auto small=previous;
  small.rlim_cur=1;
  auto handler=signal(SIGXFSZ,SIG_IGN);
  assert(!setrlimit(RLIMIT_FSIZE,&small));
#else
  assert(!chflags(p.c_str(),UF_IMMUTABLE));
#endif
#endif
  // A failed write or commit must leave the original untouched.
  assert(Request(u"write",p,{},"new").pull(bus)<0);
#ifdef _WIN32
  CloseHandle(locked);
#elif defined(__linux__)
  assert(!setrlimit(RLIMIT_FSIZE,&previous));
  signal(SIGXFSZ,handler);
#else
  assert(!chflags(p.c_str(),0));
#endif
  Request read(u"read",p);
  assert(read.pull(bus)==0 && read.result()=="old");
  assert(std::distance(fs::directory_iterator(root),fs::directory_iterator{})==1);
  // The text of a link, also when nothing is there, and never what it points to.
  assert(Request(u"link",p).pull(bus)==-1 && Request(u"link",root).pull(bus)==-1);
  assert(Request(u"link",root/"absent").pull(bus)==-2);
  auto broken = root/"broken";
#ifdef _WIN32
  if (linked) {
    assert(CreateSymbolicLinkW(broken.c_str(),L"..\\gone\\\u6587",2) || CreateSymbolicLinkW(broken.c_str(),L"..\\gone\\\u6587",0));
    Request text(u"link",broken);
    assert(text.pull(bus)==0 && text.text()==u"..\\gone\\\u6587");
    assert(Request(u"remove",broken).pull(bus)==0);
  }
  auto place = root/"place";
  assert(fs::create_directory(place));
  auto absolute = fs::absolute(place).wstring();
  auto line = L"cmd /c mklink /J \"" + fs::absolute(broken).wstring() + L"\" \"" + absolute + L"\" >nul";
  assert(!_wsystem(line.c_str()));
  Request junction(u"link",broken);
  assert(junction.pull(bus)==0 && junction.text()==S(absolute.begin(),absolute.end()));
  assert(Request(u"remove",broken).pull(bus)==0);
  assert(fs::is_directory(place) && Request(u"remove",place).pull(bus)==0);
#else
  fs::create_symlink(u"../gone/\u6587",broken);
  Request text(u"link",broken);
  assert(text.pull(bus)==0 && text.text()==u"../gone/\u6587");
  assert(Request(u"remove",broken).pull(bus)==0);
#endif
  auto copy = root/"copy", target = root/"renamed";
  assert(Request(u"copy",p,copy,{},2).pull(bus)==-7 && !fs::exists(copy));
  assert(Request(u"copy",p,copy).pull(bus)==0);
  assert(Request(u"rename",copy,target).pull(bus)==0);
  assert(Request(u"append",target,{},"!").pull(bus)==0);
  Request metadata(u"info",target);
  assert(metadata.pull(bus)==0 && metadata.text().find(u"f 4 ")==0);
  assert(Request(u"remove",root).pull(bus)==-6);
  auto nested = root/"nested";
  fs::create_directory(nested);
  for (int i=0; i<300; ++i) std::ofstream(nested/std::to_string(i)).put('a');
  Request list(u"list",nested);
  std::set<S> seen;
  int code;
  do {
    code = list.pull(bus);
    assert(code>=0);
    auto names = list.text();
    int n=0;
    for (size_t i=0; i<names.size();) {
      auto end=names.find(u'\0',i);
      assert(names[i]=='f' && seen.insert(names.substr(i,end-i)).second && ++n<=13);
      if (end==S::npos) break;
      i=end+1;
    }
  } while (code);
  assert(seen.size()==300);
  auto deep = nested;
  for (int i=0;i<4;++i) {
    deep /= std::string(85,'a');
    assert(Request(u"mkdir",deep).pull(bus)==0);
  }
  assert(Request(u"write",deep/"item",{},"yes").pull(bus)==0);
  assert(Request(u"remove",deep/"item").pull(bus)==0);
  for (int i=0;i<4;++i) {
    assert(Request(u"remove",deep).pull(bus)==0);
    deep = deep.parent_path();
  }
  nb_files_pull(watch.id,bus,8);
  nb_services_close(bus);
  std::puts("FILES_QUEUE_WATCH_ATOMIC_PASS");
}
}
