#pragma once
#include "nb_services.h"
#include <condition_variable>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace nbproc {
using Text = std::u16string;
using Args = std::vector<Text>;
using Guard = std::unique_lock<std::mutex>;

struct Process {
  std::mutex mutex;
  std::condition_variable changed;
  Native os;
  bool closed = false, killed = false, eof = false, running = false;
  int ticket = 0, event = 0, code = 0, failure = 0;
  int64_t bus = 0, remaining;
  std::string input, output;

  void kill() {
    killed = true;
    if (running) os.kill();
    changed.notify_all();
  }
  // One event stays immutable until the consumer asks for the next.
  void dispatch() {
    if (ticket && event) {
      nb_services_done(bus, ticket, event);
      ticket = 0;
    }
  }
  bool offer(Guard &lock, int kind, const char *data = "", size_t n = 0) {
    changed.wait(lock, [&]{ return closed || !event; });
    if (closed) return false;
    auto size = std::min(n, size_t(remaining));
    if (size < n) { failure = -2; kill(); }
    if (n && !size) return false;
    remaining -= int64_t(size);
    output.assign(data, size);
    event = kind;
    dispatch();
    return n == size;
  }
  void read(int stream) {
    char data[65536];
    while (int n = os.read(stream, data, sizeof data)) {
      Guard lock(mutex);
      if (n < 0) { failure = -3; kill(); break; }
      if (!offer(lock, stream, data, size_t(n))) break;
    }
  }
  void write() {
    Guard lock(mutex);
    while (!killed) {
      changed.wait(lock, [&]{ return killed || eof || !input.empty(); });
      if (killed || input.empty()) break;
      lock.unlock();
      bool ok = os.write(input.data(), int(input.size()));
      lock.lock();
      input.clear();
      if (!ok) { eof = true; offer(lock,5); break; }
      if (!eof) offer(lock,3);
    }
    os.close_input();
  }
  void run(Text block, int argc, bool inherit) {
    Args args;
    for (size_t i = 0; i < block.size(); i += args.back().size()+1) args.emplace_back(block.c_str()+i);
    Guard lock(mutex);
    if (closed) return;
    lock.unlock();
    bool started = false;
    try { started = os.start(args, argc, inherit); } catch (...) {}
    lock.lock();
    if (!started) { offer(lock,-1); return; }
    running = true;
    if (killed) kill();
    lock.unlock();
    std::thread out, err, in;
    try {
      out = std::thread([&]{ read(1); });
      err = std::thread([&]{ read(2); });
      in = std::thread([&]{ write(); });
    } catch (...) {
      Guard guard(mutex);
      failure = -3;
      kill();
    }
    os.wait();
    lock.lock();
    kill();
    running = false;
    lock.unlock();
    int status = os.reap();
    for (auto t : {&out,&err,&in}) if (t->joinable()) t->join();
    lock.lock();
    code = status;
    offer(lock, failure ? failure : 4);
  }
};

using Ref = std::shared_ptr<Process>;
extern "C" int nb_proc_absolute(const char16_t *block) {
  // The executable follows the NUL-terminated working directory.
  auto program = block + std::char_traits<char16_t>::length(block) + 1;
#ifdef _WIN32
  return std::filesystem::path(program).is_absolute();
#else
  return *program == u'/';
#endif
}
extern "C" int64_t nb_proc_start(const char16_t *block, int n, int argc, int inherit, int64_t limit) {
  auto p = std::make_shared<Process>();
  p->remaining = limit;
  try {
    std::thread(&Process::run, p, Text(block,size_t(n)), argc, inherit != 0).detach();
  } catch (...) { return 0; }
  return reinterpret_cast<int64_t>(new Ref(p));
}
extern "C" void nb_proc_next(int64_t id, int64_t bus, int ticket) {
  auto p = reinterpret_cast<Ref*>(id);
  Guard lock((*p)->mutex);
  nb_services_hold(bus);
  if ((*p)->bus) (*p)->event = 0;
  (*p)->bus = bus;
  (*p)->ticket = ticket;
  (*p)->dispatch();
  (*p)->changed.notify_all();
}
extern "C" int nb_proc_result(int64_t id, char *dst) {
  auto p = reinterpret_cast<Ref*>(id);
  Guard lock((*p)->mutex);
  if ((*p)->event == 4) return (*p)->code;
  auto &bytes = (*p)->output;
  memcpy(dst, bytes.data(), bytes.size());
  return int(bytes.size());
}
extern "C" int nb_proc_input(int64_t id, const char *bytes, int n) {
  auto &job = **reinterpret_cast<Ref*>(id);
  Guard lock(job.mutex);
  if (n == -2) { job.kill(); return 1; }
  if (job.eof || job.killed) return 0;
  if (n == -1) job.eof = true;
  else if (n <= 0 || n > 65536 || !job.input.empty()) return 0;
  else job.input.assign(bytes, size_t(n));
  job.changed.notify_all();
  return 1;
}
extern "C" void nb_proc_drop(int64_t id) {
  auto handle = reinterpret_cast<Ref*>(id);
  auto p = *handle;
  delete handle;
  Guard lock(p->mutex);
  p->closed = true;
  p->kill();
  if (p->ticket) nb_services_done(p->bus,p->ticket,-4);
}
}
