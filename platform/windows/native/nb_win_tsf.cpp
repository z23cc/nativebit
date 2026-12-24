// Windows x64 host (Lane B): per-window UTF-16 IME mirror + edit_seq fencing, minimal TSF
// ITextStoreACP (RequestLock touches ONLY the mirror; wire records are emitted after the lock,
// never re-entering MoonBit), mutually-exclusive IMM32 fallback, and Accepted-only caret
// geometry (staged -> committed on nb_win_tsf_on_frame_accepted).

#ifndef _CRT_SECURE_NO_WARNINGS
#define _CRT_SECURE_NO_WARNINGS
#endif
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif

#include "nb_win_internal.h"

#include <imm.h>
#include <msctf.h>
#include <olectl.h>
#include <textstor.h>

#ifndef TF_CLIENTID_NULL
#define TF_CLIENTID_NULL 0
#endif

#include <cmath>
#include <cstring>
#include <utility>

// ---------------------------------------------------------------------------
// Lane B private cross-TU hooks.
// ---------------------------------------------------------------------------
uint64_t nb_win_ledger_push_key_record(
    NbWinAppContext *app, uint32_t win_id, uint32_t keycode, uint16_t modifiers, uint8_t key_phase,
    uint8_t key_flags, uint32_t ime_session_id, uint64_t ime_edit_seq, const uint16_t *unmod_chars,
    size_t unmod_len, const std::vector<std::vector<uint8_t>> &interps);
uint64_t nb_win_ledger_store_ime_spill_ex(
    NbWinAppContext *app, int32_t kind, uint32_t window_id, uint32_t ime_session_id,
    int32_t repl_start, int32_t repl_len, int32_t sel_start, int32_t sel_len, const uint16_t *utf16,
    int32_t utf16_len, const uint32_t *clauses3, int32_t clause_count);
void nb_win_ledger_purge_window(NbWinAppContext *app, uint32_t window_id, uint32_t new_session_id);
NbWinWindowContext *nb_win_window_find(NbWinAppContext *app, uint32_t window_id);

namespace {

// CLSID_TF_ThreadMgr {529A9E6B-6587-4F23-AB9E-9C7D683E3C50} (kept local: no msctf.lib needed).
const CLSID kClsidTfThreadMgr = {
    0x529a9e6b, 0x6587, 0x4f23, {0xab, 0x9e, 0x9c, 0x7d, 0x68, 0x3e, 0x3c, 0x50}};

constexpr uint8_t kFlagComposingBefore = 1U;
constexpr uint8_t kFlagSyntheticImeOnly = 2U;
constexpr TsViewCookie kViewCookie = 1;

struct NbCaretGeo {
  bool valid = false;
  uint32_t session = 0U;
  int32_t caret = -1;
  float x = 0.0f;
  float y = 0.0f;
  float w = 1.5f;
  float h = 16.0f;
  uint64_t edit_seq = 0ULL;
};

struct NbMirror {
  std::vector<uint16_t> text;
  int32_t sel_start = 0;
  int32_t sel_len = 0;
  int32_t marked_start = -1;  // -1 == no marked text
  int32_t marked_len = 0;
};

class NbTextStore;

enum class NbImeMode { None, Tsf, Imm };

}  // namespace

struct NbWinTsfState {
  SRWLOCK lock = SRWLOCK_INIT;  // leaf lock: never held across TSF / ledger / MoonBit calls
  NbWinWindowContext *win = nullptr;
  bool ime_active = false;
  uint32_t session = 0U;
  NbMirror mirror;    // what TSF / IMM observe
  NbMirror baseline;  // what MoonBit has been told (via sync_ime_model or emitted records)
  uint64_t host_edit_seq = 0ULL;
  uint64_t drained_edit_seq = 0ULL;
  std::vector<std::pair<uint64_t, uint64_t>> pending_edits;  // (group handle, edit_seq)
  bool discarding = false;

  NbCaretGeo staged;
  NbCaretGeo committed;
  bool last_submit_accepted = false;
  bool accepted_valid = false;
  int32_t accepted_origin_x = 0;
  int32_t accepted_origin_y = 0;
  float accepted_scale = 1.0f;
  std::vector<NbPopupMap> planes;

  NbImeMode mode = NbImeMode::None;
  bool focused = false;
  bool associated = false;
  NbTextStore *store = nullptr;
  ITfDocumentMgr *doc = nullptr;
  ITfContext *ctx = nullptr;
  TfEditCookie ec = 0;
};

namespace {

thread_local ITfThreadMgr *t_thread_mgr = nullptr;
thread_local TfClientId t_client_id = TF_CLIENTID_NULL;
thread_local int32_t t_thread_mgr_refs = 0;
thread_local bool t_com_inited = false;

bool nb_is_high(uint16_t c) { return c >= 0xD800U && c <= 0xDBFFU; }
bool nb_is_low(uint16_t c) { return c >= 0xDC00U && c <= 0xDFFFU; }

int32_t nb_len(const NbMirror &m) { return static_cast<int32_t>(m.text.size()); }

void nb_align(const std::vector<uint16_t> &s, int32_t *start, int32_t *end) {
  const int32_t len = static_cast<int32_t>(s.size());
  if (*start < 0) *start = 0;
  if (*start > len) *start = len;
  if (*end > len) *end = len;
  if (*end < *start) *end = *start;
  const size_t st = static_cast<size_t>(*start);
  const size_t en = static_cast<size_t>(*end);
  if (*start > 0 && *start < len && nb_is_low(s[st]) && nb_is_high(s[st - 1U])) *start -= 1;
  if (*end > 0 && *end < len && nb_is_low(s[en]) && nb_is_high(s[en - 1U])) *end += 1;
}

// Replacement target used for `repl_start == -1`: marked range, else selection.
void nb_target(const NbMirror &m, int32_t *start, int32_t *end) {
  if (m.marked_start >= 0) {
    *start = m.marked_start;
    *end = m.marked_start + m.marked_len;
  } else {
    *start = m.sel_start;
    *end = m.sel_start + m.sel_len;
  }
  nb_align(m.text, start, end);
}

void nb_replace(NbMirror &m, int32_t start, int32_t end, const uint16_t *s, size_t n) {
  m.text.erase(m.text.begin() + start, m.text.begin() + end);
  if (n > 0U) m.text.insert(m.text.begin() + start, s, s + n);
}

void nb_put_u16(std::vector<uint8_t> &b, uint32_t v) {
  b.push_back(static_cast<uint8_t>(v & 0xFFU));
  b.push_back(static_cast<uint8_t>((v >> 8) & 0xFFU));
}

void nb_put_u32(std::vector<uint8_t> &b, uint32_t v) {
  nb_put_u16(b, v & 0xFFFFU);
  nb_put_u16(b, (v >> 16) & 0xFFFFU);
}

void nb_put_utf16_padded(std::vector<uint8_t> &b, const uint16_t *s, size_t n) {
  for (size_t i = 0; i < n; i++) nb_put_u16(b, s[i]);
  if ((n & 1U) != 0U) nb_put_u16(b, 0U);
}

std::vector<uint8_t> nb_interp_selector(uint32_t code) {
  std::vector<uint8_t> b;
  nb_put_u16(b, 1U);
  nb_put_u16(b, 8U);
  nb_put_u32(b, code);
  return b;
}

std::vector<uint8_t> nb_interp_unmark() {
  std::vector<uint8_t> b;
  nb_put_u16(b, 3U);
  nb_put_u16(b, 4U);
  return b;
}

std::vector<uint8_t> nb_interp_spill_ref(uint64_t sid) {
  std::vector<uint8_t> b;
  nb_put_u16(b, 4U);
  nb_put_u16(b, 12U);
  nb_put_u32(b, static_cast<uint32_t>(sid & 0xFFFFFFFFULL));
  nb_put_u32(b, static_cast<uint32_t>(sid >> 32));
  return b;
}

std::vector<uint8_t> nb_interp_insert(
    NbWinWindowContext *win, uint32_t session, int32_t repl_start, int32_t repl_len,
    const uint16_t *s, size_t n) {
  const size_t padded = ((n * 2U) + 3U) & ~static_cast<size_t>(3U);
  if (n > 28000U || 16U + padded > 56000U) {
    const uint64_t sid = nb_win_ledger_store_ime_spill_ex(
        win->app, 0, win->window_id, session, repl_start, repl_len, 0, 0, s,
        static_cast<int32_t>(n), nullptr, 0);
    return nb_interp_spill_ref(sid);
  }
  std::vector<uint8_t> b;
  nb_put_u16(b, 0U);
  nb_put_u16(b, static_cast<uint32_t>(16U + padded));
  nb_put_u32(b, static_cast<uint32_t>(repl_start));
  nb_put_u32(b, static_cast<uint32_t>(repl_len));
  nb_put_u16(b, static_cast<uint32_t>(n));
  nb_put_u16(b, 0U);
  nb_put_utf16_padded(b, s, n);
  return b;
}

std::vector<uint8_t> nb_interp_set_marked(
    NbWinWindowContext *win, uint32_t session, int32_t repl_start, int32_t repl_len,
    int32_t sel_start, int32_t sel_len, const uint16_t *s, size_t n) {
  const size_t padded = ((n * 2U) + 3U) & ~static_cast<size_t>(3U);
  // One clause covering the whole composition (style 0 = default underline).
  const uint32_t clause[3] = {0U, static_cast<uint32_t>(n), 0U};
  const uint32_t clause_count = (n > 0U) ? 1U : 0U;
  if (n > 28000U || 24U + padded + 12U > 56000U) {
    const uint64_t sid = nb_win_ledger_store_ime_spill_ex(
        win->app, 2, win->window_id, session, repl_start, repl_len, sel_start, sel_len, s,
        static_cast<int32_t>(n), clause, static_cast<int32_t>(clause_count));
    return nb_interp_spill_ref(sid);
  }
  std::vector<uint8_t> b;
  nb_put_u16(b, 2U);
  nb_put_u16(b, static_cast<uint32_t>(24U + padded + clause_count * 12U));
  nb_put_u32(b, static_cast<uint32_t>(repl_start));
  nb_put_u32(b, static_cast<uint32_t>(repl_len));
  nb_put_u32(b, static_cast<uint32_t>(sel_start));
  nb_put_u32(b, static_cast<uint32_t>(sel_len));
  nb_put_u16(b, static_cast<uint32_t>(n));
  nb_put_u16(b, clause_count);
  nb_put_utf16_padded(b, s, n);
  if (clause_count > 0U) {
    nb_put_u32(b, clause[0]);
    nb_put_u32(b, clause[1]);
    nb_put_u32(b, clause[2]);
  }
  return b;
}

struct NbEmit {
  bool push = false;
  uint32_t keycode = NB_KEY_CODE_SYNTHETIC_IME;
  uint16_t mods = 0U;
  uint8_t phase = 0U;
  uint8_t flags = 0U;
  uint32_t session = 0U;
  uint64_t edit_seq = 0ULL;
  std::vector<uint16_t> unmod;
  std::vector<std::vector<uint8_t>> interps;
};

void nb_emit(NbWinTsfState *st, NbEmit &e) {
  if (!e.push || st == nullptr || st->win == nullptr) return;
  const uint64_t gh = nb_win_ledger_push_key_record(
      st->win->app, st->win->window_id, e.keycode, e.mods, e.phase, e.flags, e.session, e.edit_seq,
      e.unmod.data(), e.unmod.size(), e.interps);
  if (gh != 0ULL && e.edit_seq != 0ULL) {
    NbWinSrwWriteGuard g(&st->lock);
    st->pending_edits.emplace_back(gh, e.edit_seq);
  }
}

// Diff `baseline` (MoonBit view) against `mirror` (TSF/IMM view) and build the synthetic IME
// record that moves MoonBit to the mirror. Caller holds st->lock exclusively.
void nb_reconcile_locked(NbWinTsfState *st, NbEmit &out) {
  NbMirror &b = st->baseline;
  const NbMirror &m = st->mirror;
  if (st->discarding || !st->ime_active || st->session == 0U) {
    b = m;
    return;
  }
  const bool was_marked = (b.marked_start >= 0);
  const bool is_marked = (m.marked_start >= 0);
  const int32_t old_len = nb_len(b);
  const int32_t new_len = nb_len(m);
  const NbSharedEnds ends = nb_win_shared_ends(b.text, m.text);
  const int32_t p = ends.head;
  const int32_t s = ends.tail;
  const bool text_diff = (p != old_len || p != new_len);
  const int32_t delta = new_len - old_len;
  std::vector<std::vector<uint8_t>> interps;
  const uint16_t *nt = m.text.data();
  if (is_marked) {
    const int32_t ms = m.marked_start;
    const int32_t me = m.marked_start + m.marked_len;
    const int32_t rel_s = (m.sel_start >= ms && m.sel_start <= me) ? (m.sel_start - ms) : (me - ms);
    int32_t rel_l = m.sel_len;
    if (rel_s + rel_l > me - ms) rel_l = (me - ms) - rel_s;
    if (rel_l < 0) rel_l = 0;
    if (!text_diff || (ms <= p && new_len - s <= me)) {
      // Diff fully inside the new composition: a single SetMarkedText over the old extent.
      const int32_t old_end = me - delta;
      int32_t rs = ms;
      int32_t re = old_end;
      if (was_marked && !text_diff) {
        rs = b.marked_start;
        re = b.marked_start + b.marked_len;
      }
      if (rs < 0 || re < rs || re > old_len) {
        rs = ms;
        re = (old_end >= ms && old_end <= old_len) ? old_end : ms;
      }
      if (text_diff || !was_marked || b.marked_start != ms || b.marked_len != m.marked_len ||
          b.sel_start != m.sel_start || b.sel_len != m.sel_len) {
        interps.push_back(nb_interp_set_marked(
            st->win, st->session, rs, re - rs, rel_s, rel_l, nt + ms, static_cast<size_t>(me - ms)));
      }
    } else {
      interps.push_back(nb_interp_insert(
          st->win, st->session, p, old_len - s - p, nt + p, static_cast<size_t>(new_len - s - p)));
      interps.push_back(nb_interp_set_marked(
          st->win, st->session, ms, me - ms, rel_s, rel_l, nt + ms, static_cast<size_t>(me - ms)));
    }
  } else if (text_diff) {
    if (was_marked && b.marked_start <= p && old_len - s <= b.marked_start + b.marked_len) {
      // Commit of the composition: replace the old marked extent with the final text.
      const int32_t ms = b.marked_start;
      const int32_t me_new = b.marked_start + b.marked_len + delta;
      interps.push_back(nb_interp_insert(
          st->win, st->session, ms, b.marked_len, nt + ms, static_cast<size_t>(me_new - ms)));
    } else {
      interps.push_back(nb_interp_insert(
          st->win, st->session, p, old_len - s - p, nt + p, static_cast<size_t>(new_len - s - p)));
      if (was_marked) interps.push_back(nb_interp_unmark());
    }
  } else if (was_marked) {
    interps.push_back(nb_interp_unmark());
  }
  const bool composing_before = was_marked;
  b = m;
  if (interps.empty()) return;
  st->host_edit_seq += 1ULL;
  out.push = true;
  out.flags = static_cast<uint8_t>(kFlagSyntheticImeOnly | (composing_before ? kFlagComposingBefore : 0U));
  out.session = st->session;
  out.edit_seq = st->host_edit_seq;
  out.interps = std::move(interps);
}


// ---------------------------------------------------------------------------
// Minimal ITextStoreACP. Every method reads/writes ONLY the mirror under st->lock; wire records
// are produced in nb_tsf_after_lock() once TSF releases its document lock.
// ---------------------------------------------------------------------------
class NbTextStore final : public ITextStoreACP, public ITfContextOwnerCompositionSink {
 public:
  explicit NbTextStore(NbWinTsfState *st) : st_(st) {}

  void Detach() { st_ = nullptr; }
  DWORD lock_flags() const { return lock_; }
  ITfCompositionView *composition() const { return comp_; }

  // IUnknown
  STDMETHODIMP QueryInterface(REFIID riid, void **ppv) override {
    if (ppv == nullptr) return E_INVALIDARG;
    *ppv = nullptr;
    if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, __uuidof(ITextStoreACP))) {
      *ppv = static_cast<ITextStoreACP *>(this);
    } else if (IsEqualIID(riid, __uuidof(ITfContextOwnerCompositionSink))) {
      *ppv = static_cast<ITfContextOwnerCompositionSink *>(this);
    } else {
      return E_NOINTERFACE;
    }
    AddRef();
    return S_OK;
  }
  STDMETHODIMP_(ULONG) AddRef() override { return static_cast<ULONG>(++refs_); }
  STDMETHODIMP_(ULONG) Release() override {
    const long r = --refs_;
    if (r == 0) delete this;
    return static_cast<ULONG>(r);
  }

  // ITextStoreACP
  STDMETHODIMP AdviseSink(REFIID riid, IUnknown *punk, DWORD dwMask) override {
    if (!IsEqualIID(riid, __uuidof(ITextStoreACPSink)) || punk == nullptr) return E_INVALIDARG;
    if (sink_ != nullptr) {
      IUnknown *a = nullptr;
      IUnknown *b = nullptr;
      punk->QueryInterface(IID_IUnknown, reinterpret_cast<void **>(&a));
      sink_->QueryInterface(IID_IUnknown, reinterpret_cast<void **>(&b));
      const bool same = (a == b);
      if (a != nullptr) a->Release();
      if (b != nullptr) b->Release();
      if (!same) return CONNECT_E_ADVISELIMIT;
      sink_mask_ = dwMask;
      return S_OK;
    }
    if (FAILED(punk->QueryInterface(__uuidof(ITextStoreACPSink), reinterpret_cast<void **>(&sink_)))) {
      return E_UNEXPECTED;
    }
    sink_mask_ = dwMask;
    return S_OK;
  }
  STDMETHODIMP UnadviseSink(IUnknown *punk) override {
    (void)punk;
    if (sink_ == nullptr) return CONNECT_E_NOCONNECTION;
    sink_->Release();
    sink_ = nullptr;
    sink_mask_ = 0U;
    return S_OK;
  }
  STDMETHODIMP RequestLock(DWORD dwLockFlags, HRESULT *phrSession) override;
  STDMETHODIMP GetStatus(TS_STATUS *pdcs) override {
    if (pdcs == nullptr) return E_INVALIDARG;
    pdcs->dwDynamicFlags = 0U;
    pdcs->dwStaticFlags = TS_SS_NOHIDDENTEXT;
    return S_OK;
  }
  STDMETHODIMP QueryInsert(
      LONG acpTestStart, LONG acpTestEnd, ULONG cch, LONG *pacpResultStart,
      LONG *pacpResultEnd) override {
    (void)cch;
    if (pacpResultStart == nullptr || pacpResultEnd == nullptr || st_ == nullptr) return E_INVALIDARG;
    NbWinSrwReadGuard g(&st_->lock);
    const LONG len = static_cast<LONG>(st_->mirror.text.size());
    if (acpTestStart < 0 || acpTestStart > acpTestEnd || acpTestEnd > len) return E_INVALIDARG;
    *pacpResultStart = acpTestStart;
    *pacpResultEnd = acpTestEnd;
    return S_OK;
  }
  STDMETHODIMP GetSelection(
      ULONG ulIndex, ULONG ulCount, TS_SELECTION_ACP *pSelection, ULONG *pcFetched) override {
    if (pSelection == nullptr || pcFetched == nullptr) return E_INVALIDARG;
    *pcFetched = 0U;
    if ((lock_ & TS_LF_READ) == 0U) return TS_E_NOLOCK;
    if (st_ == nullptr) return E_UNEXPECTED;
    if (ulCount == 0U) return S_OK;
    if (ulIndex != 0U && ulIndex != static_cast<ULONG>(TS_DEFAULT_SELECTION)) return TS_E_NOSELECTION;
    NbWinSrwReadGuard g(&st_->lock);
    pSelection[0].acpStart = st_->mirror.sel_start;
    pSelection[0].acpEnd = st_->mirror.sel_start + st_->mirror.sel_len;
    pSelection[0].style.ase = TS_AE_END;
    pSelection[0].style.fInterimChar = FALSE;
    *pcFetched = 1U;
    return S_OK;
  }
  STDMETHODIMP SetSelection(ULONG ulCount, const TS_SELECTION_ACP *pSelection) override {
    if ((lock_ & TS_LF_READWRITE) != TS_LF_READWRITE) return TS_E_NOLOCK;
    if (pSelection == nullptr || ulCount == 0U || st_ == nullptr) return E_INVALIDARG;
    NbWinSrwWriteGuard g(&st_->lock);
    int32_t a = pSelection[0].acpStart;
    int32_t b = pSelection[0].acpEnd;
    if (a < 0 || b < a || b > nb_len(st_->mirror)) return TS_E_INVALIDPOS;
    nb_align(st_->mirror.text, &a, &b);
    st_->mirror.sel_start = a;
    st_->mirror.sel_len = b - a;
    return S_OK;
  }
  STDMETHODIMP GetText(
      LONG acpStart, LONG acpEnd, WCHAR *pchPlain, ULONG cchPlainReq, ULONG *pcchPlainRet,
      TS_RUNINFO *prgRunInfo, ULONG cRunInfoReq, ULONG *pcRunInfoRet, LONG *pacpNext) override {
    if ((lock_ & TS_LF_READ) == 0U) return TS_E_NOLOCK;
    if (pcchPlainRet == nullptr || pcRunInfoRet == nullptr || pacpNext == nullptr || st_ == nullptr) {
      return E_INVALIDARG;
    }
    NbWinSrwReadGuard g(&st_->lock);
    const LONG len = static_cast<LONG>(st_->mirror.text.size());
    if (acpStart < 0 || acpStart > len) return TS_E_INVALIDPOS;
    LONG end = (acpEnd < 0 || acpEnd > len) ? len : acpEnd;
    if (end < acpStart) return TS_E_INVALIDPOS;
    ULONG n = static_cast<ULONG>(end - acpStart);
    if (pchPlain == nullptr || cchPlainReq == 0U) {
      n = (cRunInfoReq > 0U && prgRunInfo != nullptr) ? n : 0U;
    } else if (n > cchPlainReq) {
      n = cchPlainReq;
    }
    if (pchPlain != nullptr && cchPlainReq > 0U && n > 0U) {
      std::memcpy(pchPlain, st_->mirror.text.data() + acpStart, n * sizeof(WCHAR));
    }
    *pcchPlainRet = (pchPlain != nullptr && cchPlainReq > 0U) ? n : 0U;
    *pcRunInfoRet = 0U;
    if (prgRunInfo != nullptr && cRunInfoReq > 0U && n > 0U) {
      prgRunInfo[0].uCount = n;
      prgRunInfo[0].type = TS_RT_PLAIN;
      *pcRunInfoRet = 1U;
    }
    *pacpNext = acpStart + static_cast<LONG>(n);
    return S_OK;
  }
  STDMETHODIMP SetText(
      DWORD dwFlags, LONG acpStart, LONG acpEnd, const WCHAR *pchText, ULONG cch,
      TS_TEXTCHANGE *pChange) override {
    (void)dwFlags;
    if ((lock_ & TS_LF_READWRITE) != TS_LF_READWRITE) return TS_E_NOLOCK;
    if (st_ == nullptr || (cch > 0U && pchText == nullptr)) return E_INVALIDARG;
    NbWinSrwWriteGuard g(&st_->lock);
    NbMirror &m = st_->mirror;
    int32_t a = acpStart;
    int32_t b = acpEnd;
    if (a < 0 || b < a || b > nb_len(m)) return TS_E_INVALIDPOS;
    nb_replace(m, a, b, reinterpret_cast<const uint16_t *>(pchText), cch);
    m.sel_start = a + static_cast<int32_t>(cch);
    m.sel_len = 0;
    if (pChange != nullptr) {
      pChange->acpStart = a;
      pChange->acpOldEnd = b;
      pChange->acpNewEnd = a + static_cast<LONG>(cch);
    }
    edited_ = true;
    return S_OK;
  }
  STDMETHODIMP GetFormattedText(LONG, LONG, IDataObject **) override { return E_NOTIMPL; }
  STDMETHODIMP GetEmbedded(LONG, REFGUID, REFIID, IUnknown **) override { return E_NOTIMPL; }
  STDMETHODIMP QueryInsertEmbedded(const GUID *, const FORMATETC *, BOOL *pfInsertable) override {
    if (pfInsertable != nullptr) *pfInsertable = FALSE;
    return S_OK;
  }
  STDMETHODIMP InsertEmbedded(DWORD, LONG, LONG, IDataObject *, TS_TEXTCHANGE *) override {
    return E_NOTIMPL;
  }
  STDMETHODIMP InsertTextAtSelection(
      DWORD dwFlags, const WCHAR *pchText, ULONG cch, LONG *pacpStart, LONG *pacpEnd,
      TS_TEXTCHANGE *pChange) override {
    if (st_ == nullptr || (cch > 0U && pchText == nullptr)) return E_INVALIDARG;
    if ((dwFlags & TS_IAS_QUERYONLY) != 0U) {
      if ((lock_ & TS_LF_READ) == 0U) return TS_E_NOLOCK;
      NbWinSrwReadGuard g(&st_->lock);
      if (pacpStart != nullptr) *pacpStart = st_->mirror.sel_start;
      if (pacpEnd != nullptr) *pacpEnd = st_->mirror.sel_start + st_->mirror.sel_len;
      return S_OK;
    }
    if ((lock_ & TS_LF_READWRITE) != TS_LF_READWRITE) return TS_E_NOLOCK;
    NbWinSrwWriteGuard g(&st_->lock);
    NbMirror &m = st_->mirror;
    int32_t a = m.sel_start;
    int32_t b = m.sel_start + m.sel_len;
    nb_align(m.text, &a, &b);
    nb_replace(m, a, b, reinterpret_cast<const uint16_t *>(pchText), cch);
    const LONG new_end = a + static_cast<LONG>(cch);
    m.sel_start = static_cast<int32_t>(new_end);
    m.sel_len = 0;
    if ((dwFlags & TS_IAS_NOQUERY) == 0U) {
      if (pacpStart != nullptr) *pacpStart = a;
      if (pacpEnd != nullptr) *pacpEnd = new_end;
    }
    if (pChange != nullptr) {
      pChange->acpStart = a;
      pChange->acpOldEnd = b;
      pChange->acpNewEnd = new_end;
    }
    edited_ = true;
    return S_OK;
  }
  STDMETHODIMP InsertEmbeddedAtSelection(DWORD, IDataObject *, LONG *, LONG *, TS_TEXTCHANGE *) override {
    return E_NOTIMPL;
  }
  STDMETHODIMP RequestSupportedAttrs(DWORD, ULONG, const TS_ATTRID *) override { return S_OK; }
  STDMETHODIMP RequestAttrsAtPosition(LONG, ULONG, const TS_ATTRID *, DWORD) override { return S_OK; }
  STDMETHODIMP RequestAttrsTransitioningAtPosition(LONG, ULONG, const TS_ATTRID *, DWORD) override {
    return S_OK;
  }
  STDMETHODIMP FindNextAttrTransition(
      LONG, LONG acpHalt, ULONG, const TS_ATTRID *, DWORD, LONG *pacpNext, BOOL *pfFound,
      LONG *plFoundOffset) override {
    if (pacpNext != nullptr) *pacpNext = acpHalt;
    if (pfFound != nullptr) *pfFound = FALSE;
    if (plFoundOffset != nullptr) *plFoundOffset = 0;
    return S_OK;
  }
  STDMETHODIMP RetrieveRequestedAttrs(ULONG, TS_ATTRVAL *, ULONG *pcFetched) override {
    if (pcFetched != nullptr) *pcFetched = 0U;
    return S_OK;
  }
  STDMETHODIMP GetEndACP(LONG *pacp) override {
    if ((lock_ & TS_LF_READ) == 0U) return TS_E_NOLOCK;
    if (pacp == nullptr || st_ == nullptr) return E_INVALIDARG;
    NbWinSrwReadGuard g(&st_->lock);
    *pacp = static_cast<LONG>(st_->mirror.text.size());
    return S_OK;
  }
  STDMETHODIMP GetActiveView(TsViewCookie *pvcView) override {
    if (pvcView == nullptr) return E_INVALIDARG;
    *pvcView = kViewCookie;
    return S_OK;
  }
  STDMETHODIMP GetACPFromPoint(TsViewCookie, const POINT *, DWORD, LONG *) override {
    return TS_E_INVALIDPOINT;
  }
  // Returns the caret rect of the last ACCEPTED frame in physical screen px (may be negative).
  STDMETHODIMP GetTextExt(
      TsViewCookie vcView, LONG acpStart, LONG acpEnd, RECT *prc, BOOL *pfClipped) override {
    (void)acpStart;
    (void)acpEnd;
    if ((lock_ & TS_LF_READ) == 0U) return TS_E_NOLOCK;
    if (prc == nullptr || pfClipped == nullptr || vcView != kViewCookie || st_ == nullptr) {
      return E_INVALIDARG;
    }
    NbWinSrwReadGuard g(&st_->lock);
    if (!st_->committed.valid || !st_->accepted_valid) return TS_E_NOLAYOUT;
    int32_t r[4];
    nb_scene_rect(st_, st_->committed, r);
    prc->left = r[0];
    prc->top = r[1];
    prc->right = r[2];
    prc->bottom = r[3];
    *pfClipped = FALSE;
    return S_OK;
  }
  STDMETHODIMP GetScreenExt(TsViewCookie vcView, RECT *prc) override {
    if (prc == nullptr || vcView != kViewCookie || st_ == nullptr || st_->win == nullptr) {
      return E_INVALIDARG;
    }
    NbWinSrwReadGuard g(&st_->lock);
    prc->left = st_->accepted_origin_x;
    prc->top = st_->accepted_origin_y;
    prc->right = st_->accepted_origin_x + st_->win->width_px;
    prc->bottom = st_->accepted_origin_y + st_->win->height_px;
    return S_OK;
  }
  STDMETHODIMP GetWnd(TsViewCookie vcView, HWND *phwnd) override {
    if (phwnd == nullptr || vcView != kViewCookie) return E_INVALIDARG;
    *phwnd = (st_ != nullptr && st_->win != nullptr) ? st_->win->hwnd : nullptr;
    return S_OK;
  }

  // ITfContextOwnerCompositionSink
  STDMETHODIMP OnStartComposition(ITfCompositionView *pComposition, BOOL *pfOk) override {
    if (pfOk != nullptr) *pfOk = (st_ != nullptr && st_->ime_active) ? TRUE : FALSE;
    if (st_ == nullptr || !st_->ime_active) return S_OK;
    SetComposition(pComposition);
    edited_ = true;
    return S_OK;
  }
  STDMETHODIMP OnUpdateComposition(ITfCompositionView *pComposition, ITfRange *pRangeNew) override {
    (void)pRangeNew;
    SetComposition(pComposition);
    edited_ = true;
    return S_OK;
  }
  STDMETHODIMP OnEndComposition(ITfCompositionView *pComposition) override {
    (void)pComposition;
    SetComposition(nullptr);
    edited_ = true;
    if (lock_ == 0U) AfterLock();
    return S_OK;
  }

  // Locked read for the headless geometry proof: drives the REAL GetTextExt path.
  HRESULT TestGetTextExt(RECT *rc) {
    const DWORD saved = lock_;
    lock_ = TS_LF_READ;
    BOOL clipped = FALSE;
    const HRESULT hr = GetTextExt(kViewCookie, 0, 0, rc, &clipped);
    lock_ = saved;
    return hr;
  }

  // Deferred sink notifications (never raised while TSF holds our document lock).
  void NotifyLayout() {
    if (lock_ != 0U) {
      pending_layout_ = true;
      return;
    }
    if (sink_ != nullptr) sink_->OnLayoutChange(TS_LC_CHANGE, kViewCookie);
  }
  void NotifyTextAndSelection(LONG old_len, LONG new_len) {
    if (lock_ != 0U) {
      pending_text_ = true;
      return;
    }
    if (sink_ == nullptr) return;
    TS_TEXTCHANGE c{0, old_len, new_len};
    sink_->OnTextChange(0, &c);
    sink_->OnSelectionChange();
  }

  void AfterLock();

  void TestCompose(const uint16_t *text, int32_t len) {
    if (st_ == nullptr || text == nullptr || len <= 0) return;
    {
      NbWinSrwWriteGuard g(&st_->lock);
      st_->mirror.text.insert(st_->mirror.text.end(), text, text + len);
      st_->mirror.sel_start = static_cast<int32_t>(st_->mirror.text.size());
      st_->mirror.sel_len = 0;
    }
    edited_ = true;
    AfterLock();
  }

 private:
  ~NbTextStore() {
    if (sink_ != nullptr) sink_->Release();
    if (comp_ != nullptr) comp_->Release();
  }

  void SetComposition(ITfCompositionView *v) {
    if (v != nullptr) v->AddRef();
    if (comp_ != nullptr) comp_->Release();
    comp_ = v;
  }

  std::atomic<long> refs_{1};
  NbWinTsfState *st_ = nullptr;
  ITextStoreACPSink *sink_ = nullptr;
  DWORD sink_mask_ = 0U;
  DWORD lock_ = 0U;
  DWORD queued_lock_ = 0U;
  bool edited_ = false;
  bool pending_layout_ = false;
  bool pending_text_ = false;
  ITfCompositionView *comp_ = nullptr;
};

// Refreshes the mirror's marked range from the live TSF composition view, then emits.
void NbTextStore::AfterLock() {
  if (st_ == nullptr || !edited_) return;
  edited_ = false;
  LONG cs = -1;
  LONG cl = 0;
  if (comp_ != nullptr) {
    ITfRange *range = nullptr;
    if (SUCCEEDED(comp_->GetRange(&range)) && range != nullptr) {
      ITfRangeACP *acp = nullptr;
      if (SUCCEEDED(range->QueryInterface(__uuidof(ITfRangeACP), reinterpret_cast<void **>(&acp))) &&
          acp != nullptr) {
        (void)acp->GetExtent(&cs, &cl);
        acp->Release();
      }
      range->Release();
    }
  }
  NbEmit e;
  {
    NbWinSrwWriteGuard g(&st_->lock);
    NbMirror &m = st_->mirror;
    int32_t a = static_cast<int32_t>(cs);
    int32_t b = static_cast<int32_t>(cs + cl);
    if (comp_ != nullptr && cs >= 0 && cl > 0) {
      nb_align(m.text, &a, &b);
      m.marked_start = a;
      m.marked_len = b - a;
    } else {
      m.marked_start = -1;
      m.marked_len = 0;
    }
    nb_reconcile_locked(st_, e);
  }
  for (const auto &r : e.interps) {
    if (r.size() >= 2U && (r[0] == 0U || r[0] == 2U || r[0] == 4U) && r[1] == 0U) {
      nb_win_set_typing_cursor_hidden(st_->win, true);
      break;
    }
  }
  nb_emit(st_, e);
}

STDMETHODIMP NbTextStore::RequestLock(DWORD dwLockFlags, HRESULT *phrSession) {
  if (phrSession == nullptr) return E_INVALIDARG;
  if (sink_ == nullptr) {
    *phrSession = E_UNEXPECTED;
    return S_OK;
  }
  if (lock_ != 0U) {
    if ((dwLockFlags & TS_LF_SYNC) != 0U) {
      *phrSession = TS_E_SYNCHRONOUS;
      return S_OK;
    }
    queued_lock_ = dwLockFlags & TS_LF_READWRITE;
    *phrSession = TS_S_ASYNC;
    return S_OK;
  }
  AddRef();
  lock_ = dwLockFlags & TS_LF_READWRITE;
  *phrSession = sink_->OnLockGranted(lock_);
  lock_ = 0U;
  while (queued_lock_ != 0U && sink_ != nullptr) {
    lock_ = queued_lock_;
    queued_lock_ = 0U;
    (void)sink_->OnLockGranted(lock_);
    lock_ = 0U;
  }
  AfterLock();
  if (pending_text_ && st_ != nullptr) {
    pending_text_ = false;
    LONG len = 0;
    {
      NbWinSrwReadGuard g(&st_->lock);
      len = static_cast<LONG>(st_->mirror.text.size());
    }
    NotifyTextAndSelection(len, len);
  }
  if (pending_layout_) {
    pending_layout_ = false;
    NotifyLayout();
  }
  Release();
  return S_OK;
}

NbWinTsfState *nb_tsf_of(int64_t window_handle) {
  NbWinWindowContext *win = reinterpret_cast<NbWinWindowContext *>(static_cast<uintptr_t>(window_handle));
  return (win != nullptr && win->alive) ? win->tsf : nullptr;
}

// Moves TSF / IMM focus to this window's document iff it is focused AND a TextInput owns IME.
void nb_update_association(NbWinTsfState *st) {
  if (st == nullptr || st->win == nullptr || st->win->hwnd == nullptr) return;
  bool want = false;
  {
    NbWinSrwReadGuard g(&st->lock);
    want = st->ime_active;
  }
  if (st->mode == NbImeMode::Tsf && t_thread_mgr != nullptr && st->doc != nullptr) {
    ITfDocumentMgr *prev = nullptr;
    (void)t_thread_mgr->AssociateFocus(st->win->hwnd, want ? st->doc : nullptr, &prev);
    if (prev != nullptr) prev->Release();
    if (want && st->focused) (void)t_thread_mgr->SetFocus(st->doc);
  } else if (st->mode == NbImeMode::Imm) {
    (void)ImmAssociateContextEx(st->win->hwnd, nullptr, want ? IACE_DEFAULT : 0U);
  }
  st->associated = want;
}

void nb_terminate_composition(NbWinTsfState *st) {
  if (st == nullptr) return;
  {
    NbWinSrwWriteGuard g(&st->lock);
    st->discarding = true;
  }
  if (st->mode == NbImeMode::Tsf && st->ctx != nullptr) {
    ITfContextOwnerCompositionServices *svc = nullptr;
    if (SUCCEEDED(st->ctx->QueryInterface(
            __uuidof(ITfContextOwnerCompositionServices), reinterpret_cast<void **>(&svc))) &&
        svc != nullptr) {
      (void)svc->TerminateComposition(nullptr);
      svc->Release();
    }
  } else if (st->mode == NbImeMode::Imm && st->win != nullptr && st->win->hwnd != nullptr) {
    HIMC himc = ImmGetContext(st->win->hwnd);
    if (himc != nullptr) {
      (void)ImmNotifyIME(himc, NI_COMPOSITIONSTR, CPS_CANCEL, 0);
      ImmReleaseContext(st->win->hwnd, himc);
    }
  }
  NbWinSrwWriteGuard g(&st->lock);
  st->mirror.marked_start = -1;
  st->mirror.marked_len = 0;
  st->baseline.marked_start = -1;
  st->baseline.marked_len = 0;
  st->discarding = false;
}

void nb_promote_locked(NbWinTsfState *st) { st->committed = st->staged; }

// IMM32 fallback: GCS_COMPSTR -> marked text, GCS_RESULTSTR -> commit. Never forwards to
// DefWindowProc, so WM_IME_CHAR / WM_CHAR are never generated (no double commit).
void nb_imm_composition(NbWinTsfState *st, LPARAM lp) {
  HWND hwnd = st->win->hwnd;
  HIMC himc = ImmGetContext(hwnd);
  if (himc == nullptr) return;
  std::vector<uint16_t> result;
  std::vector<uint16_t> comp;
  LONG cursor = -1;
  if ((lp & GCS_RESULTSTR) != 0) {
    const LONG bytes = ImmGetCompositionStringW(himc, GCS_RESULTSTR, nullptr, 0);
    if (bytes > 0) {
      result.resize(static_cast<size_t>(bytes) / 2U);
      (void)ImmGetCompositionStringW(himc, GCS_RESULTSTR, result.data(), static_cast<DWORD>(bytes));
    }
  }
  if ((lp & GCS_COMPSTR) != 0) {
    const LONG bytes = ImmGetCompositionStringW(himc, GCS_COMPSTR, nullptr, 0);
    if (bytes > 0) {
      comp.resize(static_cast<size_t>(bytes) / 2U);
      (void)ImmGetCompositionStringW(himc, GCS_COMPSTR, comp.data(), static_cast<DWORD>(bytes));
    }
    if ((lp & GCS_CURSORPOS) != 0) cursor = ImmGetCompositionStringW(himc, GCS_CURSORPOS, nullptr, 0);
  }
  NbEmit e;
  {
    NbWinSrwWriteGuard g(&st->lock);
    NbMirror &m = st->mirror;
    if ((lp & GCS_RESULTSTR) != 0) {
      int32_t a = 0;
      int32_t b = 0;
      nb_target(m, &a, &b);
      nb_replace(m, a, b, result.data(), result.size());
      m.marked_start = -1;
      m.marked_len = 0;
      m.sel_start = a + static_cast<int32_t>(result.size());
      m.sel_len = 0;
    }
    if ((lp & GCS_COMPSTR) != 0) {
      int32_t a = 0;
      int32_t b = 0;
      nb_target(m, &a, &b);
      nb_replace(m, a, b, comp.data(), comp.size());
      const int32_t n = static_cast<int32_t>(comp.size());
      m.marked_start = (n > 0) ? a : -1;
      m.marked_len = n;
      const int32_t c = (cursor >= 0 && cursor <= n) ? static_cast<int32_t>(cursor) : n;
      m.sel_start = a + c;
      m.sel_len = 0;
    }
    nb_reconcile_locked(st, e);
  }
  // Keep the candidate window at the Accepted caret.
  int32_t r[4] = {0, 0, 0, 0};
  bool have_rect = false;
  {
    NbWinSrwReadGuard g(&st->lock);
    if (st->committed.valid && st->accepted_valid) {
      nb_scene_rect(st, st->committed, r);
      have_rect = true;
    }
  }
  if (have_rect) {
    POINT tl{r[0], r[1]};
    POINT br{r[2], r[3]};
    ScreenToClient(hwnd, &tl);
    ScreenToClient(hwnd, &br);
    CANDIDATEFORM cf{};
    cf.dwIndex = 0;
    cf.dwStyle = CFS_EXCLUDE;
    cf.ptCurrentPos = tl;
    cf.rcArea = RECT{tl.x, tl.y, br.x, br.y};
    (void)ImmSetCandidateWindow(himc, &cf);
  }
  ImmReleaseContext(hwnd, himc);
  nb_emit(st, e);
}

}  // namespace

// ---------------------------------------------------------------------------
// Lane B private helpers (window.cpp / ledger.cpp)
// ---------------------------------------------------------------------------

void nb_win_tsf_emit_key(
    NbWinWindowContext *win,
    uint32_t keycode,
    uint16_t mods,
    uint8_t phase,
    const uint32_t *selectors,
    size_t selector_count,
    const uint16_t *text,
    size_t text_len,
    const uint16_t *unmod,
    size_t unmod_len) {
  if (win == nullptr || win->app == nullptr) return;
  NbWinTsfState *st = win->tsf;
  NbEmit e;
  e.push = true;
  e.keycode = keycode;
  e.mods = mods;
  e.phase = phase;
  if (unmod != nullptr && unmod_len > 0U) e.unmod.assign(unmod, unmod + unmod_len);
  bool hide_cursor = false;
  if (st != nullptr) {
    NbWinSrwWriteGuard g(&st->lock);
    const bool composing = (st->mirror.marked_start >= 0);
    e.flags = composing ? kFlagComposingBefore : 0U;
    if (phase != 1U && (st->ime_active || composing)) {
      const uint64_t before = st->host_edit_seq;
      e.session = st->session;
      for (size_t i = 0; i < selector_count; i++) e.interps.push_back(nb_interp_selector(selectors[i]));
      if (text != nullptr && text_len > 0U && st->ime_active && !st->discarding) {
        NbMirror &m = st->mirror;
        int32_t a = 0;
        int32_t b = 0;
        nb_target(m, &a, &b);
        nb_replace(m, a, b, text, text_len);
        m.marked_start = -1;
        m.marked_len = 0;
        m.sel_start = a + static_cast<int32_t>(text_len);
        m.sel_len = 0;
        st->baseline = m;
        st->host_edit_seq += 1ULL;
        e.interps.push_back(nb_interp_insert(win, st->session, -1, 0, text, text_len));
        hide_cursor = true;
      }
      e.edit_seq = (st->host_edit_seq > before) ? st->host_edit_seq : 0ULL;
    }
  }
  if (hide_cursor) nb_win_set_typing_cursor_hidden(win, true);
  nb_emit(st, e);
  if (st == nullptr) {
    // No IME state (should not happen for registered windows): plain key record.
    (void)nb_win_ledger_push_key_record(
        win->app, win->window_id, keycode, mods, phase, 0U, 0U, 0ULL, e.unmod.data(), e.unmod.size(),
        std::vector<std::vector<uint8_t>>());
  }
}

void nb_win_tsf_on_group_taken(
    NbWinAppContext *app, uint32_t window_id, uint64_t group_handle, uint64_t edit_seq) {
  NbWinWindowContext *win = nb_win_window_find(app, window_id);
  if (win == nullptr || win->tsf == nullptr) return;
  NbWinTsfState *st = win->tsf;
  NbWinSrwWriteGuard g(&st->lock);
  if (edit_seq > st->drained_edit_seq) st->drained_edit_seq = edit_seq;
  for (auto it = st->pending_edits.begin(); it != st->pending_edits.end();) {
    if (it->first == group_handle) {
      it = st->pending_edits.erase(it);
    } else {
      ++it;
    }
  }
}

void nb_win_tsf_on_submit_begin(NbWinWindowContext *win) {
  if (win == nullptr || win->tsf == nullptr) return;
  NbWinSrwWriteGuard g(&win->tsf->lock);
  win->tsf->last_submit_accepted = false;
}

// A same-DPI OS move keeps the candidate window glued to the caret immediately.
void nb_win_tsf_on_window_moved(NbWinWindowContext *win) {
  if (win == nullptr || win->tsf == nullptr) return;
  NbWinTsfState *st = win->tsf;
  {
    NbWinSrwWriteGuard g(&st->lock);
    if (!st->accepted_valid || std::fabs(st->accepted_scale - win->scale_factor) > 1e-4f) return;
    st->accepted_origin_x = win->client_origin_x_px;
    st->accepted_origin_y = win->client_origin_y_px;
  }
  if (st->store != nullptr) st->store->NotifyLayout();
}

// ---------------------------------------------------------------------------
// nb_win_internal.h contract
// ---------------------------------------------------------------------------

void nb_win_tsf_init_window(NbWinWindowContext *win) {
  if (win == nullptr || win->tsf != nullptr) return;
  NbWinTsfState *st = new NbWinTsfState();
  st->win = win;
  st->store = new NbTextStore(st);
  win->tsf = st;
  if (win->hwnd == nullptr) return;  // Logical test window: mirror + geometry only.
  if (!t_com_inited) {
    const HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    t_com_inited = SUCCEEDED(hr) || hr == RPC_E_CHANGED_MODE;
  }
  if (t_thread_mgr == nullptr) {
    ITfThreadMgr *tm = nullptr;
    if (SUCCEEDED(CoCreateInstance(
            kClsidTfThreadMgr, nullptr, CLSCTX_INPROC_SERVER, __uuidof(ITfThreadMgr),
            reinterpret_cast<void **>(&tm))) &&
        tm != nullptr) {
      if (SUCCEEDED(tm->Activate(&t_client_id))) {
        t_thread_mgr = tm;
      } else {
        tm->Release();
      }
    }
  }
  if (t_thread_mgr != nullptr &&
      SUCCEEDED(t_thread_mgr->CreateDocumentMgr(&st->doc)) && st->doc != nullptr &&
      SUCCEEDED(st->doc->CreateContext(
          t_client_id, 0, static_cast<ITextStoreACP *>(st->store), &st->ctx, &st->ec)) &&
      st->ctx != nullptr && SUCCEEDED(st->doc->Push(st->ctx))) {
    st->mode = NbImeMode::Tsf;
    t_thread_mgr_refs += 1;
  } else {
    if (st->ctx != nullptr) {
      st->ctx->Release();
      st->ctx = nullptr;
    }
    if (st->doc != nullptr) {
      st->doc->Release();
      st->doc = nullptr;
    }
    st->mode = NbImeMode::Imm;
  }
  nb_update_association(st);
}

void nb_win_tsf_shutdown_window(NbWinWindowContext *win) {
  if (win == nullptr || win->tsf == nullptr) return;
  NbWinTsfState *st = win->tsf;
  if (st->mode == NbImeMode::Tsf) {
    if (t_thread_mgr != nullptr && win->hwnd != nullptr) {
      ITfDocumentMgr *prev = nullptr;
      (void)t_thread_mgr->AssociateFocus(win->hwnd, nullptr, &prev);
      if (prev != nullptr) prev->Release();
    }
    if (st->doc != nullptr) (void)st->doc->Pop(TF_POPF_ALL);
    if (st->ctx != nullptr) st->ctx->Release();
    if (st->doc != nullptr) st->doc->Release();
    t_thread_mgr_refs -= 1;
    if (t_thread_mgr_refs <= 0 && t_thread_mgr != nullptr) {
      (void)t_thread_mgr->Deactivate();
      t_thread_mgr->Release();
      t_thread_mgr = nullptr;
      t_client_id = TF_CLIENTID_NULL;
      t_thread_mgr_refs = 0;
    }
  }
  st->ctx = nullptr;
  st->doc = nullptr;
  if (st->store != nullptr) {
    st->store->Detach();
    st->store->Release();
    st->store = nullptr;
  }
  win->tsf = nullptr;
  delete st;
}

void nb_win_tsf_on_focus_changed(NbWinWindowContext *win, bool focused) {
  if (win == nullptr || win->tsf == nullptr) return;
  win->tsf->focused = focused;
  if (focused) nb_update_association(win->tsf);
}

void nb_win_tsf_on_frame_accepted(NbWinWindowContext *win) {
  if (win == nullptr || win->tsf == nullptr) return;
  NbWinTsfState *st = win->tsf;
  {
    NbWinSrwWriteGuard g(&st->lock);
    st->last_submit_accepted = true;
    st->accepted_valid = true;
    st->accepted_origin_x = win->client_origin_x_px;
    st->accepted_origin_y = win->client_origin_y_px;
    st->planes = win->staged_planes;
    st->accepted_scale = (win->scale_factor > 0.0f) ? win->scale_factor : 1.0f;
    nb_promote_locked(st);
  }
  if (st->store != nullptr) st->store->NotifyLayout();
}

bool nb_win_tsf_handle_imm_message(
    NbWinWindowContext *win, UINT msg, WPARAM wparam, LPARAM lparam, LRESULT *out_result) {
  if (win == nullptr || win->tsf == nullptr || out_result == nullptr) return false;
  NbWinTsfState *st = win->tsf;
  if (st->mode != NbImeMode::Imm || win->hwnd == nullptr) return false;  // TSF owns IME.
  switch (msg) {
    case WM_IME_SETCONTEXT:
      *out_result = DefWindowProcW(
          win->hwnd, msg, wparam, lparam & ~static_cast<LPARAM>(ISC_SHOWUICOMPOSITIONWINDOW));
      return true;
    case WM_IME_STARTCOMPOSITION:
      *out_result = 0;
      return true;
    case WM_IME_COMPOSITION:
      nb_imm_composition(st, lparam);
      *out_result = 0;
      return true;
    case WM_IME_ENDCOMPOSITION: {
      NbEmit e;
      {
        NbWinSrwWriteGuard g(&st->lock);
        if (st->mirror.marked_start >= 0) {
          // Cancelled composition: drop the marked text from the mirror.
          const int32_t a = st->mirror.marked_start;
          nb_replace(st->mirror, a, a + st->mirror.marked_len, nullptr, 0U);
          st->mirror.marked_start = -1;
          st->mirror.marked_len = 0;
          st->mirror.sel_start = a;
          st->mirror.sel_len = 0;
        }
        nb_reconcile_locked(st, e);
      }
      nb_emit(st, e);
      *out_result = 0;
      return true;
    }
    case WM_IME_CHAR:
      *out_result = 0;
      return true;
    default:
      return false;
  }
}

// ---------------------------------------------------------------------------
// Public C ABI
// ---------------------------------------------------------------------------

extern "C" {

uint64_t nb_host_window_ime_edit_seq(int64_t window_handle) {
  NbWinTsfState *st = nb_tsf_of(window_handle);
  if (st == nullptr) return 0ULL;
  NbWinSrwReadGuard g(&st->lock);
  return st->drained_edit_seq;
}

void nb_host_window_sync_ime_model(
    int64_t window_handle,
    int32_t ime_active,
    uint32_t ime_session_id,
    uint64_t confirmed_edit_seq,
    const uint16_t *text_utf16,
    int32_t text_u16_len,
    int32_t sel_start_u16,
    int32_t sel_len_u16,
    int32_t marked_start_u16,
    int32_t marked_len_u16) {
  NbWinTsfState *st = nb_tsf_of(window_handle);
  if (st == nullptr) return;
  bool need_terminate = false;
  bool advanced = false;
  {
    NbWinSrwReadGuard g(&st->lock);
    if (ime_session_id < st->session) return;  // Monotonic session guard.
    const bool active = (ime_session_id > 0U && ime_active != 0);
    advanced = (ime_session_id > st->session);
    need_terminate = (st->mirror.marked_start >= 0) && (advanced || !active);
  }
  if (need_terminate) nb_terminate_composition(st);
  if (advanced) nb_win_ledger_purge_window(st->win->app, st->win->window_id, ime_session_id);
  LONG old_len = 0;
  LONG new_len = 0;
  bool changed = false;
  bool assoc_changed = false;
  bool fenced = false;
  {
    NbWinSrwWriteGuard g(&st->lock);
    if (ime_session_id < st->session) return;
    const bool active = (ime_session_id > 0U && ime_active != 0);
    assoc_changed = (active != st->associated);
    if (ime_session_id > st->session) {
      st->session = ime_session_id;
      st->ime_active = active;
      st->host_edit_seq = confirmed_edit_seq;
      st->drained_edit_seq = confirmed_edit_seq;
      st->staged.valid = false;
      st->committed.valid = false;
      st->pending_edits.clear();
    } else {
      st->ime_active = active;
      if (!active) {
        st->staged.valid = false;
        st->committed.valid = false;
      }
      // Fenced when the host mirror is ahead of MoonBit (in-flight edits): keep the mirror.
      fenced = (confirmed_edit_seq < st->host_edit_seq);
      if (!fenced) {
        if (confirmed_edit_seq > st->host_edit_seq) st->host_edit_seq = confirmed_edit_seq;
        if (st->pending_edits.empty() && confirmed_edit_seq > st->drained_edit_seq) {
          st->drained_edit_seq = confirmed_edit_seq;
        }
      }
    }
    if (!fenced) {
      NbMirror next;
      if (text_utf16 != nullptr && text_u16_len > 0) {
        next.text.assign(text_utf16, text_utf16 + text_u16_len);
      }
      const int32_t len = nb_len(next);
      int32_t s0 = (sel_start_u16 > 0) ? sel_start_u16 : 0;
      if (s0 > len) s0 = len;
      int32_t sl = (sel_len_u16 > 0) ? sel_len_u16 : 0;
      if (sl > len - s0) sl = len - s0;
      int32_t se = s0 + sl;
      nb_align(next.text, &s0, &se);
      next.sel_start = s0;
      next.sel_len = se - s0;
      if (st->ime_active && marked_start_u16 >= 0 && marked_len_u16 > 0) {
        int32_t m0 = (marked_start_u16 > len) ? len : marked_start_u16;
        int32_t ml = (marked_len_u16 > len - m0) ? len - m0 : marked_len_u16;
        int32_t me = m0 + ml;
        nb_align(next.text, &m0, &me);
        if (me > m0) {
          next.marked_start = m0;
          next.marked_len = me - m0;
        }
      }
      old_len = static_cast<LONG>(st->mirror.text.size());
      new_len = static_cast<LONG>(next.text.size());
      changed = (next.text != st->mirror.text || next.sel_start != st->mirror.sel_start ||
                 next.sel_len != st->mirror.sel_len);
      st->mirror = next;
      st->baseline = next;
    }
  }
  if (assoc_changed) nb_update_association(st);
  if (changed && st->store != nullptr && st->mode == NbImeMode::Tsf) {
    st->store->NotifyTextAndSelection(old_len, new_len);
  }
}

void nb_host_window_sync_ime_geometry(
    int64_t window_handle,
    uint32_t ime_session_id,
    int32_t caret_utf16,
    float caret_x_pt,
    float caret_y_pt,
    float caret_w_pt,
    float caret_h_pt,
    int32_t invalidate_coords) {
  NbWinTsfState *st = nb_tsf_of(window_handle);
  if (st == nullptr) return;
  bool notify = false;
  {
    NbWinSrwWriteGuard g(&st->lock);
    if (!st->ime_active || ime_session_id != st->session) return;
    if (caret_utf16 < 0) {
      st->staged.valid = false;
    } else {
      NbCaretGeo geo;
      geo.valid = true;
      geo.session = ime_session_id;
      geo.caret = caret_utf16;
      geo.x = std::isfinite(caret_x_pt) ? caret_x_pt : 0.0f;
      geo.y = std::isfinite(caret_y_pt) ? caret_y_pt : 0.0f;
      geo.w = (std::isfinite(caret_w_pt) && caret_w_pt > 0.0f) ? caret_w_pt : 1.5f;
      geo.h = (std::isfinite(caret_h_pt) && caret_h_pt > 0.0f) ? caret_h_pt : 16.0f;
      geo.edit_seq = st->host_edit_seq;
      st->staged = geo;
    }
    // element syncs geometry right after an Accepted submit: that geometry IS the accepted one.
    // After Retry/Deferred it stays staged until the next Accepted frame.
    if (st->last_submit_accepted) {
      nb_promote_locked(st);
      notify = (invalidate_coords != 0);
    }
  }
  if (notify && st->store != nullptr && st->mode == NbImeMode::Tsf) st->store->NotifyLayout();
}

void nb_host_window_discard_ime(int64_t window_handle, uint32_t ime_session_id) {
  NbWinTsfState *st = nb_tsf_of(window_handle);
  if (st == nullptr) return;
  {
    NbWinSrwReadGuard g(&st->lock);
    if (ime_session_id != 0U && ime_session_id != st->session) return;
  }
  nb_terminate_composition(st);
}

int32_t nb_win_test_query_tsf_caret_screen_rect(
    int64_t window_handle, int32_t *out_ltrb4, uint32_t *out_session_id, uint64_t *out_edit_seq) {
  NbWinTsfState *st = nb_tsf_of(window_handle);
  if (st == nullptr || st->store == nullptr || out_ltrb4 == nullptr) return 0;
  RECT rc{};
  if (FAILED(st->store->TestGetTextExt(&rc))) return 0;
  out_ltrb4[0] = static_cast<int32_t>(rc.left);
  out_ltrb4[1] = static_cast<int32_t>(rc.top);
  out_ltrb4[2] = static_cast<int32_t>(rc.right);
  out_ltrb4[3] = static_cast<int32_t>(rc.bottom);
  NbWinSrwReadGuard g(&st->lock);
  if (out_session_id != nullptr) *out_session_id = st->committed.session;
  if (out_edit_seq != nullptr) *out_edit_seq = st->committed.edit_seq;
  return 1;
}

int32_t nb_win_test_tsf_compose(int64_t window_handle, const uint16_t *text, int32_t len) {
  NbWinTsfState *st = nb_tsf_of(window_handle);
  if (st == nullptr || st->store == nullptr) return 0;
  st->store->TestCompose(text, len);
  return 1;
}

}  // extern "C"
