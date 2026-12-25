#pragma once
#include "nb_services.h"
#include <atomic>
#include <deque>
#include <filesystem>
#include <fstream>
#include <memory>
#include <string>
#include <cstring>
#include <mutex>
#include <thread>
#include <algorithm>

namespace nbfiles {
namespace fs = std::filesystem;
using Path = fs::path;
using Text = std::u16string;
struct Job;
using Held = std::shared_ptr<Job>;
static Path absolute_path(Text s);
#include "../../packages/nativebit/platform/services/store/folders.h"
static void serial(std::function<void()> task);
static void start_watch(Held job);
static void stop_watch(Held job);
static void replace(const Path &path, const std::string &data);
// The stored text of the link itself, -1 when p is no link.
static int link_target(const Path &p, Text &out);
static void check(bool ok) { if (!ok) throw std::system_error(errno, std::generic_category()); }
static char16_t kind(fs::file_status s) {
  return fs::is_symlink(s) ? 'l' : fs::is_directory(s) ? 'd' : fs::is_regular_file(s) ? 'f' : '?';
}
static int failure(std::error_code e) {
  using E = std::errc;
  if (e == E::no_such_file_or_directory) return -2;
  if (e == E::file_exists) return -3;
  if (e == E::permission_denied || e == E::operation_not_permitted) return -4;
  if (e == E::not_a_directory) return -5;
  if (e == E::directory_not_empty) return -6;
  return -11;
}

struct Job {
  Text op, name, other, text;
  std::string bytes;
  int limit, count;
  int64_t offset, queue = 0;
  int ticket = 0;
  std::atomic<bool> closed{false};
  std::mutex lock;
  Text pending;
  int ready = 0;
  Directory dir;
  Watch watch{};
#ifdef _WIN32
  ~Job() { if (watch) CloseHandle(watch); }
#endif

  // One outstanding notification. Coalesce a slow consumer into a rescan.
  void flush() {
    if (ticket && ready) {
      text.swap(pending);
      nb_services_done(queue, ticket, ready);
      ready = ticket = 0;
    }
  }
  void event(Text paths = {}, int code = 1) {
    std::lock_guard<std::mutex> hold(lock);
    if (ready < 0) return;
    pending = ready ? Text{} : std::move(paths);
    ready = code;
    flush();
  }
  int list(Path p);
  int run() {
    if (op == u"folder") {
      Path p = folder(name, other);
      fs::create_directories(p);
      text = p.u16string();
      return 0;
    }
    auto p = absolute_path(name);
    if (op == u"list") return list(p);
    if (op == u"link") return link_target(p, text);
    if (op == u"read" || op == u"range" || op == u"copy") {
      auto status = fs::status(p);
      if (!fs::is_regular_file(status)) return fs::exists(status) ? -1 : -2;
      std::ifstream file(p, std::ios::binary);
      check(file.is_open());
      file.seekg(offset);
      if (!file) return -1;
      char buf[65536];
      while (!closed) {
        auto room = size_t(limit) - bytes.size();
        file.read(buf, std::streamsize(std::min(room, sizeof buf)));
        bytes.append(buf, size_t(file.gcount()));
        if (file.bad()) return -11;
        if (file.eof()) break;
        if (bytes.size() == size_t(limit)) {
          if (op != u"range" && file.peek() != EOF) return -7;
          break;
        }
      }
      if (op == u"copy" && !closed) {
        replace(absolute_path(other), bytes);
        bytes.clear();
      }
    } else if (op == u"write") replace(p, bytes);
    else if (op == u"append") {
      std::ofstream f(p, std::ios::binary | std::ios::app);
      check(f.is_open());
      f.write(bytes.data(), std::streamsize(bytes.size()));
      f.close();
      check(!f.fail());
    } else if (op == u"mkdir") {
      if (!fs::create_directory(p)) return -3;
    } else if (op == u"remove") {
      if (!fs::remove(p)) return -2;
    } else if (op == u"rename") fs::rename(p, absolute_path(other));
    else if (op == u"info") {
      auto status = fs::symlink_status(p);
      if (!fs::exists(status)) return -2;
      auto k = kind(status);
      auto size = k == 'f' ? fs::file_size(p) : 0;
      auto ms = k == 'l' ? 0 : modified(p);
      text = k + Path(" " + std::to_string(size) + " " + std::to_string(ms)).u16string();
    } else return -10;
    return 0;
  }
};

extern "C" int64_t nb_files_create(const char16_t *op, const char16_t *name, const char16_t *other,
                                   const char *data, int n, int limit, int count, int64_t offset) {
  auto j = std::make_shared<Job>();
  j->op = op; j->name = name; j->other = other;
  j->bytes.assign(data, size_t(n));
  j->limit = limit; j->count = count; j->offset = offset;
  return reinterpret_cast<int64_t>(new Held(j));
}
extern "C" void nb_files_pull(int64_t id, int64_t queue, int ticket) {
  auto j = *reinterpret_cast<Held *>(id);
  nb_services_hold(queue);
  if (j->op == u"watch") {
    std::lock_guard<std::mutex> hold(j->lock);
    bool first = !j->queue;
    j->queue = queue; j->ticket = ticket;
    j->flush();
    if (!first) return;
  }
  serial([=] {
    int code = -9;
    try {
      if (!j->closed && j->op == u"watch") { start_watch(j); return; }
      if (!j->closed) code = j->run();
    } catch (const std::system_error &e) { code = failure(e.code()); }
      catch (...) { code = -11; }
    if (j->op == u"watch") j->event({},code);
    else nb_services_done(queue, ticket, code);
  });
}
extern "C" int nb_files_result(int64_t id, unsigned char *out, int n) {
  auto &j = **reinterpret_cast<Held *>(id);
  bool raw = j.op == u"read" || j.op == u"range";
  size_t size = raw ? j.bytes.size() : j.text.size() * 2;
  if (size > INT32_MAX) return -7;
  if (n && size_t(n) == size) memcpy(out, raw ? (void*)j.bytes.data() : (void*)j.text.data(), size);
  return int(size);
}
extern "C" void nb_files_drop(int64_t id) {
  auto holder = reinterpret_cast<Held *>(id);
  auto j = *holder;
  delete holder;
  j->closed = true;
  if (j->op == u"watch") serial([j] { stop_watch(j); j->event({},-9); });
}
}
