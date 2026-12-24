// Windows x64 host (Lane B): 16B event ring encoders, 24B sequenced dispatch ledger,
// 64-bit focus barriers, IME spills, HostCommands, AX actions, clocks & key translation.
// Wire bytes are 100% identical to `platform/macos/native/nb_window_macos.m`.

#ifndef _CRT_SECURE_NO_WARNINGS
#define _CRT_SECURE_NO_WARNINGS
#endif
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif

#include "nb_win_internal.h"

#include <cmath>
#include <cstdio>
#include <cstring>
#include <map>
#include <string>
#include <utility>

// ---------------------------------------------------------------------------
// Lane B private cross-TU hooks (prefix-owned per `nb_win_internal.h`).
// ---------------------------------------------------------------------------
void nb_win_window_pump(NbWinAppContext *app, int32_t wait_ms);
int32_t nb_win_window_inject_key(
    NbWinAppContext *app,
    uint32_t window_id,
    uint32_t vk,
    uint32_t extended_flag,
    uint32_t mods,
    int32_t phase,
    const uint16_t *text_utf16,
    int32_t text_len);
void nb_win_tsf_on_group_taken(
    NbWinAppContext *app,
    uint32_t window_id,
    uint64_t group_handle,
    uint64_t edit_seq);

namespace {

constexpr size_t kMaxHostCommands = 1024U;
constexpr size_t kMaxAxActions = 256U;
constexpr size_t kMaxEventRecordBytes = 65532U;
constexpr uint8_t kKeyFlagSyntheticImeOnly = 2U;

struct NbWinEventGroup {
  uint32_t window_id = 0U;
  uint32_t ime_session_id = 0U;
  uint64_t ime_edit_seq = 0ULL;
  uint64_t barrier_serial = 0ULL;
  bool stale_purgeable_ime = false;
  std::vector<uint8_t> bytes;
};

struct NbWinHostCmd {
  uint32_t kind = 0U;
  uint32_t window_id = 0U;
  uint32_t meta2 = 0U;
  uint32_t meta3 = 0U;
  uint64_t payload_u64 = 0ULL;
  float x = 0.0f;
  float y = 0.0f;
  std::vector<uint8_t> packed_strings;
};

struct NbWinAxActionRec {
  uint32_t kind = 0U;
  uint32_t window_id = 0U;
  uint32_t ax_rev = 0U;
  uint64_t packed_id = 0ULL;
  uint64_t barrier_serial = 0ULL;
  std::vector<uint8_t> utf8;
};

struct NbWinImeSpill {
  int32_t kind = 0;
  uint32_t window_id = 0U;
  uint32_t ime_session_id = 0U;
  int32_t repl_start = -1;
  int32_t repl_len = 0;
  int32_t sel_start = 0;
  int32_t sel_len = 0;
  std::vector<uint16_t> utf16;
  std::vector<uint32_t> clauses3;
};

}  // namespace

struct NbWinLedgerState {
  std::vector<NbDispatchEntry> ledger;
  std::unordered_map<uint64_t, NbWinEventGroup> groups;
  std::unordered_map<uint64_t, NbWinHostCmd> cmds;
  std::unordered_map<uint64_t, NbWinAxActionRec> ax_actions;
  std::unordered_map<uint64_t, NbWinImeSpill> spills;
  std::map<uint64_t, uint32_t> outstanding_barriers;
  uint64_t barrier_pending_serial = 0ULL;
  uint32_t barrier_window_id = 0U;
  uint64_t dispatch_serial = 0ULL;
  uint64_t next_group_handle = 1ULL;
  uint64_t next_cmd_handle = 1ULL;
  uint64_t next_ax_handle = 1ULL;
  uint64_t next_spill_id = 1ULL;
  uint64_t pending_quit_token = 0ULL;
  uint64_t next_quit_token = 1ULL;
  HANDLE wake_event = nullptr;
};

namespace {

NbWinLedgerState *nb_ledger(NbWinAppContext *app) {
  if (app == nullptr) return nullptr;
  if (app->ledger == nullptr) {
    nb_win_ledger_init(app);
  }
  return app->ledger;
}

NbWinAppContext *nb_app_from_handle(int64_t app_handle) {
  return reinterpret_cast<NbWinAppContext *>(static_cast<uintptr_t>(app_handle));
}

void nb_put_u16(std::vector<uint8_t> &b, uint32_t v) {
  b.push_back(static_cast<uint8_t>(v & 0xFFU));
  b.push_back(static_cast<uint8_t>((v >> 8) & 0xFFU));
}

void nb_put_u32(std::vector<uint8_t> &b, uint32_t v) {
  b.push_back(static_cast<uint8_t>(v & 0xFFU));
  b.push_back(static_cast<uint8_t>((v >> 8) & 0xFFU));
  b.push_back(static_cast<uint8_t>((v >> 16) & 0xFFU));
  b.push_back(static_cast<uint8_t>((v >> 24) & 0xFFU));
}

void nb_put_u64(std::vector<uint8_t> &b, uint64_t v) {
  nb_put_u32(b, static_cast<uint32_t>(v & 0xFFFFFFFFULL));
  nb_put_u32(b, static_cast<uint32_t>((v >> 32) & 0xFFFFFFFFULL));
}

void nb_put_f32(std::vector<uint8_t> &b, float f) {
  if (!std::isfinite(f)) f = 0.0f;
  uint32_t bits = 0U;
  std::memcpy(&bits, &f, sizeof(bits));
  nb_put_u32(b, bits);
}

void nb_put_header(
    std::vector<uint8_t> &b, uint32_t kind, uint32_t byte_len, uint32_t win_id, uint64_t now_ns) {
  nb_put_u16(b, kind);
  nb_put_u16(b, byte_len);
  nb_put_u32(b, win_id);
  nb_put_u64(b, now_ns);
}

void nb_put_utf16_padded(std::vector<uint8_t> &b, const uint16_t *s, size_t ulen) {
  for (size_t i = 0; i < ulen; i++) {
    nb_put_u16(b, (s != nullptr) ? s[i] : 0U);
  }
  const size_t bytes = ulen * 2U;
  const size_t padded = (bytes + 3U) & ~static_cast<size_t>(3U);
  for (size_t i = bytes; i < padded; i++) {
    b.push_back(0U);
  }
}

// --- Locked helpers (caller holds app->ledger_lock exclusively) ---

void nb_recompute_barrier_locked(NbWinLedgerState *st) {
  uint64_t max_live = 0ULL;
  uint32_t max_win = 0U;
  for (const auto &kv : st->outstanding_barriers) {
    if (kv.first > max_live) {
      max_live = kv.first;
      max_win = kv.second;
    }
  }
  st->barrier_pending_serial = max_live;
  st->barrier_window_id = max_win;
}

uint64_t nb_arm_barrier_locked(NbWinLedgerState *st, uint32_t win_id) {
  st->dispatch_serial += 1ULL;
  if (st->dispatch_serial == 0ULL) st->dispatch_serial = 1ULL;
  const uint64_t serial = st->dispatch_serial;
  st->outstanding_barriers[serial] = win_id;
  nb_recompute_barrier_locked(st);
  return serial;
}

void nb_retire_barrier_locked(NbWinLedgerState *st, uint64_t serial) {
  if (serial == 0ULL) return;
  auto it = st->outstanding_barriers.find(serial);
  if (it != st->outstanding_barriers.end()) {
    st->outstanding_barriers.erase(it);
    nb_recompute_barrier_locked(st);
  } else if (st->barrier_pending_serial == serial) {
    st->barrier_pending_serial = 0ULL;
    st->barrier_window_id = 0U;
  }
}

bool nb_entry_is_live_locked(const NbWinLedgerState *st, const NbDispatchEntry &e) {
  if (e.payload_handle == 0ULL) return false;
  switch (e.channel) {
    case NB_DISPATCH_CHAN_EVENT_RING:
      return st->groups.find(e.payload_handle) != st->groups.end();
    case NB_DISPATCH_CHAN_HOST_CMD:
      return st->cmds.find(e.payload_handle) != st->cmds.end();
    case NB_DISPATCH_CHAN_AX_ACTION:
      return st->ax_actions.find(e.payload_handle) != st->ax_actions.end();
    default:
      return true;
  }
}

void nb_trim_dead_prefix_locked(NbWinLedgerState *st, bool check_liveness) {
  size_t dead = 0U;
  while (dead < st->ledger.size()) {
    const NbDispatchEntry &e = st->ledger[dead];
    const bool live = check_liveness ? nb_entry_is_live_locked(st, e) : (e.payload_handle != 0ULL);
    if (live) break;
    dead += 1U;
  }
  if (dead > 0U) {
    st->ledger.erase(st->ledger.begin(), st->ledger.begin() + static_cast<std::ptrdiff_t>(dead));
  }
}

void nb_append_entry_locked(
    NbWinLedgerState *st, uint64_t barrier, uint32_t channel, uint32_t win_id, uint64_t handle) {
  NbDispatchEntry e;
  e.barrier_serial = barrier;
  e.channel = channel;
  e.window_id = win_id;
  e.payload_handle = handle;
  st->ledger.push_back(e);
}

// Push one event group. `barrier_mode`: 0 = none, 1 = arm a fresh barrier, 2 = attach `serial`.
uint64_t nb_push_group(
    NbWinAppContext *app,
    uint32_t win_id,
    uint32_t ime_session_id,
    uint64_t ime_edit_seq,
    bool purgeable_ime,
    int barrier_mode,
    uint64_t attach_serial,
    std::vector<uint8_t> &&bytes,
    uint64_t *out_serial) {
  NbWinLedgerState *st = nb_ledger(app);
  if (st == nullptr || bytes.empty()) return 0ULL;
  uint64_t handle = 0ULL;
  {
    NbWinSrwWriteGuard g(&app->ledger_lock);
    handle = st->next_group_handle;
    if (handle == 0ULL) handle = 1ULL;
    st->next_group_handle = handle + 1ULL;
    uint64_t serial = 0ULL;
    if (barrier_mode == 1) {
      serial = nb_arm_barrier_locked(st, win_id);
    } else if (barrier_mode == 2) {
      serial = attach_serial;
    }
    NbWinEventGroup grp;
    grp.window_id = win_id;
    grp.ime_session_id = ime_session_id;
    grp.ime_edit_seq = ime_edit_seq;
    grp.barrier_serial = serial;
    grp.stale_purgeable_ime = purgeable_ime;
    grp.bytes = std::move(bytes);
    st->groups[handle] = std::move(grp);
    nb_append_entry_locked(st, serial, NB_DISPATCH_CHAN_EVENT_RING, win_id, handle);
    if (out_serial != nullptr) *out_serial = serial;
  }
  nb_win_ledger_wake_ui(app);
  return handle;
}

bool nb_session_is_stale(uint32_t sess, uint32_t new_session_id) {
  if (new_session_id == UINT32_MAX) return true;
  return sess > 0U && sess < new_session_id;
}

}  // namespace

// ---------------------------------------------------------------------------
// Lane B private ledger API (used by nb_win_window.cpp / nb_win_tsf.cpp / nb_win_uia.cpp)
// ---------------------------------------------------------------------------

uint64_t nb_win_ledger_push_key_record(
    NbWinAppContext *app,
    uint32_t win_id,
    uint32_t keycode,
    uint16_t modifiers,
    uint8_t key_phase,
    uint8_t key_flags,
    uint32_t ime_session_id,
    uint64_t ime_edit_seq,
    const uint16_t *unmod_chars,
    size_t unmod_len,
    const std::vector<std::vector<uint8_t>> &interps) {
  if (app == nullptr) return 0ULL;
  size_t ulen = (unmod_chars != nullptr) ? unmod_len : 0U;
  if (ulen > 1024U) {
    ulen = 1024U;
    const uint16_t last = unmod_chars[ulen - 1U];
    if (last >= 0xD800U && last <= 0xDBFFU) ulen -= 1U;
  }
  const size_t padded_unmod = ((ulen * 2U) + 3U) & ~static_cast<size_t>(3U);
  const size_t base_bytes = 16U + 24U + padded_unmod;
  const bool is_tab_barrier = (key_phase == 0U && keycode == NB_VK_TAB);
  const size_t total = interps.size();
  const bool purgeable = ((key_flags & kKeyFlagSyntheticImeOnly) != 0U) || total > 0U;
  const uint64_t now = nb_host_now_ns();
  std::vector<uint8_t> buf;
  buf.reserve(base_bytes);
  if (total == 0U) {
    nb_put_header(buf, 3U, static_cast<uint32_t>(base_bytes), win_id, now);
    nb_put_u32(buf, keycode);
    nb_put_u16(buf, modifiers);
    buf.push_back(key_phase);
    buf.push_back(key_flags);
    nb_put_u16(buf, static_cast<uint32_t>(ulen));
    nb_put_u16(buf, 0U);
    nb_put_u32(buf, ime_session_id);
    nb_put_u64(buf, ime_edit_seq);
    nb_put_utf16_padded(buf, unmod_chars, ulen);
    return nb_push_group(
        app, win_id, ime_session_id, ime_edit_seq, purgeable, is_tab_barrier ? 1 : 0, 0ULL,
        std::move(buf), nullptr);
  }
  // Pack all continuation chunks of one key/IME interaction into ONE atomic event group.
  size_t idx = 0U;
  bool first = true;
  while (idx < total) {
    const uint32_t cur_kc = first ? keycode : NB_KEY_CODE_SYNTHETIC_IME;
    const uint16_t cur_mods = first ? modifiers : static_cast<uint16_t>(0U);
    const uint8_t cur_flags =
        first ? key_flags : static_cast<uint8_t>(key_flags | kKeyFlagSyntheticImeOnly);
    const size_t cur_ulen = first ? ulen : 0U;
    size_t rec_bytes = 16U + 24U + (first ? padded_unmod : 0U);
    const size_t start = idx;
    while (idx < total) {
      const size_t slen = interps[idx].size();
      if (idx > start && rec_bytes + slen > kMaxEventRecordBytes) break;
      if (rec_bytes + slen > kMaxEventRecordBytes) {
        idx++;
        continue;
      }
      rec_bytes += slen;
      idx++;
    }
    const size_t count = idx - start;
    if (count == 0U) break;
    const bool last_chunk = (idx >= total);
    nb_put_header(buf, 3U, static_cast<uint32_t>(rec_bytes), win_id, now);
    nb_put_u32(buf, cur_kc);
    nb_put_u16(buf, cur_mods);
    buf.push_back(key_phase);
    buf.push_back(cur_flags);
    nb_put_u16(buf, static_cast<uint32_t>(cur_ulen));
    nb_put_u16(buf, static_cast<uint32_t>(count));
    nb_put_u32(buf, ime_session_id);
    nb_put_u64(buf, last_chunk ? ime_edit_seq : 0ULL);
    nb_put_utf16_padded(buf, first ? unmod_chars : nullptr, cur_ulen);
    for (size_t j = start; j < idx; j++) {
      buf.insert(buf.end(), interps[j].begin(), interps[j].end());
    }
    first = false;
  }
  return nb_push_group(
      app, win_id, ime_session_id, ime_edit_seq, purgeable, is_tab_barrier ? 1 : 0, 0ULL,
      std::move(buf), nullptr);
}

void nb_win_ledger_push_pointer(
    NbWinAppContext *app,
    uint32_t win_id,
    uint32_t seq_id,
    uint8_t phase,
    uint8_t button,
    uint16_t modifiers,
    float x_pt,
    float y_pt) {
  std::vector<uint8_t> b;
  b.reserve(32U);
  nb_put_header(b, 1U, 32U, win_id, nb_host_now_ns());
  nb_put_u32(b, seq_id);
  b.push_back(phase);
  b.push_back(button);
  nb_put_u16(b, modifiers);
  nb_put_f32(b, x_pt);
  nb_put_f32(b, y_pt);
  // Pointer Down can shift focus to/from a TextInput.
  (void)nb_push_group(app, win_id, 0U, 0ULL, false, (phase == 0U) ? 1 : 0, 0ULL, std::move(b), nullptr);
}

void nb_win_ledger_push_scroll(
    NbWinAppContext *app,
    uint32_t win_id,
    uint8_t scroll_phase,
    uint8_t momentum_phase,
    uint8_t precise,
    uint16_t modifiers,
    float x_pt,
    float y_pt,
    float dx_pt,
    float dy_pt) {
  std::vector<uint8_t> b;
  b.reserve(40U);
  nb_put_header(b, 2U, 40U, win_id, nb_host_now_ns());
  b.push_back(scroll_phase);
  b.push_back(momentum_phase);
  b.push_back(static_cast<uint8_t>(precise != 0U ? 1U : 0U));
  b.push_back(0U);
  nb_put_u16(b, modifiers);
  nb_put_u16(b, 0U);
  nb_put_f32(b, x_pt);
  nb_put_f32(b, y_pt);
  nb_put_f32(b, dx_pt);
  nb_put_f32(b, dy_pt);
  (void)nb_push_group(app, win_id, 0U, 0ULL, false, 0, 0ULL, std::move(b), nullptr);
}

uint64_t nb_win_ledger_push_signal(
    NbWinAppContext *app,
    uint32_t win_id,
    uint32_t skind,
    uint32_t arg0,
    float arg1,
    float arg2,
    bool is_barrier) {
  std::vector<uint8_t> b;
  b.reserve(32U);
  nb_put_header(b, 4U, 32U, win_id, nb_host_now_ns());
  nb_put_u32(b, skind);
  nb_put_u32(b, arg0);
  nb_put_f32(b, arg1);
  nb_put_f32(b, arg2);
  uint64_t serial = 0ULL;
  (void)nb_push_group(app, win_id, 0U, 0ULL, false, is_barrier ? 1 : 0, 0ULL, std::move(b), &serial);
  return serial;
}

uint64_t nb_win_ledger_store_ime_spill_ex(
    NbWinAppContext *app,
    int32_t kind,
    uint32_t window_id,
    uint32_t ime_session_id,
    int32_t repl_start,
    int32_t repl_len,
    int32_t sel_start,
    int32_t sel_len,
    const uint16_t *utf16,
    int32_t utf16_len,
    const uint32_t *clauses3,
    int32_t clause_count) {
  NbWinLedgerState *st = nb_ledger(app);
  if (st == nullptr || utf16_len < 0 || clause_count < 0) return 0ULL;
  NbWinImeSpill sp;
  sp.kind = kind;
  sp.window_id = window_id;
  sp.ime_session_id = ime_session_id;
  sp.repl_start = repl_start;
  sp.repl_len = repl_len;
  sp.sel_start = sel_start;
  sp.sel_len = sel_len;
  if (utf16 != nullptr && utf16_len > 0) {
    sp.utf16.assign(utf16, utf16 + utf16_len);
  }
  if (clauses3 != nullptr && clause_count > 0) {
    sp.clauses3.assign(clauses3, clauses3 + static_cast<size_t>(clause_count) * 3U);
  }
  NbWinSrwWriteGuard g(&app->ledger_lock);
  const uint64_t sid = st->next_spill_id;
  st->next_spill_id = sid + 1ULL;
  st->spills[sid] = std::move(sp);
  return sid;
}

// Purge IME event groups & spills of `window_id` whose session is superseded by
// `new_session_id` (UINT32_MAX = window teardown: purge ALL groups/AX actions of the window).
void nb_win_ledger_purge_window(NbWinAppContext *app, uint32_t window_id, uint32_t new_session_id) {
  NbWinLedgerState *st = nb_ledger(app);
  if (st == nullptr) return;
  const bool teardown = (new_session_id == UINT32_MAX);
  NbWinSrwWriteGuard g(&app->ledger_lock);
  for (auto it = st->spills.begin(); it != st->spills.end();) {
    if (it->second.window_id == window_id &&
        nb_session_is_stale(it->second.ime_session_id, new_session_id)) {
      it = st->spills.erase(it);
    } else {
      ++it;
    }
  }
  bool retired = false;
  std::vector<uint64_t> dead_groups;
  for (const auto &kv : st->groups) {
    const NbWinEventGroup &grp = kv.second;
    if (grp.window_id != window_id) continue;
    const bool purge = teardown || (grp.stale_purgeable_ime &&
                                    nb_session_is_stale(grp.ime_session_id, new_session_id));
    if (purge) {
      dead_groups.push_back(kv.first);
      if (grp.barrier_serial != 0ULL) {
        st->outstanding_barriers.erase(grp.barrier_serial);
        retired = true;
      }
    }
  }
  for (uint64_t h : dead_groups) st->groups.erase(h);
  std::vector<uint64_t> dead_ax;
  if (teardown) {
    for (const auto &kv : st->ax_actions) {
      if (kv.second.window_id != window_id) continue;
      dead_ax.push_back(kv.first);
      if (kv.second.barrier_serial != 0ULL) {
        st->outstanding_barriers.erase(kv.second.barrier_serial);
        retired = true;
      }
    }
    for (uint64_t h : dead_ax) st->ax_actions.erase(h);
    for (auto it = st->cmds.begin(); it != st->cmds.end();) {
      if (it->second.window_id == window_id && it->second.kind != NB_HOST_CMD_DIALOG_COMPLETED) {
        it = st->cmds.erase(it);
      } else {
        ++it;
      }
    }
    for (NbDispatchEntry &e : st->ledger) {
      if (e.window_id == window_id && e.channel != NB_DISPATCH_CHAN_HOST_CMD) e.payload_handle = 0ULL;
    }
    // Drop ONLY barriers owned by the destroyed window; other windows keep theirs.
    for (auto it = st->outstanding_barriers.begin(); it != st->outstanding_barriers.end();) {
      if (it->second == window_id) {
        it = st->outstanding_barriers.erase(it);
        retired = true;
      } else {
        ++it;
      }
    }
  }
  if (teardown || !dead_groups.empty() || !dead_ax.empty()) {
    for (NbDispatchEntry &e : st->ledger) {
      if (e.payload_handle != 0ULL && !nb_entry_is_live_locked(st, e)) {
        e.payload_handle = 0ULL;
      }
    }
    nb_trim_dead_prefix_locked(st, false);
  }
  if (retired) nb_recompute_barrier_locked(st);
}

// AX inactivity invalidation: drop this window's queued AX actions and their barriers.
void nb_win_ledger_purge_ax_actions(NbWinAppContext *app, uint32_t window_id) {
  NbWinLedgerState *st = nb_ledger(app);
  if (st == nullptr) return;
  {
    NbWinSrwWriteGuard g(&app->ledger_lock);
    bool any = false;
    for (auto it = st->ax_actions.begin(); it != st->ax_actions.end();) {
      if (it->second.window_id == window_id) {
        if (it->second.barrier_serial != 0ULL) st->outstanding_barriers.erase(it->second.barrier_serial);
        it = st->ax_actions.erase(it);
        any = true;
      } else {
        ++it;
      }
    }
    if (!any) return;
    for (NbDispatchEntry &e : st->ledger) {
      if (e.channel == NB_DISPATCH_CHAN_AX_ACTION && e.payload_handle != 0ULL &&
          !nb_entry_is_live_locked(st, e)) {
        e.payload_handle = 0ULL;
      }
    }
    nb_trim_dead_prefix_locked(st, false);
    nb_recompute_barrier_locked(st);
  }
  nb_win_ledger_wake_ui(app);
}

// Ledger is "busy" when undrained entries or an unacknowledged focus barrier exist; the OS
// input pump never dequeues new keyboard/pointer messages while busy.
bool nb_win_ledger_is_busy(NbWinAppContext *app) {
  NbWinLedgerState *st = nb_ledger(app);
  if (st == nullptr) return false;
  NbWinSrwWriteGuard g(&app->ledger_lock);
  nb_trim_dead_prefix_locked(st, true);
  return !st->ledger.empty() || st->barrier_pending_serial != 0ULL;
}

size_t nb_win_ledger_entry_count(NbWinAppContext *app) {
  NbWinLedgerState *st = nb_ledger(app);
  if (st == nullptr) return 0U;
  NbWinSrwReadGuard g(&app->ledger_lock);
  return st->ledger.size();
}

HANDLE nb_win_ledger_wake_handle(NbWinAppContext *app) {
  NbWinLedgerState *st = nb_ledger(app);
  return (st != nullptr) ? st->wake_event : nullptr;
}

uint64_t nb_win_ledger_request_quit(NbWinAppContext *app) {
  NbWinLedgerState *st = nb_ledger(app);
  if (st == nullptr) return 0ULL;
  uint64_t token = 0ULL;
  {
    NbWinSrwWriteGuard g(&app->ledger_lock);
    if (st->pending_quit_token != 0ULL) return st->pending_quit_token;
    token = st->next_quit_token++;
    st->pending_quit_token = token;
  }
  nb_win_ledger_push_host_cmd(
      app, NB_HOST_CMD_APP_QUIT_REQUESTED, 0U, 0U, 0U, token, 0.0f, 0.0f, nullptr, 0U);
  return token;
}

// ---------------------------------------------------------------------------
// nb_win_internal.h Lane B ledger contract
// ---------------------------------------------------------------------------

void nb_win_ledger_init(NbWinAppContext *app) {
  if (app == nullptr || app->ledger != nullptr) return;
  NbWinLedgerState *st = new NbWinLedgerState();
  st->wake_event = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  app->ledger = st;
  if (app->ui_thread_id == 0U) {
    app->ui_thread_id = GetCurrentThreadId();
  }
}

void nb_win_ledger_shutdown(NbWinAppContext *app) {
  if (app == nullptr || app->ledger == nullptr) return;
  NbWinLedgerState *st = app->ledger;
  {
    NbWinSrwWriteGuard g(&app->ledger_lock);
    app->ledger = nullptr;
  }
  if (st->wake_event != nullptr) {
    CloseHandle(st->wake_event);
  }
  delete st;
}

void nb_win_ledger_wake_ui(NbWinAppContext *app) {
  if (app == nullptr || app->ledger == nullptr) return;
  if (app->ledger->wake_event != nullptr) {
    SetEvent(app->ledger->wake_event);
  }
}

void nb_win_ledger_push_event_bytes(
    NbWinAppContext *app,
    uint32_t window_id,
    const uint8_t *record_bytes,
    size_t record_len,
    uint64_t barrier_serial) {
  if (app == nullptr || record_bytes == nullptr || record_len == 0U) return;
  std::vector<uint8_t> b(record_bytes, record_bytes + record_len);
  (void)nb_push_group(
      app, window_id, 0U, 0ULL, false, (barrier_serial != 0ULL) ? 2 : 0, barrier_serial,
      std::move(b), nullptr);
}

// `str_utf8` is stored verbatim as the command's packed string blob (callers pre-pack
// `u32 len + bytes` records; meta3 carries the string count for FILES_DROPPED).
void nb_win_ledger_push_host_cmd(
    NbWinAppContext *app,
    uint32_t cmd_kind,
    uint32_t window_id,
    uint32_t meta2,
    uint32_t meta3,
    uint64_t payload_u64,
    float x,
    float y,
    const uint8_t *str_utf8,
    size_t str_len) {
  NbWinLedgerState *st = nb_ledger(app);
  if (st == nullptr) return;
  {
    NbWinSrwWriteGuard g(&app->ledger_lock);
    // The single pending quit must reach the app or the shutdown blocker cannot be resolved.
    if (st->cmds.size() >= kMaxHostCommands && cmd_kind != NB_HOST_CMD_DIALOG_COMPLETED &&
        cmd_kind != NB_HOST_CMD_APP_QUIT_REQUESTED) {
      return;
    }
    uint64_t handle = st->next_cmd_handle;
    if (handle == 0ULL) handle = 1ULL;
    st->next_cmd_handle = handle + 1ULL;
    NbWinHostCmd c;
    c.kind = cmd_kind;
    c.window_id = window_id;
    c.meta2 = meta2;
    c.meta3 = meta3;
    c.payload_u64 = payload_u64;
    c.x = std::isfinite(x) ? x : 0.0f;
    c.y = std::isfinite(y) ? y : 0.0f;
    if (str_utf8 != nullptr && str_len > 0U) {
      c.packed_strings.assign(str_utf8, str_utf8 + str_len);
    }
    st->cmds[handle] = std::move(c);
    // A selection starts a new import. Later keys must reach that import.
    const bool barrier = cmd_kind == NB_HOST_CMD_FILES_DROPPED || cmd_kind == NB_HOST_CMD_DIALOG_COMPLETED;
    const uint64_t serial = barrier ? nb_arm_barrier_locked(st, window_id) : 0ULL;
    nb_append_entry_locked(st, serial, NB_DISPATCH_CHAN_HOST_CMD, window_id, handle);
  }
  nb_win_ledger_wake_ui(app);
}

bool nb_win_ledger_push_ax_action(
    NbWinAppContext *app,
    uint32_t window_id,
    uint32_t action_kind,
    uint32_t ax_rev,
    uint64_t packed_id,
    const uint8_t *str_utf8,
    size_t str_len) {
  NbWinLedgerState *st = nb_ledger(app);
  if (st == nullptr || packed_id == 0ULL) return false;
  if (str_len > 4194304U) return false;
  {
    NbWinSrwWriteGuard g(&app->ledger_lock);
    if (st->ax_actions.size() >= kMaxAxActions) return false;
    uint64_t handle = st->next_ax_handle;
    if (handle == 0ULL) handle = 1ULL;
    st->next_ax_handle = handle + 1ULL;
    // Every AX action can mutate focus, IME owner, or a controlled value -> arm a barrier.
    const uint64_t serial = nb_arm_barrier_locked(st, window_id);
    NbWinAxActionRec rec;
    rec.kind = action_kind;
    rec.window_id = window_id;
    rec.ax_rev = ax_rev;
    rec.packed_id = packed_id;
    rec.barrier_serial = serial;
    if (str_utf8 != nullptr && str_len > 0U) {
      rec.utf8.assign(str_utf8, str_utf8 + str_len);
    }
    st->ax_actions[handle] = std::move(rec);
    nb_append_entry_locked(st, serial, NB_DISPATCH_CHAN_AX_ACTION, window_id, handle);
  }
  nb_win_ledger_wake_ui(app);
  return true;
}

uint64_t nb_win_ledger_store_ime_spill(
    NbWinAppContext *app,
    const uint16_t *utf16,
    int32_t utf16_len,
    const uint32_t *clauses3,
    int32_t clause_count) {
  const int32_t kind = (clause_count > 0) ? 2 : 0;
  return nb_win_ledger_store_ime_spill_ex(
      app, kind, 0U, 0U, -1, 0, (kind == 2) ? utf16_len : 0, 0, utf16, utf16_len, clauses3,
      clause_count);
}

uint64_t nb_win_ledger_begin_focus_barrier(NbWinAppContext *app, uint32_t target_window_id) {
  // WindowFocusChanged(true) for the target window carrying a fresh 64-bit barrier serial.
  return nb_win_ledger_push_signal(app, target_window_id, 5U, 1U, 0.0f, 0.0f, true);
}

bool nb_win_ledger_has_pending_barrier(NbWinAppContext *app) {
  NbWinLedgerState *st = nb_ledger(app);
  if (st == nullptr) return false;
  NbWinSrwReadGuard g(&app->ledger_lock);
  return st->barrier_pending_serial != 0ULL;
}

// ---------------------------------------------------------------------------
// Public C ABI (nb_host_core.h / nb_host_win.h) owned by nb_win_ledger.cpp
// ---------------------------------------------------------------------------

extern "C" {

int32_t nb_host_protocol_versions(uint32_t *out6) {
  if (out6 == nullptr) return 0;
  out6[0] = NB_FRAME_VERSION;
  out6[1] = NB_SIDECAR_VERSION;
  out6[2] = NB_EVENT_RING_VERSION;
  out6[3] = NB_DISPATCH_LEDGER_VERSION;
  out6[4] = NB_AX_VERSION;
  out6[5] = NB_WIRE_ABI_VERSION;
  return 1;
}

uint32_t nb_host_shell_caps(int64_t app_handle) {
  (void)app_handle;
  return NB_SHELLCAP_MULTI_WINDOW | NB_SHELLCAP_SYSTEM_FILE_DIALOG | NB_SHELLCAP_HOVER_POINTER |
         NB_SHELLCAP_SYNC_CLIPBOARD | NB_SHELLCAP_RELIABLE_AX_DETECTION | NB_SHELLCAP_NBAX_V7;
}

uint32_t nb_host_primary_mod(int64_t app_handle) {
  (void)app_handle;
  return NB_MOD_CTRL;
}

uint64_t nb_host_now_ns(void) {
  static LARGE_INTEGER freq = {};
  if (freq.QuadPart == 0) {
    QueryPerformanceFrequency(&freq);
    if (freq.QuadPart == 0) freq.QuadPart = 1;
  }
  LARGE_INTEGER c;
  QueryPerformanceCounter(&c);
  const uint64_t f = static_cast<uint64_t>(freq.QuadPart);
  const uint64_t v = static_cast<uint64_t>(c.QuadPart);
  return (v / f) * 1000000000ULL + ((v % f) * 1000000000ULL) / f;
}

int32_t nb_host_prefers_reduced_motion(void) {
  BOOL animate = TRUE;
  return SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &animate, 0) && !animate ? 1 : 0;
}

// "Transparency effects" in the settings. A change arrives as WM_SETTINGCHANGE like the colours.
int32_t nb_host_prefers_reduced_transparency(void) {
  DWORD on = 1U, size = sizeof(on);
  (void)RegGetValueW(HKEY_CURRENT_USER,
                     L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                     L"EnableTransparency", RRF_RT_REG_DWORD, nullptr, &on, &size);
  return on == 0U ? 1 : 0;
}

uint64_t nb_host_double_click_interval_ns(void) {
  uint64_t ms = static_cast<uint64_t>(GetDoubleClickTime());
  if (ms < 150ULL) {
    ms = 500ULL;
  } else if (ms > 2000ULL) {
    ms = 2000ULL;
  }
  return ms * 1000000ULL;
}

uint64_t nb_host_thread_cpu_ns(void) {
  FILETIME creation, exit_t, kernel, user;
  if (!GetThreadTimes(GetCurrentThread(), &creation, &exit_t, &kernel, &user)) {
    return 0ULL;
  }
  const uint64_t k = (static_cast<uint64_t>(kernel.dwHighDateTime) << 32) | kernel.dwLowDateTime;
  const uint64_t u = (static_cast<uint64_t>(user.dwHighDateTime) << 32) | user.dwLowDateTime;
  return (k + u) * 100ULL;
}

void nb_host_flush_stdout(void) {
  std::fflush(stdout);
}

extern "C" int nb_machine_reason(int64_t h) {
  return nb_app_from_handle(h)->quit_reason;
}

static int32_t nb_finish_quit(int64_t app_handle, uint64_t quit_token, bool accepted) {
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  NbWinLedgerState *st = nb_ledger(app);
  if (st == nullptr || quit_token == 0ULL) return 0;
  {
    NbWinSrwWriteGuard g(&app->ledger_lock);
    if (st->pending_quit_token != quit_token) return 0;
    st->pending_quit_token = 0ULL;
    app->quit_reason = 0;
  }
  if (accepted) {
    app->quitting = true;
    app->clear_shutdown_reason();
  }
  return 1;
}

int32_t nb_host_app_confirm_quit(int64_t app_handle, uint64_t quit_token) {
  return nb_finish_quit(app_handle, quit_token, true);
}

int32_t nb_host_app_cancel_quit(int64_t app_handle, uint64_t quit_token) {
  return nb_finish_quit(app_handle, quit_token, false);
}

int32_t nb_host_poll_events(int64_t app_handle, int32_t wait_ms, uint8_t *out_buf, int32_t out_cap) {
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  if (app == nullptr || out_buf == nullptr || out_cap < 0) return NB_POLL_ERROR;
  NbWinLedgerState *st = nb_ledger(app);
  nb_win_window_pump(app, wait_ms);
  struct Taken {
    uint32_t window_id;
    uint64_t handle;
    uint64_t edit_seq;
  };
  std::vector<Taken> taken;
  size_t copied = 0U;
  bool hit_non_event = false;
  {
    NbWinSrwWriteGuard g(&app->ledger_lock);
    size_t consumed = 0U;
    while (consumed < st->ledger.size()) {
      const NbDispatchEntry e = st->ledger[consumed];
      if (e.payload_handle == 0ULL) {
        consumed += 1U;
        continue;
      }
      // Stop before non-EventRing entries so legacy callers never lose HostCommands/AxActions.
      if (e.channel != NB_DISPATCH_CHAN_EVENT_RING) {
        hit_non_event = true;
        break;
      }
      auto it = st->groups.find(e.payload_handle);
      if (it == st->groups.end()) {
        consumed += 1U;
        continue;
      }
      const size_t glen = it->second.bytes.size();
      if (copied + glen > static_cast<size_t>(out_cap)) {
        if (copied == 0U) return NB_POLL_BUFFER_TOO_SMALL;
        break;
      }
      if (glen > 0U) {
        std::memcpy(out_buf + copied, it->second.bytes.data(), glen);
        copied += glen;
      }
      taken.push_back({it->second.window_id, e.payload_handle, it->second.ime_edit_seq});
      st->groups.erase(it);
      // Retire ONLY the barriers actually consumed by this legacy poll.
      if (e.barrier_serial != 0ULL) {
        st->outstanding_barriers.erase(e.barrier_serial);
        nb_recompute_barrier_locked(st);
      }
      consumed += 1U;
    }
    if (consumed > 0U) {
      st->ledger.erase(st->ledger.begin(), st->ledger.begin() + static_cast<std::ptrdiff_t>(consumed));
    }
  }
  for (const Taken &t : taken) {
    if (t.edit_seq != 0ULL) {
      nb_win_tsf_on_group_taken(app, t.window_id, t.handle, t.edit_seq);
    }
  }
  if (copied == 0U && hit_non_event) return NB_POLL_COMMAND_PENDING;
  return static_cast<int32_t>(copied);
}

int32_t nb_host_peek_dispatch(
    int64_t app_handle, int32_t wait_ms, NbDispatchEntry *out_entries, int32_t max_entries) {
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  if (app == nullptr || out_entries == nullptr || max_entries <= 0) return NB_POLL_ERROR;
  NbWinLedgerState *st = nb_ledger(app);
  {
    // Drop leading tombstones BEFORE pumping so tombstoned-only ledgers never block the OS pump.
    NbWinSrwWriteGuard g(&app->ledger_lock);
    nb_trim_dead_prefix_locked(st, true);
  }
  nb_win_window_pump(app, wait_ms);
  NbWinSrwReadGuard g(&app->ledger_lock);
  int32_t written = 0;
  for (size_t i = 0; i < st->ledger.size() && written < max_entries; i++) {
    if (!nb_entry_is_live_locked(st, st->ledger[i])) continue;
    out_entries[written++] = st->ledger[i];
  }
  return written;
}

void nb_host_consume_dispatch_entry(int64_t app_handle, uint32_t channel, uint64_t payload_handle) {
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  NbWinLedgerState *st = nb_ledger(app);
  if (st == nullptr) return;
  NbWinSrwWriteGuard g(&app->ledger_lock);
  if (payload_handle != 0ULL) {
    for (NbDispatchEntry &e : st->ledger) {
      if (e.channel == channel && e.payload_handle == payload_handle) {
        e.payload_handle = 0ULL;
        break;
      }
    }
  }
  nb_trim_dead_prefix_locked(st, false);
}

int32_t nb_host_poll_dispatch(
    int64_t app_handle, int32_t wait_ms, NbDispatchEntry *out_entries, int32_t max_entries) {
  const int32_t n = nb_host_peek_dispatch(app_handle, wait_ms, out_entries, max_entries);
  for (int32_t i = 0; i < n; i++) {
    nb_host_consume_dispatch_entry(app_handle, out_entries[i].channel, out_entries[i].payload_handle);
  }
  return n;
}

int32_t nb_host_take_event_group(
    int64_t app_handle,
    uint64_t group_handle,
    uint8_t *out_buf,
    int32_t out_cap,
    int32_t *out_required_bytes) {
  if (out_required_bytes != nullptr) *out_required_bytes = 0;
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  if (app == nullptr || out_buf == nullptr || out_cap < 0) return NB_POLL_ERROR;
  if (group_handle == 0ULL) return 0;
  NbWinLedgerState *st = nb_ledger(app);
  uint32_t window_id = 0U;
  uint64_t edit_seq = 0ULL;
  size_t len = 0U;
  {
    NbWinSrwWriteGuard g(&app->ledger_lock);
    auto it = st->groups.find(group_handle);
    if (it == st->groups.end()) return 0;
    len = it->second.bytes.size();
    if (len > static_cast<size_t>(INT32_MAX)) return NB_POLL_ERROR;
    if (out_required_bytes != nullptr) *out_required_bytes = static_cast<int32_t>(len);
    if (len > static_cast<size_t>(out_cap)) return NB_POLL_BUFFER_TOO_SMALL;
    if (len > 0U) std::memcpy(out_buf, it->second.bytes.data(), len);
    window_id = it->second.window_id;
    edit_seq = it->second.ime_edit_seq;
    st->groups.erase(it);
  }
  if (edit_seq != 0ULL) {
    nb_win_tsf_on_group_taken(app, window_id, group_handle, edit_seq);
  }
  return static_cast<int32_t>(len);
}

int32_t nb_host_take_host_command(
    int64_t app_handle,
    uint64_t cmd_handle,
    uint32_t *out_meta4,
    uint64_t *out_u64,
    float *out_xy2,
    uint8_t *out_str_buf,
    int32_t str_cap,
    int32_t *out_str_bytes) {
  if (out_str_bytes != nullptr) *out_str_bytes = 0;
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  if (app == nullptr || out_meta4 == nullptr || out_u64 == nullptr || out_xy2 == nullptr ||
      str_cap < 0) {
    return NB_POLL_ERROR;
  }
  if (cmd_handle == 0ULL) return 0;
  NbWinLedgerState *st = nb_ledger(app);
  NbWinSrwWriteGuard g(&app->ledger_lock);
  auto it = st->cmds.find(cmd_handle);
  if (it == st->cmds.end()) return 0;
  const NbWinHostCmd &c = it->second;
  const size_t n = c.packed_strings.size();
  if (n > static_cast<size_t>(INT32_MAX)) return NB_POLL_ERROR;
  if (out_str_bytes != nullptr) *out_str_bytes = static_cast<int32_t>(n);
  if (n > static_cast<size_t>(str_cap)) return NB_POLL_BUFFER_TOO_SMALL;
  if (n > 0U && out_str_buf != nullptr) std::memcpy(out_str_buf, c.packed_strings.data(), n);
  out_meta4[0] = c.kind;
  out_meta4[1] = c.window_id;
  out_meta4[2] = c.meta2;
  out_meta4[3] = c.meta3;
  out_u64[0] = c.payload_u64;
  out_xy2[0] = c.x;
  out_xy2[1] = c.y;
  st->cmds.erase(it);
  return 1;
}

void nb_host_ack_barrier(int64_t app_handle, uint64_t acked_serial) {
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  NbWinLedgerState *st = nb_ledger(app);
  if (st == nullptr || acked_serial == 0ULL) return;
  {
    NbWinSrwWriteGuard g(&app->ledger_lock);
    if (!st->outstanding_barriers.empty()) {
      for (auto it = st->outstanding_barriers.begin(); it != st->outstanding_barriers.end();) {
        if (it->first <= acked_serial) {
          it = st->outstanding_barriers.erase(it);
        } else {
          ++it;
        }
      }
      nb_recompute_barrier_locked(st);
    } else if (st->barrier_pending_serial != 0ULL && acked_serial >= st->barrier_pending_serial) {
      st->barrier_pending_serial = 0ULL;
      st->barrier_window_id = 0U;
    }
  }
  nb_win_ledger_wake_ui(app);
}

void nb_host_retire_barrier(int64_t app_handle, uint64_t exact_serial) {
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  NbWinLedgerState *st = nb_ledger(app);
  if (st == nullptr || exact_serial == 0ULL) return;
  {
    NbWinSrwWriteGuard g(&app->ledger_lock);
    nb_retire_barrier_locked(st, exact_serial);
  }
  nb_win_ledger_wake_ui(app);
}

int32_t nb_host_ime_spill_info(int64_t app_handle, uint64_t spill_id, int32_t *out_meta7) {
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  NbWinLedgerState *st = nb_ledger(app);
  if (st == nullptr || spill_id == 0ULL || out_meta7 == nullptr) return 0;
  NbWinSrwReadGuard g(&app->ledger_lock);
  auto it = st->spills.find(spill_id);
  if (it == st->spills.end()) return 0;
  const NbWinImeSpill &p = it->second;
  const size_t ulen = p.utf16.size();
  const size_t cl = p.clauses3.size() / 3U;
  if (ulen > 0x3FFFFFFFU || cl > 0x1FFFFFFFU) return 0;
  out_meta7[0] = p.kind;
  out_meta7[1] = p.repl_start;
  out_meta7[2] = p.repl_len;
  out_meta7[3] = p.sel_start;
  out_meta7[4] = p.sel_len;
  out_meta7[5] = static_cast<int32_t>(ulen);
  out_meta7[6] = static_cast<int32_t>(cl);
  return 1;
}

int32_t nb_host_ime_spill_take(
    int64_t app_handle,
    uint64_t spill_id,
    uint16_t *out_utf16,
    int32_t utf16_cap,
    uint32_t *out_clauses3,
    int32_t clause_cap) {
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  NbWinLedgerState *st = nb_ledger(app);
  if (st == nullptr || spill_id == 0ULL || utf16_cap < 0 || clause_cap < 0) return 0;
  NbWinSrwWriteGuard g(&app->ledger_lock);
  auto it = st->spills.find(spill_id);
  if (it == st->spills.end()) return 0;
  const NbWinImeSpill &p = it->second;
  const size_t ulen = p.utf16.size();
  const size_t cl = p.clauses3.size() / 3U;
  if (ulen > static_cast<size_t>(utf16_cap) || cl > static_cast<size_t>(clause_cap)) return 0;
  if (ulen > 0U) {
    if (out_utf16 == nullptr) return 0;
    std::memcpy(out_utf16, p.utf16.data(), ulen * sizeof(uint16_t));
  }
  if (cl > 0U) {
    if (out_clauses3 == nullptr) return 0;
    std::memcpy(out_clauses3, p.clauses3.data(), cl * 3U * sizeof(uint32_t));
  }
  st->spills.erase(it);
  return 1;
}

int32_t nb_host_take_ax_action(
    int64_t app_handle,
    uint64_t action_handle,
    uint32_t *out_meta3,
    uint64_t *out_packed_id,
    uint8_t *out_utf8_buf,
    int32_t utf8_cap,
    int32_t *out_utf8_bytes) {
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  NbWinLedgerState *st = nb_ledger(app);
  if (st == nullptr || action_handle == 0ULL || out_meta3 == nullptr ||
      out_packed_id == nullptr || out_utf8_bytes == nullptr) {
    return NB_POLL_ERROR;
  }
  NbWinSrwWriteGuard g(&app->ledger_lock);
  auto it = st->ax_actions.find(action_handle);
  if (it == st->ax_actions.end()) {
    *out_utf8_bytes = 0;
    return 0;
  }
  const NbWinAxActionRec &rec = it->second;
  const size_t n = rec.utf8.size();
  if (n > static_cast<size_t>(INT32_MAX)) return NB_POLL_ERROR;
  *out_utf8_bytes = static_cast<int32_t>(n);
  if (static_cast<int64_t>(n) > static_cast<int64_t>(utf8_cap)) {
    // Non-destructive so MoonBit can grow its buffer and retry.
    return NB_POLL_BUFFER_TOO_SMALL;
  }
  out_meta3[0] = rec.kind;
  out_meta3[1] = rec.window_id;
  out_meta3[2] = rec.ax_rev;
  *out_packed_id = rec.packed_id;
  if (n > 0U && out_utf8_buf != nullptr) std::memcpy(out_utf8_buf, rec.utf8.data(), n);
  st->ax_actions.erase(it);
  return 1;
}

// NB Virtual Key Table v1 (`platform/common/nb_wire.h`): frozen macOS kVK numbering.
// Unmapped keys return 0x80000000 | vk (never 0, which is kVK_ANSI_A).
uint32_t nb_win_translate_vk(uint32_t vk, uint32_t extended_flag) {
  static const uint8_t kLetters[26] = {
      0x00U, 0x0BU, 0x08U, 0x02U, 0x0EU, 0x03U, 0x05U, 0x04U, 0x22U, 0x26U, 0x28U, 0x25U, 0x2EU,
      0x2DU, 0x1FU, 0x23U, 0x0CU, 0x0FU, 0x01U, 0x11U, 0x20U, 0x09U, 0x0DU, 0x07U, 0x10U, 0x06U,
  };
  static const uint8_t kDigits[10] = {
      0x1DU, 0x12U, 0x13U, 0x14U, 0x15U, 0x17U, 0x16U, 0x1AU, 0x1CU, 0x19U,
  };
  static const uint8_t kNumpad[10] = {
      0x52U, 0x53U, 0x54U, 0x55U, 0x56U, 0x57U, 0x58U, 0x59U, 0x5BU, 0x5CU,
  };
  if (vk >= 'A' && vk <= 'Z') return kLetters[vk - 'A'];
  if (vk >= '0' && vk <= '9') return kDigits[vk - '0'];
  if (vk >= VK_NUMPAD0 && vk <= VK_NUMPAD9) return kNumpad[vk - VK_NUMPAD0];
  switch (vk) {
    case VK_RETURN: return (extended_flag != 0U) ? NB_VK_KEYPAD_ENTER : NB_VK_RETURN;
    case VK_TAB: return NB_VK_TAB;
    case VK_SPACE: return NB_VK_SPACE;
    case VK_BACK: return NB_VK_BACKSPACE;
    case VK_ESCAPE: return NB_VK_ESCAPE;
    case VK_DELETE: return NB_VK_FORWARD_DELETE;
    case VK_INSERT: return 0x72U;  // kVK_Help (Insert position on PC keyboards)
    case VK_HOME: return NB_VK_HOME;
    case VK_END: return NB_VK_END;
    case VK_PRIOR: return NB_VK_PAGE_UP;
    case VK_NEXT: return NB_VK_PAGE_DOWN;
    case VK_LEFT: return NB_VK_LEFT;
    case VK_RIGHT: return NB_VK_RIGHT;
    case VK_UP: return NB_VK_UP;
    case VK_DOWN: return NB_VK_DOWN;
    case VK_F1: return NB_VK_F1;
    case VK_F2: return NB_VK_F2;
    case VK_F3: return NB_VK_F3;
    case VK_F4: return NB_VK_F4;
    case VK_F5: return NB_VK_F5;
    case VK_F6: return NB_VK_F6;
    case VK_F7: return NB_VK_F7;
    case VK_F8: return NB_VK_F8;
    case VK_F9: return NB_VK_F9;
    case VK_F10: return NB_VK_F10;
    case VK_F11: return NB_VK_F11;
    case VK_F12: return NB_VK_F12;
    case VK_OEM_PLUS: return 0x18U;
    case VK_OEM_MINUS: return 0x1BU;
    case VK_OEM_4: return 0x21U;
    case VK_OEM_6: return 0x1EU;
    case VK_OEM_5: return 0x2AU;
    case VK_OEM_1: return 0x29U;
    case VK_OEM_7: return 0x27U;
    case VK_OEM_COMMA: return 0x2BU;
    case VK_OEM_PERIOD: return 0x2FU;
    case VK_OEM_2: return 0x2CU;
    case VK_OEM_3: return 0x32U;
    case VK_DECIMAL: return 0x41U;
    case VK_MULTIPLY: return 0x43U;
    case VK_ADD: return 0x45U;
    case VK_DIVIDE: return 0x4BU;
    case VK_SUBTRACT: return 0x4EU;
    case VK_LWIN: return 0x37U;
    case VK_RWIN: return 0x36U;
    case VK_SHIFT:
    case VK_LSHIFT: return 0x38U;
    case VK_RSHIFT: return 0x3CU;
    case VK_CONTROL:
    case VK_LCONTROL: return (extended_flag != 0U) ? 0x3EU : 0x3BU;
    case VK_RCONTROL: return 0x3EU;
    case VK_MENU:
    case VK_LMENU: return (extended_flag != 0U) ? 0x3DU : 0x3AU;
    case VK_RMENU: return 0x3DU;
    case VK_CAPITAL: return 0x39U;
    default: return 0x80000000U | (vk & 0xFFFFU);
  }
}

int32_t nb_win_test_enqueue_key(
    int64_t app_handle,
    uint32_t window_id,
    uint32_t vk,
    uint32_t extended_flag,
    uint32_t mods,
    int32_t phase,
    const uint16_t *text_utf16,
    int32_t text_len) {
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  if (app == nullptr || window_id == 0U || phase < 0 || phase > 2 || text_len < 0) return 0;
  return nb_win_window_inject_key(app, window_id, vk, extended_flag, mods, phase, text_utf16, text_len);
}

uint64_t nb_win_test_enqueue_focus_barrier(
    int64_t app_handle, uint32_t from_window_id, uint32_t to_window_id) {
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  if (app == nullptr || to_window_id == 0U) return 0ULL;
  if (from_window_id != 0U && from_window_id != to_window_id) {
    (void)nb_win_ledger_push_signal(app, from_window_id, 5U, 0U, 0.0f, 0.0f, false);
  }
  return nb_win_ledger_begin_focus_barrier(app, to_window_id);
}

int32_t nb_win_test_idle_pump_count(int64_t app_handle) {
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  if (app == nullptr) return 0;
  return app->idle_pump_ticks.load();
}

}  // extern "C"
