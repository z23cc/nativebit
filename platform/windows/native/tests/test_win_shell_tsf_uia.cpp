// Headless Lane B test: 64-bit focus barriers over dual logical windows, VK mapping, Retry
// geometry proof (TSF + UIA, negative origin, 150% DPI), UIA provider / NBAX validation /
// stale wrappers / action enqueue / 30 s hysteresis, the silent 0-tick pump, file drops, and
// event routing and lifecycle for physical peer windows.
// Links nb_win_{ledger,window,tsf,uia}.cpp + test_stubs_lane_b.cpp.

#ifndef _CRT_SECURE_NO_WARNINGS
#define _CRT_SECURE_NO_WARNINGS
#endif
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif

#include "../../../common/nb_ax_test_packet.h"
#include "../../../common/nb_text_ranges.h"
#include "../nb_win_internal.h"

#include <ole2.h>
#include <shlobj.h>
#include <shldisp.h>
#include <shlwapi.h>
#include <wrl/implements.h>
#include "../../../common/nb_promises.h"
#include <uiautomation.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <string>
#include <string_view>
#include <thread>
#include <vector>

int nb_win_test_drag(decltype(&DoDragDrop));
IDropTarget *nb_win_test_file_target(int64_t);
extern "C" int64_t nb_win_begin_export(int64_t,const uint16_t *,int,int64_t,decltype(&DoDragDrop));
IRawElementProviderFragmentRoot *nb_win_uia_test_root(NbWinWindowContext *win);
extern "C" int32_t nb_host_window_ax_text_v1(int64_t,uint32_t,uint64_t,const uint16_t *,int,int,int,
    const uint8_t *,const int32_t *,int,const int32_t *,int,int);
void nb_win_uia_test_status_log(NbWinWindowContext *, std::vector<uint64_t> *);
int32_t nb_win_uia_test_notification_count(NbWinWindowContext *win);
void nb_win_uia_on_live_sizing_end(NbWinWindowContext *win);

namespace {

const HRESULT kElementNotAvailable = static_cast<HRESULT>(0x80040201UL);
int g_checks = 0;

void check(bool cond, const char *what, int line) {
  g_checks += 1;
  if (!cond) {
    std::fprintf(stderr, "FAIL (line %d): %s\n", line, what);
    std::fflush(stderr);
    std::exit(1);
  }
}
#define CHECK(c) check((c), #c, __LINE__)

// Another process, such as the clipboard history, may hold the clipboard for a moment. This only
// sleeps: a message pumped here could run the expiry of the copy under test.
bool open_clipboard(HWND owner) {
  for (int i = 0; i < 100; i++) {
    if (OpenClipboard(owner)) return true;
    Sleep(5);
  }
  return false;
}

uint16_t rd16(const uint8_t *p) { return static_cast<uint16_t>(p[0] | (p[1] << 8)); }
uint32_t rd32(const uint8_t *p) {
  return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) |
         (static_cast<uint32_t>(p[2]) << 16) | (static_cast<uint32_t>(p[3]) << 24);
}
uint64_t rd64(const uint8_t *p) { return static_cast<uint64_t>(rd32(p)) | (static_cast<uint64_t>(rd32(p + 4)) << 32); }

struct Rec {
  uint16_t kind = 0;
  uint32_t window_id = 0;
  // key
  uint32_t keycode = 0;
  uint16_t mods = 0;
  uint8_t phase = 0, button = 0;
  uint8_t flags = 0;
  std::u16string unmod;
  uint16_t interp_count = 0;
  uint32_t session = 0;
  uint64_t edit_seq = 0;
  uint32_t selector = 0;
  std::vector<uint16_t> interp_tags;
  std::u16string insert_text;
  // signal
  uint32_t skind = 0;
  uint32_t arg0 = 0;
};

std::vector<Rec> decode(const std::vector<uint8_t> &b) {
  std::vector<Rec> out;
  size_t off = 0;
  while (off + 16 <= b.size()) {
    const uint8_t *p = b.data() + off;
    Rec r;
    r.kind = rd16(p);
    const uint16_t len = rd16(p + 2);
    r.window_id = rd32(p + 4);
    if (r.kind == 1) { r.phase = p[20]; r.button = p[21]; }
    if (r.kind == 3) {
      r.keycode = rd32(p + 16);
      r.mods = rd16(p + 20);
      r.phase = p[22];
      r.flags = p[23];
      const uint16_t ulen = rd16(p + 24);
      r.interp_count = rd16(p + 26);
      r.session = rd32(p + 28);
      r.edit_seq = rd64(p + 32);
      for (uint16_t i = 0; i < ulen; i++) r.unmod.push_back(static_cast<char16_t>(rd16(p + 40 + 2 * i)));
      size_t q = 40 + ((static_cast<size_t>(ulen) * 2 + 3) & ~static_cast<size_t>(3));
      for (uint16_t i = 0; i < r.interp_count; i++) {
        const uint16_t tag = rd16(p + q);
        const uint16_t sub = rd16(p + q + 2);
        r.interp_tags.push_back(tag);
        if (tag == 1) r.selector = rd32(p + q + 4);
        if (tag == 0) {
          const uint16_t n = rd16(p + q + 12);
          for (uint16_t k = 0; k < n; k++) r.insert_text.push_back(static_cast<char16_t>(rd16(p + q + 16 + 2 * k)));
        }
        q += sub;
      }
    } else if (r.kind == 4) {
      r.skind = rd32(p + 16);
      r.arg0 = rd32(p + 20);
    }
    out.push_back(r);
    off += len;
  }
  return out;
}

struct Polled {
  NbDispatchEntry e;
  std::vector<Rec> recs;
};

std::vector<Polled> poll_all(int64_t app, int32_t wait_ms = 0) {
  std::vector<Polled> out;
  NbDispatchEntry entries[64];
  const int32_t n = nb_host_poll_dispatch(app, wait_ms, entries, 64);
  for (int32_t i = 0; i < n; i++) {
    Polled p;
    p.e = entries[i];
    if (entries[i].channel == NB_DISPATCH_CHAN_EVENT_RING) {
      std::vector<uint8_t> buf(65536);
      int32_t need = 0;
      const int32_t got =
          nb_host_take_event_group(app, entries[i].payload_handle, buf.data(), static_cast<int32_t>(buf.size()), &need);
      CHECK(got > 0);
      buf.resize(static_cast<size_t>(got));
      p.recs = decode(buf);
    }
    out.push_back(p);
  }
  return out;
}

void drain(int64_t app) {
  for (int i = 0; i < 16; i++) {
    std::vector<Polled> v = poll_all(app);
    for (const Polled &p : v) {
      if (p.e.barrier_serial != 0) nb_host_ack_barrier(app, p.e.barrier_serial);
      if (p.e.channel == NB_DISPATCH_CHAN_AX_ACTION) {
        uint32_t meta[3];
        uint64_t pk = 0;
        uint8_t buf[256];
        int32_t n = 0;
        (void)nb_host_take_ax_action(app, p.e.payload_handle, meta, &pk, buf, 256, &n);
      }
    }
    if (v.empty()) return;
  }
}

uint32_t win_id(int64_t w) { return nb_host_window_id(w); }
NbWinWindowContext *ctx(int64_t w) { return reinterpret_cast<NbWinWindowContext *>(static_cast<uintptr_t>(w)); }

int32_t submit(int64_t w) {
  static const uint8_t dummy[64] = {};
  return nb_host_window_submit_ext(w, dummy, 64, nullptr, 0);
}

// --- NBAX builder ------------------------------------------------------------------------------
struct AxNodeSpec {
  uint64_t pk;
  int32_t parent;
  uint32_t role;
  float x, y, w, h;
  uint32_t flags;
  std::u16string label;
  std::u16string value;  // inline when vmode == 1
  uint32_t vmode;
  uint32_t total_cu;  // for unchanged / external
  int32_t row_index = 0;
  int32_t row_count = 0;
};

std::vector<uint8_t> build_ax(
    uint32_t rev, int32_t focused_idx, const std::vector<AxNodeSpec> &nodes, uint16_t version = NB_AX_VERSION_V7) {
  std::vector<uint8_t> pool;
  std::vector<NbAxNodeRecord> recs;
  for (const AxNodeSpec &n : nodes) {
    NbAxNodeRecord r{};
    r.packed_id = n.pk;
    r.parent_idx = n.parent;
    r.role = n.role;
    r.x = n.x;
    r.y = n.y;
    r.w = n.w;
    r.h = n.h;
    r.flags = n.flags | (n.vmode << 4);
    r.row_index = n.row_index;
    r.row_count = n.row_count;
    r.label_off = static_cast<uint32_t>(pool.size());
    r.label_cu = static_cast<uint32_t>(n.label.size());
    for (char16_t c : n.label) {
      pool.push_back(static_cast<uint8_t>(c & 0xFF));
      pool.push_back(static_cast<uint8_t>(c >> 8));
    }
    if (n.vmode == 1) {
      r.value_off = static_cast<uint32_t>(pool.size());
      r.value_cu = static_cast<uint32_t>(n.value.size());
      r.value_total_cu = r.value_cu;
      for (char16_t c : n.value) {
        pool.push_back(static_cast<uint8_t>(c & 0xFF));
        pool.push_back(static_cast<uint8_t>(c >> 8));
      }
    } else if (n.vmode >= 2) {
      r.value_total_cu = n.total_cu;
    }
    recs.push_back(r);
  }
  uint32_t pool_off = 32U + 72U * static_cast<uint32_t>(recs.size());
  for (const auto &r : recs) pool_off += nb_ax_extension_size(r.role);
  NbAxHeader h{};
  h.magic = NB_AX_MAGIC;
  h.version = version;
  h.hdr_bytes = NB_AX_HEADER_BYTES;
  h.focused_idx = focused_idx;
  h.node_count = static_cast<uint32_t>(recs.size());
  h.str_pool_off = pool_off;
  h.total_bytes = pool_off + static_cast<uint32_t>(pool.size());
  h.rev_flags = rev;
  std::vector<uint8_t> out(h.total_bytes);
  std::memcpy(out.data(), &h, sizeof(h));
  if (!recs.empty()) std::memcpy(out.data() + 32, recs.data(), recs.size() * sizeof(NbAxNodeRecord));
  if (!pool.empty()) std::memcpy(out.data() + pool_off, pool.data(), pool.size());
  return out;
}

int32_t publish(int64_t w, const std::vector<uint8_t> &b) {
  return nb_host_window_publish_ax_snapshot(w, b.data(), static_cast<int32_t>(b.size()));
}

// --- (1) dual logical windows + 64-bit focus barrier ---------------------------------------
void test_focus_barrier(int64_t app) {
  const int64_t w1 = nb_win_test_create_logical_window(app, 400, 300, 1.0f);
  const int64_t w2 = nb_win_test_create_logical_window(app, 400, 300, 1.0f);
  CHECK(w1 != 0 && w2 != 0 && win_id(w1) != win_id(w2));
  drain(app);
  const char16_t a = u'a';
  const char16_t b = u'b';
  CHECK(nb_win_test_enqueue_key(app, win_id(w1), 'A', 0, 0, 0, reinterpret_cast<const uint16_t *>(&a), 1) == 1);
  const uint64_t barrier = nb_win_test_enqueue_focus_barrier(app, win_id(w1), win_id(w2));
  CHECK(barrier != 0);
  CHECK(nb_win_test_enqueue_key(app, win_id(w2), 'B', 0, 0, 0, reinterpret_cast<const uint16_t *>(&b), 1) == 1);
  std::vector<Polled> v = poll_all(app);
  CHECK(v.size() == 3);
  CHECK(v[0].recs.size() == 1 && v[0].recs[0].kind == 3 && v[0].recs[0].keycode == 0x00U);
  CHECK(v[0].recs[0].window_id == win_id(w1) && v[0].e.barrier_serial == 0);
  CHECK(v[1].recs[0].kind == 4 && v[1].recs[0].skind == 5 && v[1].recs[0].arg0 == 0);
  CHECK(v[2].recs[0].kind == 4 && v[2].recs[0].skind == 5 && v[2].recs[0].arg0 == 1);
  CHECK(v[2].e.barrier_serial == barrier && v[2].e.window_id == win_id(w2));
  // K2 stays blocked while the barrier is outstanding.
  CHECK(nb_win_ledger_has_pending_barrier(ctx(w1)->app));
  CHECK(poll_all(app).empty());
  nb_host_ack_barrier(app, barrier);
  v = poll_all(app);
  CHECK(v.size() == 1 && v[0].recs[0].keycode == 0x0BU && v[0].recs[0].window_id == win_id(w2));

  // Retire (exact) path + Tab keydown arms its own barrier.
  const uint64_t barrier2 = nb_win_test_enqueue_focus_barrier(app, win_id(w2), win_id(w1));
  CHECK(barrier2 > barrier);
  CHECK(nb_win_test_enqueue_key(app, win_id(w1), VK_TAB, 0, 0, 0, nullptr, 0) == 1);
  v = poll_all(app);
  CHECK(v.size() == 2 && v[1].e.barrier_serial == barrier2);
  nb_host_retire_barrier(app, barrier2);
  v = poll_all(app);
  CHECK(v.size() == 1 && v[0].recs[0].keycode == NB_VK_TAB && v[0].e.barrier_serial > barrier2);
  nb_host_ack_barrier(app, v[0].e.barrier_serial);
  CHECK(!nb_win_ledger_has_pending_barrier(ctx(w1)->app));

  // Destroying a window drops its undrained payloads and only its own barriers.
  CHECK(nb_win_test_enqueue_key(app, win_id(w2), 'B', 0, 0, 0, nullptr, 0) == 1);
  nb_host_window_destroy(w2);
  CHECK(poll_all(app).empty());
  nb_host_window_destroy(w1);
}

// --- (2) VK mapping + Ctrl+C vs Win+C --------------------------------------------------------
void test_vk_mapping(int64_t app) {
  CHECK(nb_win_translate_vk(VK_RETURN, 0) == NB_VK_RETURN);
  CHECK(nb_win_translate_vk(VK_RETURN, 1) == NB_VK_KEYPAD_ENTER);
  CHECK(nb_win_translate_vk(VK_DELETE, 1) == NB_VK_FORWARD_DELETE);
  CHECK(nb_win_translate_vk(VK_BACK, 0) == NB_VK_BACKSPACE);
  CHECK(nb_win_translate_vk(VK_LEFT, 1) == NB_VK_LEFT && nb_win_translate_vk(VK_RIGHT, 1) == NB_VK_RIGHT);
  CHECK(nb_win_translate_vk(VK_UP, 1) == NB_VK_UP && nb_win_translate_vk(VK_DOWN, 1) == NB_VK_DOWN);
  CHECK(nb_win_translate_vk(VK_HOME, 1) == NB_VK_HOME && nb_win_translate_vk(VK_END, 1) == NB_VK_END);
  CHECK(nb_win_translate_vk(VK_PRIOR, 1) == NB_VK_PAGE_UP && nb_win_translate_vk(VK_NEXT, 1) == NB_VK_PAGE_DOWN);
  CHECK(nb_win_translate_vk(VK_F1, 0) == NB_VK_F1 && nb_win_translate_vk(VK_F12, 0) == NB_VK_F12);
  CHECK(nb_win_translate_vk(VK_F5, 0) == NB_VK_F5 && nb_win_translate_vk(VK_F10, 0) == NB_VK_F10);
  CHECK(nb_win_translate_vk(VK_ESCAPE, 0) == NB_VK_ESCAPE && nb_win_translate_vk(VK_SPACE, 0) == NB_VK_SPACE);
  CHECK(nb_win_translate_vk('A', 0) == 0x00U && nb_win_translate_vk('C', 0) == 0x08U);
  CHECK(nb_win_translate_vk('Z', 0) == 0x06U && nb_win_translate_vk('Q', 0) == 0x0CU);
  CHECK(nb_win_translate_vk('0', 0) == 0x1DU && nb_win_translate_vk('9', 0) == 0x19U);
  CHECK(nb_win_translate_vk(VK_LWIN, 1) == 0x37U && nb_win_translate_vk(VK_RWIN, 1) == 0x36U);
  CHECK((nb_win_translate_vk(VK_F24, 0) & 0x80000000U) != 0U);

  const int64_t w = nb_win_test_create_logical_window(app, 400, 300, 1.0f);
  drain(app);
  const char16_t c = u'c';
  CHECK(nb_win_test_enqueue_key(app, win_id(w), 'C', 0, NB_MOD_CTRL, 0, reinterpret_cast<const uint16_t *>(&c), 1));
  CHECK(nb_win_test_enqueue_key(app, win_id(w), 'C', 0, NB_MOD_META, 0, reinterpret_cast<const uint16_t *>(&c), 1));
  std::vector<Polled> v = poll_all(app);
  CHECK(v.size() == 2);
  const Rec &ctrl_c = v[0].recs[0];
  const Rec &win_c = v[1].recs[0];
  CHECK(ctrl_c.keycode == 0x08U && ctrl_c.mods == NB_MOD_CTRL && ctrl_c.unmod == u"c" && ctrl_c.interp_count == 0);
  CHECK(win_c.keycode == 0x08U && win_c.mods == NB_MOD_META && win_c.unmod == u"c" && win_c.interp_count == 0);

  // With an active IME session plain text becomes an InsertText interp (edit_seq advances);
  // Ctrl chords never carry text.
  const uint16_t hello[5] = {'h', 'e', 'l', 'l', 'o'};
  nb_host_window_sync_ime_model(w, 1, 3, 0, hello, 5, 5, 0, -1, 0);
  const char16_t x = u'x';
  CHECK(nb_win_test_enqueue_key(app, win_id(w), 'X', 0, 0, 0, reinterpret_cast<const uint16_t *>(&x), 1));
  CHECK(nb_win_test_enqueue_key(app, win_id(w), 'C', 0, NB_MOD_CTRL, 0, reinterpret_cast<const uint16_t *>(&c), 1));
  CHECK(nb_win_test_enqueue_key(app, win_id(w), VK_LEFT, 1, NB_MOD_SHIFT, 0, nullptr, 0));
  v = poll_all(app);
  CHECK(v.size() == 3);
  CHECK(v[0].recs[0].session == 3 && v[0].recs[0].edit_seq == 1 && v[0].recs[0].interp_count == 1);
  CHECK(v[0].recs[0].interp_tags[0] == 0 && v[0].recs[0].insert_text == u"x");
  CHECK(v[1].recs[0].interp_count == 0);
  CHECK(v[2].recs[0].interp_count == 1 && v[2].recs[0].interp_tags[0] == 1);
  CHECK(v[2].recs[0].selector == 13);
  for (int vk : {VK_LEFT, VK_RIGHT}) {
    CHECK(nb_win_test_enqueue_key(app, win_id(w), vk, 0, NB_MOD_CTRL | NB_MOD_SHIFT, 0, nullptr, 0));
    v = poll_all(app);
    CHECK(v.size() == 1 && v[0].recs[0].selector == (vk == VK_LEFT ? 20U : 21U));
  }
  CHECK(nb_host_window_ime_edit_seq(w) == 1);
  nb_host_window_destroy(w);
}

// The input method's text is sent as the part that differs, which has to be text by itself.
void test_shared_ends() {
  const auto shared = [](std::u16string_view from, std::u16string_view to, int32_t head, int32_t tail) {
    const NbSharedEnds ends = nb_win_shared_ends(
        std::vector<uint16_t>(from.begin(), from.end()), std::vector<uint16_t>(to.begin(), to.end()));
    CHECK(ends.head == head && ends.tail == tail);
  };
  shared(u"", u"", 0, 0);
  shared(u"abc", u"abc", 3, 0);
  shared(u"abc", u"axc", 1, 1);
  shared(u"aa", u"aaa", 2, 0);
  // The first unit is the same in both.
  shared(u"a\U0001F600b", u"a\U0001F601b", 1, 1);
  // The second one is.
  shared(u"a\U0001F600b", u"a\U00020200b", 1, 1);
  shared(u"\U0001F600\U0001F601", u"\U0001F601", 0, 2);
  shared(u"\U0001F600", u"\U0001F600\U0001F600", 2, 0);
  shared(u"\U0001F600", u"\U0001F600", 2, 0);
}

// --- (3) Retry geometry proof ------------------------------------------------------------------
void test_retry_geometry(int64_t app) {
  const int64_t w = nb_win_test_create_logical_window(app, 800, 600, 1.0f);
  CHECK(nb_win_test_window_set_origin_px(w, 100, 200, 1.0f) == 1);
  const uint16_t text[5] = {'h', 'e', 'l', 'l', 'o'};
  nb_host_window_sync_ime_model(w, 1, 7, 0, text, 5, 5, 0, -1, 0);
  CHECK(submit(w) == NB_SUBMIT_ACCEPTED);
  nb_host_window_sync_ime_geometry(w, 7, 5, 10.0f, 20.0f, 2.0f, 16.0f, 1);
  const std::vector<AxNodeSpec> n1 = {{0x1001, -1, 2, 10, 20, 50, 30, 1 | 4, u"OK", u"", 0, 0}};
  CHECK(publish(w, build_ax(1, -1, n1)) == 1);
  int32_t r[4];
  uint32_t sess = 0;
  uint64_t seq = 0;
  uint32_t rev = 0;
  CHECK(nb_win_test_query_tsf_caret_screen_rect(w, r, &sess, &seq) == 1);
  CHECK(r[0] == 110 && r[1] == 220 && r[2] == 112 && r[3] == 236 && sess == 7);
  CHECK(nb_win_test_query_uia_node_screen_rect(w, 0x1001, r, &rev) == 1);
  CHECK(r[0] == 110 && r[1] == 220 && r[2] == 160 && r[3] == 250 && rev == 1);

  // Monitor hop to a 150% secondary monitor with a NEGATIVE origin; the next frame Retries.
  CHECK(nb_win_test_window_set_origin_px(w, -1920, -300, 1.5f) == 1);
  CHECK(nb_win_test_window_set_next_submit_retry(w, 1) == 1);
  CHECK(submit(w) == NB_SUBMIT_RETRY);
  nb_host_window_sync_ime_geometry(w, 7, 5, 40.0f, 50.0f, 2.0f, 16.0f, 1);
  const std::vector<AxNodeSpec> n2 = {{0x1001, -1, 2, 40, 50, 50, 30, 1 | 4, u"OK", u"", 0, 0}};
  CHECK(publish(w, build_ax(2, -1, n2)) == 1);
  // TSF GetTextExt and UIA BoundingRectangle BOTH still report the old Accepted frame.
  CHECK(nb_win_test_query_tsf_caret_screen_rect(w, r, &sess, &seq) == 1);
  CHECK(r[0] == 110 && r[1] == 220 && r[2] == 112 && r[3] == 236);
  CHECK(nb_win_test_query_uia_node_screen_rect(w, 0x1001, r, &rev) == 1);
  CHECK(r[0] == 110 && r[1] == 220 && r[2] == 160 && r[3] == 250 && rev == 1);
  // The next Accepted frame switches both atomically to the new monitor geometry.
  CHECK(submit(w) == NB_SUBMIT_ACCEPTED);
  CHECK(nb_win_test_query_tsf_caret_screen_rect(w, r, &sess, &seq) == 1);
  CHECK(r[0] == -1860 && r[1] == -225 && r[2] == -1857 && r[3] == -201);
  // The next press moves the caret inside the same session and accepted frame.
  nb_host_window_sync_ime_geometry(w, 7, 0, 4.0f, 6.0f, 2.0f, 16.0f, 1);
  CHECK(nb_win_test_query_tsf_caret_screen_rect(w, r, &sess, &seq) == 1);
  CHECK(sess == 7 && r[0] == -1914 && r[1] == -291);
  nb_host_window_sync_ime_geometry(w, 6, 0, 40.0f, 50.0f, 2.0f, 16.0f, 1);
  CHECK(nb_win_test_query_tsf_caret_screen_rect(w, r, &sess, &seq) == 1);
  CHECK(sess == 7 && r[0] == -1914 && r[1] == -291);
  CHECK(nb_win_test_query_uia_node_screen_rect(w, 0x1001, r, &rev) == 1);
  CHECK(r[0] == -1860 && r[1] == -225 && r[2] == -1785 && r[3] == -180 && rev == 2);
  drain(app);
  nb_host_window_destroy(w);
}

// --- (4) UIA provider / NBAX validation / stale wrappers / actions / hysteresis -----------------
void check_uia_packed_id(IUnknown *provider, uint64_t expected);

void test_uia(int64_t app) {
  const int64_t w = nb_win_test_create_logical_window(app, 800, 600, 1.0f);
  CHECK(submit(w) == NB_SUBMIT_ACCEPTED);
  CHECK(nb_host_window_ax_is_active(w) == 0);
  const std::vector<AxNodeSpec> good = {
      {0x10, -1, 1, 0, 0, 800, 600, 1, u"root", u"", 0, 0},
      {0x11, 0, 2, 10, 10, 80, 24, 1 | 4, u"Save", u"", 0, 0},
      {0x12, 0, 3, 10, 40, 200, 24, 1 | 2 | 8, u"Name", u"abc", 1, 0},
  };
  // Strict validator rejections (nothing is mutated).
  std::vector<uint8_t> bad = build_ax(1, 2, good);
  bad[0] ^= 0xFF;
  CHECK(publish(w, bad) == 0);
  std::vector<AxNodeSpec> dup = good;
  dup[2].pk = 0x11;
  CHECK(publish(w, build_ax(1, 2, dup)) == 0);
  std::vector<AxNodeSpec> parent = good;
  parent[1].parent = 1;
  CHECK(publish(w, build_ax(1, 2, parent)) == 0);
  std::vector<AxNodeSpec> role = good;
  role[1].role = NB_AX_ROLE_MAX_V7 + 1;
  CHECK(publish(w, build_ax(1, 2, role)) == 0);
  CHECK(publish(w, build_ax(1, -1, good)) == 0);  // focused flag without focused_idx
  CHECK(publish(w, build_ax(1, 1, good)) == 0);   // focused_idx parity mismatch
  std::vector<AxNodeSpec> unch = good;
  unch[2].vmode = 2;
  unch[2].total_cu = 3;
  CHECK(publish(w, build_ax(1, 2, unch)) == 0);  // unchanged without baseline
  CHECK(publish(w, build_ax(1, 2, good)) == 1);
  CHECK(publish(w, build_ax(1, 2, good)) == 0);  // duplicate / stale revision
  CHECK(publish(w, build_ax(2, 2, unch)) == 1);  // unchanged against committed baseline
  // External (chunked) value staging.
  const uint16_t big[4] = {'w', 'x', 'y', 'z'};
  CHECK(nb_host_window_ax_stage_value_chunk(w, 3, 0x12, 0, big, 2, 4) == 1);
  CHECK(nb_host_window_ax_stage_value_chunk(w, 3, 0x12, 3, big + 2, 1, 4) == 0);  // gap
  CHECK(nb_host_window_ax_stage_value_chunk(w, 3, 0x12, 2, big + 2, 2, 4) == 1);
  std::vector<AxNodeSpec> ext = good;
  ext[2].vmode = 3;
  ext[2].total_cu = 4;
  ext.push_back({0x13,1,2,0,0,0,0,5 | NB_AX_NODE_NAMED,u"Pin",u"",0,0});
  CHECK(publish(w, build_ax(3, 2, ext)) == 1);

  IRawElementProviderFragmentRoot *root = nb_win_uia_test_root(ctx(w));
  CHECK(root != nullptr);
  IRawElementProviderFragment *focus = nullptr;
  CHECK(SUCCEEDED(root->GetFocus(&focus)) && focus != nullptr);
  CHECK(nb_host_window_ax_is_active(w) == 1);
  IValueProvider *value = nullptr;
  CHECK(SUCCEEDED(focus->QueryInterface(__uuidof(IValueProvider), reinterpret_cast<void **>(&value))));
  BSTR bs = nullptr;
  CHECK(SUCCEEDED(value->get_Value(&bs)) && bs != nullptr && std::wstring(bs) == L"wxyz");
  SysFreeString(bs);
  UiaRect rc{};
  CHECK(SUCCEEDED(focus->get_BoundingRectangle(&rc)) && rc.left == 10.0 && rc.top == 40.0 && rc.width == 200.0);
  // Navigate root -> first root node -> first child (the Save button) and Invoke it.
  IRawElementProviderFragment *frag = nullptr;
  IRawElementProviderFragment *top = nullptr;
  CHECK(SUCCEEDED(root->QueryInterface(__uuidof(IRawElementProviderFragment), reinterpret_cast<void **>(&frag))));
  CHECK(SUCCEEDED(frag->Navigate(NavigateDirection_FirstChild, &top)) && top != nullptr);
  IRawElementProviderFragment *button = nullptr;
  CHECK(SUCCEEDED(top->Navigate(NavigateDirection_FirstChild, &button)) && button != nullptr);
  IInvokeProvider *invoke = nullptr;
  CHECK(SUCCEEDED(button->QueryInterface(__uuidof(IInvokeProvider), reinterpret_cast<void **>(&invoke))));
  SAFEARRAY *rid = nullptr;
  CHECK(SUCCEEDED(button->GetRuntimeId(&rid)) && rid != nullptr);
  SafeArrayDestroy(rid);
  IRawElementProviderFragment *hit = nullptr;
  CHECK(root->ElementProviderFromPoint(20, 20, &hit) == S_OK && hit);
  check_uia_packed_id(hit, 0x11);
  hit->Release();
  IRawElementProviderFragment *pin = nullptr;
  CHECK(button->Navigate(NavigateDirection_FirstChild, &pin)==S_OK && pin);
  IInvokeProvider *pin_action = nullptr;
  CHECK(pin->QueryInterface(__uuidof(IInvokeProvider), reinterpret_cast<void **>(&pin_action))==S_OK);
  CHECK(pin_action->Invoke()==S_OK);
  auto events = poll_all(app);
  CHECK(events.size()==1);
  uint32_t detail[3]{};
  uint64_t target = 0;
  int32_t pin_bytes = 0;
  uint8_t empty[1]{};
  CHECK(nb_host_take_ax_action(app,events[0].e.payload_handle,detail,&target,empty,1,&pin_bytes)==1);
  CHECK(target==0x13 && detail[0]==NB_AX_ACTION_PRESS);
  nb_host_ack_barrier(app,events[0].e.barrier_serial);
  CHECK(SUCCEEDED(invoke->Invoke()));
  CHECK(SUCCEEDED(value->SetValue(L"hi")));
  std::vector<Polled> v = poll_all(app);
  CHECK(v.size() == 2);
  CHECK(v[0].e.channel == NB_DISPATCH_CHAN_AX_ACTION && v[0].e.barrier_serial != 0);
  uint32_t meta[3];
  uint64_t pk = 0;
  uint8_t buf[64];
  int32_t nbytes = 0;
  CHECK(nb_host_take_ax_action(app, v[0].e.payload_handle, meta, &pk, buf, 64, &nbytes) == 1);
  CHECK(meta[0] == NB_AX_ACTION_PRESS && pk == 0x11 && meta[1] == win_id(w) && meta[2] == 3);
  CHECK(nb_host_take_ax_action(app, v[1].e.payload_handle, meta, &pk, buf, 1, &nbytes) == NB_POLL_BUFFER_TOO_SMALL);
  CHECK(nb_host_take_ax_action(app, v[1].e.payload_handle, meta, &pk, buf, 64, &nbytes) == 1);
  CHECK(meta[0] == NB_AX_ACTION_SET_VALUE && pk == 0x12 && nbytes == 2 && buf[0] == 'h' && buf[1] == 'i');
  nb_host_ack_barrier(app, v[1].e.barrier_serial);

  // A newer snapshot without the button turns its wrapper stale.
  std::vector<AxNodeSpec> fewer = {good[0], good[2]};
  CHECK(publish(w, build_ax(4, 1, fewer)) == 1);
  CHECK(invoke->Invoke() == kElementNotAvailable);
  CHECK(pin_action->Invoke() == kElementNotAvailable);
  pin_action->Release();
  pin->Release();
  CHECK(nb_win_uia_test_notification_count(ctx(w)) >= 1);

  // 30 s hysteresis: invalidation only after 30 s without any UIA query.
  const uint64_t now = nb_host_now_ns();
  CHECK(nb_host_window_ax_check_inactivity(w, now + 29000000000ULL) == 0);
  CHECK(nb_host_window_ax_check_inactivity(w, now + 31000000000ULL) == 1);
  CHECK(nb_host_window_ax_is_active(w) == 0);
  BSTR bs2 = nullptr;
  CHECK(value->get_Value(&bs2) == kElementNotAvailable);
  // The window root survives and re-activates on the next query.
  IRawElementProviderFragment *f2 = nullptr;
  CHECK(SUCCEEDED(root->GetFocus(&f2)) && f2 == nullptr);
  CHECK(nb_host_window_ax_is_active(w) == 1);

  invoke->Release();
  button->Release();
  top->Release();
  frag->Release();
  value->Release();
  focus->Release();
  nb_host_window_destroy(w);
  // Wrappers outliving their window stay safe.
  IRawElementProviderFragment *f3 = nullptr;
  CHECK(root->GetFocus(&f3) == kElementNotAvailable);
  root->Release();
  drain(app);
}

template <typename T>
T *uia_interface(IUnknown *provider) {
  T *result = nullptr;
  CHECK(provider->QueryInterface(__uuidof(T), reinterpret_cast<void **>(&result)) == S_OK && result != nullptr);
  return result;
}

template <typename T>
T *uia_pattern(IRawElementProviderSimple *provider, PATTERNID id) {
  IUnknown *pattern = nullptr;
  CHECK(provider->GetPatternProvider(id, &pattern) == S_OK && pattern != nullptr);
  T *result = uia_interface<T>(pattern);
  pattern->Release();
  return result;
}

IRawElementProviderFragment *uia_navigate(IRawElementProviderFragment *from, NavigateDirection direction) {
  IRawElementProviderFragment *result = nullptr;
  CHECK(from->Navigate(direction, &result) == S_OK);
  return result;
}

void check_uia_control_type(IRawElementProviderSimple *provider, long expected) {
  VARIANT type{};
  CHECK(provider->GetPropertyValue(UIA_ControlTypePropertyId, &type) == S_OK);
  CHECK(type.vt == VT_I4 && type.lVal == expected);
  CHECK(VariantClear(&type) == S_OK);
}

void check_uia_packed_id(IUnknown *provider, uint64_t expected) {
  auto *fragment = uia_interface<IRawElementProviderFragment>(provider);
  SAFEARRAY *runtime_id = nullptr;
  CHECK(fragment->GetRuntimeId(&runtime_id) == S_OK && runtime_id != nullptr);
  VARTYPE type = VT_EMPTY;
  CHECK(SafeArrayGetVartype(runtime_id, &type) == S_OK && type == VT_I4);
  LONG lo_index = 2;
  LONG hi_index = 3;
  LONG lo = 0;
  LONG hi = 0;
  CHECK(SafeArrayGetElement(runtime_id, &lo_index, &lo) == S_OK);
  CHECK(SafeArrayGetElement(runtime_id, &hi_index, &hi) == S_OK);
  const uint64_t pk = (static_cast<uint64_t>(static_cast<uint32_t>(hi)) << 32) | static_cast<uint32_t>(lo);
  CHECK(pk == expected);
  CHECK(SafeArrayDestroy(runtime_id) == S_OK);
  fragment->Release();
}

void check_uia_action(int64_t app, int64_t w, uint32_t rev, uint64_t expected_pk, uint32_t kind,
                      const std::string &text = std::string()) {
  const auto entries = poll_all(app);
  CHECK(entries.size() == 1U);
  const NbDispatchEntry &entry = entries[0].e;
  CHECK(entry.channel == NB_DISPATCH_CHAN_AX_ACTION && entry.barrier_serial != 0ULL);
  uint32_t meta[3] = {};
  uint64_t pk = 0;
  uint8_t utf8[16] = {};
  int32_t nbytes = 0;
  CHECK(nb_host_take_ax_action(app, entry.payload_handle, meta, &pk, utf8, sizeof(utf8), &nbytes) == 1);
  CHECK(meta[0] == kind && meta[1] == win_id(w) && meta[2] == rev);
  CHECK(pk == expected_pk);
  CHECK(std::string(reinterpret_cast<const char *>(utf8), static_cast<size_t>(nbytes)) == text);
  nb_host_ack_barrier(app, entry.barrier_serial);
}

void test_uia_text(int64_t app) {
  const int64_t w = nb_win_test_create_logical_window(app,800,600,1.0f);
  CHECK(nb_win_test_window_set_origin_px(w,-300,200,1.5f)==1);
  CHECK(submit(w)==NB_SUBMIT_ACCEPTED);
  auto *root = nb_win_uia_test_root(ctx(w));
  IRawElementProviderFragment *focus = nullptr;
  CHECK(root->GetFocus(&focus)==S_OK && !focus);
  drain(app);
  // A combined e, space, x, LF and y. The final field is protected.
  const uint8_t marks[] = {7,0,1,3,1,7,7};
  const int32_t lines[] = {0,5};
  const NbTextBox boxes[] = {{0,2,10,20,8,12,10},{2,3,18,20,4,12,18},{3,4,22,20,7,12,22},{5,6,10,32,8,12,10}};
  const auto commit = [&](uint32_t rev, bool changed, int caret, bool enabled) {
    const uint16_t text[] = {'e',0x301,' ',static_cast<uint16_t>(rev%2 ? 'x' : 'z'),'\n','y'};
    CHECK(nb_host_window_ax_text_v1(w,rev,71,text,6,caret,0,marks,lines,2,
        reinterpret_cast<const int32_t *>(boxes),28,changed ? 1 : 0));
    CHECK(nb_host_window_ax_text_v1(w,rev,72,nullptr,0,0,0,marks,nullptr,0,nullptr,0,0));
    CHECK(nb_host_window_ax_text_v1(w,rev,73,nullptr,0,-1,0,nullptr,nullptr,0,nullptr,0,0));
    const std::vector<AxNodeSpec> fields = {
      {71,-1,4,0,0,100,60,enabled ? 11U : 2U,u"Code",u"",changed ? 3U : 2U,6},
      {72,-1,3,0,60,100,30,9,u"Empty",u"",0,0},
      {73,-1,3,0,90,100,30,9,u"Password",u"",0,0},
    };
    auto packet = build_ax(rev,0,fields);
    std::memcpy(packet.data()+32+52,&caret,4);
    const std::u16string secret = u"hidden\U0001F600";
    for (size_t i=0;i+secret.size()*2<=packet.size();++i)
      CHECK(std::memcmp(packet.data()+i,secret.data(),secret.size()*2)!=0);
    CHECK(publish(w,packet)==1);
  };
  commit(1,true,2,true);
  CHECK(root->GetFocus(&focus)==S_OK && focus);
  auto *field = uia_interface<IRawElementProviderSimple>(focus);
  auto *pattern = uia_pattern<ITextProvider>(field,UIA_TextPatternId);
  auto *second = uia_pattern<ITextProvider2>(field,UIA_TextPattern2Id);
  auto *next = uia_navigate(focus,NavigateDirection_NextSibling);
  auto *empty = uia_interface<IRawElementProviderSimple>(next);
  auto *other = uia_pattern<ITextProvider>(empty,UIA_TextPatternId);
  auto *last = uia_navigate(next,NavigateDirection_NextSibling);
  auto *password = uia_interface<IRawElementProviderSimple>(last);
  VARIANT prop{};
  CHECK(password->GetPropertyValue(UIA_IsPasswordPropertyId,&prop)==S_OK && prop.vt==VT_BOOL && prop.boolVal);
  for (auto id : {UIA_ValuePatternId,UIA_TextPatternId,UIA_TextPattern2Id}) {
    IUnknown *p = nullptr;
    CHECK(password->GetPatternProvider(id,&p)==S_OK && !p);
  }
  IValueProvider *value = nullptr;
  CHECK(password->QueryInterface(__uuidof(IValueProvider),reinterpret_cast<void **>(&value))==E_NOINTERFACE && !value);
  CHECK(password->GetPropertyValue(UIA_ValueValuePropertyId,&prop)==S_OK && prop.vt==VT_EMPTY);
  const auto read = [](ITextRangeProvider *range,int limit=-1) {
    BSTR text = nullptr;
    CHECK(range->GetText(limit,&text)==S_OK && text);
    std::wstring result(text,SysStringLen(text));
    SysFreeString(text);
    return result;
  };
  ITextRangeProvider *doc = nullptr, *caret = nullptr, *foreign = nullptr;
  CHECK(pattern->get_DocumentRange(&doc)==S_OK && read(doc)==L"e\u0301 x\ny");
  CHECK(read(doc,1).empty());
  CHECK(other->get_DocumentRange(&foreign)==S_OK && read(foreign).empty());
  constexpr auto start = TextPatternRangeEndpoint_Start;
  constexpr auto end = TextPatternRangeEndpoint_End;
  int delta = 0;
  CHECK(doc->CompareEndpoints(start,foreign,start,&delta)==E_INVALIDARG);
  CHECK(doc->MoveEndpointByRange(end,foreign,start)==E_INVALIDARG);
  BOOL active = FALSE;
  CHECK(second->GetCaretRange(&active,&caret)==S_OK && active && read(caret).empty());
  CHECK(caret->Move(TextUnit_Character,-1,&delta)==S_OK && delta==-1);
  CHECK(caret->ExpandToEnclosingUnit(TextUnit_Character)==S_OK && read(caret)==L"e\u0301");
  CHECK(caret->ExpandToEnclosingUnit(TextUnit_Word)==S_OK && read(caret)==L"e\u0301 ");
  CHECK(caret->Move(TextUnit_Line,1,&delta)==S_OK && delta==1 && read(caret)==L"y");
  CHECK(caret->Move(TextUnit_Paragraph,-1,&delta)==S_OK && delta==-1 && read(caret)==L"e\u0301 x\n");
  CHECK(caret->MoveEndpointByUnit(end,TextUnit_Character,INT_MAX,&delta)==S_OK && delta==1);
  CHECK(caret->MoveEndpointByUnit(start,TextUnit_Character,INT_MIN,&delta)==S_OK && delta==0);
  BSTR query = SysAllocString(L"X");
  ITextRangeProvider *match = nullptr;
  CHECK(doc->FindText(query,TRUE,TRUE,&match)==S_OK && match && read(match)==L"x");
  SysFreeString(query);
  CHECK(match->Select()==S_OK);
  check_uia_action(app,w,1,71,9,"00000030000004");
  CHECK(match->ScrollIntoView(TRUE)==S_OK);
  check_uia_action(app,w,1,71,10,"00000030000004");
  SAFEARRAY *bounds = nullptr;
  CHECK(match->GetBoundingRectangles(&bounds)==S_OK && bounds->rgsabound[0].cElements==4);
  CHECK(static_cast<double *>(bounds->pvData)[0]==-267 && static_cast<double *>(bounds->pvData)[1]==230);
  SafeArrayDestroy(bounds);
  ITextRangeProvider *hit = nullptr;
  CHECK(pattern->RangeFromPoint({-267,231},&hit)==S_OK && hit->CompareEndpoints(start,match,start,&delta)==S_OK && delta==0);
  hit->Release();
  SAFEARRAY *selection = nullptr;
  CHECK(pattern->GetSelection(&selection)==S_OK && selection->rgsabound[0].cElements==1);
  LONG index = 0;
  IUnknown *item = nullptr;
  CHECK(SafeArrayGetElement(selection,&index,&item)==S_OK);
  auto *selected = uia_interface<ITextRangeProvider>(item);
  CHECK(read(selected)==L"e\u0301");
  item->Release(); selected->Release(); SafeArrayDestroy(selection);
  CHECK(pattern->GetVisibleRanges(&selection)==S_OK && selection->rgsabound[0].cElements==2);
  SafeArrayDestroy(selection);
  const int before = nb_win_uia_test_notification_count(ctx(w));
  commit(2,false,2,true);
  CHECK(nb_win_uia_test_notification_count(ctx(w))==before);
  commit(3,false,0,true);
  CHECK(nb_win_uia_test_notification_count(ctx(w))==before+1 && read(match)==L"x");
  commit(4,true,0,true);
  CHECK(nb_win_uia_test_notification_count(ctx(w))==before+3);
  BSTR stale = nullptr;
  CHECK(doc->GetText(-1,&stale)==kElementNotAvailable && !stale);
  CHECK(match->Select()==kElementNotAvailable);
  commit(5,false,0,false);
  ITextRangeProvider *locked = nullptr;
  CHECK(pattern->get_DocumentRange(&locked)==S_OK && locked->Select()==static_cast<HRESULT>(0x80040200UL));
  locked->Release();

  // A reader never pumps messages or waits for a reply from the publishing thread.
  std::atomic<bool> stop{false};
  std::atomic<int> reads{0};
  bool ok = true;
  std::thread reader([&] {
    while (!stop.load()) {
      ITextRangeProvider *current = nullptr;
      if (pattern->get_DocumentRange(&current)!=S_OK || !current) { ok = false; break; }
      BSTR text = nullptr;
      HRESULT hr = current->GetText(-1,&text);
      if (hr==S_OK) {
        if (!text || (std::wstring_view(text)!=L"e\u0301 x\ny" && std::wstring_view(text)!=L"e\u0301 z\ny")) ok = false;
      } else if (hr!=kElementNotAvailable) ok = false;
      SysFreeString(text);
      current->Release();
      ++reads;
    }
    if (!ok) reads = -1;
  });
  while (!reads.load()) std::this_thread::yield();
  for (uint32_t rev=6;rev<=106;++rev) {
    commit(rev,true,0,true);
    if (rev==50 && reads.load()>0) {
      const int seen = reads.load();
      while (reads.load()==seen) std::this_thread::yield();
    }
  }
  stop = true;
  reader.join();
  CHECK(ok && reads.load()>1);
  match->Release(); doc->Release(); caret->Release(); foreign->Release();
  password->Release(); last->Release(); other->Release(); empty->Release(); next->Release();
  second->Release(); pattern->Release(); field->Release(); focus->Release(); root->Release();
  nb_host_window_destroy(w);
  drain(app);
}

void check_uia_press(int64_t app, int64_t w, uint32_t rev, uint64_t expected_pk) {
  check_uia_action(app, w, rev, expected_pk, NB_AX_ACTION_PRESS);
}

// --- (5) NBAX v2 validation and checkable UIA providers ----------------------------------------
void test_uia_v2(int64_t app) {
  const HRESULT not_enabled = static_cast<HRESULT>(0x80040200UL);
  const HRESULT not_supported = static_cast<HRESULT>(0x80040204UL);
  const HRESULT invalid_operation = static_cast<HRESULT>(0x80131509UL);
  const uint32_t enabled = NB_AX_NODE_FLAG_ENABLED;
  const uint32_t press = NB_AX_NODE_FLAG_PRESS;
  const uint32_t checked = NB_AX_NODE_FLAG_CHECKED;
  constexpr uint32_t focusable = 0x200U;  // NB_AX_NODE_FLAG_FOCUSABLE on the wire.
  const int64_t w = nb_win_test_create_logical_window(app, 800, 600, 1.0f);
  CHECK(w != 0);
  CHECK(submit(w) == NB_SUBMIT_ACCEPTED);
  CHECK((nb_host_shell_caps(app) & NB_SHELLCAP_NBAX_V7) != 0U);
  uint32_t versions[NB_PROTO_VERSION_COUNT] = {};
  CHECK(nb_host_protocol_versions(versions) == 1 && versions[4] == 1U);

  const AxNodeSpec button = {0x20, -1, 2U, 0, 0, 80, 24, enabled | press, u"Save", u"", 0, 0};
  AxNodeSpec bad = button;
  for (uint32_t role = NB_AX_ROLE_CHECK_BOX; role <= NB_AX_ROLE_SWITCH; ++role) {
    bad.role = role;
    CHECK(publish(w, build_ax(1, -1, {bad}, NB_AX_VERSION)) == 0);
  }
  bad = button;
  bad.flags |= checked;
  CHECK(publish(w, build_ax(1, -1, {bad})) == 0);
  CHECK(publish(w, build_ax(1, -1, {bad}, NB_AX_VERSION_V7)) == 0);
  bad.role = NB_AX_ROLE_RADIO_GROUP;
  CHECK(publish(w, build_ax(1, -1, {bad}, NB_AX_VERSION_V7)) == 0);
  bad = button;
  bad.role = 0U;
  CHECK(publish(w, build_ax(1, -1, {bad}, NB_AX_VERSION_V7)) == 0);
  bad.role = NB_AX_ROLE_MAX_V7 + 1;
  CHECK(publish(w, build_ax(1, -1, {bad}, NB_AX_VERSION_V7)) == 0);
  bad = button;
  bad.flags |= 0x80U;
  CHECK(publish(w, build_ax(1, -1, {bad}, NB_AX_VERSION_V7)) == 0);
  bad = button;
  bad.flags |= focusable;
  CHECK(publish(w, build_ax(1, -1, {bad})) == 0);
  CHECK(publish(w, build_ax(1, -1, {bad}, NB_AX_VERSION_V7)) == 0);
  bad.role = NB_AX_ROLE_CHECK_BOX;
  bad.flags = press | focusable;
  CHECK(publish(w, build_ax(1, -1, {bad}, NB_AX_VERSION_V7)) == 0);
  CHECK(publish(w, build_ax(1, -1, {button}, 0)) == 0);
  CHECK(publish(w, build_ax(1, -1, {button}, UINT16_MAX)) == 0);

  CHECK(publish(w, build_ax(1, -1, {button})) == 1);
  auto *root = nb_win_uia_test_root(ctx(w));
  CHECK(root != nullptr);
  auto *root_fragment = uia_interface<IRawElementProviderFragment>(root);
  auto *legacy_child = uia_navigate(root_fragment, NavigateDirection_FirstChild);
  CHECK(legacy_child != nullptr);
  legacy_child->Release();
  CHECK(publish(w, build_ax(2, -1, {})) == 1);
  CHECK(uia_navigate(root_fragment, NavigateDirection_FirstChild) == nullptr);

  // The selected radio sits under a plain Group inside the inner RadioGroup.
  std::vector<AxNodeSpec> nodes = {
      {0x21, -1, NB_AX_ROLE_CHECK_BOX, 0, 0, 80, 24, enabled | press | checked, u"Check", u"", 0, 0},
      {0x22, -1, NB_AX_ROLE_SWITCH, 0, 24, 80, 24, enabled | press, u"Switch", u"", 0, 0},
      {0x23, -1, NB_AX_ROLE_CHECK_BOX, 0, 48, 80, 24, press, u"Disabled", u"", 0, 0},
      {0x24, -1, NB_AX_ROLE_RADIO_GROUP, 0, 72, 80, 120, enabled, u"Outer", u"", 0, 0},
      {0x25, 3, NB_AX_ROLE_RADIO_GROUP, 0, 72, 80, 96, enabled | focusable, u"Inner", u"", 0, 0},
      {0x26, 4, 1U, 0, 72, 80, 96, enabled, u"Group", u"", 0, 0},
      {0x100000027ULL, 5, NB_AX_ROLE_RADIO_BUTTON, 0, 72, 80, 24, enabled | press | checked, u"On", u"", 0, 0},
      {0x28, 5, NB_AX_ROLE_RADIO_BUTTON, 0, 96, 80, 24, enabled | press, u"Off", u"", 0, 0},
      {0x29, 5, NB_AX_ROLE_RADIO_BUTTON, 0, 120, 80, 24, press, u"Disabled radio", u"", 0, 0},
      {0x2a, 3, NB_AX_ROLE_RADIO_BUTTON, 0, 168, 80, 24, enabled | press | checked, u"Outer radio", u"", 0, 0},
  };
  constexpr uint32_t checkable_rev = 3U;
  CHECK(publish(w, build_ax(checkable_rev, -1, nodes, NB_AX_VERSION_V7)) == 1);

  auto *checkbox = uia_navigate(root_fragment, NavigateDirection_FirstChild);
  CHECK(checkbox != nullptr);
  auto *switch_node = uia_navigate(checkbox, NavigateDirection_NextSibling);
  CHECK(switch_node != nullptr);
  auto *disabled_checkbox = uia_navigate(switch_node, NavigateDirection_NextSibling);
  CHECK(disabled_checkbox != nullptr);
  auto *outer = uia_navigate(disabled_checkbox, NavigateDirection_NextSibling);
  CHECK(outer != nullptr);
  auto *inner = uia_navigate(outer, NavigateDirection_FirstChild);
  CHECK(inner != nullptr);
  outer->Release();
  auto *group = uia_navigate(inner, NavigateDirection_FirstChild);
  CHECK(group != nullptr);
  auto *selected_radio = uia_navigate(group, NavigateDirection_FirstChild);
  CHECK(selected_radio != nullptr);
  group->Release();
  auto *unselected_radio = uia_navigate(selected_radio, NavigateDirection_NextSibling);
  CHECK(unselected_radio != nullptr);
  auto *disabled_radio = uia_navigate(unselected_radio, NavigateDirection_NextSibling);
  CHECK(disabled_radio != nullptr);

  const auto toggle_pattern = [](IRawElementProviderFragment *node, long control_type, ToggleState expected) {
    auto *simple = uia_interface<IRawElementProviderSimple>(node);
    check_uia_control_type(simple, control_type);
    IUnknown *invoke = nullptr;
    CHECK(simple->GetPatternProvider(UIA_InvokePatternId, &invoke) == S_OK && invoke == nullptr);
    auto *toggle = uia_pattern<IToggleProvider>(simple, UIA_TogglePatternId);
    ToggleState state = ToggleState_Indeterminate;
    CHECK(toggle->get_ToggleState(&state) == S_OK && state == expected);
    simple->Release();
    return toggle;
  };
  auto *check_toggle = toggle_pattern(checkbox, UIA_CheckBoxControlTypeId, ToggleState_On);
  auto *switch_toggle = toggle_pattern(switch_node, UIA_ButtonControlTypeId, ToggleState_Off);
  auto *disabled_toggle = toggle_pattern(disabled_checkbox, UIA_CheckBoxControlTypeId, ToggleState_Off);
  const auto selection_item = [](IRawElementProviderFragment *node, BOOL expected) {
    auto *simple = uia_interface<IRawElementProviderSimple>(node);
    check_uia_control_type(simple, UIA_RadioButtonControlTypeId);
    auto *item = uia_pattern<ISelectionItemProvider>(simple, UIA_SelectionItemPatternId);
    BOOL selected = !expected;
    CHECK(item->get_IsSelected(&selected) == S_OK && selected == expected);
    simple->Release();
    return item;
  };
  auto *selected = selection_item(selected_radio, TRUE);
  auto *unselected = selection_item(unselected_radio, FALSE);
  auto *disabled = selection_item(disabled_radio, FALSE);

  IRawElementProviderSimple *container = nullptr;
  CHECK(selected->get_SelectionContainer(&container) == S_OK && container != nullptr);
  check_uia_packed_id(container, nodes[4].pk);
  auto *selection = uia_pattern<ISelectionProvider>(container, UIA_SelectionPatternId);
  BOOL multiple = TRUE;
  CHECK(selection->get_CanSelectMultiple(&multiple) == S_OK && multiple == FALSE);
  SAFEARRAY *items = nullptr;
  CHECK(selection->GetSelection(&items) == S_OK && items != nullptr);
  CHECK(SafeArrayGetDim(items) == 1U);
  VARTYPE item_type = VT_EMPTY;
  CHECK(SafeArrayGetVartype(items, &item_type) == S_OK && item_type == VT_UNKNOWN);
  LONG lower = -1;
  LONG upper = -1;
  CHECK(SafeArrayGetLBound(items, 1U, &lower) == S_OK);
  CHECK(SafeArrayGetUBound(items, 1U, &upper) == S_OK && upper == lower);
  IUnknown *item = nullptr;
  CHECK(SafeArrayGetElement(items, &lower, &item) == S_OK && item != nullptr);
  check_uia_packed_id(item, nodes[6].pk);
  item->Release();
  CHECK(SafeArrayDestroy(items) == S_OK);
  container->Release();

  drain(app);
  const auto check_focusable = [](IRawElementProviderFragment *node, VARIANT_BOOL expected) {
    auto *simple = uia_interface<IRawElementProviderSimple>(node);
    VARIANT value{};
    CHECK(simple->GetPropertyValue(UIA_IsKeyboardFocusablePropertyId, &value) == S_OK);
    CHECK(value.vt == VT_BOOL && value.boolVal == expected);
    CHECK(VariantClear(&value) == S_OK);
    simple->Release();
  };
  check_focusable(checkbox, VARIANT_FALSE);
  CHECK(checkbox->SetFocus() == not_supported);
  CHECK(poll_all(app).empty());
  check_focusable(disabled_checkbox, VARIANT_FALSE);
  CHECK(disabled_checkbox->SetFocus() == not_enabled);
  CHECK(poll_all(app).empty());
  check_focusable(inner, VARIANT_TRUE);
  CHECK(inner->SetFocus() == S_OK);
  {
    const auto entries = poll_all(app);
    CHECK(entries.size() == 1U);
    const NbDispatchEntry &entry = entries[0].e;
    CHECK(entry.channel == NB_DISPATCH_CHAN_AX_ACTION && entry.barrier_serial != 0ULL);
    uint32_t meta[3] = {};
    uint64_t pk = 0;
    int32_t nbytes = 0;
    CHECK(nb_host_take_ax_action(app, entry.payload_handle, meta, &pk, nullptr, 0, &nbytes) == 1);
    CHECK(meta[0] == NB_AX_ACTION_FOCUS && meta[1] == win_id(w) && meta[2] == checkable_rev);
    CHECK(pk == nodes[4].pk && nbytes == 0);
    nb_host_ack_barrier(app, entry.barrier_serial);
  }

  CHECK(check_toggle->Toggle() == S_OK);
  check_uia_press(app, w, checkable_rev, nodes[0].pk);
  CHECK(switch_toggle->Toggle() == S_OK);
  check_uia_press(app, w, checkable_rev, nodes[1].pk);
  CHECK(unselected->Select() == S_OK);
  check_uia_press(app, w, checkable_rev, nodes[7].pk);
  // Select the original radio again before a snapshot reflects the first selection.
  CHECK(selected->Select() == S_OK);
  check_uia_press(app, w, checkable_rev, nodes[6].pk);
  CHECK(disabled_toggle->Toggle() == not_enabled);
  CHECK(poll_all(app).empty());
  CHECK(disabled->Select() == not_enabled);
  CHECK(poll_all(app).empty());
  CHECK(selected->RemoveFromSelection() == invalid_operation);
  CHECK(poll_all(app).empty());

  // Retry stages a checked-only change until the next Accepted submit.
  CHECK(nb_win_test_window_set_next_submit_retry(w, 1) == 1);
  CHECK(submit(w) == NB_SUBMIT_RETRY);
  const int32_t before = nb_win_uia_test_notification_count(ctx(w));
  nodes[0].flags &= ~checked;
  CHECK(publish(w, build_ax(4, -1, nodes, NB_AX_VERSION_V7)) == 1);
  CHECK(nb_win_uia_test_notification_count(ctx(w)) == before);
  ToggleState state = ToggleState_Indeterminate;
  CHECK(check_toggle->get_ToggleState(&state) == S_OK && state == ToggleState_On);
  CHECK(submit(w) == NB_SUBMIT_ACCEPTED);
  CHECK(nb_win_uia_test_notification_count(ctx(w)) > before);
  CHECK(check_toggle->get_ToggleState(&state) == S_OK && state == ToggleState_Off);

  const auto check_old_pattern_getters = [check_toggle, selected, selection](HRESULT expected) {
    ToggleState toggle_state = ToggleState_Indeterminate;
    BOOL value = FALSE;
    IRawElementProviderSimple *selection_container = nullptr;
    CHECK(check_toggle->get_ToggleState(&toggle_state) == expected);
    CHECK(selected->get_IsSelected(&value) == expected);
    CHECK(selected->get_SelectionContainer(&selection_container) == expected);
    CHECK(selection->get_CanSelectMultiple(&value) == expected);
    CHECK(selection->get_IsSelectionRequired(&value) == expected);
  };

  // The providers still resolve their packed IDs after the nodes change roles.
  nodes[0].role = 2U;
  nodes[4].role = 1U;
  nodes[4].flags = enabled;
  nodes[6].role = 2U;
  nodes[6].flags &= ~checked;
  CHECK(publish(w, build_ax(5, -1, nodes, NB_AX_VERSION_V7)) == 1);
  check_old_pattern_getters(not_supported);

  CHECK(publish(w, build_ax(6, -1, {}, NB_AX_VERSION_V7)) == 1);
  CHECK(uia_navigate(root_fragment, NavigateDirection_FirstChild) == nullptr);
  check_old_pattern_getters(kElementNotAvailable);
  CHECK(check_toggle->Toggle() == kElementNotAvailable);
  CHECK(selected->Select() == kElementNotAvailable);
  CHECK(poll_all(app).empty());

  selection->Release();
  disabled->Release();
  unselected->Release();
  selected->Release();
  disabled_toggle->Release();
  switch_toggle->Release();
  check_toggle->Release();
  disabled_radio->Release();
  unselected_radio->Release();
  selected_radio->Release();
  inner->Release();
  disabled_checkbox->Release();
  switch_node->Release();
  checkbox->Release();
  root_fragment->Release();
  root->Release();
  nb_host_window_destroy(w);
  drain(app);
}

void check_uia_v3_validation(int64_t w) {
  constexpr uint32_t enabled = NB_AX_NODE_FLAG_ENABLED;
  constexpr uint32_t selected = NB_AX_NODE_FLAG_SELECTED;
  constexpr uint32_t expanded = NB_AX_NODE_FLAG_EXPANDED;
  constexpr uint32_t active = NB_AX_NODE_FLAG_ACTIVE;
  AxNodeSpec node = {0x40, -1, 2U, 0, 0, 80, 24, enabled, u"Control", u"", 0, 0, -1};
  constexpr uint16_t versions[] = {NB_AX_VERSION, NB_AX_VERSION_V2};
  for (const uint16_t version : versions) {
    for (uint32_t role = NB_AX_ROLE_TAB_LIST; role <= NB_AX_ROLE_MAX_V3; ++role) {
      node.role = role;
      CHECK(publish(w, build_ax(1, -1, {node}, version)) == 0);
    }
    node.role = 2U;
    for (const uint32_t flag : {selected, expanded, active}) {
      node.flags = enabled | flag;
      CHECK(publish(w, build_ax(1, -1, {node}, version)) == 0);
    }
    node.flags = enabled;
  }

  const auto rejects_v3 = [&](const std::vector<AxNodeSpec> &nodes) {
    CHECK(publish(w, build_ax(1, -1, nodes, NB_AX_VERSION_V7)) == 0);
  };
  for (uint32_t role = 1; role <= NB_AX_ROLE_MAX_V3; ++role) {
    node.role = role;
    if (role != NB_AX_ROLE_TAB && role != NB_AX_ROLE_LIST_OPTION) {
      node.flags = enabled | selected;
      rejects_v3({node});
    }
    if (role != NB_AX_ROLE_COMBO_BOX) {
      node.flags = enabled | expanded;
      rejects_v3({node});
    }
    if (role != NB_AX_ROLE_LIST_OPTION) {
      node.flags = enabled | active;
      rejects_v3({node});
    }
    if (role >= NB_AX_ROLE_TAB_LIST) {
      node.flags = enabled | NB_AX_NODE_FLAG_CHECKED;
      rejects_v3({node});
    }
  }
  node.role = NB_AX_ROLE_LIST_OPTION;
  node.flags = active;
  rejects_v3({node});
  for (const uint32_t role : {NB_AX_ROLE_TAB_LIST, NB_AX_ROLE_TAB_PANEL, NB_AX_ROLE_LIST_BOX, NB_AX_ROLE_LIST_OPTION}) {
    node.role = role;
    node.flags = enabled | NB_AX_NODE_FLAG_FOCUSABLE;
    rejects_v3({node});
  }
  node.role = NB_AX_ROLE_MAX_V7 + 1;
  node.flags = enabled;
  rejects_v3({node});
  node.role = 2U;
  node.flags = enabled | 0x800U;
  rejects_v3({node});

  for (const uint32_t dependent_role : {NB_AX_ROLE_TAB_PANEL, NB_AX_ROLE_LIST_BOX}) {
    const bool panel = dependent_role == NB_AX_ROLE_TAB_PANEL;
    AxNodeSpec owner = node;
    owner.role = panel ? NB_AX_ROLE_TAB : NB_AX_ROLE_COMBO_BOX;
    owner.flags = enabled | (panel ? selected : expanded);
    AxNodeSpec dependent = node;
    dependent.pk++;
    dependent.role = dependent_role;
    dependent.flags = enabled;
    dependent.row_index = 0;
    AxNodeSpec wrong_owner = owner;
    wrong_owner.role = panel ? NB_AX_ROLE_LIST_OPTION : NB_AX_ROLE_TAB;
    wrong_owner.flags = enabled | selected;
    rejects_v3({wrong_owner, dependent});
    AxNodeSpec owner_without_state = owner;
    owner_without_state.flags = enabled;
    rejects_v3({owner_without_state, dependent});

    AxNodeSpec later_owner = owner;
    later_owner.pk += 2;
    for (const int32_t invalid_index : {-2, 1, 2, 3}) {
      dependent.row_index = invalid_index;
      rejects_v3({owner, dependent, later_owner});
    }
  }
}

void check_uia_provider_array(SAFEARRAY *items, uint64_t expected_pk) {
  CHECK(items != nullptr && SafeArrayGetDim(items) == 1U);
  VARTYPE type = VT_EMPTY;
  CHECK(SafeArrayGetVartype(items, &type) == S_OK && type == VT_UNKNOWN);
  LONG lower = 0;
  LONG upper = -1;
  CHECK(SafeArrayGetLBound(items, 1U, &lower) == S_OK);
  CHECK(SafeArrayGetUBound(items, 1U, &upper) == S_OK && upper == lower);
  IUnknown *item = nullptr;
  CHECK(SafeArrayGetElement(items, &lower, &item) == S_OK && item != nullptr);
  check_uia_packed_id(item, expected_pk);
  item->Release();
}

// --- (6) NBAX v3 validation and choice providers -------------------------------------------------
void test_uia_v3(int64_t app) {
  const HRESULT not_enabled = static_cast<HRESULT>(0x80040200UL);
  const HRESULT not_supported = static_cast<HRESULT>(0x80040204UL);
  constexpr uint32_t enabled = NB_AX_NODE_FLAG_ENABLED;
  constexpr uint32_t press = NB_AX_NODE_FLAG_PRESS;
  constexpr uint32_t focused = NB_AX_NODE_FLAG_FOCUSED;
  constexpr uint32_t focusable = NB_AX_NODE_FLAG_FOCUSABLE;
  constexpr uint32_t selected = NB_AX_NODE_FLAG_SELECTED;
  constexpr uint32_t expanded = NB_AX_NODE_FLAG_EXPANDED;
  constexpr uint32_t active = NB_AX_NODE_FLAG_ACTIVE;
  constexpr uint32_t settable = NB_AX_NODE_FLAG_SETTABLE;
  constexpr uint32_t caps = NB_SHELLCAP_NBAX_V7;
  CHECK((nb_host_shell_caps(app) & caps) == caps);
  uint32_t versions[NB_PROTO_VERSION_COUNT] = {};
  CHECK(nb_host_protocol_versions(versions) == 1 && versions[4] == 1U);
  const int64_t w = nb_win_test_create_logical_window(app, 800, 600, 1.0f);
  CHECK(w != 0);
  CHECK(submit(w) == NB_SUBMIT_ACCEPTED);
  check_uia_v3_validation(w);

  enum NodeIndex {
    tab_list, tab, other_tab, tab_group, nested_tab, option_under_tabs, panel, combo,
    list, option, other_option, list_group, nested_option, tab_under_options,
  };
  // Selected descendants and selected children of the wrong role exercise both filters.
  std::vector<AxNodeSpec> nodes = {
      {0x40, -1, NB_AX_ROLE_TAB_LIST, 0, 0, 80, 24, enabled, u"Tabs", u"", 0, 0, 999},
      {0x100000041ULL, tab_list, NB_AX_ROLE_TAB, 0, 0, 40, 24, enabled | press | selected, u"First", u"", 0, 0, 1, 2},
      {0x42, tab_list, NB_AX_ROLE_TAB, 40, 0, 40, 24, enabled | press, u"Second", u"", 0, 0},
      {0x43, tab_list, 1U, 0, 24, 80, 24, enabled, u"Group", u"", 0, 0, -2},
      {0x44, tab_group, NB_AX_ROLE_TAB, 0, 24, 40, 24, enabled | selected, u"Nested tab", u"", 0, 0},
      {0x45, tab_list, NB_AX_ROLE_LIST_OPTION, 40, 24, 40, 24, enabled | selected, u"Wrong role", u"", 0, 0},
      {0x46, -1, NB_AX_ROLE_TAB_PANEL, 0, 48, 80, 24, enabled | press, u"Panel", u"", 0, 0, tab},
      {0x47, -1, NB_AX_ROLE_COMBO_BOX, 0, 72, 80, 24, enabled | press | focused | focusable | expanded,
       u"Color", u"", 0, 0, -200},
      {0x48, -1, NB_AX_ROLE_LIST_BOX, 0, 96, 80, 96, enabled, u"Colors", u"", 0, 0, combo},
      {0x100000049ULL, list, NB_AX_ROLE_LIST_OPTION, 0, 96, 80, 24, enabled | press | selected | active,
       u"Blue", u"", 0, 0, 1, 2},
      {0x4a, list, NB_AX_ROLE_LIST_OPTION, 0, 120, 80, 24, enabled | press, u"Red", u"", 0, 0},
      {0x4b, list, 1U, 0, 144, 80, 24, enabled, u"Group", u"", 0, 0},
      {0x4c, list_group, NB_AX_ROLE_LIST_OPTION, 0, 144, 80, 24, enabled | selected, u"Nested option", u"", 0, 0},
      {0x4d, list, NB_AX_ROLE_TAB, 0, 168, 80, 24, enabled | selected, u"Wrong role", u"", 0, 0},
  };
  uint32_t rev = 0;
  const auto publish_nodes = [&](int32_t focused_idx) {
    CHECK(publish(w, build_ax(++rev, focused_idx, nodes, NB_AX_VERSION_V7)) == 1);
  };
  publish_nodes(combo);
  auto *root = nb_win_uia_test_root(ctx(w));
  CHECK(root != nullptr);
  auto *root_fragment = uia_interface<IRawElementProviderFragment>(root);
  std::vector<IRawElementProviderFragment *> fragments;
  std::vector<IRawElementProviderSimple *> providers;
  std::vector<IRawElementProviderFragment *> last_child(nodes.size() + 1U, nullptr);
  for (const AxNodeSpec &node : nodes) {
    auto *parent = node.parent < 0 ? root_fragment : fragments[node.parent];
    auto *&previous = last_child[node.parent + 1];
    auto *fragment = previous ? uia_navigate(previous, NavigateDirection_NextSibling)
                              : uia_navigate(parent, NavigateDirection_FirstChild);
    CHECK(fragment != nullptr);
    check_uia_packed_id(fragment, node.pk);
    previous = fragment;
    fragments.push_back(fragment);
    providers.push_back(uia_interface<IRawElementProviderSimple>(fragment));
  }

  check_uia_control_type(providers[tab_list], UIA_TabControlTypeId);
  check_uia_control_type(providers[tab], UIA_TabItemControlTypeId);
  check_uia_control_type(providers[panel], UIA_PaneControlTypeId);
  check_uia_control_type(providers[combo], UIA_ComboBoxControlTypeId);
  check_uia_control_type(providers[list], UIA_ListControlTypeId);
  check_uia_control_type(providers[option], UIA_ListItemControlTypeId);
  for (const auto i : {tab, combo, option}) {
    IUnknown *invoke = nullptr;
    CHECK(providers[i]->GetPatternProvider(UIA_InvokePatternId, &invoke) == S_OK && invoke == nullptr);
  }

  // The rows of a list are slots: another entry in the active one takes the focus as another row does.
  const auto raised = [&] { return nb_win_uia_test_notification_count(ctx(w)); };
  const AxNodeSpec blue = nodes[option];
  nodes[option].label = u"Green";
  nodes[option].row_index = 2;
  int32_t before = raised();
  publish_nodes(combo);
  CHECK(raised() == before + 1);
  VARIANT row_name{};
  CHECK(providers[option]->GetPropertyValue(UIA_NamePropertyId, &row_name) == S_OK);
  CHECK(row_name.vt == VT_BSTR && std::wstring(row_name.bstrVal, SysStringLen(row_name.bstrVal)) == L"Green");
  CHECK(VariantClear(&row_name) == S_OK);
  publish_nodes(combo);
  CHECK(raised() == before + 1);
  // The first match of another query is at the same place.
  nodes[option].label = u"Grey";
  publish_nodes(combo);
  CHECK(raised() == before + 2);
  // A row that is not the active one says nothing.
  before = raised();
  nodes[other_option].label = u"Rose";
  nodes[option] = blue;
  publish_nodes(combo);
  CHECK(raised() == before + 1);
  nodes[other_option].label = u"Red";
  publish_nodes(combo);
  CHECK(raised() == before + 1);

  const auto check_selection = [&](NodeIndex container, NodeIndex item, BOOL required) {
    auto *selection = uia_pattern<ISelectionProvider>(providers[container], UIA_SelectionPatternId);
    BOOL multiple = TRUE;
    CHECK(selection->get_CanSelectMultiple(&multiple) == S_OK && multiple == FALSE);
    BOOL actual_required = !required;
    CHECK(selection->get_IsSelectionRequired(&actual_required) == S_OK && actual_required == required);
    SAFEARRAY *items = nullptr;
    CHECK(selection->GetSelection(&items) == S_OK);
    check_uia_provider_array(items, nodes[item].pk);
    CHECK(SafeArrayDestroy(items) == S_OK);
    selection->Release();
  };
  check_selection(tab_list, tab, TRUE);
  check_selection(list, option, FALSE);
  const auto check_selected = [](ISelectionItemProvider *item, BOOL expected) {
    BOOL actual = !expected;
    CHECK(item->get_IsSelected(&actual) == S_OK && actual == expected);
  };
  const auto selection_item = [&](NodeIndex i, BOOL expected, uint64_t parent_pk) {
    auto *item = uia_pattern<ISelectionItemProvider>(providers[i], UIA_SelectionItemPatternId);
    check_selected(item, expected);
    IRawElementProviderSimple *container = nullptr;
    CHECK(item->get_SelectionContainer(&container) == S_OK);
    if (parent_pk != 0) {
      CHECK(container != nullptr);
      check_uia_packed_id(container, parent_pk);
      container->Release();
    } else {
      CHECK(container == nullptr);
    }
    return item;
  };
  auto *tab_item = selection_item(tab, TRUE, nodes[tab_list].pk);
  auto *list_item = selection_item(option, TRUE, nodes[list].pk);
  auto *other_tab_item = selection_item(other_tab, FALSE, nodes[tab_list].pk);
  auto *other_list_item = selection_item(other_option, FALSE, nodes[list].pk);
  for (const auto i : {nested_tab, nested_option, tab_under_options, option_under_tabs}) {
    selection_item(i, TRUE, 0)->Release();
  }
  drain(app);
  CHECK(other_tab_item->Select() == S_OK);
  check_uia_press(app, w, rev, nodes[other_tab].pk);
  other_tab_item->Release();
  CHECK(other_list_item->Select() == S_OK);
  check_uia_press(app, w, rev, nodes[other_option].pk);
  other_list_item->Release();
  for (int repeat = 0; repeat < 2; ++repeat) {
    CHECK(tab_item->Select() == S_OK);
    check_uia_press(app, w, rev, nodes[tab].pk);
    CHECK(list_item->Select() == S_OK);
    check_uia_press(app, w, rev, nodes[option].pk);
  }

  auto *expand = uia_pattern<IExpandCollapseProvider>(providers[combo], UIA_ExpandCollapsePatternId);
  const auto check_expanded = [&](ExpandCollapseState expected) {
    ExpandCollapseState state = ExpandCollapseState_PartiallyExpanded;
    CHECK(expand->get_ExpandCollapseState(&state) == S_OK && state == expected);
  };
  check_expanded(ExpandCollapseState_Expanded);
  CHECK(expand->Expand() == S_OK);
  check_uia_action(app, w, rev, nodes[combo].pk, NB_AX_ACTION_EXPAND);
  CHECK(expand->Collapse() == S_OK);
  check_uia_action(app, w, rev, nodes[combo].pk, NB_AX_ACTION_COLLAPSE);
  VARIANT name{};
  CHECK(providers[combo]->GetPropertyValue(UIA_NamePropertyId, &name) == S_OK);
  CHECK(name.vt == VT_BSTR && name.bstrVal != nullptr &&
        std::wstring(name.bstrVal, SysStringLen(name.bstrVal)) == L"Color");
  CHECK(VariantClear(&name) == S_OK);
  const auto check_read_only_value = [&](const wchar_t *expected) {
    auto *value = uia_pattern<IValueProvider>(providers[combo], UIA_ValuePatternId);
    BSTR text = nullptr;
    CHECK(value->get_Value(&text) == S_OK && text != nullptr);
    CHECK(std::wstring(text, SysStringLen(text)) == expected);
    SysFreeString(text);
    BOOL read_only = FALSE;
    CHECK(value->get_IsReadOnly(&read_only) == S_OK && read_only == TRUE);
    CHECK(value->SetValue(L"Green") == not_supported);
    CHECK(poll_all(app).empty());
    value->Release();
  };
  check_read_only_value(L"");
  const auto check_bool_property = [&](NodeIndex i, PROPERTYID id, bool expected) {
    VARIANT value{};
    CHECK(providers[i]->GetPropertyValue(id, &value) == S_OK);
    CHECK(value.vt == VT_BOOL && value.boolVal == (expected ? VARIANT_TRUE : VARIANT_FALSE));
    CHECK(VariantClear(&value) == S_OK);
  };
  check_bool_property(combo, UIA_IsKeyboardFocusablePropertyId, true);
  CHECK(fragments[combo]->SetFocus() == S_OK);
  check_uia_action(app, w, rev, nodes[combo].pk, NB_AX_ACTION_FOCUS);

  const auto check_relation = [&](NodeIndex dependent, NodeIndex owner, bool linked) {
    VARIANT labeled_by{};
    VARIANT controller_for{};
    CHECK(providers[dependent]->GetPropertyValue(UIA_LabeledByPropertyId, &labeled_by) == S_OK);
    CHECK(providers[owner]->GetPropertyValue(UIA_ControllerForPropertyId, &controller_for) == S_OK);
    if (linked) {
      CHECK(labeled_by.vt == VT_UNKNOWN && labeled_by.punkVal != nullptr);
      check_uia_packed_id(labeled_by.punkVal, nodes[owner].pk);
      CHECK(controller_for.vt == (VT_UNKNOWN | VT_ARRAY));
      check_uia_provider_array(controller_for.parray, nodes[dependent].pk);
    } else {
      CHECK(labeled_by.vt == VT_EMPTY);
      CHECK(controller_for.vt == VT_EMPTY);
    }
    CHECK(VariantClear(&labeled_by) == S_OK);
    CHECK(VariantClear(&controller_for) == S_OK);
  };
  check_relation(panel, tab, true);
  check_relation(list, combo, true);

  const auto check_focus = [&](NodeIndex expected) {
    IRawElementProviderFragment *actual = nullptr;
    CHECK(root->GetFocus(&actual) == S_OK && actual != nullptr);
    check_uia_packed_id(actual, nodes[expected].pk);
    actual->Release();
    for (const auto i : {combo, option, other_option, nested_option, tab}) {
      check_bool_property(i, UIA_HasKeyboardFocusPropertyId, i == expected);
    }
  };
  const auto notifications = [&] { return nb_win_uia_test_notification_count(ctx(w)); };
  check_focus(option);
  const int32_t before_active = notifications();
  nodes[option].flags &= ~active;
  nodes[other_option].flags |= active;
  publish_nodes(combo);
  check_focus(other_option);
  CHECK(notifications() > before_active);

  nodes[combo].flags &= ~focused;
  nodes[tab].flags |= focused;
  publish_nodes(tab);
  check_focus(tab);
  nodes[tab].flags &= ~focused;
  nodes[combo].flags |= focused;
  nodes[panel].row_index = -1;
  nodes[list].row_index = -1;
  publish_nodes(combo);
  check_focus(combo);
  check_relation(panel, tab, false);
  check_relation(list, combo, false);

  // A text field is the same as an expanded ComboBox, but its list has a label of its own.
  const AxNodeSpec expanded_combo = nodes[combo];
  nodes[combo].role = NB_AX_ROLE_TEXT_AREA;
  nodes[combo].flags = enabled | focused;
  nodes[combo].row_index = 0;
  nodes[list].row_index = combo;
  publish_nodes(combo);
  check_focus(other_option);
  VARIANT list_label{};
  CHECK(providers[list]->GetPropertyValue(UIA_LabeledByPropertyId, &list_label) == S_OK);
  CHECK(list_label.vt == VT_EMPTY);
  VARIANT completions{};
  CHECK(providers[combo]->GetPropertyValue(UIA_ControllerForPropertyId, &completions) == S_OK);
  CHECK(completions.vt == (VT_UNKNOWN | VT_ARRAY));
  check_uia_provider_array(completions.parray, nodes[list].pk);
  CHECK(VariantClear(&completions) == S_OK);
  nodes[combo] = expanded_combo;

  nodes[other_option].flags &= ~active;
  publish_nodes(combo);
  check_focus(combo);
  nodes[nested_option].flags |= active;
  publish_nodes(combo);
  check_focus(combo);

  nodes[nested_option].flags &= ~active;
  nodes[other_option].flags |= active;
  nodes[list].row_index = -1;
  publish_nodes(combo);
  const int32_t before_collapse = notifications();
  nodes[combo].flags &= ~expanded;
  publish_nodes(combo);
  CHECK(notifications() > before_collapse);
  check_focus(combo);
  check_expanded(ExpandCollapseState_Collapsed);
  CHECK(expand->Collapse() == S_OK);
  check_uia_action(app, w, rev, nodes[combo].pk, NB_AX_ACTION_COLLAPSE);
  CHECK(expand->Expand() == S_OK);
  check_uia_action(app, w, rev, nodes[combo].pk, NB_AX_ACTION_EXPAND);

  nodes[combo].flags &= ~focusable;
  // ComboBox Value remains read-only even if the wire record carries SETTABLE.
  nodes[combo].flags |= settable;
  nodes[combo].value = u"Blue";
  nodes[combo].vmode = NB_AX_VALUE_MODE_INLINE;
  publish_nodes(combo);
  check_read_only_value(L"Blue");
  check_bool_property(combo, UIA_IsKeyboardFocusablePropertyId, false);
  CHECK(fragments[combo]->SetFocus() == not_supported);
  CHECK(poll_all(app).empty());
  nodes[combo].flags = press;
  publish_nodes(-1);
  CHECK(expand->Expand() == not_enabled);
  CHECK(expand->Collapse() == not_enabled);
  CHECK(poll_all(app).empty());
  nodes[combo].flags = enabled | focusable;
  publish_nodes(-1);
  CHECK(expand->Expand() == not_supported);
  CHECK(expand->Collapse() == not_supported);
  CHECK(poll_all(app).empty());
  check_bool_property(combo, UIA_IsKeyboardFocusablePropertyId, true);
  CHECK(fragments[combo]->SetFocus() == S_OK);
  check_uia_action(app, w, rev, nodes[combo].pk, NB_AX_ACTION_FOCUS);

  const int32_t before_tab = notifications();
  nodes[tab].flags &= ~selected;
  publish_nodes(-1);
  CHECK(notifications() > before_tab);
  check_selected(tab_item, FALSE);

  CHECK(nb_win_test_window_set_next_submit_retry(w, 1) == 1);
  CHECK(submit(w) == NB_SUBMIT_RETRY);
  const int32_t before_retry = notifications();
  nodes[option].flags &= ~selected;
  publish_nodes(-1);
  CHECK(notifications() == before_retry);
  check_selected(list_item, TRUE);
  CHECK(submit(w) == NB_SUBMIT_ACCEPTED);
  CHECK(notifications() > before_retry);
  check_selected(list_item, FALSE);

  const int32_t before_value = notifications();
  nodes[combo].value = u"Red";
  publish_nodes(-1);
  CHECK(notifications() > before_value);
  check_read_only_value(L"Red");
  const int32_t after_value = notifications();
  publish_nodes(-1);
  CHECK(notifications() == after_value);

  nodes[combo].value = u"Blue";
  publish_nodes(-1);
  const int32_t before_value_retry = notifications();
  CHECK(nb_win_test_window_set_next_submit_retry(w, 1) == 1);
  CHECK(submit(w) == NB_SUBMIT_RETRY);
  nodes[combo].value = u"Red";
  publish_nodes(-1);
  CHECK(notifications() == before_value_retry);
  check_read_only_value(L"Blue");
  CHECK(submit(w) == NB_SUBMIT_ACCEPTED);
  CHECK(notifications() > before_value_retry);
  check_read_only_value(L"Red");

  check_bool_property(panel, UIA_IsKeyboardFocusablePropertyId, false);
  CHECK(fragments[panel]->SetFocus() == not_supported);
  CHECK(poll_all(app).empty());
  nodes[panel].flags = press;
  publish_nodes(-1);
  CHECK(fragments[panel]->SetFocus() == not_enabled);
  CHECK(poll_all(app).empty());

  const auto check_stale_patterns = [&](HRESULT expected) {
    ExpandCollapseState state = ExpandCollapseState_Collapsed;
    CHECK(expand->get_ExpandCollapseState(&state) == expected);
    CHECK(expand->Expand() == expected);
    CHECK(expand->Collapse() == expected);
    for (auto *item : {tab_item, list_item}) {
      BOOL is_selected = FALSE;
      IRawElementProviderSimple *container = nullptr;
      CHECK(item->get_IsSelected(&is_selected) == expected);
      CHECK(item->get_SelectionContainer(&container) == expected && container == nullptr);
      CHECK(item->Select() == expected);
      CHECK(item->AddToSelection() == expected);
      CHECK(item->RemoveFromSelection() == expected);
    }
    CHECK(poll_all(app).empty());
  };
  for (const auto i : {tab, combo, option}) {
    nodes[i].role = 2U;
    nodes[i].flags = enabled | press;
  }
  publish_nodes(-1);
  check_stale_patterns(not_supported);
  CHECK(publish(w, build_ax(++rev, -1, {}, NB_AX_VERSION_V7)) == 1);
  check_stale_patterns(kElementNotAvailable);

  expand->Release();
  list_item->Release();
  tab_item->Release();
  for (auto *provider : providers) provider->Release();
  for (auto *fragment : fragments) fragment->Release();
  root_fragment->Release();
  root->Release();
  nb_host_window_destroy(w);
  drain(app);
}

void check_uia_v4_validation(int64_t w, uint32_t rev, const AxNodeSpec &owner) {
  constexpr uint16_t versions[] = {NB_AX_VERSION, NB_AX_VERSION_V2, NB_AX_VERSION_V3};
  constexpr uint32_t roles[] = {NB_AX_ROLE_TOOLTIP, NB_AX_ROLE_STATUS, NB_AX_ROLE_MODAL_DIALOG};
  constexpr uint32_t flags[] = {
      NB_AX_NODE_FLAG_FOCUSED, NB_AX_NODE_FLAG_PRESS, NB_AX_NODE_FLAG_SETTABLE, NB_AX_NODE_FLAG_FOCUSABLE,
      NB_AX_NODE_FLAG_CHECKED, NB_AX_NODE_FLAG_SELECTED, NB_AX_NODE_FLAG_EXPANDED, NB_AX_NODE_FLAG_ACTIVE,
  };
  const auto rejects_v4 = [&](const std::vector<AxNodeSpec> &nodes, int32_t focused_idx = -1) {
    CHECK(publish(w, build_ax(rev, focused_idx, nodes, NB_AX_VERSION_V7)) == 0);
  };

  // The committed owner has a one-unit value, so all three nonempty value modes
  // have valid backing data even when the candidate changes its role.
  const uint16_t value[] = {'x'};
  CHECK(nb_host_window_ax_stage_value_chunk(w, rev, owner.pk, 0, value, 1, 1) == 1);
  for (const uint32_t role : roles) {
    AxNodeSpec node = owner;
    node.role = role;
    node.row_index = -1;
    node.vmode = NB_AX_VALUE_MODE_EMPTY;
    for (const uint16_t version : versions) {
      CHECK(publish(w, build_ax(rev, -1, {node}, version)) == 0);
    }
    for (const uint32_t flag : flags) {
      node.flags = NB_AX_NODE_FLAG_ENABLED | flag;
      rejects_v4({node}, flag == NB_AX_NODE_FLAG_FOCUSED ? 0 : -1);
    }
    node.flags = NB_AX_NODE_FLAG_ENABLED;
    node.total_cu = 1;
    for (const uint32_t mode : {NB_AX_VALUE_MODE_INLINE, NB_AX_VALUE_MODE_UNCHANGED, NB_AX_VALUE_MODE_EXTERNAL}) {
      node.vmode = mode;
      rejects_v4({node});
    }
  }
  AxNodeSpec unknown = owner;
  unknown.role = NB_AX_ROLE_MAX_V7 + 1;
  unknown.vmode = NB_AX_VALUE_MODE_EMPTY;
  rejects_v4({unknown});

  AxNodeSpec tooltip = {0x70, -1, NB_AX_ROLE_TOOLTIP, 0, 0, 80, 24, 0, u"Tip", u"", 0, 0, 1};
  rejects_v4({tooltip, owner});
  rejects_v4({owner, tooltip});
  tooltip.row_index = 0;
  for (const uint32_t role : roles) {
    AxNodeSpec invalid_owner = tooltip;
    invalid_owner.pk = owner.pk;
    invalid_owner.role = role;
    invalid_owner.row_index = -1;
    rejects_v4({invalid_owner, tooltip});
  }
}

// --- (7) NBAX v4 overlay providers and live region notifications -------------------------------
void test_uia_v4(int64_t app) {
  constexpr uint32_t caps = NB_SHELLCAP_NBAX_V7;
  CHECK((nb_host_shell_caps(app) & caps) == caps);
  uint32_t versions[NB_PROTO_VERSION_COUNT] = {};
  CHECK(nb_host_protocol_versions(versions) == 1 && versions[4] == 1U);
  const int64_t w = nb_win_test_create_logical_window(app, 800, 600, 1.0f);
  CHECK(w != 0);
  CHECK(submit(w) == NB_SUBMIT_ACCEPTED);

  constexpr uint32_t enabled = NB_AX_NODE_FLAG_ENABLED;
  const AxNodeSpec owner = {0x61, -1, 3U, 0, 0, 80, 24, enabled, u"Field", u"x", NB_AX_VALUE_MODE_INLINE, 0};
  const AxNodeSpec legacy_dialog = {0x62, -1, 10U, 0, 24, 80, 24, enabled, u"Dialog", u"", 0, 0};
  const AxNodeSpec modal = {0x63, -1, NB_AX_ROLE_MODAL_DIALOG, 0, 48, 80, 24, enabled, u"Modal", u"", 0, 0};
  const AxNodeSpec tooltip = {0x100000064ULL, -1, NB_AX_ROLE_TOOLTIP, 0, 72, 80, 24, enabled, u"Hint", u"", 0, 0, 0};
  const AxNodeSpec status = {0x65, -1, NB_AX_ROLE_STATUS, 0, 96, 80, 24, enabled, u"Saved", u"", 0, 0};
  auto *root = nb_win_uia_test_root(ctx(w));
  CHECK(root != nullptr);
  auto *root_fragment = uia_interface<IRawElementProviderFragment>(root);
  uint32_t rev = 0;
  const auto notifications = [&] { return nb_win_uia_test_notification_count(ctx(w)); };
  // The counter includes structure, state and focus events as well as live region events.
  const auto commit = [&](const std::vector<AxNodeSpec> &nodes, int32_t structure_events, int32_t live_events = 0) {
    const int32_t before = notifications();
    CHECK(publish(w, build_ax(++rev, -1, nodes, NB_AX_VERSION_V7)) == 1);
    CHECK(notifications() - before == structure_events + live_events);
    IRawElementProviderFragment *focus = nullptr;
    CHECK(root->GetFocus(&focus) == S_OK && focus == nullptr);
  };

  commit({owner, legacy_dialog}, 1);
  const int32_t before_rejections = notifications();
  check_uia_v4_validation(w, rev + 1, owner);
  CHECK(submit(w) == NB_SUBMIT_ACCEPTED);
  CHECK(notifications() == before_rejections);
  auto *owner_fragment = uia_navigate(root_fragment, NavigateDirection_FirstChild);
  CHECK(owner_fragment != nullptr);
  check_uia_packed_id(owner_fragment, owner.pk);
  auto *legacy_fragment = uia_navigate(owner_fragment, NavigateDirection_NextSibling);
  CHECK(legacy_fragment != nullptr);
  check_uia_packed_id(legacy_fragment, legacy_dialog.pk);
  CHECK(uia_navigate(legacy_fragment, NavigateDirection_NextSibling) == nullptr);
  auto *owner_provider = uia_interface<IRawElementProviderSimple>(owner_fragment);
  auto *legacy_provider = uia_interface<IRawElementProviderSimple>(legacy_fragment);
  auto *owner_value = uia_pattern<IValueProvider>(owner_provider, UIA_ValuePatternId);
  BSTR text = nullptr;
  CHECK(owner_value->get_Value(&text) == S_OK && text != nullptr && std::wstring(text) == L"x");
  SysFreeString(text);
  owner_value->Release();

  std::vector<AxNodeSpec> nodes = {owner, legacy_dialog, modal, tooltip};
  commit(nodes, 3);
  auto *modal_fragment = uia_navigate(legacy_fragment, NavigateDirection_NextSibling);
  CHECK(modal_fragment != nullptr);
  auto *tooltip_fragment = uia_navigate(modal_fragment, NavigateDirection_NextSibling);
  CHECK(tooltip_fragment != nullptr);
  auto *modal_provider = uia_interface<IRawElementProviderSimple>(modal_fragment);
  auto *tooltip_provider = uia_interface<IRawElementProviderSimple>(tooltip_fragment);
  check_uia_control_type(modal_provider, UIA_PaneControlTypeId);
  check_uia_control_type(tooltip_provider, UIA_ToolTipControlTypeId);
  const auto check_text = [](IRawElementProviderSimple *provider, PROPERTYID id, const wchar_t *expected) {
    VARIANT value{};
    CHECK(provider->GetPropertyValue(id, &value) == S_OK);
    if (expected) {
      CHECK(value.vt == VT_BSTR && value.bstrVal != nullptr &&
            std::wstring(value.bstrVal, SysStringLen(value.bstrVal)) == expected);
    } else {
      CHECK(value.vt == VT_EMPTY);
    }
    CHECK(VariantClear(&value) == S_OK);
  };
  check_text(tooltip_provider, UIA_NamePropertyId, L"Hint");
  VARIANT is_dialog{};
  CHECK(modal_provider->GetPropertyValue(UIA_IsDialogPropertyId, &is_dialog) == S_OK);
  CHECK(is_dialog.vt == VT_BOOL && is_dialog.boolVal == VARIANT_TRUE);
  CHECK(VariantClear(&is_dialog) == S_OK);
  CHECK(legacy_provider->GetPropertyValue(UIA_IsDialogPropertyId, &is_dialog) == S_OK);
  CHECK(is_dialog.vt == VT_EMPTY);
  CHECK(VariantClear(&is_dialog) == S_OK);
  const auto check_description = [&](bool linked) {
    VARIANT described_by{};
    CHECK(owner_provider->GetPropertyValue(UIA_DescribedByPropertyId, &described_by) == S_OK);
    if (linked) {
      CHECK(described_by.vt == (VT_UNKNOWN | VT_ARRAY));
      check_uia_provider_array(described_by.parray, tooltip.pk);
    } else {
      CHECK(described_by.vt == VT_EMPTY);
    }
    CHECK(VariantClear(&described_by) == S_OK);
    check_text(owner_provider, UIA_HelpTextPropertyId, linked ? L"Hint" : nullptr);
  };
  check_description(true);

  AxNodeSpec duplicate_tip = tooltip;
  duplicate_tip.pk++;
  duplicate_tip.label = u"Second hint";
  nodes.push_back(duplicate_tip);
  commit(nodes, 1);
  check_description(true);
  nodes.pop_back();
  commit(nodes, 1);
  check_description(true);
  nodes.pop_back();
  commit(nodes, 3);
  check_description(false);
  nodes.push_back(tooltip);
  commit(nodes, 3);
  check_description(true);
  nodes.back().row_index = -1;
  commit(nodes, 2);
  check_description(false);
  check_text(tooltip_provider, UIA_NamePropertyId, L"Hint");

  nodes.push_back(status);
  nodes.back().row_count = 1;
  commit(nodes, 1, 1);
  commit(nodes, 0);
  auto *status_fragment = uia_navigate(tooltip_fragment, NavigateDirection_NextSibling);
  CHECK(status_fragment != nullptr);
  auto *status_provider = uia_interface<IRawElementProviderSimple>(status_fragment);
  check_uia_control_type(status_provider, UIA_StatusBarControlTypeId);
  VARIANT live_setting{};
  CHECK(status_provider->GetPropertyValue(UIA_LiveSettingPropertyId, &live_setting) == S_OK);
  CHECK(live_setting.vt == VT_I4 && live_setting.lVal == Polite);
  CHECK(VariantClear(&live_setting) == S_OK);

  constexpr PATTERNID patterns[] = {UIA_InvokePatternId, UIA_TogglePatternId, UIA_ValuePatternId,
                                    UIA_SelectionPatternId, UIA_SelectionItemPatternId, UIA_ExpandCollapsePatternId};
  constexpr PROPERTYID focus_properties[] = {UIA_IsKeyboardFocusablePropertyId, UIA_HasKeyboardFocusPropertyId};
  drain(app);
  const int32_t before_actions = notifications();
  for (auto *fragment : {tooltip_fragment, status_fragment, modal_fragment}) {
    auto *provider = uia_interface<IRawElementProviderSimple>(fragment);
    for (const PATTERNID id : patterns) {
      IUnknown *pattern = nullptr;
      CHECK(provider->GetPatternProvider(id, &pattern) == S_OK && pattern == nullptr);
    }
    for (const PROPERTYID id : focus_properties) {
      VARIANT value{};
      CHECK(provider->GetPropertyValue(id, &value) == S_OK);
      CHECK(value.vt == VT_BOOL && value.boolVal == VARIANT_FALSE);
      CHECK(VariantClear(&value) == S_OK);
    }
    CHECK(fragment->SetFocus() == static_cast<HRESULT>(0x80040204UL));
    provider->Release();
  }
  CHECK(poll_all(app).empty());
  CHECK(notifications() == before_actions);

  for (size_t i = 2; i < nodes.size(); ++i) nodes[i].flags = 0;
  commit(nodes, 0);
  for (auto *provider : {tooltip_provider, status_provider, modal_provider}) {
    VARIANT value{};
    CHECK(provider->GetPropertyValue(UIA_IsEnabledPropertyId, &value) == S_OK);
    CHECK(value.vt == VT_BOOL && value.boolVal == VARIANT_FALSE);
    CHECK(VariantClear(&value) == S_OK);
  }
  const AxNodeSpec hidden_status = nodes.back();
  nodes.pop_back();
  commit(nodes, 1);
  nodes.push_back(hidden_status);
  commit(nodes, 1);
  nodes.back().label = u"Updated";
  nodes.back().row_count = 2;
  commit(nodes, 0, 1);
  nodes.back().pk++;
  nodes.back().row_count = 3;
  commit(nodes, 1, 1);
  nodes.back().label.clear();
  commit(nodes, 0);
  nodes.back().row_count = 4;
  nodes.back().label = u"Updated";
  commit(nodes, 0, 1);

  AxNodeSpec duplicate_status = status;
  duplicate_status.pk += 2;
  duplicate_status.label = u"Second status";
  duplicate_status.row_count = 5;
  nodes.push_back(duplicate_status);
  commit(nodes, 1, 1);
  std::vector<uint64_t> spoken;
  nb_win_uia_test_status_log(ctx(w), &spoken);
  nodes.back().row_count = 6;
  nodes.back().label = u"Changed second status";
  commit(nodes, 0, 1);
  CHECK(spoken == std::vector<uint64_t>{duplicate_status.pk});
  spoken.clear();
  nodes[nodes.size()-2].label = u"First";
  nodes.back().label = u"Second";
  nodes[nodes.size()-2].row_count = 7;
  nodes.back().row_count = 8;
  commit(nodes, 0, 2);
  for (int i = 0; i < 30; ++i) commit(nodes, 0);
  CHECK((spoken == std::vector<uint64_t>{nodes[nodes.size()-2].pk, duplicate_status.pk}));
  nb_win_uia_test_status_log(ctx(w), nullptr);
  nodes.pop_back();
  commit(nodes, 1);

  ctx(w)->in_live_sizing = true;
  CHECK(submit(w) == NB_SUBMIT_ACCEPTED);
  nodes.back().label = u"Resizing";
  nodes.back().row_count = 10;
  commit(nodes, 0);
  nodes.back().label = u"Resized";
  nodes.back().row_count = 11;
  commit(nodes, 0);
  const int32_t before_sizing_end = notifications();
  ctx(w)->in_live_sizing = false;
  nb_win_uia_on_live_sizing_end(ctx(w));
  CHECK(notifications() - before_sizing_end == 1);
  commit(nodes, 0);

  CHECK(nb_host_window_ax_is_active(w) == 1);
  CHECK(nb_host_window_ax_check_inactivity(w, nb_host_now_ns() + 31000000000ULL) == 1);
  CHECK(nb_host_window_ax_is_active(w) == 0);
  CHECK(uia_navigate(root_fragment, NavigateDirection_FirstChild) == nullptr);
  commit(nodes, 1);

  status_provider->Release();
  status_fragment->Release();
  tooltip_provider->Release();
  tooltip_fragment->Release();
  modal_provider->Release();
  modal_fragment->Release();
  legacy_provider->Release();
  legacy_fragment->Release();
  owner_provider->Release();
  owner_fragment->Release();
  root_fragment->Release();
  root->Release();
  nb_host_window_destroy(w);
  drain(app);
}

// --- (7b) NBAX v5 error semantics -----------------------------------------------------------------
// The UIA side of aria-invalid / aria-errormessage, matching the macOS AXHelp bridge: the
// ErrorMessage is Text, an invalid control reports IsDataValidForForm false, is described by its
// first ErrorMessage, and reads "Invalid value" when it has none.
void test_uia_v5(int64_t app) {
  CHECK((nb_host_shell_caps(app) & NB_SHELLCAP_NBAX_V7) != 0U);
  const int64_t w = nb_win_test_create_logical_window(app, 800, 600, 1.0f);
  CHECK(w != 0);
  CHECK(submit(w) == NB_SUBMIT_ACCEPTED);

  constexpr uint32_t enabled = NB_AX_NODE_FLAG_ENABLED;
  constexpr uint32_t invalid = NB_AX_NODE_FLAG_INVALID;
  AxNodeSpec field = {0x81, -1, 3U, 0, 0, 80, 24, enabled | invalid, u"Email", u"x", NB_AX_VALUE_MODE_INLINE, 0};
  const AxNodeSpec error = {
      0x82, -1, NB_AX_ROLE_ERROR_MESSAGE, 0, 24, 80, 24, enabled, u"Required", u"", NB_AX_VALUE_MODE_EMPTY, 0, 0};
  AxNodeSpec duplicate = error;
  duplicate.pk = 0x83;
  duplicate.label = u"Second reason";
  const AxNodeSpec tooltip = {
      0x84, -1, NB_AX_ROLE_TOOLTIP, 0, 48, 80, 24, enabled, u"Hint", u"", NB_AX_VALUE_MODE_EMPTY, 0, 0};
  auto *root = nb_win_uia_test_root(ctx(w));
  CHECK(root != nullptr);
  auto *root_fragment = uia_interface<IRawElementProviderFragment>(root);
  uint32_t rev = 0;
  const auto notifications = [&] { return nb_win_uia_test_notification_count(ctx(w)); };
  const auto commit = [&](const std::vector<AxNodeSpec> &nodes) {
    CHECK(publish(w, build_ax(++rev, -1, nodes, NB_AX_VERSION_V7)) == 1);
  };
  const auto check_text = [](IRawElementProviderSimple *provider, PROPERTYID id, const wchar_t *expected) {
    VARIANT value{};
    CHECK(provider->GetPropertyValue(id, &value) == S_OK);
    if (expected) {
      CHECK(value.vt == VT_BSTR && value.bstrVal != nullptr &&
            std::wstring(value.bstrVal, SysStringLen(value.bstrVal)) == expected);
    } else {
      CHECK(value.vt == VT_EMPTY);
    }
    CHECK(VariantClear(&value) == S_OK);
  };
  const auto check_valid = [](IRawElementProviderSimple *provider, bool expected) {
    VARIANT value{};
    CHECK(provider->GetPropertyValue(UIA_IsDataValidForFormPropertyId, &value) == S_OK);
    CHECK(value.vt == VT_BOOL && value.boolVal == (expected ? VARIANT_TRUE : VARIANT_FALSE));
    CHECK(VariantClear(&value) == S_OK);
  };
  const auto check_described = [](IRawElementProviderSimple *provider, const std::vector<uint64_t> &pks) {
    VARIANT value{};
    CHECK(provider->GetPropertyValue(UIA_DescribedByPropertyId, &value) == S_OK);
    if (pks.empty()) {
      CHECK(value.vt == VT_EMPTY);
    } else {
      CHECK(value.vt == (VT_UNKNOWN | VT_ARRAY) && value.parray != nullptr);
      LONG lower = 0;
      LONG upper = -1;
      CHECK(SafeArrayGetLBound(value.parray, 1U, &lower) == S_OK);
      CHECK(SafeArrayGetUBound(value.parray, 1U, &upper) == S_OK);
      CHECK(static_cast<size_t>(upper - lower + 1) == pks.size());
      for (size_t i = 0; i < pks.size(); i++) {
        LONG at = lower + static_cast<LONG>(i);
        IUnknown *item = nullptr;
        CHECK(SafeArrayGetElement(value.parray, &at, &item) == S_OK && item != nullptr);
        check_uia_packed_id(item, pks[i]);
        item->Release();
      }
    }
    CHECK(VariantClear(&value) == S_OK);
  };

  AxNodeSpec legacy_field = field;
  legacy_field.flags = enabled;
  const AxNodeSpec legacy_hint = {
      0x85, -1, NB_AX_ROLE_TOOLTIP, 0, 48, 80, 24, enabled, u"Old hint", u"", NB_AX_VALUE_MODE_EMPTY, 0, 0};
  CHECK(publish(w, build_ax(++rev, -1, {legacy_field}, NB_AX_VERSION_V7)) == 1);
  auto *field_fragment = uia_navigate(root_fragment, NavigateDirection_FirstChild);
  CHECK(field_fragment != nullptr);
  check_uia_packed_id(field_fragment, field.pk);
  auto *field_provider = uia_interface<IRawElementProviderSimple>(field_fragment);
  check_valid(field_provider, true);
  for (bool tip : {false, true}) {
    auto hinted = legacy_field;
    hinted.flags |= NB_AX_NODE_PLACEHOLDER | NB_AX_NODE_SHORTCUT;
    std::vector<AxNodeSpec> nodes{hinted};
    if (tip) nodes.push_back(legacy_hint);
    auto packet = build_ax(++rev, -1, nodes);
    NbAxHeader h{};
    std::memcpy(&h, packet.data(), sizeof(h));
    // A separate slice of the pool, "mail" inside "Email".
    packet.insert(packet.begin() + h.str_pool_off, {2,0,0,0,4,0,0,0,0,0,0,0,1,0,0,0});
    h.str_pool_off += 16;
    h.total_bytes += 16;
    std::memcpy(packet.data(), &h, sizeof(h));
    CHECK(publish(w, packet) == 1);
    check_text(field_provider, UIA_NamePropertyId, L"Email");
    check_text(field_provider, UIA_AcceleratorKeyPropertyId, L"E");
    check_text(field_provider, UIA_HelpTextPropertyId, tip ? L"Old hint" : L"mail");
  }
  CHECK(publish(w, build_ax(++rev, -1, {legacy_field, legacy_hint}, NB_AX_VERSION_V7)) == 1);
  const int32_t before_legacy_reword = notifications();
  AxNodeSpec reworded_hint = legacy_hint;
  reworded_hint.label = u"New hint";
  CHECK(publish(w, build_ax(++rev, -1, {legacy_field, reworded_hint}, NB_AX_VERSION_V7)) == 1);
  CHECK(notifications() == before_legacy_reword + 1);
  check_valid(field_provider, true);
  check_text(field_provider, UIA_HelpTextPropertyId, L"New hint");
  // A Tooltip with an empty label still supplies HelpText, as an empty string.
  AxNodeSpec empty_hint = legacy_hint;
  empty_hint.label = u"";
  CHECK(publish(w, build_ax(++rev, -1, {legacy_field, empty_hint}, NB_AX_VERSION_V7)) == 1);
  check_text(field_provider, UIA_HelpTextPropertyId, L"");

  commit({field, error, duplicate});
  auto *error_fragment = uia_navigate(field_fragment, NavigateDirection_NextSibling);
  CHECK(error_fragment != nullptr);
  check_uia_packed_id(error_fragment, error.pk);
  auto *error_provider = uia_interface<IRawElementProviderSimple>(error_fragment);
  check_uia_control_type(error_provider, UIA_TextControlTypeId);
  check_text(error_provider, UIA_NamePropertyId, L"Required");
  check_valid(field_provider, false);
  // Only the first ErrorMessage in packet order describes the control.
  check_described(field_provider, {error.pk});
  check_text(field_provider, UIA_HelpTextPropertyId, L"Required");

  AxNodeSpec described_tooltip = tooltip;
  described_tooltip.row_index = 0;
  commit({field, error, duplicate, described_tooltip});
  check_described(field_provider, {described_tooltip.pk, error.pk});
  check_text(field_provider, UIA_HelpTextPropertyId, L"Hint Required");

  // The control stays invalid and keeps focus while its reason changes: a client waiting on
  // events still hears the new reason, then that the reason is gone.
  AxNodeSpec reason = error;
  commit({field, reason});
  int32_t before = notifications();
  reason.label = u"Already taken";
  commit({field, reason});
  CHECK(notifications() - before == 1);  // HelpText
  check_text(field_provider, UIA_HelpTextPropertyId, L"Already taken");
  check_described(field_provider, {reason.pk});
  before = notifications();
  reason.row_index = -1;
  commit({field, reason});
  CHECK(notifications() - before == 2);  // HelpText and DescribedBy
  check_valid(field_provider, false);
  check_described(field_provider, {});
  check_text(field_provider, UIA_HelpTextPropertyId, L"Invalid value");

  // Invalid with nothing to read still says so.
  commit({field});
  check_valid(field_provider, false);
  check_described(field_provider, {});
  check_text(field_provider, UIA_HelpTextPropertyId, L"Invalid value");

  // An ErrorMessage may only name a control published invalid; clearing the bit flips validity.
  field.flags = enabled;
  CHECK(publish(w, build_ax(rev + 1U, -1, {field, error}, NB_AX_VERSION_V5)) == 0);
  before = notifications();
  commit({field});
  CHECK(notifications() - before == 2);  // IsDataValidForForm and HelpText
  check_valid(field_provider, true);
  check_described(field_provider, {});
  check_text(field_provider, UIA_HelpTextPropertyId, nullptr);

  error_provider->Release();
  error_fragment->Release();
  field_provider->Release();
  field_fragment->Release();
  root_fragment->Release();
  root->Release();
  nb_host_window_destroy(w);
  drain(app);
}

// --- (7c) NBAX v6 roles ---------------------------------------------------------------------------
void check_uia_v6_validation(int64_t w) {
  constexpr uint32_t enabled = NB_AX_NODE_FLAG_ENABLED;
  AxNodeSpec node = {0xa0, -1, NB_AX_ROLE_LINK, 0, 0, 80, 24, enabled, u"Node", u"", 0, 0, -1};
  const auto rejects = [&](uint32_t role, uint32_t flags, int32_t index) {
    node.role = role;
    node.flags = flags;
    node.row_index = index;
    CHECK(publish(w, build_ax(1, -1, {node}, NB_AX_VERSION_V7)) == 0);
  };
  for (uint32_t role = NB_AX_ROLE_LINK; role <= NB_AX_ROLE_TREE_ITEM; ++role) {
    node.role = role;
    node.flags = enabled;
    node.row_index = role == NB_AX_ROLE_HEADING || role == NB_AX_ROLE_TREE_ITEM ? 1
                     : role == NB_AX_ROLE_SLIDER                                ? 0
                                                                                : -1;
    CHECK(publish(w, build_ax(1, -1, {node}, NB_AX_VERSION_V5)) == 0);
    rejects(role, enabled | NB_AX_NODE_FLAG_INVALID, node.row_index);
  }
  rejects(NB_AX_ROLE_MAX_V7 + 1U, enabled, -1);
  rejects(NB_AX_ROLE_SEPARATOR, enabled | NB_AX_NODE_FLAG_PRESS, -1);
  rejects(NB_AX_ROLE_SLIDER, enabled, -1);
  rejects(NB_AX_ROLE_SLIDER, enabled, 10001);
  rejects(NB_AX_ROLE_SLIDER, NB_AX_NODE_FLAG_SETTABLE, 0);
  rejects(NB_AX_ROLE_SLIDER, NB_AX_NODE_FLAG_STEPPABLE, 0);
  for (const int32_t steps : {10001, 10001 << 16, -1}) {
    node.row_count = steps;
    rejects(NB_AX_ROLE_SLIDER, enabled, 0);
  }
  node.row_count = 0;
  rejects(NB_AX_ROLE_PROGRESS_BAR, enabled, -2);
  rejects(NB_AX_ROLE_HEADING, enabled, 0);
  rejects(NB_AX_ROLE_TREE_ITEM, enabled, 0);
  rejects(NB_AX_ROLE_TREE_ITEM, enabled | NB_AX_NODE_FLAG_EXPANDED, 1);
  rejects(NB_AX_ROLE_DISCLOSURE, enabled | NB_AX_NODE_FLAG_EXPANDABLE, -1);
}

void test_uia_v6(int64_t app) {
  const HRESULT not_enabled = static_cast<HRESULT>(0x80040200UL);
  const HRESULT not_supported = static_cast<HRESULT>(0x80040204UL);
  const HRESULT invalid_operation = static_cast<HRESULT>(0x80131509UL);
  constexpr uint32_t enabled = NB_AX_NODE_FLAG_ENABLED;
  constexpr uint32_t press = NB_AX_NODE_FLAG_PRESS;
  constexpr uint32_t focusable = NB_AX_NODE_FLAG_FOCUSABLE;
  constexpr uint32_t checked = NB_AX_NODE_FLAG_CHECKED;
  constexpr uint32_t selected = NB_AX_NODE_FLAG_SELECTED;
  constexpr uint32_t expanded = NB_AX_NODE_FLAG_EXPANDED;
  constexpr uint32_t active = NB_AX_NODE_FLAG_ACTIVE;
  constexpr uint32_t expandable = NB_AX_NODE_FLAG_EXPANDABLE;
  constexpr uint32_t settable = NB_AX_NODE_FLAG_SETTABLE;
  constexpr uint32_t steppable = NB_AX_NODE_FLAG_STEPPABLE;
  constexpr uint32_t text = NB_AX_VALUE_MODE_INLINE;
  CHECK((nb_host_shell_caps(app) & NB_SHELLCAP_NBAX_V7) != 0U);
  const int64_t w = nb_win_test_create_logical_window(app, 800, 600, 1.0f);
  CHECK(w != 0);
  CHECK(submit(w) == NB_SUBMIT_ACCEPTED);
  check_uia_v6_validation(w);

  enum NodeIndex {
    link, toggle, disclosure, slider, disabled_slider, progress, busy, separator, toolbar, menu_bar, image,
    heading, deep_heading, tree, branch, tree_group, leaf,
  };
  // The leaf sits under a plain Group: its container is the Tree, not its parent.
  std::vector<AxNodeSpec> nodes = {
      {0xa1, -1, NB_AX_ROLE_LINK, 0, 0, 80, 24, enabled | press | focusable, u"Docs", u"", 0, 0, -1},
      {0xa2, -1, NB_AX_ROLE_TOGGLE_BUTTON, 0, 24, 80, 24, enabled | press | focusable | checked, u"Bold", u"", 0, 0, -1},
      {0xa3, -1, NB_AX_ROLE_DISCLOSURE, 0, 48, 80, 24, enabled | press | focusable, u"More", u"", 0, 0, -1},
      {0xa4, -1, NB_AX_ROLE_SLIDER, 0, 72, 80, 24, enabled | focusable | settable | steppable, u"Volume",
       u"3 of 10", text, 0, 3000, 250 | (2000 << 16)},
      {0xa5, -1, NB_AX_ROLE_SLIDER, 0, 96, 80, 24, 0U, u"Locked", u"", 0, 0, 5000},
      {0xa6, -1, NB_AX_ROLE_PROGRESS_BAR, 0, 120, 80, 24, enabled, u"Copy", u"42%", text, 0, 4200},
      {0xa7, -1, NB_AX_ROLE_PROGRESS_BAR, 0, 144, 80, 24, enabled, u"Busy", u"", 0, 0, -1},
      {0xa8, -1, NB_AX_ROLE_SEPARATOR, 0, 168, 80, 2, enabled, u"", u"", 0, 0, -1},
      {0xa9, -1, NB_AX_ROLE_TOOLBAR, 0, 170, 80, 24, enabled, u"Tools", u"", 0, 0, -1},
      {0xaa, -1, NB_AX_ROLE_MENU_BAR, 0, 194, 80, 24, enabled, u"Menu", u"", 0, 0, -1},
      {0xab, -1, NB_AX_ROLE_IMAGE, 0, 218, 80, 24, enabled, u"Logo", u"", 0, 0, -1},
      {0xac, -1, NB_AX_ROLE_HEADING, 0, 242, 80, 24, enabled, u"Title", u"", 0, 0, 2},
      {0xad, -1, NB_AX_ROLE_HEADING, 0, 266, 80, 24, enabled, u"Deep", u"", 0, 0, 12},
      {0xae, -1, NB_AX_ROLE_TREE, 0, 290, 80, 96, enabled | focusable, u"Files", u"", 0, 0, -1},
      {0x1000000afULL, tree, NB_AX_ROLE_TREE_ITEM, 0, 290, 80, 24,
       enabled | press | selected | active | expandable, u"src", u"", 0, 0, 1},
      {0xb0, tree, 1U, 0, 314, 80, 24, enabled, u"", u"", 0, 0, -1},
      {0xb1, tree_group, NB_AX_ROLE_TREE_ITEM, 0, 314, 80, 24, enabled | press, u"main.mbt", u"", 0, 0, 2},
  };
  uint32_t rev = 0;
  const auto notifications = [&] { return nb_win_uia_test_notification_count(ctx(w)); };
  const auto commit = [&](int32_t focused_idx) {
    const int32_t before = notifications();
    CHECK(publish(w, build_ax(++rev, focused_idx, nodes, NB_AX_VERSION_V7)) == 1);
    return notifications() - before;
  };
  (void)commit(-1);
  auto *root = nb_win_uia_test_root(ctx(w));
  CHECK(root != nullptr);
  auto *root_fragment = uia_interface<IRawElementProviderFragment>(root);
  std::vector<IRawElementProviderFragment *> fragments;
  std::vector<IRawElementProviderSimple *> providers;
  std::vector<IRawElementProviderFragment *> last_child(nodes.size() + 1U, nullptr);
  for (const AxNodeSpec &node : nodes) {
    auto *parent = node.parent < 0 ? root_fragment : fragments[static_cast<size_t>(node.parent)];
    auto *&previous = last_child[static_cast<size_t>(node.parent + 1)];
    auto *fragment = previous ? uia_navigate(previous, NavigateDirection_NextSibling)
                              : uia_navigate(parent, NavigateDirection_FirstChild);
    CHECK(fragment != nullptr);
    check_uia_packed_id(fragment, node.pk);
    previous = fragment;
    fragments.push_back(fragment);
    providers.push_back(uia_interface<IRawElementProviderSimple>(fragment));
  }

  const std::pair<NodeIndex, long> types[] = {
      {link, UIA_HyperlinkControlTypeId},     {toggle, UIA_ButtonControlTypeId},
      {disclosure, UIA_ButtonControlTypeId},  {slider, UIA_SliderControlTypeId},
      {progress, UIA_ProgressBarControlTypeId}, {separator, UIA_SeparatorControlTypeId},
      {toolbar, UIA_ToolBarControlTypeId},    {menu_bar, UIA_MenuBarControlTypeId},
      {image, UIA_ImageControlTypeId},        {heading, UIA_TextControlTypeId},
      {tree, UIA_TreeControlTypeId},          {branch, UIA_TreeItemControlTypeId},
  };
  for (const auto &[node, type] : types) check_uia_control_type(providers[node], type);
  const auto check_patterns = [&](NodeIndex node, const std::vector<PATTERNID> &expected) {
    for (const PATTERNID id : {UIA_InvokePatternId, UIA_TogglePatternId, UIA_ExpandCollapsePatternId,
                               UIA_SelectionPatternId, UIA_SelectionItemPatternId, UIA_RangeValuePatternId,
                               UIA_ValuePatternId}) {
      IUnknown *pattern = nullptr;
      CHECK(providers[node]->GetPatternProvider(id, &pattern) == S_OK);
      bool wanted = false;
      for (const PATTERNID e : expected) wanted = wanted || e == id;
      CHECK((pattern != nullptr) == wanted);
      if (pattern) pattern->Release();
    }
  };
  check_patterns(link, {UIA_InvokePatternId});
  check_patterns(toggle, {UIA_TogglePatternId});
  check_patterns(disclosure, {UIA_ExpandCollapsePatternId});
  check_patterns(slider, {UIA_RangeValuePatternId, UIA_ValuePatternId});
  check_patterns(disabled_slider, {UIA_RangeValuePatternId});
  check_patterns(progress, {UIA_RangeValuePatternId, UIA_ValuePatternId});
  check_patterns(tree, {UIA_SelectionPatternId});
  check_patterns(branch, {UIA_ExpandCollapsePatternId, UIA_SelectionItemPatternId});
  check_patterns(leaf, {UIA_ExpandCollapsePatternId, UIA_SelectionItemPatternId});
  for (const NodeIndex node : {busy, separator, toolbar, menu_bar, image, heading}) check_patterns(node, {});
  const auto check_number = [&](NodeIndex node, PROPERTYID id, long expected) {
    VARIANT value{};
    CHECK(providers[node]->GetPropertyValue(id, &value) == S_OK);
    CHECK(expected == 0 ? value.vt == VT_EMPTY : (value.vt == VT_I4 && value.lVal == expected));
    CHECK(VariantClear(&value) == S_OK);
  };
  // 80052 is HeadingLevel2 and 80059 is HeadingLevel9, the deepest one UIA has.
  check_number(heading, UIA_HeadingLevelPropertyId, 80052);
  check_number(deep_heading, UIA_HeadingLevelPropertyId, 80059);
  check_number(leaf, UIA_HeadingLevelPropertyId, 0);
  check_number(branch, UIA_LevelPropertyId, 1);
  check_number(leaf, UIA_LevelPropertyId, 2);
  check_number(heading, UIA_LevelPropertyId, 0);
  drain(app);

  auto *invoke = uia_pattern<IInvokeProvider>(providers[link], UIA_InvokePatternId);
  CHECK(invoke->Invoke() == S_OK);
  check_uia_press(app, w, rev, nodes[link].pk);
  auto *toggle_provider = uia_pattern<IToggleProvider>(providers[toggle], UIA_TogglePatternId);
  ToggleState toggle_state = ToggleState_Indeterminate;
  CHECK(toggle_provider->get_ToggleState(&toggle_state) == S_OK && toggle_state == ToggleState_On);
  CHECK(toggle_provider->Toggle() == S_OK);
  check_uia_press(app, w, rev, nodes[toggle].pk);

  const auto check_range = [](IRangeValueProvider *range, double expected, BOOL read_only,
                              double small_step = 0.0, double large_step = 0.0) {
    double value = -1.0;
    double low = -1.0;
    double high = -1.0;
    BOOL actual = !read_only;
    CHECK(range->get_SmallChange(&value) == S_OK && value == small_step);
    CHECK(range->get_LargeChange(&value) == S_OK && value == large_step);
    CHECK(range->get_Value(&value) == S_OK && value == expected);
    CHECK(range->get_Minimum(&low) == S_OK && low == 0.0);
    CHECK(range->get_Maximum(&high) == S_OK && high == 100.0);
    CHECK(range->get_IsReadOnly(&actual) == S_OK && actual == read_only);
  };
  auto *range = uia_pattern<IRangeValueProvider>(providers[slider], UIA_RangeValuePatternId);
  check_range(range, 30.0, FALSE, 2.5, 20.0);
  // The app gets the target itself, however many steps away it is.
  const std::pair<double, const char *> targets[] = {
      {80.0, "8000"}, {29.0, "2900"}, {30.0, "3000"}, {33.337, "3334"}, {0.0, "0"}, {100.0, "10000"}};
  for (const auto &[target, basis_points] : targets) {
    CHECK(range->SetValue(target) == S_OK);
    check_uia_action(app, w, rev, nodes[slider].pk, NB_AX_ACTION_SET_RANGE, basis_points);
  }
  using Limits = std::numeric_limits<double>;
  for (const double refused : {100.5, -1.0, Limits::quiet_NaN(), Limits::infinity()}) {
    CHECK(range->SetValue(refused) == E_INVALIDARG);
  }
  CHECK(poll_all(app).empty());
  // The same slider puts its position in words, which nobody can write.
  auto *slider_text = uia_pattern<IValueProvider>(providers[slider], UIA_ValuePatternId);
  BOOL text_read_only = FALSE;
  CHECK(slider_text->get_IsReadOnly(&text_read_only) == S_OK && text_read_only == TRUE);
  CHECK(slider_text->SetValue(L"80") == not_supported);
  // A full queue refuses the request instead of dropping it.
  for (int i = 0; i < 256; i++) CHECK(range->SetValue(50.0) == S_OK);
  CHECK(range->SetValue(50.0) == invalid_operation);
  drain(app);
  CHECK(poll_all(app).empty());
  auto *locked = uia_pattern<IRangeValueProvider>(providers[disabled_slider], UIA_RangeValuePatternId);
  check_range(locked, 50.0, TRUE);
  CHECK(locked->SetValue(60.0) == not_enabled);
  locked->Release();
  auto *progress_range = uia_pattern<IRangeValueProvider>(providers[progress], UIA_RangeValuePatternId);
  check_range(progress_range, 42.0, TRUE);
  CHECK(progress_range->SetValue(50.0) == invalid_operation);
  CHECK(poll_all(app).empty());

  const auto expand_pattern = [&](NodeIndex node, ExpandCollapseState expected) {
    auto *expand = uia_pattern<IExpandCollapseProvider>(providers[node], UIA_ExpandCollapsePatternId);
    ExpandCollapseState state = ExpandCollapseState_PartiallyExpanded;
    CHECK(expand->get_ExpandCollapseState(&state) == S_OK && state == expected);
    return expand;
  };
  auto *disclosure_expand = expand_pattern(disclosure, ExpandCollapseState_Collapsed);
  CHECK(disclosure_expand->Expand() == S_OK);
  check_uia_action(app, w, rev, nodes[disclosure].pk, NB_AX_ACTION_EXPAND);
  auto *branch_expand = expand_pattern(branch, ExpandCollapseState_Collapsed);
  CHECK(branch_expand->Expand() == S_OK);
  check_uia_action(app, w, rev, nodes[branch].pk, NB_AX_ACTION_EXPAND);
  auto *leaf_expand = expand_pattern(leaf, ExpandCollapseState_LeafNode);
  CHECK(leaf_expand->Expand() == invalid_operation);
  CHECK(leaf_expand->Collapse() == invalid_operation);
  CHECK(poll_all(app).empty());

  auto *leaf_item = uia_pattern<ISelectionItemProvider>(providers[leaf], UIA_SelectionItemPatternId);
  BOOL is_selected = TRUE;
  CHECK(leaf_item->get_IsSelected(&is_selected) == S_OK && is_selected == FALSE);
  IRawElementProviderSimple *container = nullptr;
  CHECK(leaf_item->get_SelectionContainer(&container) == S_OK && container != nullptr);
  check_uia_packed_id(container, nodes[tree].pk);
  container->Release();
  CHECK(leaf_item->Select() == S_OK);
  check_uia_press(app, w, rev, nodes[leaf].pk);
  auto *selection = uia_pattern<ISelectionProvider>(providers[tree], UIA_SelectionPatternId);
  SAFEARRAY *items = nullptr;
  CHECK(selection->GetSelection(&items) == S_OK);
  check_uia_provider_array(items, nodes[branch].pk);
  CHECK(SafeArrayDestroy(items) == S_OK);

  // Focus stays on the Tree while its active item is what UIA reports as focused.
  const auto check_focus = [&](uint64_t expected_pk) {
    IRawElementProviderFragment *focus = nullptr;
    CHECK(root->GetFocus(&focus) == S_OK && focus != nullptr);
    check_uia_packed_id(focus, expected_pk);
    focus->Release();
  };
  nodes[tree].flags |= NB_AX_NODE_FLAG_FOCUSED;
  CHECK(commit(tree) == 1);
  check_focus(nodes[branch].pk);
  nodes[branch].flags &= ~(active | selected);
  nodes[leaf].flags |= active | selected;
  CHECK(commit(tree) == 3);  // focus and two IsSelected changes
  check_focus(nodes[leaf].pk);
  CHECK(commit(tree) == 0);
  check_focus(nodes[leaf].pk);
  nodes[tree].flags &= ~NB_AX_NODE_FLAG_FOCUSED;
  (void)commit(-1);
  nodes[tree].flags |= NB_AX_NODE_FLAG_FOCUSED;
  CHECK(commit(tree) == 1);
  check_focus(nodes[leaf].pk);
  CHECK(leaf_item->get_IsSelected(&is_selected) == S_OK && is_selected == TRUE);
  nodes[leaf].flags &= ~active;
  CHECK(commit(tree) == 1);
  check_focus(nodes[tree].pk);

  // Every state change is one event; a reworded value is another.
  nodes[toggle].flags &= ~checked;
  CHECK(commit(tree) == 1);
  nodes[disclosure].flags |= expanded;
  nodes[branch].flags |= expanded;
  CHECK(commit(tree) == 2);
  expand_pattern(branch, ExpandCollapseState_Expanded)->Release();
  CHECK(disclosure_expand->Collapse() == S_OK);
  check_uia_action(app, w, rev, nodes[disclosure].pk, NB_AX_ACTION_COLLAPSE);
  nodes[branch].flags &= ~(expanded | expandable);
  CHECK(commit(tree) == 1);
  expand_pattern(branch, ExpandCollapseState_LeafNode)->Release();
  nodes[slider].row_index = 4000;
  nodes[slider].value = u"4 of 10";
  CHECK(commit(tree) == 2);  // RangeValue.Value and Value.Value
  check_range(range, 40.0, FALSE, 2.5, 20.0);
  CHECK(commit(tree) == 0);

  // A pattern that comes or goes is one event, and a client still holding it is told so.
  nodes[busy].row_index = 1000;
  CHECK(commit(tree) == 1);
  check_patterns(busy, {UIA_RangeValuePatternId});
  nodes[progress].row_index = -1;
  CHECK(commit(tree) == 1);
  CHECK(commit(tree) == 0);
  check_patterns(progress, {UIA_ValuePatternId});
  double value = 0.0;
  BOOL read_only = FALSE;
  CHECK(progress_range->get_Value(&value) == not_supported);
  CHECK(progress_range->get_IsReadOnly(&read_only) == not_supported);
  CHECK(progress_range->SetValue(50.0) == not_supported);
  nodes[progress].row_index = 4300;
  CHECK(commit(tree) == 1);
  check_range(progress_range, 43.0, TRUE);
  nodes[slider].value.clear();
  CHECK(commit(tree) == 1);
  check_patterns(slider, {UIA_RangeValuePatternId});
  BSTR words = nullptr;
  CHECK(slider_text->get_Value(&words) == not_supported && words == nullptr);
  CHECK(slider_text->get_IsReadOnly(&read_only) == not_supported);
  nodes[link].flags &= ~press;
  CHECK(commit(tree) == 1);
  CHECK(commit(tree) == 0);
  CHECK(invoke->Invoke() == not_supported);

  // So is a level, down to the deepest one a heading has.
  nodes[leaf].row_index = 3;
  CHECK(commit(tree) == 1);
  check_number(leaf, UIA_LevelPropertyId, 3);
  nodes[heading].row_index = 3;
  CHECK(commit(tree) == 1);
  check_number(heading, UIA_HeadingLevelPropertyId, 80053);
  nodes[deep_heading].row_index = 11;
  CHECK(commit(tree) == 0);

  // A slider that only steps has no target to take, nor does the progress bar it turns into.
  nodes[slider].flags &= ~settable;
  CHECK(commit(tree) == 0);
  check_range(range, 40.0, TRUE, 2.5, 20.0);
  CHECK(range->SetValue(50.0) == invalid_operation);
  nodes[slider].role = NB_AX_ROLE_PROGRESS_BAR;
  nodes[slider].flags = enabled;
  // A control that is pressed some other way now does not answer the Invoke it once had.
  nodes[link].role = NB_AX_ROLE_CHECK_BOX;
  nodes[link].flags = enabled | press | focusable;
  CHECK(commit(tree) == 1);  // StructureChanged
  check_range(range, 40.0, TRUE);
  CHECK(range->SetValue(50.0) == invalid_operation);
  CHECK(invoke->Invoke() == not_supported);
  CHECK(poll_all(app).empty());

  drain(app);
  invoke->Release();
  slider_text->Release();
  selection->Release();
  leaf_item->Release();
  leaf_expand->Release();
  branch_expand->Release();
  disclosure_expand->Release();
  progress_range->Release();
  range->Release();
  toggle_provider->Release();
  for (auto *provider : providers) provider->Release();
  for (auto *fragment : fragments) fragment->Release();
  for (int fault = 1; fault <= NB_TEST_AX_BAD; ++fault) {
    std::vector<uint8_t> packet(NB_TEST_AX_SIZE + (fault == 3 ? 2 : 0));
    nb_test_ax_packet(packet.data(),rev+1,fault);
    CHECK(publish(w,packet)==0);
  }
  std::vector<uint8_t> packet(NB_TEST_AX_SIZE);
  nb_test_ax_packet(packet.data(),++rev,0);
  CHECK(publish(w,packet)==1);
  auto *grid_fragment = uia_navigate(root_fragment,NavigateDirection_FirstChild);
  auto *grid = uia_interface<IGridProvider>(grid_fragment);
  int count = 0;
  CHECK(grid->get_RowCount(&count)==S_OK && count==10000);
  CHECK(grid->get_ColumnCount(&count)==S_OK && count==3);
  IRawElementProviderSimple *cell = nullptr;
  CHECK(grid->GetItem(4999,2,&cell)==S_OK && cell);
  auto *cell_item = uia_interface<IGridItemProvider>(cell);
  auto *selected_cell = uia_interface<ISelectionItemProvider>(cell);
  BOOL selected_now = FALSE;
  CHECK(selected_cell->get_IsSelected(&selected_now)==S_OK && selected_now);
  selected_cell->Release();
  auto *selection_grid = uia_interface<ISelectionProvider>(grid_fragment);
  BOOL multiple_grid = TRUE;
  CHECK(selection_grid->get_CanSelectMultiple(&multiple_grid) == S_OK && !multiple_grid);
  SAFEARRAY *chosen = nullptr;
  CHECK(selection_grid->GetSelection(&chosen)==S_OK && chosen && chosen->rgsabound[0].cElements==2);
  SafeArrayDestroy(chosen);
  selection_grid->Release();
  CHECK(cell_item->get_ColumnSpan(&count)==S_OK && count==2);
  cell_item->Release();
  cell->Release();
  grid->Release();
  auto *spin = uia_navigate(grid_fragment,NavigateDirection_NextSibling);
  auto *numbers = uia_interface<IRangeValueProvider>(spin);
  double number = 0;
  CHECK(numbers->get_Value(&number)==S_OK && number==4.5);
  CHECK(numbers->get_SmallChange(&number)==S_OK && number==0.5);
  numbers->Release();
  auto *item = uia_navigate(spin,NavigateDirection_NextSibling);
  auto *simple = uia_interface<IRawElementProviderSimple>(item);
  VARIANT prop{};
  CHECK(simple->GetPropertyValue(UIA_PositionInSetPropertyId,&prop)==S_OK && prop.lVal==5000);
  simple->Release();
  item->Release();
  spin->Release();
  grid_fragment->Release();
  root_fragment->Release();
  root->Release();
  nb_host_window_destroy(w);
  drain(app);
}

// --- (8) silent pump: 0 ticks, real sleeping, cross-thread wake --------------------------------
void test_silent_pump(int64_t app) {
  const int64_t w = nb_win_test_create_logical_window(app, 400, 300, 1.0f);
  drain(app);
  // A pending surface-change notification (e.g. UIA activation) intentionally ends one wait early.
  (void)poll_all(app, 1);
  const int32_t ticks0 = nb_win_test_idle_pump_count(app);
  for (int i = 0; i < 3; i++) {
    const uint64_t t0 = nb_host_now_ns();
    CHECK(poll_all(app, 30).empty());
    CHECK(nb_host_now_ns() - t0 >= 20000000ULL);
  }
  CHECK(nb_win_test_idle_pump_count(app) == ticks0);
  NbWinAppContext *a = ctx(w)->app;
  std::thread waker([a]() {
    Sleep(30);
    nb_win_ledger_push_host_cmd(a, NB_HOST_CMD_MENU_COMMAND, 0, 7, 0, 99, 0.0f, 0.0f, nullptr, 0);
  });
  const uint64_t t0 = nb_host_now_ns();
  std::vector<Polled> v = poll_all(app, 5000);
  waker.join();
  CHECK(v.size() == 1 && v[0].e.channel == NB_DISPATCH_CHAN_HOST_CMD);
  CHECK(nb_host_now_ns() - t0 < 2000000000ULL);
  uint32_t meta4[4];
  uint64_t u64 = 0;
  float xy[2];
  int32_t sb = 0;
  CHECK(nb_host_take_host_command(app, v[0].e.payload_handle, meta4, &u64, xy, nullptr, 0, &sb) == 1);
  CHECK(meta4[0] == NB_HOST_CMD_MENU_COMMAND && meta4[2] == 7 && u64 == 99);
  CHECK(nb_win_test_idle_pump_count(app) == ticks0);

  // Shell odds and ends: dialogs need a physical window; clipboard round-trips.
  CHECK(nb_host_dialog_begin(app, w, 1, nullptr, 0) == 0);
  CHECK(nb_host_menu_set(w, nullptr, 0) == 0);
  CHECK(nb_host_primary_mod(app) == NB_MOD_CTRL);
  uint32_t versions[6] = {};
  CHECK(nb_host_protocol_versions(versions) == 1 && versions[0] == 1 && versions[5] == 1);
  const uint16_t clip[3] = {'n', 0x00E9, 'b'};
  CHECK(nb_host_clipboard_set_utf16(clip, 3) == 1);
  uint16_t back[8] = {};
  CHECK(nb_host_clipboard_get_utf16(back, 8) == 3 && back[1] == 0x00E9);
  // Text and HTML are one write, and a write of text alone leaves no HTML of the one before.
  const uint8_t html[4] = {'<', 'b', '>', 0xC3};
  // The units of `clip` with their count, and then the HTML.
  const uint8_t packed[14] = {3, 0, 0, 0, 'n', 0, 0xE9, 0, 'b', 0, '<', 'b', '>', 0xC3};
  uint8_t rich[64] = {};
  CHECK(nb_host_clipboard_get_rich(rich, 64, 32) == 10 && std::memcmp(rich, packed, 10) == 0);
  CHECK(nb_host_clipboard_set_rich(clip, 3, html, 4) == 1);
  // The system may round the size up. What is behind the bytes is zero.
  const int32_t size = nb_host_clipboard_get_rich(nullptr, 0, 32);
  CHECK(size >= 14 && size <= 64);
  std::memset(rich, 0xAA, sizeof(rich));
  CHECK(nb_host_clipboard_get_rich(rich, size - 1, 32) == size && rich[0] == 0xAA);
  CHECK(nb_host_clipboard_get_rich(rich, 64, 32) == size && std::memcmp(rich, packed, 14) == 0);
  CHECK(size == 14 || rich[14] == 0);
  CHECK(nb_host_clipboard_get_rich(rich, 64, 3) == 10);
  CHECK(nb_host_clipboard_get_utf16(back, 8) == 3 && back[0] == 'n');
  CHECK(nb_host_clipboard_set_utf16(clip, 3) == 1);
  CHECK(nb_host_clipboard_get_rich(rich, 64, 32) == 10);
  // Without a window of its own `SetClipboardData` fails.
  HWND holder = CreateWindowExW(
      0, L"STATIC", L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, GetModuleHandleW(nullptr), nullptr);
  CHECK(holder != nullptr);
  {
  int64_t ticket = nb_clip_open(0);
  CHECK(ticket && nb_clip_watch(ticket,1));
  const uint8_t name[]="application/x-caret",raw[]={1,0,3,0};
  CHECK(nb_clip_offer(ticket,name,sizeof(name)-1,raw,4,clip,3,html,4,0));
  CHECK(nb_clip_read(ticket,name,sizeof(name)-1,rich,64)==4 && !std::memcmp(rich,raw,4));
  CHECK(nb_host_clipboard_get_rich(rich,64,32)>=14 && !std::memcmp(rich,packed,14));
  auto messages=[] {
    MSG msg;
    for (auto end=GetTickCount64()+120; GetTickCount64()<end; Sleep(2))
      while (PeekMessageW(&msg,nullptr,0,0,PM_REMOVE)) DispatchMessageW(&msg);
  };
  messages();
  CHECK(!nb_clip_watch(ticket,2));
  CHECK(nb_clip_offer(ticket,nullptr,0,nullptr,0,clip,3,nullptr,0,30));
  CHECK(IsClipboardFormatAvailable(RegisterClipboardFormatW(L"ExcludeClipboardContentFromMonitorProcessing")));
  // Let Win32 synthesize ANSI text while the original item is still ours.
  CHECK(open_clipboard(holder) && GetClipboardData(CF_TEXT) && CloseClipboard());
  // The expiry waits another 100 ms each time it finds the clipboard held.
  for (int i=0; i<20 && IsClipboardFormatAvailable(CF_UNICODETEXT); i++) messages();
  CHECK(!IsClipboardFormatAvailable(CF_UNICODETEXT));
  CHECK(nb_clip_offer(ticket,nullptr,0,nullptr,0,clip,3,nullptr,0,30));
  CHECK(nb_host_clipboard_set_utf16(clip,3));
  messages();
  CHECK(IsClipboardFormatAvailable(CF_UNICODETEXT));
  CHECK(nb_clip_offer(ticket,nullptr,0,nullptr,0,clip,3,nullptr,0,30));
  CHECK(open_clipboard(holder) && EmptyClipboard());
  HGLOBAL one=GlobalAlloc(GHND,4);
  CHECK(one && SetClipboardData(CF_UNICODETEXT,one) && CloseClipboard());
  messages();
  CHECK(nb_clip_watch(ticket,2) && !nb_clip_watch(ticket,2) && IsClipboardFormatAvailable(CF_UNICODETEXT));
  nb_clip_close(ticket);
  CHECK(nb_host_clipboard_set_utf16(clip,3));
  }
  CHECK(open_clipboard(holder));
  {
    int32_t written = -1;
    int32_t kept = -1;
    std::thread writer([&] {
      written = nb_host_clipboard_write_system_utf16(clip, 3);
      kept = nb_host_clipboard_set_rich(clip, 3, html, 4);
    });
    writer.join();
    CHECK(written == 0 && kept == 1);
    // A copy that the system did not take is what a paste gets until another app writes.
    CHECK(nb_host_clipboard_get_rich(rich, 64, 32) == 14 && std::memcmp(rich, packed, 14) == 0);
    HGLOBAL other = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, 2 * sizeof(wchar_t));
    CHECK(other != nullptr);
    wchar_t *chars = static_cast<wchar_t *>(GlobalLock(other));
    CHECK(chars != nullptr);
    chars[0] = L'x';
    GlobalUnlock(other);
    CHECK(EmptyClipboard() && SetClipboardData(CF_UNICODETEXT, other) != nullptr);
    CHECK(CloseClipboard());
    CHECK(nb_host_clipboard_get_rich(rich, 64, 32) == 6 && rich[0] == 1 && rich[4] == 'x');
    CHECK(nb_host_clipboard_get_utf16(back, 8) == 1 && back[0] == 'x');
  }
  if (std::getenv("GITHUB_ACTIONS")) {
    // A logical window skips TSF and therefore does not start COM for WIC.
    const HRESULT init = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    CHECK(SUCCEEDED(init) || init == RPC_E_CHANGED_MODE);
    auto put = [holder](UINT format, const void *src, size_t len, bool clear = true) {
      HGLOBAL payload = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, len);
      CHECK(payload != nullptr);
      void *bytes = GlobalLock(payload);
      CHECK(bytes != nullptr);
      std::memcpy(bytes, src, len);
      GlobalUnlock(payload);
      CHECK(open_clipboard(holder) && (!clear || EmptyClipboard()));
      CHECK(SetClipboardData(format, payload) && CloseClipboard());
    };
    uint8_t out[4096]{};
    const char png[16] = "\x89PNG\r\n\x1a\n";
    put(RegisterClipboardFormatW(L"PNG"), png, sizeof(png));
    CHECK(nb_host_clipboard_get_data(out, 4096, 7) == 0);
    CHECK(nb_host_clipboard_get_data(out, 4096, 4096) >= 16 && !std::memcmp(out, png, 16));
    const wchar_t cells[] = L"one\ttwo";
    put(CF_UNICODETEXT, cells, sizeof(cells), false);
    CHECK(nb_host_clipboard_get_data(out, 4096, 4096) == 0);
    struct { BITMAPV5HEADER header; DWORD pixel; } dib{};
    dib.header.bV5Size = sizeof(BITMAPV5HEADER);
    dib.header.bV5Width = dib.header.bV5Height = 1;
    dib.header.bV5Planes = 1;
    dib.header.bV5BitCount = 32;
    dib.header.bV5CSType = LCS_sRGB;
    dib.pixel = 0xFFFFFFFFU;
    put(CF_DIBV5, &dib, sizeof(dib));
    const int32_t n = nb_host_clipboard_get_data(nullptr, 0, 4096);
    CHECK(n > 8 && n <= 4096 && nb_host_clipboard_get_data(out, n, 4096) == n);
    CHECK(!std::memcmp(out, png, 8));
    CHECK(nb_win_test_drag([](IDataObject *data, IDropSource *source, DWORD allowed, DWORD *effect) -> HRESULT {
      FORMATETC url{static_cast<CLIPFORMAT>(RegisterClipboardFormatW(L"UniformResourceLocatorW")),
                    nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
      if (FAILED(data->QueryGetData(&url)) || allowed != DROPEFFECT_COPY ||
          source->QueryContinueDrag(FALSE, MK_LBUTTON) != S_OK ||
          source->QueryContinueDrag(TRUE, MK_LBUTTON) != DRAGDROP_S_CANCEL ||
          source->QueryContinueDrag(FALSE, 0) != DRAGDROP_S_DROP) return E_FAIL;
      *effect = DROPEFFECT_COPY;
      return DRAGDROP_S_DROP;
    }) == 1);
    CHECK(nb_host_transfer(0, 1, nullptr, 0, nullptr, 0, clip, 3) == -1);
    CHECK(nb_host_transfer(0, 0, out, n, nullptr, 0, clip, 3) == 1);
    CHECK(IsClipboardFormatAvailable(RegisterClipboardFormatW(L"PNG")) && IsClipboardFormatAvailable(CF_DIBV5));
    CHECK(nb_host_clipboard_get_utf16(back, 8) == 3 && back[1] == 0x00E9);
    const DWORD prior = GetClipboardSequenceNumber();
    CHECK(nb_host_transfer(0, 0, out, 8, nullptr, 0, nullptr, 0) == -2);
    CHECK(nb_host_transfer(0, 0, nullptr, 0, clip, 3, nullptr, 0) == -2);
    CHECK(GetClipboardSequenceNumber() == prior);
    CHECK(nb_host_transfer(0, 0, out, n, nullptr, 0, nullptr, 0) == 1);
    CHECK(nb_host_clipboard_get_data(out, 4096, 4096) >= n && !std::memcmp(out, png, 8));
    const uint16_t paths[] = {'C',':','\\','a',0,'C',':','\\','b'};
    CHECK(nb_host_transfer(0, 0, nullptr, 0, paths, 9, clip, 3) == 1);
    CHECK(nb_host_clipboard_get_data(out, 4096, 4096) == -9 && !std::memcmp(out, "C:\\a\0C:\\b", 9));
    CHECK(nb_host_clipboard_get_utf16(back, 8) == 3 && back[1] == 0x00E9);
    put(CF_DIBV5, &dib, sizeof(dib));
    struct { DROPFILES header; wchar_t files[16]; } drop{{}, L"C:\\a\0C:\\b\0"};
    drop.header.pFiles = sizeof(DROPFILES);
    drop.header.fWide = TRUE;
    CHECK(nb_host_clipboard_get_data(nullptr, 0, 4096) == n);
    put(CF_HDROP, &drop, sizeof(drop));
    put(CF_DIBV5, &dib, sizeof(dib), false);
    put(CF_UNICODETEXT, cells, sizeof(cells), false);
    CHECK(nb_host_clipboard_get_data(out, 4096, 4096) == -9 && !std::memcmp(out, "C:\\a\0C:\\b", 9));
    if (SUCCEEDED(init)) CoUninitialize();
  }
  CHECK(DestroyWindow(holder));
  nb_host_window_destroy(w);
}

// --- (9) file drops: opt-in, lossless paths, and dispatch wake ---------------------------------
void test_files_dropped(int64_t app) {
  using namespace std::literals::string_view_literals;
  const int64_t w = nb_win_test_create_logical_window(app, 400, 300, 1.5f);
  CHECK(w != 0);
  drain(app);
  (void)poll_all(app, 1);

  const auto push = [w](std::u16string_view joined) {
    const std::vector<uint16_t> units(joined.begin(), joined.end());
    return nb_win_test_push_files_dropped(
        w, units.data(), static_cast<int32_t>(units.size()), 12.0f, 8.0f);
  };
  const auto take = [app, w](int32_t wait_ms, uint32_t count) {
    NbDispatchEntry entry{};
    CHECK(nb_host_poll_dispatch(app, wait_ms, &entry, 1) == 1);
    CHECK(entry.channel == NB_DISPATCH_CHAN_HOST_CMD && entry.window_id == nb_host_window_id(w));
    CHECK(entry.barrier_serial != 0ULL);
    uint32_t meta[4] = {};
    uint64_t req = 0;
    float xy[2] = {};
    std::vector<uint8_t> packed(256);
    int32_t bytes = 0;
    CHECK(nb_host_take_host_command(app, entry.payload_handle, meta, &req, xy, packed.data(),
                                   static_cast<int32_t>(packed.size()), &bytes) == 1);
    CHECK(meta[0] == NB_HOST_CMD_FILES_DROPPED && meta[1] == entry.window_id && meta[3] == count);
    nb_host_ack_barrier(app, entry.barrier_serial);
    CHECK(xy[0] == 12.0f && xy[1] == 8.0f);
    CHECK(bytes >= 0 && static_cast<size_t>(bytes) <= packed.size());
    packed.resize(static_cast<size_t>(bytes));
    return packed;
  };

  const auto paths = u"C:\\\u8CC7\u6599\\\U0001F4C1.txt\0D:/second.txt"sv;
  CHECK(push(paths) == 0);
  CHECK(poll_all(app).empty());
  CHECK(nb_host_window_set_file_drop(w, 1) == 1);

  const int32_t ticks = nb_win_test_idle_pump_count(app);
  int32_t pushed = 0;
  std::thread waker([&]() {
    Sleep(30);
    pushed = push(paths);
  });
  const uint64_t t0 = nb_host_now_ns();
  const auto packed = take(5000, 2);
  const uint64_t elapsed = nb_host_now_ns() - t0;
  waker.join();
  CHECK(pushed == 1);
  CHECK(elapsed < 2000000000ULL);
  CHECK(nb_win_test_idle_pump_count(app) == ticks);

  size_t off = 0;
  for (const auto path : {u8"C:\\\u8CC7\u6599\\\U0001F4C1.txt"sv, "D:/second.txt"sv}) {
    CHECK(packed.size() - off >= 4);
    const size_t len = rd32(packed.data() + off);
    off += 4;
    CHECK(len == path.size() && len <= packed.size() - off);
    CHECK(std::memcmp(packed.data() + off, path.data(), len) == 0);
    off += len;
  }
  CHECK(off == packed.size());

  CHECK(push(u"C:/ok.txt\0C:/\xD800.txt"sv) == 1);
  CHECK(take(0, 0).empty());
  CHECK(push(u"C:/1\0C:/2\0C:/3\0C:/4\0C:/5\0C:/6\0C:/7\0C:/8\0C:/9"sv) == 1);
  CHECK(take(0, 0).empty());

  CHECK(nb_host_window_set_file_drop(w, 0) == 1);
  CHECK(push(paths) == 0);
  CHECK(poll_all(app).empty());
  nb_host_window_destroy(w);
}

void test_pointer_leave(int64_t app, HWND hwnd) {
  const auto check_leave = [](const uint8_t *p) {
    CHECK(rd16(p) == 1U && rd16(p + 2) == 32U);
    CHECK(rd32(p + 16) == 0U && p[20] == 1U && p[21] == 0U);
    float xy[2];
    std::memcpy(xy, p + 24, sizeof(xy));
    CHECK(xy[0] == -1.0f && xy[1] == -1.0f);
  };
  uint8_t buf[128];
  const LPARAM inside = MAKELPARAM(20, 20);
  for (UINT msg : {WM_MOUSELEAVE, WM_SHOWWINDOW}) {
    SendMessageW(hwnd, WM_MOUSEMOVE, 0, inside);
    SendMessageW(hwnd, msg, 0, 0);
    SendMessageW(hwnd, WM_MOUSELEAVE, 0, 0);
    CHECK(nb_host_poll_events(app, 0, buf, sizeof(buf)) == 64);
    check_leave(buf + 32);
  }
  for (bool early : {false, true}) {
    SendMessageW(hwnd, WM_LBUTTONDOWN, MK_LBUTTON, inside);
    if (early) SendMessageW(hwnd, WM_MOUSELEAVE, 0, 0);
    SendMessageW(hwnd, WM_LBUTTONUP, 0, MAKELPARAM(4096, 20));
    SendMessageW(hwnd, WM_MOUSELEAVE, 0, 0);
    CHECK(nb_host_poll_events(app, 0, buf, sizeof(buf)) == 96);
    CHECK(buf[20] == 0U && buf[52] == 2U);
    CHECK(rd32(buf + 16) != 0U && rd32(buf + 16) == rd32(buf + 48));
    check_leave(buf + 64);
  }
}

void test_lone_alt(int64_t app, HWND hwnd) {
  // SendMessage does not update GetKeyState. Set only this thread's keyboard state.
  BYTE saved[256], keys[256] = {};
  CHECK(GetKeyboardState(saved));
  const auto press = [&](bool right, bool chord, UINT wheel = 0U) {
    keys[VK_MENU] = 0x80;
    CHECK(SetKeyboardState(keys));
    const WORD ext = static_cast<WORD>((right ? KF_EXTENDED : 0) | 0x38);
    SendMessageW(hwnd, WM_SYSKEYDOWN, VK_MENU, MAKELPARAM(1, ext));
    const auto down = poll_all(app);
    CHECK(down.size() == 1 && down[0].recs[0].phase == 0 &&
          down[0].recs[0].keycode == (right ? 61U : 58U));
    if (chord) {
      SendMessageW(hwnd, WM_SYSKEYDOWN, VK_SHIFT, MAKELPARAM(1, 0x36));
      const auto shift = poll_all(app);
      CHECK(shift.size() == 1 && shift[0].recs[0].keycode == 60U);
    }
    if (wheel) SendMessageW(hwnd, wheel, MAKEWPARAM(0, WHEEL_DELTA), 0);
    keys[VK_MENU] = 0;
    CHECK(SetKeyboardState(keys));
    SendMessageW(hwnd, WM_SYSKEYUP, VK_MENU, MAKELPARAM(1, ext | KF_UP | KF_REPEAT));
  };
  for (UINT wheel : {WM_MOUSEWHEEL, WM_MOUSEHWHEEL}) {
    press(false, false, wheel);
    const auto events = poll_all(app);
    CHECK(events.size() == 1 && events[0].recs.size() == 1 && events[0].recs[0].kind == 2);
  }
  keys[VK_LBUTTON] = 0x80;
  press(false, false);
  keys[VK_LBUTTON] = 0;
  press(true, false);
  const auto right_up = poll_all(app);
  CHECK(right_up.size() == 1 && right_up[0].recs[0].keycode == 61U && right_up[0].recs[0].phase == 1);
  press(false, true);
  CHECK(poll_all(app).empty());
  press(false, false);
  CHECK(SetKeyboardState(saved));
  const auto v = poll_all(app);
  CHECK(v.size() == 1 && v[0].recs.size() == 1);
  const Rec &r = v[0].recs[0];
  CHECK(r.kind == 3 && r.phase == 1 && r.keycode == 0x3AU && r.mods == 0);
  CHECK(r.unmod.empty() && r.interp_count == 0);
}

void test_caption_controls(int64_t app, int64_t window) {
  auto *win = ctx(window);
  HWND hwnd = win->hwnd;
  nb_host_window_set_unified_titlebar(window, 1);
  drain(app);
  const float regions[] = {40, 4, 40, 32, 1, 80, 4, 40, 32, 2, 120, 4, 40, 32, 3};
  nb_win_set_controls(window, win->metrics_gen.load(), regions, 3);
  const float resize_rr[] = {10, 40, 20, 20, static_cast<float>(HTBOTTOMRIGHT)};
  nb_win_set_resize_regions(window, win->metrics_gen.load(), resize_rr, 1);
  {
    const float scale = win->scale_factor;
    POINT rpt{static_cast<LONG>(20.0f * scale), static_cast<LONG>(50.0f * scale)};
    CHECK(ClientToScreen(hwnd, &rpt));
    CHECK(SendMessageW(hwnd, WM_NCHITTEST, 0, MAKELPARAM(rpt.x, rpt.y)) == HTBOTTOMRIGHT);
  }
  nb_win_set_resize_regions(window, win->metrics_gen.load(), nullptr, 0);
  const int hits[] = {HTMINBUTTON, HTMAXBUTTON, HTCLOSE};
  for (int i = 0; i < 3; ++i) {
    const float scale = win->scale_factor;
    POINT pt{static_cast<LONG>((60.0f + 40.0f * static_cast<float>(i)) * scale),
             static_cast<LONG>(20.0f * scale)};
    CHECK(ClientToScreen(hwnd, &pt));
    const LPARAM pos = MAKELPARAM(pt.x, pt.y);
    const WPARAM hit = static_cast<WPARAM>(hits[i]);
    CHECK(SendMessageW(hwnd, WM_NCHITTEST, 0, pos) == hits[i]);
    SendMessageW(hwnd, WM_NCMOUSEMOVE, hit, pos);
    SendMessageW(hwnd, WM_NCLBUTTONDOWN, hit, pos);
    SendMessageW(hwnd, WM_NCLBUTTONUP, hit, pos);
    SendMessageW(hwnd, WM_NCMOUSELEAVE, 0, 0);
    uint8_t buf[128];
    CHECK(nb_host_poll_events(app, 0, buf, sizeof(buf)) == 128);
    CHECK(buf[20] == 1U && buf[52] == 0U && buf[84] == 2U && buf[116] == 1U);
    CHECK(IsWindow(hwnd) && !IsZoomed(hwnd) && !IsIconic(hwnd));
  }
  CHECK(nb_win_window_action(window, 3));
  const auto events = poll_all(app);
  CHECK(events.size() == 1 && events[0].recs[0].kind == 4 && events[0].recs[0].skind == 1U);
  CHECK(IsWindow(hwnd));
  nb_host_window_set_unified_titlebar(window, 0);
  drain(app);
}

extern "C" int nb_machine_reason(int64_t);
void test_session_quit(int64_t app, HWND first, HWND second) {
  CHECK(SendMessageW(first, WM_QUERYENDSESSION, 0, ENDSESSION_LOGOFF) == TRUE);
  CHECK(poll_all(app).empty());
  const uint16_t text[] = {'S', 'a', 'v', 'i', 'n', 'g'};
  nb_host_app_set_shutdown_reason(app, text, 6);
  CHECK(SendMessageW(first, WM_QUERYENDSESSION, 0, ENDSESSION_CRITICAL) == TRUE);
  CHECK(poll_all(app).empty());
  const auto query = [&]() {
    CHECK(SendMessageW(first, WM_QUERYENDSESSION, 0, ENDSESSION_LOGOFF) == FALSE);
    CHECK(SendMessageW(second, WM_QUERYENDSESSION, 0, 0) == FALSE);
    auto entries = poll_all(app);
    CHECK(entries.size() == 1 && entries[0].e.channel == NB_DISPATCH_CHAN_HOST_CMD);
    const auto &e = entries[0].e;
    uint32_t meta[4] = {};
    uint64_t token = 0;
    float xy[2] = {};
    int32_t size = 0;
    CHECK(nb_host_take_host_command(app, e.payload_handle, meta, &token, xy, nullptr, 0, &size) == 1);
    CHECK(meta[0] == NB_HOST_CMD_APP_QUIT_REQUESTED && token);
    if (e.barrier_serial) nb_host_ack_barrier(app, e.barrier_serial);
    CHECK(poll_all(app).empty());
    return token;
  };
  const auto reason = [](HWND hwnd) {
    wchar_t buf[512] = {};
    DWORD length = 512;
    return ShutdownBlockReasonQuery(hwnd, buf, &length) ? std::wstring(buf) : std::wstring();
  };
  const auto refused = query();
  CHECK(nb_machine_reason(app) == 1);
  CHECK(!reason(first).empty() && reason(second).empty());
  CHECK(SendMessageW(first, WM_ENDSESSION, FALSE, ENDSESSION_LOGOFF) == 0);
  CHECK(nb_host_app_cancel_quit(app, refused) == 1 && reason(first) == L"Saving");
  CHECK(nb_machine_reason(app) == 0);
  nb_host_app_set_shutdown_reason(app, text, 4);
  CHECK(reason(first) == L"Savi");
  nb_host_app_set_shutdown_reason(app, nullptr, 0);
  CHECK(reason(first).empty());
  CHECK(SendMessageW(second, WM_QUERYENDSESSION, 0, 0) == TRUE);
  CHECK(poll_all(app).empty());
  nb_host_app_set_shutdown_reason(app, text, 6);
  const auto accepted = query();
  CHECK(accepted != refused && !nb_host_app_cancel_quit(app, refused));
  CHECK(reason(first) == L"Saving");
  CHECK(nb_host_app_confirm_quit(app, accepted) == 1 && reason(first).empty());
  CHECK(SendMessageW(second, WM_QUERYENDSESSION, 0, 0) == TRUE);
  CHECK(SendMessageW(second, WM_ENDSESSION, TRUE, 0) == 0);
  CHECK(poll_all(app).empty());
}

WNDPROC previous_proc = nullptr;
bool saw_destroy = false;

LRESULT CALLBACK probe_destroy(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  if (msg == WM_DESTROY) {
    CHECK(GetWindowLongPtrW(hwnd, GWLP_USERDATA) == 0);
    SendMessageW(hwnd, WM_NCHITTEST, 0, MAKELPARAM(10, 10));
    SendMessageW(hwnd, WM_MOUSELEAVE, 0, 0);
    saw_destroy = true;
  }
  return CallWindowProcW(previous_proc, hwnd, msg, wp, lp);
}

struct MockPhotos final : Microsoft::WRL::RuntimeClass<
    Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
    IDataObject, IDataObjectAsyncCapability, Microsoft::WRL::FtmBase> {
  DWORD ui=GetCurrentThreadId();
  std::atomic<int> started{0},ended{0},requests{0};
  HRESULT STDMETHODCALLTYPE GetData(FORMATETC *fmt, STGMEDIUM *m) override {
    *m={};
    if (fmt->cfFormat==RegisterClipboardFormatW(L"FileGroupDescriptorW")) {
      m->tymed=TYMED_HGLOBAL;
      m->hGlobal=GlobalAlloc(GHND,sizeof(FILEGROUPDESCRIPTORW)+3*sizeof(FILEDESCRIPTORW));
      auto g=static_cast<FILEGROUPDESCRIPTORW *>(GlobalLock(m->hGlobal));
      g->cItems=4;
      for (UINT i=0;i<4;i++) {
        auto &f=g->fgd[i];
        f.dwFlags=FD_FILESIZE;
        f.nFileSizeLow=i==2 ? 10 : 3;
        wcscpy_s(f.cFileName,L"..\\CON.txt");
      }
      GlobalUnlock(m->hGlobal);
      return S_OK;
    }
    if (fmt->cfFormat==RegisterClipboardFormatW(L"UniformResourceLocatorW")) {
      constexpr wchar_t address[]=L"https://example.org";
      m->tymed=TYMED_HGLOBAL;
      m->hGlobal=GlobalAlloc(GHND,sizeof(address));
      memcpy(GlobalLock(m->hGlobal),address,sizeof(address));
      GlobalUnlock(m->hGlobal);
      return S_OK;
    }
    if (fmt->cfFormat!=RegisterClipboardFormatW(L"FileContents")) return DV_E_FORMATETC;
    if (GetCurrentThreadId()==ui || !started.load()) return E_UNEXPECTED;
    if (fmt->lindex==0 && (fmt->tymed&TYMED_ISTREAM)) {
      requests++;
      m->tymed=TYMED_ISTREAM;
      m->pstm=SHCreateMemStream(reinterpret_cast<const BYTE *>("abc"),3);
      return m->pstm ? S_OK : E_FAIL;
    }
    if (fmt->lindex==1 && (fmt->tymed&TYMED_HGLOBAL)) {
      requests++;
      m->tymed=TYMED_HGLOBAL;
      m->hGlobal=GlobalAlloc(GHND,3);
      memcpy(GlobalLock(m->hGlobal),"xyz",3);
      GlobalUnlock(m->hGlobal);
      return S_OK;
    }
    return DV_E_TYMED;
  }
  HRESULT STDMETHODCALLTYPE SetAsyncMode(BOOL) override {return S_OK;}
  HRESULT STDMETHODCALLTYPE GetAsyncMode(BOOL *v) override {*v=TRUE;return S_OK;}
  HRESULT STDMETHODCALLTYPE StartOperation(IBindCtx *) override {started++;return S_OK;}
  HRESULT STDMETHODCALLTYPE InOperation(BOOL *v) override {*v=!ended;return S_OK;}
  HRESULT STDMETHODCALLTYPE EndOperation(HRESULT,IBindCtx *,DWORD) override {ended++;return S_OK;}
  HRESULT STDMETHODCALLTYPE QueryGetData(FORMATETC *) override {return E_NOTIMPL;}
  HRESULT STDMETHODCALLTYPE GetDataHere(FORMATETC *,STGMEDIUM *) override {return E_NOTIMPL;}
  HRESULT STDMETHODCALLTYPE GetCanonicalFormatEtc(FORMATETC *,FORMATETC *) override {return E_NOTIMPL;}
  HRESULT STDMETHODCALLTYPE SetData(FORMATETC *,STGMEDIUM *,BOOL) override {return E_NOTIMPL;}
  HRESULT STDMETHODCALLTYPE EnumFormatEtc(DWORD,IEnumFORMATETC **) override {return E_NOTIMPL;}
  HRESULT STDMETHODCALLTYPE DAdvise(FORMATETC *,DWORD,IAdviseSink *,DWORD *) override {return E_NOTIMPL;}
  HRESULT STDMETHODCALLTYPE DUnadvise(DWORD) override {return E_NOTIMPL;}
  HRESULT STDMETHODCALLTYPE EnumDAdvise(IEnumSTATDATA **) override {return E_NOTIMPL;}
};

void test_promises(int64_t w) {
  CHECK(SUCCEEDED(OleInitialize(nullptr)));
  static int64_t key=0;
  NbIdle idle{};
  for (unsigned i=1;i<=8;i++) CHECK(!nb_stalled(&idle,i*30000,i,0));
  CHECK(!nb_stalled(&idle,280000,8,1) && nb_stalled(&idle,340000,8,1));
  static int promiseLeaves=0,textLeaves=0;
  static bool listening=false;
  nb_host_file_hover(w,[](int64_t,float x,float,int64_t ptr,int32_t n)->int32_t {
    if (n==-1) return listening && x<50 && nb_promise(ptr,1,0,0,nullptr,nullptr)==4;
    if (n==-3) { ++promiseLeaves; return 0; }
    if (!n) { ++textLeaves; return 0; }
    if (n==10) return !memcmp(reinterpret_cast<void *>(ptr),"text/plain",10);
    if (n!=-2) return 0;
    key=ptr;
    return nb_promise(ptr,4,0,9,nullptr,nullptr)==4;
  });
  auto data=Microsoft::WRL::Make<MockPhotos>();
  Microsoft::WRL::ComPtr<IDropTarget> target;
  target.Attach(nb_win_test_file_target(w));
  POINT origin{};
  CHECK(ClientToScreen(ctx(w)->hwnd,&origin));
  POINTL a{origin.x,origin.y},b{origin.x+500,origin.y};
  DWORD effect=DROPEFFECT_COPY;
  int64_t app=reinterpret_cast<int64_t>(ctx(w)->app);
  drain(app);
  CHECK(target->DragEnter(data.Get(),0,a,&effect)==S_OK && effect==DROPEFFECT_COPY);
  CHECK(target->Drop(data.Get(),0,a,&effect)==S_OK && effect==DROPEFFECT_COPY && !key);
  NbDispatchEntry entry{};
  CHECK(nb_host_poll_dispatch(app,0,&entry,1)==1 && entry.channel==NB_DISPATCH_CHAN_HOST_CMD);
  uint32_t meta[4]{};
  uint64_t req=0;
  float xy[2]{};
  int32_t lenBytes=0;
  uint8_t packed[128]{};
  CHECK(nb_host_take_host_command(app,entry.payload_handle,meta,&req,xy,packed,sizeof(packed),&lenBytes));
  CHECK(meta[2]==1 && lenBytes==23 && !memcmp(packed+4,"https://example.org",19));
  nb_host_ack_barrier(app,entry.barrier_serial);
  listening=true;
  CHECK(target->DragEnter(data.Get(),0,a,&effect)==S_OK && effect);
  CHECK(target->DragOver(0,b,&effect)==S_OK && effect && promiseLeaves==1);
  CHECK(target->DragOver(0,b,&effect)==S_OK && effect && promiseLeaves==1);
  CHECK(target->DragLeave()==S_OK && textLeaves==1);
  CHECK(target->DragEnter(data.Get(),0,b,&effect)==S_OK && effect);
  CHECK(target->DragOver(0,a,&effect)==S_OK && effect && textLeaves==2);
  CHECK(target->DragLeave()==S_OK && promiseLeaves==2);
  CHECK(target->DragEnter(data.Get(),0,a,&effect)==S_OK && effect);
  CHECK(target->Drop(data.Get(),0,a,&effect)==S_OK && effect);
  target.Reset();
  CHECK(key && data->started==1);
  for (int i=0;i<2000 && !data->ended;i++) Sleep(2);
  CHECK(data->ended==1 && data->requests==2);
  uint8_t buf[32768]{};
  int64_t size=0;
  CHECK(nb_promise(key,2,0,0,buf,&size)==7 && size==3 && !memcmp(buf,"CON.txt",7));
  for (int i=0;i<2;i++) {
    int len=nb_promise(key,5,i,0,buf,&size);
    CHECK(len>0);
    wchar_t path[MAX_PATH]{};
    CHECK(MultiByteToWideChar(CP_UTF8,0,reinterpret_cast<const char *>(buf),len,path,MAX_PATH)>0);
    CHECK(wcsstr(path,i==0 ? L"\\0-CON.txt" : L"\\1-CON.txt")!=nullptr);
    HANDLE f=CreateFileW(path,GENERIC_READ,FILE_SHARE_READ,nullptr,OPEN_EXISTING,0,nullptr);
    DWORD n=0;
    CHECK(ReadFile(f,buf,4,&n,nullptr) && n==3 && !memcmp(buf,i==0 ? "abc" : "xyz",3));
    CloseHandle(f);
  }
  CHECK(nb_promise(key,5,2,0,buf,&size)==-2 && nb_promise(key,5,3,0,buf,&size)==-1);
  nb_promise(key,6,0,0,nullptr,nullptr);
  nb_host_file_hover(w,nullptr);
  data.Reset();
  OleUninitialize();
}

static std::atomic<int> exportMode{0}, exported{0};
static thread_local IDataObject *lazyData=nullptr;

static void CALLBACK fetch_export(HWND,UINT,UINT_PTR id,DWORD) {
  KillTimer(nullptr,id);
  FORMATETC fmt{static_cast<CLIPFORMAT>(RegisterClipboardFormatW(L"FileContents")),nullptr,DVASPECT_CONTENT,0,TYMED_ISTREAM};
  STGMEDIUM m{};
  HRESULT hr=lazyData->GetData(&fmt,&m);
  if (SUCCEEDED(hr)) {
    ULONG n=0;
    char bytes[4]{};
    if (SUCCEEDED(m.pstm->Read(bytes,4,&n)) && n==3 && !memcmp(bytes,"abc",3)) exported=1;
    ReleaseStgMedium(&m);
  } else if (hr==E_ABORT) exported=-2;
  else exported=-1;
  Microsoft::WRL::ComPtr<IDataObjectAsyncCapability> async;
  if (SUCCEEDED(lazyData->QueryInterface(IID_PPV_ARGS(&async))))
    async->EndOperation(hr,nullptr,DROPEFFECT_COPY);
}

static HRESULT WINAPI export_target(IDataObject *data, IDropSource *src, DWORD allowed, DWORD *effect) {
  FORMATETC fmt{static_cast<CLIPFORMAT>(RegisterClipboardFormatW(L"FileGroupDescriptorW")),nullptr,DVASPECT_CONTENT,-1,TYMED_HGLOBAL};
  STGMEDIUM m{};
  if (allowed!=DROPEFFECT_COPY || FAILED(data->GetData(&fmt,&m))) return E_FAIL;
  auto group=static_cast<FILEGROUPDESCRIPTORW *>(GlobalLock(m.hGlobal));
  const bool ok=group && group->cItems==1 && (group->fgd[0].dwFlags&FD_FILESIZE) &&
                group->fgd[0].nFileSizeLow==3 && !wcscmp(group->fgd[0].cFileName,L"example.txt");
  GlobalUnlock(m.hGlobal);
  ReleaseStgMedium(&m);
  fmt.cfFormat=static_cast<CLIPFORMAT>(RegisterClipboardFormatW(L"FileContents"));
  fmt.lindex=0;
  fmt.tymed=TYMED_ISTREAM;
  if (!ok || FAILED(data->QueryGetData(&fmt)) || data->GetData(&fmt,&m)!=E_ABORT) return E_FAIL;
  if (exportMode==1) return DRAGDROP_S_CANCEL;
  if (src->QueryContinueDrag(FALSE,0)!=DRAGDROP_S_DROP) return E_FAIL;
  *effect=DROPEFFECT_COPY;
  if (exportMode==2) return DRAGDROP_S_DROP;
  Microsoft::WRL::ComPtr<IDataObjectAsyncCapability> async;
  BOOL asyncEnabled=FALSE;
  if (FAILED(data->QueryInterface(IID_PPV_ARGS(&async))) || FAILED(async->GetAsyncMode(&asyncEnabled)) ||
      !asyncEnabled || FAILED(async->StartOperation(nullptr))) return E_FAIL;
  lazyData=data;
  return SetTimer(nullptr,0,10,fetch_export) ? DRAGDROP_S_DROP : E_FAIL;
}

void test_export(int64_t w) {
  wchar_t dir[MAX_PATH]{},path[MAX_PATH]{};
  CHECK(GetTempPathW(MAX_PATH,dir) && GetTempFileNameW(dir,L"nbd",0,path));
  HANDLE f=CreateFileW(path,GENERIC_WRITE,0,nullptr,TRUNCATE_EXISTING,0,nullptr);
  DWORD written=0;
  CHECK(WriteFile(f,"abc",3,&written,nullptr) && written==3);
  CloseHandle(f);
  const uint16_t name[]={'e','x','a','m','p','l','e','.','t','x','t'};
  const uint16_t bad[]={'N','u','l','.','b'};
  CHECK(!nb_win_begin_export(w,bad,5,3,export_target));
  for (int mode=0;mode<5;mode++) {
    exportMode=mode;
    exported=0;
    int64_t key=nb_win_begin_export(w,name,11,3,export_target);
    CHECK(key);
    auto poll=[&](){return nb_offer(key,0,0,nullptr,0,nullptr,0,0);};
    for (int i=0;i<3000 && poll()==0;i++) Sleep(1);
    if (mode==1 || mode==2) CHECK(poll()==-2 && exported==0);
    else {
      CHECK(poll()==1 && !exported);
      if (mode==4) nb_host_window_destroy(w);
      else nb_offer(key,1,0,reinterpret_cast<const uint16_t *>(path),mode==3 ? 1 : static_cast<int>(wcslen(path)),nullptr,0,0);
      for (int i=0;i<3000 && poll()==1;i++) Sleep(1);
      if (!mode) CHECK(poll()==2 && exported==1);
      else if (mode==3) CHECK(poll()==-1 && exported==-1);
      else CHECK(poll()<0 && exported==-2);
    }
    nb_offer(key,-1,0,nullptr,0,nullptr,0,0);
  }
  CHECK(DeleteFileW(path));
  puts("DEFERRED_EXPORT_OK");
}

void test_physical_peer_windows(int64_t app) {
  CHECK((nb_host_shell_caps(app) & NB_SHELLCAP_MULTI_WINDOW) != 0);
  const auto create_peer = [app](std::string_view title) {
    const int64_t w = nb_host_window_create_ex(
        app, NB_WINDOW_ROLE_PEER, NB_DOMAIN_MAIN_SHARED, 0,
        reinterpret_cast<const uint8_t *>(title.data()), static_cast<int32_t>(title.size()), 400, 300);
    CHECK(w != 0);
    CHECK(IsWindow(ctx(w)->hwnd) != FALSE);
    return w;
  };
  const auto window_record = [](const Polled &p, uint32_t id, uint16_t kind) -> const Rec & {
    CHECK(p.e.channel == NB_DISPATCH_CHAN_EVENT_RING && p.e.window_id == id);
    CHECK(p.recs.size() == 1 && p.recs[0].kind == kind && p.recs[0].window_id == id);
    return p.recs[0];
  };
  const auto check_key_up = [&window_record](const Polled &p, uint32_t id, uint32_t keycode) {
    const Rec &r = window_record(p, id, 3);
    CHECK(r.keycode == keycode && r.phase == 1);
  };

  const int64_t first = create_peer("NativeBit first peer");
  const int64_t second = create_peer("NativeBit second peer");
  test_promises(first);
  test_export(create_peer("NativeBit export source"));
  const HWND first_hwnd = ctx(first)->hwnd;
  const HWND second_hwnd = ctx(second)->hwnd;
  const uint32_t first_id = win_id(first);
  const uint32_t second_id = win_id(second);
  CHECK(first_hwnd != second_hwnd && first_id != 0 && second_id > first_id);
  double state[14]{};
  CHECK(nb_host_window_op(app, 0, 32, state, nullptr, 0) && state[0] == (GetKeyState(VK_CAPITAL)&1));
  CHECK(nb_host_window_op(app, second_id, 31, state, nullptr, 0));
  const HWND old_active = GetActiveWindow();
  nb_host_window_show(second);
  CHECK(IsWindowVisible(second_hwnd) && GetActiveWindow() == old_active);
  CHECK(nb_host_window_op(app, second_id, 30, state, nullptr, 0) && state[0] >= 0);
  ShowWindow(second_hwnd, SW_HIDE);
  drain(app);
  for (WORD thumb : {WORD(XBUTTON1), WORD(XBUTTON2)}) {
    int seen = 0;
    for (UINT msg : {UINT(WM_XBUTTONDOWN), UINT(WM_XBUTTONUP)}) {
      SendMessageW(first_hwnd, msg, MAKEWPARAM(0, thumb), MAKELPARAM(10, 10));
      for (const auto &item : poll_all(app)) {
        for (const auto &rec : item.recs) {
          if (rec.kind != 1 || rec.phase == 1) continue;
          CHECK(rec.button == thumb + 2 && rec.phase == seen * 2);
          ++seen;
        }
        if (item.e.barrier_serial) nb_host_ack_barrier(app, item.e.barrier_serial);
      }
    }
    CHECK(seen == 2);
  }
  drain(app);

  if (GetEnvironmentVariableW(L"GITHUB_ACTIONS", nullptr, 0)) {
    RECT before{}, after{};
    CHECK(GetClipCursor(&before));
    const HWND old_focus = SetFocus(first_hwnd);
    double request[14]{42, 1};
    ctx(first)->visible_planes.emplace_back();
    CHECK(!nb_host_window_op(app, first_id, 23, request, nullptr, 0));
    ctx(first)->visible_planes.clear();
    CHECK(nb_host_window_op(app, first_id, 23, request, nullptr, 0));
    request[1] = 0;
    CHECK(nb_host_window_op(app, first_id, 23, request, nullptr, 0));
    CHECK(GetClipCursor(&after) && EqualRect(&before, &after));
    SetFocus(old_focus);
    drain(app);
    puts("WIN_POINTER_LOCK_PASS");
  }
  SendMessageW(first_hwnd, WM_KEYDOWN, 'Y', MAKELPARAM(1, 0x2c));
  const auto layout = poll_all(app);
  CHECK(layout.size() == 1 && layout[0].recs.size() == 1 && layout[0].recs[0].keycode == 6 &&
        layout[0].recs[0].unmod.size() == 1 && layout[0].recs[0].unmod[0] == 'y');
  double limits[14]{};
  limits[4] = 16.0 / 9;
  CHECK(nb_host_window_op(app, first_id, 6, limits, nullptr, 0));
  RECT wr{}, cr{};
  GetWindowRect(first_hwnd, &wr);
  GetClientRect(first_hwnd, &cr);
  const LONG dx = wr.right - wr.left - cr.right, dy = wr.bottom - wr.top - cr.bottom;
  for (auto edge : {WMSZ_LEFT, WMSZ_TOP, WMSZ_BOTTOMRIGHT}) {
    RECT r{0, 0, 800 + dx, 360 + dy};
    CHECK(SendMessageW(first_hwnd, WM_SIZING, edge, reinterpret_cast<LPARAM>(&r)) == TRUE);
    CHECK((r.right - r.left - dx) * 9 == (r.bottom - r.top - dy) * 16);
  }
  limits[4] = 0;
  CHECK(nb_host_window_op(app, first_id, 6, limits, nullptr, 0));
  double capture[14]{1.0};
  CHECK(nb_host_window_op(app, first_id, 16, capture, nullptr, 0));
  DWORD affinity = 0;
  CHECK(GetWindowDisplayAffinity(first_hwnd, &affinity) && affinity == 0x00000011);
  capture[0] = 0.0;
  CHECK(nb_host_window_op(app, first_id, 16, capture, nullptr, 0));
  CHECK(GetWindowDisplayAffinity(first_hwnd, &affinity) && affinity == WDA_NONE);
  double fit[14]{420.0, 260.0};
  CHECK(nb_host_window_op(app, first_id, 17, fit, nullptr, 0));
  RECT fit_cr{};
  CHECK(GetClientRect(first_hwnd, &fit_cr));
  const double fit_scale = ctx(first)->scale_factor;
  CHECK(std::abs((fit_cr.right - fit_cr.left) - std::lround(420.0 * fit_scale)) <= 2);
  CHECK(std::abs((fit_cr.bottom - fit_cr.top) - std::lround(260.0 * fit_scale)) <= 2);
  // Pointer hides while typing (respecting SPI_GETMOUSEVANISH) and returns on first real move.
  BOOL vanish = TRUE;
  (void)SystemParametersInfoW(SPI_GETMOUSEVANISH, 0, &vanish, 0);
  nb_host_window_sync_ime_model(first, 1, 1, 0, nullptr, 0, 0, 0, -1, 0);
  SendMessageW(first_hwnd, WM_MOUSEMOVE, 0, MAKELPARAM(20, 20));
  SendMessageW(first_hwnd, WM_SETCURSOR, reinterpret_cast<WPARAM>(first_hwnd),
               MAKELPARAM(HTCLIENT, WM_MOUSEMOVE));
  CHECK(GetCursor() != nullptr);
  const uint16_t ch_a = 'a';
  CHECK(nb_win_test_enqueue_key(app, first_id, 'A', 0, 0, 0, &ch_a, 1));
  SendMessageW(first_hwnd, WM_SETCURSOR, reinterpret_cast<WPARAM>(first_hwnd),
               MAKELPARAM(HTCLIENT, WM_MOUSEMOVE));
  CHECK(vanish ? (GetCursor() == nullptr) : (GetCursor() != nullptr));
  // Duplicate WM_MOUSEMOVE at the same point must not unhide the pointer.
  SendMessageW(first_hwnd, WM_MOUSEMOVE, 0, MAKELPARAM(20, 20));
  SendMessageW(first_hwnd, WM_SETCURSOR, reinterpret_cast<WPARAM>(first_hwnd),
               MAKELPARAM(HTCLIENT, WM_MOUSEMOVE));
  CHECK(vanish ? (GetCursor() == nullptr) : (GetCursor() != nullptr));
  // First real move restores the cursor.
  SendMessageW(first_hwnd, WM_MOUSEMOVE, 0, MAKELPARAM(25, 20));
  SendMessageW(first_hwnd, WM_SETCURSOR, reinterpret_cast<WPARAM>(first_hwnd),
               MAKELPARAM(HTCLIENT, WM_MOUSEMOVE));
  CHECK(GetCursor() != nullptr);
  // TSF composition commit (IME text) also hides the pointer and returns on move.
  const uint16_t ch_zh = 0x4E2D;
  CHECK(nb_win_test_tsf_compose(first, &ch_zh, 1));
  SendMessageW(first_hwnd, WM_SETCURSOR, reinterpret_cast<WPARAM>(first_hwnd),
               MAKELPARAM(HTCLIENT, WM_MOUSEMOVE));
  CHECK(vanish ? (GetCursor() == nullptr) : (GetCursor() != nullptr));
  SendMessageW(first_hwnd, WM_MOUSEMOVE, 0, MAKELPARAM(30, 20));
  SendMessageW(first_hwnd, WM_SETCURSOR, reinterpret_cast<WPARAM>(first_hwnd),
               MAKELPARAM(HTCLIENT, WM_MOUSEMOVE));
  CHECK(GetCursor() != nullptr);
  nb_host_window_sync_ime_model(first, 0, 1, 0, nullptr, 0, 0, 0, -1, 0);
  drain(app);
  test_pointer_leave(app, first_hwnd);
  // A precision touchpad reports Ctrl and fractions of a notch.
  float previous = 0;
  for (WORD delta : {WORD{3}, WORD{6}}) {
    SendMessageW(first_hwnd, WM_MOUSEWHEEL, MAKEWPARAM(MK_CONTROL, delta), 0);
    uint8_t packet[80]{};
    CHECK(nb_host_poll_events(app, 0, packet, sizeof(packet)) == 40);
    CHECK(rd16(packet) == 2 && packet[18] && (rd16(packet + 20) & NB_MOD_CTRL));
    float wheel_y;
    std::memcpy(&wheel_y, packet + 36, sizeof(wheel_y));
    CHECK(wheel_y < 0 && (previous == 0 || wheel_y == 2 * previous));
    previous = wheel_y;
  }
  test_lone_alt(app, first_hwnd);
  test_caption_controls(app, first);

  // Hidden HWNDs let the native pump dispatch without relying on desktop focus.
  const LPARAM key_up = MAKELPARAM(1, KF_UP | KF_REPEAT);
  CHECK(PostMessageW(first_hwnd, WM_KEYUP, VK_F6, key_up) != FALSE);
  CHECK(PostMessageW(second_hwnd, WM_KEYUP, VK_F7, key_up) != FALSE);
  auto v = poll_all(app);
  CHECK(v.size() == 2);
  check_key_up(v[0], first_id, NB_VK_F6);
  check_key_up(v[1], second_id, NB_VK_F7);

  CHECK(PostMessageW(first_hwnd, WM_CLOSE, 0, 0) != FALSE);
  v = poll_all(app);
  constexpr uint32_t close_requested = 1;
  CHECK(v.size() == 1 && window_record(v[0], first_id, 4).skind == close_requested);
  CHECK(IsWindow(first_hwnd) && IsWindow(second_hwnd));

  // Queue one native event per window before destroying the first.
  SendMessageW(first_hwnd, WM_KEYUP, VK_F6, key_up);
  SendMessageW(second_hwnd, WM_KEYUP, VK_F8, key_up);
  nb_host_window_destroy(first);
  CHECK(!IsWindow(first_hwnd) && IsWindow(second_hwnd));
  v = poll_all(app);
  CHECK(v.size() == 1);
  check_key_up(v[0], second_id, NB_VK_F8);

  CHECK(PostMessageW(second_hwnd, WM_KEYUP, VK_F9, key_up) != FALSE);
  v = poll_all(app);
  CHECK(v.size() == 1);
  check_key_up(v[0], second_id, NB_VK_F9);

  const int64_t third = create_peer("NativeBit replacement peer");
  CHECK(win_id(third) > second_id && ctx(third)->hwnd != second_hwnd);
  drain(app);
  test_session_quit(app, second_hwnd, ctx(third)->hwnd);
  drain(app);
  // Media Foundation wakes the shared pump without submitting input to peer windows.
  nb_win_window_notify_surface_changed(ctx(third)->app);
  CHECK(poll_all(app).empty());
  const HWND closing = ctx(third)->hwnd;
  SendMessageW(closing, WM_MOUSEMOVE, 0, MAKELPARAM(12, 12));
  drain(app);
  previous_proc = reinterpret_cast<WNDPROC>(
      SetWindowLongPtrW(closing, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(probe_destroy)));
  CHECK(previous_proc != nullptr);
  nb_host_window_destroy(third);
  CHECK(saw_destroy && poll_all(app).empty());
  nb_host_window_destroy(second);
}

}  // namespace

int main() {
  const int64_t app = nb_host_app_create_warp();
  CHECK(app != 0);
  test_focus_barrier(app);
  test_vk_mapping(app);
  test_shared_ends();
  test_retry_geometry(app);
  test_uia(app);
  test_uia_text(app);
  test_uia_v2(app);
  test_uia_v3(app);
  test_uia_v4(app);
  test_uia_v5(app);
  test_uia_v6(app);
  test_silent_pump(app);
  test_files_dropped(app);
  test_physical_peer_windows(app);
  nb_host_app_destroy(app);
  std::printf("checks=%d\nWIN_SHELL_TSF_UIA_TEST_PASS\n", g_checks);
  return 0;
}
