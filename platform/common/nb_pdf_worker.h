// Included by one translation unit per host. Only the worker touches the
// parser. UI handles never join a worker, including one stuck opening a file.
#pragma once
#include "nb_pdf.h"
#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace {
struct Answer {
  std::atomic<int> status{0};
  std::atomic<bool> cancelled{false};
  std::vector<uint8_t> data;
  void number(int32_t n) {
    auto p = reinterpret_cast<const uint8_t *>(&n);
    data.insert(data.end(), p, p + 4);
  }
  void text(const std::string &s) {
    if (s.size() > 16384 || data.size() > 8388608) throw -3;
    number(static_cast<int>(s.size()));
    data.insert(data.end(), s.begin(), s.end());
  }
  void header(int count, int flags) {
    if (count < 1 || count > 10000) throw -3;
    number(count);
    number(flags);
  }
  void size(double w, double h) {
    if (!(w >= 1 && w <= 14400 && h >= 1 && h <= 14400)) throw -3;
    number(int(w * 100));
    number(int(h * 100));
  }
  // 0 is a glyph, negative a URL and positive a one-based page.
  void box(int target, double x, double y, double w, double h, const std::string &s) {
    if (!(x >= 0 && y >= 0 && w > 0 && h > 0 && x + w + y + h < 60000)) return;
    number(target);
    number(int(x * 100));
    number(int(y * 100));
    number(int(w * 100));
    number(int(h * 100));
    text(s);
  }
};
struct Job {
  int page, w, h;
  std::shared_ptr<Answer> answer;
};
struct Queue {
  std::mutex lock;
  std::condition_variable wake;
  std::deque<Job> pending;
  bool closed = false;
};
// The parser's globals go away when the process exits. A worker has to be out of
// the parser by then, or it reads them after their destructors.
struct Exit {
  std::mutex lock;
  std::condition_variable change;
  int busy = 0;
  bool closing = false;
  // Does not return once the process exits.
  void enter() {
    std::unique_lock<std::mutex> held(lock);
    change.wait(held, [&] { return !closing; });
    ++busy;
  }
  void leave() {
    std::lock_guard<std::mutex> held(lock);
    --busy;
    change.notify_all();
  }
};
// Never destroyed, since stopped workers wait on it.
Exit &exiting() {
  static auto state = new Exit;
  return *state;
}
void finish_workers() {
  auto &e = exiting();
  std::unique_lock<std::mutex> held(e.lock);
  e.closing = true;
  // A page takes milliseconds. A stuck file must not keep the app from quitting.
  e.change.wait_for(held, std::chrono::seconds(2), [&] { return !e.busy; });
}
struct Busy {
  Busy() { exiting().enter(); }
  ~Busy() { exiting().leave(); }
};
struct Ticket {
  std::shared_ptr<Answer> answer = std::make_shared<Answer>();
  std::shared_ptr<Queue> owner;
};
template <class Reader>
void work(std::shared_ptr<Queue> queue, std::shared_ptr<Answer> first, std::vector<uint8_t> bytes,
          std::string password) {
  try {
    Busy busy;
    Reader doc;
    doc.open(*first, bytes, password);
    std::fill(password.begin(), password.end(), '\0');
    password.clear();
    first->status = static_cast<int>(first->data.size());
    for (;;) {
      Job job{};
      exiting().leave();
      {
        std::unique_lock<std::mutex> held(queue->lock);
        queue->wake.wait(held, [&] { return queue->closed || !queue->pending.empty(); });
        if (!queue->closed) {
          job = queue->pending.front();
          queue->pending.pop_front();
        }
      }
      exiting().enter();
      if (!job.answer) return;
      auto &a = *job.answer;
      if (a.cancelled) continue;
      try {
        if (job.w) {
          a.data.resize(size_t(job.w) * job.h * 4, 255);
          doc.draw(job.page, job.w, job.h, a.data.data());
        } else {
          a.number(0);
          doc.layer(job.page, a);
        }
        a.status = static_cast<int>(a.data.size());
      } catch (...) {
        a.status = -2;
      }
    }
  } catch (int code) {
    first->status = code;
  } catch (...) {
    first->status = -2;
  }
}
} // namespace

template <class Reader>
static int64_t start_pdf(const uint8_t *data, int32_t n, const uint8_t *secret, int32_t length) {
  if (n < 1 || n > 67108864 || length < 0 || length > 4096) return 0;
  static const bool registered = !std::atexit(finish_workers);
  if (!registered) return 0;
  try {
    auto t = std::make_unique<Ticket>();
    t->owner = std::make_shared<Queue>();
    std::thread(work<Reader>, t->owner, t->answer, std::vector<uint8_t>(data, data + n),
                std::string(reinterpret_cast<const char *>(secret), length))
        .detach();
    return reinterpret_cast<int64_t>(t.release());
  } catch (...) {
    return 0;
  }
}
extern "C" int64_t nb_pdf_request(int64_t id, int32_t page, int32_t w, int32_t h) {
  if (!id || page < 1 || w < 0 || h < 0 || w > 4096 || h > 4096 || w * h > 4194304 || (!w) != (!h))
    return 0;
  try {
    auto q = reinterpret_cast<Ticket *>(id)->owner;
    auto t = std::make_unique<Ticket>();
    std::lock_guard<std::mutex> held(q->lock);
    auto &jobs = q->pending;
    // A stalled parser must not let obsolete zoom requests fill the queue.
    jobs.erase(
        std::remove_if(jobs.begin(), jobs.end(), [](const Job &j) { return j.answer->cancelled.load(); }),
        jobs.end());
    if (jobs.size() >= 256) return 0;
    q->pending.push_back({page - 1, w, h, t->answer});
    q->wake.notify_one();
    return reinterpret_cast<int64_t>(t.release());
  } catch (...) {
    return 0;
  }
}
extern "C" int32_t nb_pdf_poll(int64_t id) {
  return id ? reinterpret_cast<Ticket *>(id)->answer->status.load() : -3;
}
extern "C" void nb_pdf_copy(int64_t id, uint8_t *dst) {
  auto &data = reinterpret_cast<Ticket *>(id)->answer->data;
  memcpy(dst, data.data(), data.size());
}
extern "C" void nb_pdf_drop(int64_t id) {
  std::unique_ptr<Ticket> t(reinterpret_cast<Ticket *>(id));
  if (!t) return;
  t->answer->cancelled = true;
  if (auto q = t->owner) {
    std::lock_guard<std::mutex> held(q->lock);
    q->closed = true;
    for (auto &job : q->pending) job.answer->status = -2;
    q->wake.notify_one();
  }
}
