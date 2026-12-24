#pragma once
#include "nb_services.h"
#include <cstring>
#include <memory>
#include <set>
#include <string>
#include <thread>

namespace nb_families {
struct List {
  std::string data;
  void add(const std::string &name, const std::string &label) {
    if (name.empty() || name.find_first_of("\r\n\t") != std::string::npos ||
        label.find_first_of("\r\n\t") != std::string::npos) return;
    data += name + "\t" + (label.empty() ? name : label) + "\n";
  }
};
static void enumerate(List &);
static void observe(bool start);

// Only the UI thread owns tickets. A worker retains the payload and queue
// until it posts the completion, even if the subscribing scope has gone.
struct Watch {
  int64_t queue;
  int ticket = 0;
  bool dirty = true;
  std::shared_ptr<List> list;
  void refresh() {
    dirty = !ticket;
    if (dirty) return;
    int t = ticket;
    ticket = 0;
    try {
      list = std::make_shared<List>();
      std::thread([out=list, q=queue, t] {
        try { enumerate(*out); } catch (...) { out->data.clear(); }
        nb_services_done(q, t, 0);
      }).detach();
    } catch (...) { list.reset(); nb_services_done(queue, t, 0); }
  }
};
static std::set<Watch *> watches;
static void changed() { for (auto w : watches) w->refresh(); }
}

extern "C" int64_t nb_families_new(int64_t q) {
  using namespace nb_families;
  try {
    auto w = std::make_unique<Watch>();
    w->queue = q;
    if (watches.empty()) observe(true);
    watches.insert(w.get());
    return reinterpret_cast<int64_t>(w.release());
  } catch (...) { return 0; }
}
extern "C" int nb_families_read(int64_t h, uint8_t *out, int cap) {
  auto &list = reinterpret_cast<nb_families::Watch *>(h)->list;
  if (!list || list->data.size() > 16777216) return 0;
  int n = static_cast<int>(list->data.size());
  if (cap >= n && n) std::memcpy(out, list->data.data(), list->data.size());
  return n;
}
extern "C" void nb_families_arm(int64_t h, int t) {
  using namespace nb_families;
  auto *w = reinterpret_cast<Watch *>(h);
  if (t) {
    nb_services_hold(w->queue);
    w->ticket = t;
    if (w->dirty) w->refresh();
  } else {
    watches.erase(w);
    if (watches.empty()) observe(false);
    if (w->ticket) nb_services_done(w->queue, w->ticket, 0);
    delete w;
  }
}
