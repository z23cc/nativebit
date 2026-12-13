// Windows x64 host (Lane B): on-demand UI Automation bridge for NBAX v1/v2 snapshots.
// WM_GETOBJECT -> IRawElementProviderFragmentRoot; strict NBAX v1/v2 validation into an immutable
// snapshot; publish stages a candidate that is committed only once its frame is Accepted;
// wrappers are bound to (window_gen, epoch, packed_id) and turn stale with
// UIA_E_ELEMENTNOTAVAILABLE; Invoke / Toggle / Select / SetValue / SetFocus only enqueue ledger
// AX actions (Toggle and Select are Press); UIA notifications are raised outside every lock;
// 30 s inactivity hysteresis.

#ifndef _CRT_SECURE_NO_WARNINGS
#define _CRT_SECURE_NO_WARNINGS
#endif
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif

#include "nb_win_internal.h"
#include "../../common/nb_ax_wire.h"

#include <ole2.h>
#include <uiautomation.h>

#include <cmath>
#include <cstring>
#include <memory>
#include <string>
#include <utility>

// ---------------------------------------------------------------------------
// Lane B private cross-TU hooks.
// ---------------------------------------------------------------------------
void nb_win_ledger_purge_ax_actions(NbWinAppContext *app, uint32_t window_id);

namespace {

// UIA_E_* are unsigned literals in the SDK headers: keep explicit HRESULT casts (/W4 C4245).
const HRESULT kElementNotAvailable = static_cast<HRESULT>(0x80040201UL);
const HRESULT kNotSupported = static_cast<HRESULT>(0x80040204UL);
const HRESULT kNotEnabled = static_cast<HRESULT>(0x80040200UL);
const HRESULT kInvalidOperation = static_cast<HRESULT>(0x80131509UL);
constexpr uint64_t kAxInactivityNs = 30000000000ULL;
constexpr uint64_t kAxMaxStagedValueBytes = 16777216ULL;
constexpr uint64_t kAxMaxStagedWindowBytes = 67108864ULL;
constexpr size_t kAxMaxSetValueUtf8 = 4194304U;

struct NbAxNode {
  uint64_t packed_id = 0ULL;
  int32_t parent = -1;
  uint32_t role = 0U;
  float x = 0.0f;
  float y = 0.0f;
  float w = 0.0f;
  float h = 0.0f;
  uint32_t flags = 0U;
  int32_t sel_start = 0;
  int32_t sel_len = 0;
  int32_t row_index = 0;
  int32_t row_count = 0;
  std::vector<uint16_t> label;
  std::shared_ptr<const std::vector<uint16_t>> value;
  std::vector<int32_t> children;
};

struct NbAxSnapshot {
  uint32_t rev = 0U;
  int32_t focused_idx = -1;
  std::vector<NbAxNode> nodes;
  std::vector<int32_t> roots;
  std::unordered_map<uint64_t, int32_t> index;
};

struct NbAxStaged {
  uint32_t total_cu = 0U;
  uint32_t received_cu = 0U;
  std::vector<uint16_t> data;
};

using NbSnapPtr = std::shared_ptr<const NbAxSnapshot>;

// Shared (refcounted) by the window and every live COM wrapper so a wrapper outliving its
// window only ever observes `alive == false`.
struct NbAxShared {
  SRWLOCK lock = SRWLOCK_INIT;  // leaf lock
  bool alive = true;
  NbWinAppContext *app = nullptr;
  uint32_t window_id = 0U;
  uint32_t window_gen = 0U;
  HWND hwnd = nullptr;
  uint32_t epoch = 1U;
  NbSnapPtr committed;
  NbSnapPtr candidate;
  bool last_submit_accepted = false;
  bool accepted_valid = false;
  int32_t accepted_origin_x = 0;
  int32_t accepted_origin_y = 0;
  float accepted_scale = 1.0f;
  uint32_t staged_rev = 0U;
  std::unordered_map<uint64_t, NbAxStaged> staged;
  uint64_t staged_bytes = 0ULL;
  bool active = false;
  uint64_t last_query_ns = 0ULL;
  bool in_live_sizing = false;
  bool pending_focus = false;
  bool pending_structure = false;
  // Committed snapshot before the first commit deferred by live sizing; diffed when sizing ends.
  bool pending_checked_armed = false;
  NbSnapPtr pending_checked_base;
  int32_t notifications_raised = 0;
};

class NbUiaProvider;

}  // namespace

struct NbWinUiaState {
  std::shared_ptr<NbAxShared> shared;
  NbUiaProvider *root = nullptr;
};

namespace {

bool nb_rev_is_newer(uint32_t candidate, uint32_t current) {
  const uint32_t c = candidate & NB_AX_REV_MASK;
  if (c == 0U) return false;
  const uint32_t cur = current & NB_AX_REV_MASK;
  if (cur == 0U) return true;
  const uint32_t diff = (c - cur) & NB_AX_REV_MASK;
  return diff != 0U && diff < 0x20000000U;
}

uint32_t nb_latest_rev_locked(const NbAxShared *sh) {
  if (sh->candidate) return sh->candidate->rev;
  return sh->committed ? sh->committed->rev : 0U;
}

// UTF-16LE decode with strict lone-surrogate -> U+FFFD replacement (bijective with MoonBit).
std::vector<uint16_t> nb_decode_utf16(const uint8_t *raw, uint32_t cu) {
  std::vector<uint16_t> out(cu);
  for (uint32_t i = 0U; i < cu; i++) {
    out[i] = static_cast<uint16_t>(raw[i * 2U] | (raw[i * 2U + 1U] << 8));
  }
  for (uint32_t i = 0U; i < cu; i++) {
    const uint16_t u = out[i];
    if (u >= 0xD800U && u <= 0xDBFFU) {
      if (i + 1U < cu && out[i + 1U] >= 0xDC00U && out[i + 1U] <= 0xDFFFU) {
        i++;
        continue;
      }
      out[i] = 0xFFFDU;
    } else if (u >= 0xDC00U && u <= 0xDFFFU) {
      out[i] = 0xFFFDU;
    }
  }
  return out;
}

void nb_mark_queried(const std::shared_ptr<NbAxShared> &sh) {
  bool became_active = false;
  NbWinAppContext *app = nullptr;
  {
    NbWinSrwWriteGuard g(&sh->lock);
    if (!sh->alive) return;
    sh->last_query_ns = nb_host_now_ns();
    if (!sh->active) {
      sh->active = true;
      became_active = true;
      app = sh->app;
    }
  }
  if (became_active && app != nullptr) nb_win_window_notify_surface_changed(app);
}

void nb_rect_px(const NbAxShared *sh, const NbAxNode &n, int32_t out[4]) {
  const double s = (sh->accepted_scale > 0.0f) ? static_cast<double>(sh->accepted_scale) : 1.0;
  const double l = std::floor(static_cast<double>(n.x) * s + 0.5);
  const double t = std::floor(static_cast<double>(n.y) * s + 0.5);
  const double r = std::floor(static_cast<double>(n.x + n.w) * s + 0.5);
  const double b = std::floor(static_cast<double>(n.y + n.h) * s + 0.5);
  out[0] = sh->accepted_origin_x + static_cast<int32_t>(l);
  out[1] = sh->accepted_origin_y + static_cast<int32_t>(t);
  out[2] = sh->accepted_origin_x + static_cast<int32_t>(r > l ? r : l);
  out[3] = sh->accepted_origin_y + static_cast<int32_t>(b > t ? b : t);
}

long nb_control_type(uint32_t role) {
  switch (role) {
    case 2U: return UIA_ButtonControlTypeId;
    case 3U:
    case 4U: return UIA_EditControlTypeId;
    case 5U: return UIA_TextControlTypeId;
    case 6U: return UIA_ListControlTypeId;
    case 7U: return UIA_ListItemControlTypeId;
    case 8U: return UIA_MenuControlTypeId;
    case 9U: return UIA_MenuItemControlTypeId;
    case 10U: return UIA_PaneControlTypeId;
    case NB_AX_ROLE_CHECK_BOX: return UIA_CheckBoxControlTypeId;
    case NB_AX_ROLE_RADIO_BUTTON: return UIA_RadioButtonControlTypeId;
    // A switch is a Button with the Toggle pattern, like the WinUI ToggleSwitch.
    case NB_AX_ROLE_SWITCH: return UIA_ButtonControlTypeId;
    default: return UIA_GroupControlTypeId;
  }
}

bool nb_is_toggle_role(uint32_t role) { return role == NB_AX_ROLE_CHECK_BOX || role == NB_AX_ROLE_SWITCH; }

PATTERNID nb_choice_pattern(uint32_t role) {
  if (nb_is_toggle_role(role)) return UIA_TogglePatternId;
  if (role == NB_AX_ROLE_RADIO_GROUP) return UIA_SelectionPatternId;
  if (role == NB_AX_ROLE_RADIO_BUTTON) return UIA_SelectionItemPatternId;
  return 0;
}

bool nb_is_checked(const NbAxNode &n) { return (n.flags & NB_AX_NODE_FLAG_CHECKED) != 0U; }

// Nearest radio-group ancestor of node `idx`, or -1.
int32_t nb_radio_group_of(const NbAxSnapshot &snap, int32_t idx) {
  int32_t p = snap.nodes[static_cast<size_t>(idx)].parent;
  while (p >= 0 && snap.nodes[static_cast<size_t>(p)].role != NB_AX_ROLE_RADIO_GROUP) {
    p = snap.nodes[static_cast<size_t>(p)].parent;
  }
  return p;
}

std::string nb_wide_to_utf8(const wchar_t *w) {
  if (w == nullptr || w[0] == L'\0') return std::string();
  const int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
  if (n <= 1) return std::string();
  std::string s(static_cast<size_t>(n), '\0');
  WideCharToMultiByte(CP_UTF8, 0, w, -1, &s[0], n, nullptr, nullptr);
  s.resize(static_cast<size_t>(n - 1));
  return s;
}

// One class for the fragment root (packed_id == 0) and every node wrapper.
class NbUiaProvider final : public IRawElementProviderSimple,
                            public IRawElementProviderFragment,
                            public IRawElementProviderFragmentRoot,
                            public IInvokeProvider,
                            public IValueProvider,
                            public IToggleProvider,
                            public ISelectionProvider,
                            public ISelectionItemProvider {
 public:
  NbUiaProvider(std::shared_ptr<NbAxShared> sh, uint32_t epoch, uint64_t packed_id)
      : sh_(std::move(sh)), window_gen_(sh_->window_gen), epoch_(epoch), packed_id_(packed_id) {}

  bool is_root() const { return packed_id_ == 0ULL; }

  // IUnknown
  STDMETHODIMP QueryInterface(REFIID riid, void **ppv) override {
    if (ppv == nullptr) return E_INVALIDARG;
    *ppv = nullptr;
    if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, __uuidof(IRawElementProviderSimple))) {
      *ppv = static_cast<IRawElementProviderSimple *>(this);
    } else if (IsEqualIID(riid, __uuidof(IRawElementProviderFragment))) {
      *ppv = static_cast<IRawElementProviderFragment *>(this);
    } else if (is_root() && IsEqualIID(riid, __uuidof(IRawElementProviderFragmentRoot))) {
      *ppv = static_cast<IRawElementProviderFragmentRoot *>(this);
    } else if (!is_root() && IsEqualIID(riid, __uuidof(IInvokeProvider))) {
      *ppv = static_cast<IInvokeProvider *>(this);
    } else if (!is_root() && IsEqualIID(riid, __uuidof(IValueProvider))) {
      *ppv = static_cast<IValueProvider *>(this);
    } else if (!is_root() && IsEqualIID(riid, __uuidof(IToggleProvider))) {
      *ppv = static_cast<IToggleProvider *>(this);
    } else if (!is_root() && IsEqualIID(riid, __uuidof(ISelectionProvider))) {
      *ppv = static_cast<ISelectionProvider *>(this);
    } else if (!is_root() && IsEqualIID(riid, __uuidof(ISelectionItemProvider))) {
      *ppv = static_cast<ISelectionItemProvider *>(this);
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

  // IRawElementProviderSimple
  STDMETHODIMP get_ProviderOptions(ProviderOptions *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = static_cast<ProviderOptions>(ProviderOptions_ServerSideProvider | ProviderOptions_UseComThreading);
    return S_OK;
  }
  STDMETHODIMP GetPatternProvider(PATTERNID patternId, IUnknown **pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n);
    if (FAILED(hr)) return hr;
    if (is_root()) return S_OK;
    // Checkable roles act through Toggle / SelectionItem instead of Invoke.
    const PATTERNID choice = nb_choice_pattern(n.role);
    if (patternId == UIA_TogglePatternId && choice == patternId) {
      *pRetVal = static_cast<IToggleProvider *>(this);
      AddRef();
    } else if (patternId == UIA_SelectionItemPatternId && choice == patternId) {
      *pRetVal = static_cast<ISelectionItemProvider *>(this);
      AddRef();
    } else if (patternId == UIA_SelectionPatternId && choice == patternId) {
      *pRetVal = static_cast<ISelectionProvider *>(this);
      AddRef();
    } else if (patternId == UIA_InvokePatternId && choice == 0 && (n.flags & NB_AX_NODE_FLAG_PRESS) != 0U) {
      *pRetVal = static_cast<IInvokeProvider *>(this);
      AddRef();
    } else if (patternId == UIA_ValuePatternId &&
               ((n.flags & NB_AX_NODE_FLAG_SETTABLE) != 0U || n.role == 3U || n.role == 4U ||
                (n.value && !n.value->empty()))) {
      *pRetVal = static_cast<IValueProvider *>(this);
      AddRef();
    }
    return S_OK;
  }
  STDMETHODIMP GetPropertyValue(PROPERTYID propertyId, VARIANT *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    VariantInit(pRetVal);
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n);
    if (FAILED(hr)) return hr;
    if (is_root()) {
      if (propertyId == UIA_FrameworkIdPropertyId) SetBstr(pRetVal, L"NativeBit", 9U);
      return S_OK;
    }
    switch (propertyId) {
      case UIA_ControlTypePropertyId:
        pRetVal->vt = VT_I4;
        pRetVal->lVal = nb_control_type(n.role);
        break;
      case UIA_NamePropertyId:
        SetBstr(pRetVal, reinterpret_cast<const wchar_t *>(n.label.data()), static_cast<UINT>(n.label.size()));
        break;
      case UIA_AutomationIdPropertyId: {
        wchar_t buf[40];
        swprintf(buf, 40, L"nb-%llx", static_cast<unsigned long long>(packed_id_));
        SetBstr(pRetVal, buf, static_cast<UINT>(wcslen(buf)));
        break;
      }
      case UIA_FrameworkIdPropertyId:
        SetBstr(pRetVal, L"NativeBit", 9U);
        break;
      case UIA_IsEnabledPropertyId:
        SetBool(pRetVal, (n.flags & NB_AX_NODE_FLAG_ENABLED) != 0U);
        break;
      case UIA_HasKeyboardFocusPropertyId:
        SetBool(pRetVal, (n.flags & NB_AX_NODE_FLAG_FOCUSED) != 0U);
        break;
      case UIA_IsKeyboardFocusablePropertyId:
        if (nb_choice_pattern(n.role) != 0) {
          SetBool(pRetVal, (n.flags & NB_AX_NODE_FLAG_FOCUSABLE) != 0U);
        } else {
          SetBool(pRetVal, n.role == 2U || n.role == 3U || n.role == 4U || n.role == 7U || n.role == 9U ||
                               (n.flags & (NB_AX_NODE_FLAG_PRESS | NB_AX_NODE_FLAG_SETTABLE)) != 0U);
        }
        break;
      case UIA_IsControlElementPropertyId:
      case UIA_IsContentElementPropertyId:
        SetBool(pRetVal, true);
        break;
      default:
        break;
    }
    return S_OK;
  }
  STDMETHODIMP get_HostRawElementProvider(IRawElementProviderSimple **pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    if (!is_root()) return S_OK;
    HWND hwnd = nullptr;
    {
      NbWinSrwReadGuard g(&sh_->lock);
      if (!sh_->alive) return kElementNotAvailable;
      hwnd = sh_->hwnd;
    }
    if (hwnd == nullptr) return S_OK;
    return UiaHostProviderFromHwnd(hwnd, pRetVal);
  }

  // IRawElementProviderFragment
  STDMETHODIMP Navigate(NavigateDirection direction, IRawElementProviderFragment **pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n);
    if (FAILED(hr)) return hr;
    if (!snap) return S_OK;
    int32_t target = -2;  // -2 none, -1 root
    if (is_root()) {
      if (direction == NavigateDirection_FirstChild && !snap->roots.empty()) target = snap->roots.front();
      if (direction == NavigateDirection_LastChild && !snap->roots.empty()) target = snap->roots.back();
    } else {
      const int32_t self = snap->index.at(packed_id_);
      const std::vector<int32_t> &sibs =
          (n.parent >= 0) ? snap->nodes[static_cast<size_t>(n.parent)].children : snap->roots;
      size_t pos = 0U;
      while (pos < sibs.size() && sibs[pos] != self) pos++;
      switch (direction) {
        case NavigateDirection_Parent: target = n.parent; break;
        case NavigateDirection_NextSibling:
          if (pos + 1U < sibs.size()) target = sibs[pos + 1U];
          break;
        case NavigateDirection_PreviousSibling:
          if (pos > 0U && pos < sibs.size()) target = sibs[pos - 1U];
          break;
        case NavigateDirection_FirstChild:
          if (!n.children.empty()) target = n.children.front();
          break;
        case NavigateDirection_LastChild:
          if (!n.children.empty()) target = n.children.back();
          break;
        default: break;
      }
    }
    if (target == -2) return S_OK;
    const uint64_t pk = (target == -1) ? 0ULL : snap->nodes[static_cast<size_t>(target)].packed_id;
    *pRetVal = static_cast<IRawElementProviderFragment *>(new NbUiaProvider(sh_, resolved_epoch_, pk));
    return S_OK;
  }
  STDMETHODIMP GetRuntimeId(SAFEARRAY **pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n);
    if (FAILED(hr)) return hr;
    if (is_root()) return S_OK;
    const int ids[4] = {UiaAppendRuntimeId, static_cast<int>(window_gen_),
                        static_cast<int>(packed_id_ & 0xFFFFFFFFULL), static_cast<int>(packed_id_ >> 32)};
    SAFEARRAY *sa = SafeArrayCreateVector(VT_I4, 0, 4U);
    if (sa == nullptr) return E_OUTOFMEMORY;
    for (LONG i = 0; i < 4; i++) {
      int v = ids[i];
      (void)SafeArrayPutElement(sa, &i, &v);
    }
    *pRetVal = sa;
    return S_OK;
  }
  STDMETHODIMP get_BoundingRectangle(UiaRect *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = UiaRect{0.0, 0.0, 0.0, 0.0};
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n);
    if (FAILED(hr) || is_root()) return hr;
    int32_t r[4];
    {
      NbWinSrwReadGuard g(&sh_->lock);
      nb_rect_px(sh_.get(), n, r);
    }
    *pRetVal = UiaRect{static_cast<double>(r[0]), static_cast<double>(r[1]),
                       static_cast<double>(r[2] - r[0]), static_cast<double>(r[3] - r[1])};
    return S_OK;
  }
  STDMETHODIMP GetEmbeddedFragmentRoots(SAFEARRAY **pRetVal) override {
    if (pRetVal != nullptr) *pRetVal = nullptr;
    return S_OK;
  }
  STDMETHODIMP SetFocus() override { return Enqueue(NB_AX_ACTION_FOCUS, nullptr); }
  STDMETHODIMP get_FragmentRoot(IRawElementProviderFragmentRoot **pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n);
    if (FAILED(hr)) return hr;
    *pRetVal = static_cast<IRawElementProviderFragmentRoot *>(new NbUiaProvider(sh_, resolved_epoch_, 0ULL));
    return S_OK;
  }

  // IRawElementProviderFragmentRoot
  STDMETHODIMP ElementProviderFromPoint(double x, double y, IRawElementProviderFragment **pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n);
    if (FAILED(hr)) return hr;
    if (!snap) return S_OK;
    uint64_t hit = 0ULL;
    {
      NbWinSrwReadGuard g(&sh_->lock);
      // Later records paint above earlier ones: the last containing node wins.
      for (const NbAxNode &c : snap->nodes) {
        int32_t r[4];
        nb_rect_px(sh_.get(), c, r);
        if (x >= r[0] && x < r[2] && y >= r[1] && y < r[3]) hit = c.packed_id;
      }
    }
    if (hit != 0ULL) {
      *pRetVal = static_cast<IRawElementProviderFragment *>(new NbUiaProvider(sh_, resolved_epoch_, hit));
    }
    return S_OK;
  }
  STDMETHODIMP GetFocus(IRawElementProviderFragment **pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n);
    if (FAILED(hr)) return hr;
    if (snap && snap->focused_idx >= 0) {
      const uint64_t pk = snap->nodes[static_cast<size_t>(snap->focused_idx)].packed_id;
      *pRetVal = static_cast<IRawElementProviderFragment *>(new NbUiaProvider(sh_, resolved_epoch_, pk));
    }
    return S_OK;
  }

  // IInvokeProvider
  STDMETHODIMP Invoke() override { return Enqueue(NB_AX_ACTION_PRESS, nullptr); }

  // IValueProvider
  STDMETHODIMP SetValue(LPCWSTR val) override {
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n);
    if (FAILED(hr)) return hr;
    if ((n.flags & NB_AX_NODE_FLAG_SETTABLE) == 0U) return kNotSupported;
    const std::string utf8 = nb_wide_to_utf8(val);
    if (utf8.size() > kAxMaxSetValueUtf8) return E_INVALIDARG;
    return Enqueue(NB_AX_ACTION_SET_VALUE, &utf8);
  }
  STDMETHODIMP get_Value(BSTR *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n);
    if (FAILED(hr)) return hr;
    if (n.value && !n.value->empty()) {
      *pRetVal = SysAllocStringLen(reinterpret_cast<const OLECHAR *>(n.value->data()),
                                   static_cast<UINT>(n.value->size()));
    } else {
      *pRetVal = SysAllocString(L"");
    }
    return S_OK;
  }
  STDMETHODIMP get_IsReadOnly(BOOL *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n);
    if (FAILED(hr)) return hr;
    *pRetVal = ((n.flags & NB_AX_NODE_FLAG_SETTABLE) != 0U) ? FALSE : TRUE;
    return S_OK;
  }

  // IToggleProvider (check box, switch)
  STDMETHODIMP Toggle() override {
    return Enqueue(NB_AX_ACTION_PRESS, nullptr, UIA_TogglePatternId);
  }
  STDMETHODIMP get_ToggleState(ToggleState *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, UIA_TogglePatternId);
    if (FAILED(hr)) return hr;
    *pRetVal = nb_is_checked(n) ? ToggleState_On : ToggleState_Off;
    return S_OK;
  }

  // ISelectionProvider (radio group): the checked radios it contains.
  STDMETHODIMP GetSelection(SAFEARRAY **pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, UIA_SelectionPatternId);
    if (FAILED(hr)) return hr;
    const int32_t self = snap->index.at(packed_id_);
    std::vector<uint64_t> picked;
    for (size_t i = 0; i < snap->nodes.size(); i++) {
      const NbAxNode &c = snap->nodes[i];
      if (c.role == NB_AX_ROLE_RADIO_BUTTON && nb_is_checked(c) &&
          nb_radio_group_of(*snap, static_cast<int32_t>(i)) == self) {
        picked.push_back(c.packed_id);
      }
    }
    SAFEARRAY *sa = SafeArrayCreateVector(VT_UNKNOWN, 0, static_cast<ULONG>(picked.size()));
    if (sa == nullptr) return E_OUTOFMEMORY;
    for (LONG i = 0; i < static_cast<LONG>(picked.size()); i++) {
      NbUiaProvider *p = new NbUiaProvider(sh_, resolved_epoch_, picked[static_cast<size_t>(i)]);
      (void)SafeArrayPutElement(sa, &i, static_cast<IUnknown *>(static_cast<IRawElementProviderSimple *>(p)));
      p->Release();  // SafeArrayPutElement holds its own reference.
    }
    *pRetVal = sa;
    return S_OK;
  }
  STDMETHODIMP get_CanSelectMultiple(BOOL *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = FALSE;
    NbAxNode n;
    NbSnapPtr snap;
    return Resolve(&snap, &n, UIA_SelectionPatternId);
  }
  STDMETHODIMP get_IsSelectionRequired(BOOL *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = FALSE;
    NbAxNode n;
    NbSnapPtr snap;
    return Resolve(&snap, &n, UIA_SelectionPatternId);
  }

  // ISelectionItemProvider (radio button). Select is an idempotent Press; nothing unchecks a radio.
  STDMETHODIMP Select() override {
    // The published selection can predate a queued Select on a sibling.
    return Enqueue(NB_AX_ACTION_PRESS, nullptr, UIA_SelectionItemPatternId);
  }
  STDMETHODIMP AddToSelection() override {
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, UIA_SelectionItemPatternId);
    if (FAILED(hr)) return hr;
    return nb_is_checked(n) ? S_OK : kInvalidOperation;
  }
  STDMETHODIMP RemoveFromSelection() override {
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, UIA_SelectionItemPatternId);
    if (FAILED(hr)) return hr;
    return !nb_is_checked(n) ? S_OK : kInvalidOperation;
  }
  STDMETHODIMP get_IsSelected(BOOL *pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, UIA_SelectionItemPatternId);
    if (FAILED(hr)) return hr;
    *pRetVal = nb_is_checked(n) ? TRUE : FALSE;
    return S_OK;
  }
  STDMETHODIMP get_SelectionContainer(IRawElementProviderSimple **pRetVal) override {
    if (pRetVal == nullptr) return E_INVALIDARG;
    *pRetVal = nullptr;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, UIA_SelectionItemPatternId);
    if (FAILED(hr)) return hr;
    const int32_t group = nb_radio_group_of(*snap, snap->index.at(packed_id_));
    if (group >= 0) {
      *pRetVal = static_cast<IRawElementProviderSimple *>(
          new NbUiaProvider(sh_, resolved_epoch_, snap->nodes[static_cast<size_t>(group)].packed_id));
    }
    return S_OK;
  }

 private:
  ~NbUiaProvider() = default;

  static void SetBstr(VARIANT *v, const wchar_t *s, UINT n) {
    v->vt = VT_BSTR;
    v->bstrVal = SysAllocStringLen(s, n);
  }
  static void SetBool(VARIANT *v, bool b) {
    v->vt = VT_BOOL;
    v->boolVal = b ? VARIANT_TRUE : VARIANT_FALSE;
  }

  // Binds this wrapper to the COMMITTED snapshot; any mismatch => kElementNotAvailable.
  HRESULT Resolve(NbSnapPtr *snap, NbAxNode *out, PATTERNID required = 0) {
    bool stale = false;
    {
      NbWinSrwReadGuard g(&sh_->lock);
      // The per-window root survives AX invalidation; node wrappers die with their epoch.
      stale = !sh_->alive || sh_->window_gen != window_gen_ || (!is_root() && sh_->epoch != epoch_);
      resolved_epoch_ = sh_->epoch;
      if (!stale) {
        *snap = sh_->committed;
        if (!is_root()) {
          if (!*snap) {
            stale = true;
          } else {
            auto it = (*snap)->index.find(packed_id_);
            if (it == (*snap)->index.end()) {
              stale = true;
            } else {
              *out = (*snap)->nodes[static_cast<size_t>(it->second)];
            }
          }
        }
      }
    }
    if (stale) return kElementNotAvailable;
    // A client may keep a pattern after the same node changes role.
    if (required != 0 && nb_choice_pattern(out->role) != required) return kNotSupported;
    nb_mark_queried(sh_);
    return S_OK;
  }

  HRESULT Enqueue(uint32_t kind, const std::string *utf8, PATTERNID required = 0) {
    if (is_root()) return kNotSupported;
    NbAxNode n;
    NbSnapPtr snap;
    const HRESULT hr = Resolve(&snap, &n, required);
    if (FAILED(hr)) return hr;
    if (nb_choice_pattern(n.role) != 0) {
      if ((n.flags & NB_AX_NODE_FLAG_ENABLED) == 0U) return kNotEnabled;
      if (kind == NB_AX_ACTION_FOCUS && (n.flags & NB_AX_NODE_FLAG_FOCUSABLE) == 0U) return kNotSupported;
    }
    if (kind == NB_AX_ACTION_PRESS && (n.flags & NB_AX_NODE_FLAG_PRESS) == 0U) return kNotSupported;
    NbWinAppContext *app = nullptr;
    uint32_t window_id = 0U;
    {
      NbWinSrwReadGuard g(&sh_->lock);
      app = sh_->app;
      window_id = sh_->window_id;
    }
    if (app == nullptr) return kElementNotAvailable;
    nb_win_ledger_push_ax_action(
        app, window_id, kind, snap ? snap->rev : 0U, packed_id_,
        (utf8 != nullptr) ? reinterpret_cast<const uint8_t *>(utf8->data()) : nullptr,
        (utf8 != nullptr) ? utf8->size() : 0U);
    return S_OK;
  }

  std::atomic<long> refs_{1};
  std::shared_ptr<NbAxShared> sh_;
  uint32_t window_gen_;
  uint32_t epoch_;
  uint32_t resolved_epoch_ = 0U;
  uint64_t packed_id_;
};

NbWinUiaState *nb_uia_of(int64_t window_handle) {
  NbWinWindowContext *win = reinterpret_cast<NbWinWindowContext *>(static_cast<uintptr_t>(window_handle));
  return (win != nullptr && win->alive) ? win->uia : nullptr;
}

struct NbCheckedChange {
  uint64_t packed_id;
  uint32_t role;
  bool checked;
};

struct NbNotify {
  bool focus = false;
  bool structure = false;
  std::vector<NbCheckedChange> checked;
};

// Checkable nodes present in both snapshots with the same role whose checked state flipped.
void nb_diff_checked(const NbAxSnapshot *prev, const NbAxSnapshot &next, std::vector<NbCheckedChange> *out) {
  if (prev == nullptr) return;
  for (const NbAxNode &b : next.nodes) {
    if (!nb_is_toggle_role(b.role) && b.role != NB_AX_ROLE_RADIO_BUTTON) continue;
    auto it = prev->index.find(b.packed_id);
    if (it == prev->index.end()) continue;
    const NbAxNode &a = prev->nodes[static_cast<size_t>(it->second)];
    if (a.role == b.role && nb_is_checked(a) != nb_is_checked(b)) {
      out->push_back(NbCheckedChange{b.packed_id, b.role, nb_is_checked(b)});
    }
  }
}

// Candidate -> committed. Caller holds sh->lock exclusively; notifications are raised later.
void nb_commit_locked(NbAxShared *sh, NbNotify *out) {
  if (!sh->candidate) return;
  const NbSnapPtr prev = sh->committed;
  const NbSnapPtr next = sh->candidate;
  sh->candidate.reset();
  sh->committed = next;
  if (sh->staged_rev != 0U && !nb_rev_is_newer(sh->staged_rev, next->rev)) {
    sh->staged_rev = 0U;
    sh->staged.clear();
    sh->staged_bytes = 0ULL;
  }
  const uint64_t prev_focus =
      (prev && prev->focused_idx >= 0) ? prev->nodes[static_cast<size_t>(prev->focused_idx)].packed_id : 0ULL;
  const uint64_t next_focus =
      (next->focused_idx >= 0) ? next->nodes[static_cast<size_t>(next->focused_idx)].packed_id : 0ULL;
  bool structure = !prev || prev->nodes.size() != next->nodes.size();
  if (!structure) {
    for (size_t i = 0; i < next->nodes.size(); i++) {
      const NbAxNode &a = prev->nodes[i];
      const NbAxNode &b = next->nodes[i];
      if (a.packed_id != b.packed_id || a.parent != b.parent || a.role != b.role) {
        structure = true;
        break;
      }
    }
  }
  const bool focus = (prev_focus != next_focus);
  if (sh->in_live_sizing) {
    sh->pending_focus = sh->pending_focus || focus;
    sh->pending_structure = sh->pending_structure || structure;
    if (!sh->pending_checked_armed) {
      sh->pending_checked_armed = true;
      sh->pending_checked_base = prev;
    }
    return;
  }
  out->focus = focus;
  out->structure = structure;
  nb_diff_checked(prev.get(), *next, &out->checked);
}

void nb_raise(const std::shared_ptr<NbAxShared> &sh, NbUiaProvider *root, const NbNotify &n) {
  if (!n.focus && !n.structure && n.checked.empty()) return;
  HWND hwnd = nullptr;
  uint64_t focus_pk = 0ULL;
  uint32_t epoch = 0U;
  {
    NbWinSrwWriteGuard g(&sh->lock);
    sh->notifications_raised +=
        (n.focus ? 1 : 0) + (n.structure ? 1 : 0) + static_cast<int32_t>(n.checked.size());
    hwnd = sh->hwnd;
    epoch = sh->epoch;
    if (sh->committed && sh->committed->focused_idx >= 0) {
      focus_pk = sh->committed->nodes[static_cast<size_t>(sh->committed->focused_idx)].packed_id;
    }
  }
  if (hwnd == nullptr || root == nullptr || !UiaClientsAreListening()) return;
  if (n.structure) {
    (void)UiaRaiseStructureChangedEvent(
        static_cast<IRawElementProviderSimple *>(root), StructureChangeType_ChildrenInvalidated, nullptr, 0);
  }
  for (const NbCheckedChange &c : n.checked) {
    NbUiaProvider *p = new NbUiaProvider(sh, epoch, c.packed_id);
    IRawElementProviderSimple *simple = static_cast<IRawElementProviderSimple *>(p);
    VARIANT before;
    VARIANT after;
    VariantInit(&before);
    VariantInit(&after);
    if (c.role == NB_AX_ROLE_RADIO_BUTTON) {
      before.vt = after.vt = VT_BOOL;
      before.boolVal = c.checked ? VARIANT_FALSE : VARIANT_TRUE;
      after.boolVal = c.checked ? VARIANT_TRUE : VARIANT_FALSE;
      (void)UiaRaiseAutomationPropertyChangedEvent(simple, UIA_SelectionItemIsSelectedPropertyId, before, after);
      if (c.checked) (void)UiaRaiseAutomationEvent(simple, UIA_SelectionItem_ElementSelectedEventId);
    } else {
      before.vt = after.vt = VT_I4;
      before.lVal = c.checked ? ToggleState_Off : ToggleState_On;
      after.lVal = c.checked ? ToggleState_On : ToggleState_Off;
      (void)UiaRaiseAutomationPropertyChangedEvent(simple, UIA_ToggleToggleStatePropertyId, before, after);
    }
    p->Release();
  }
  if (n.focus && focus_pk != 0ULL) {
    NbUiaProvider *p = new NbUiaProvider(sh, epoch, focus_pk);
    (void)UiaRaiseAutomationEvent(static_cast<IRawElementProviderSimple *>(p), UIA_AutomationFocusChangedEventId);
    p->Release();
  }
}

// Full NBAX v1/v2 validation before any live state mutation. Returns nullptr on reject.
NbSnapPtr nb_validate(NbAxShared *sh, const uint8_t *bytes, int32_t byte_len) {
  if (bytes == nullptr || byte_len < static_cast<int32_t>(NB_AX_HEADER_BYTES) ||
      byte_len > static_cast<int32_t>(NB_AX_MAX_TOTAL_BYTES)) {
    return nullptr;
  }
  NbAxHeader hdr;
  std::memcpy(&hdr, bytes, sizeof(hdr));
  if (hdr.magic != NB_AX_MAGIC || !nb_ax_valid_version(hdr.version) || hdr.hdr_bytes != NB_AX_HEADER_BYTES ||
      hdr.node_count > NB_AX_MAX_NODES) {
    return nullptr;
  }
  const uint64_t pool_off =
      static_cast<uint64_t>(NB_AX_HEADER_BYTES) + static_cast<uint64_t>(hdr.node_count) * NB_AX_RECORD_BYTES;
  if (static_cast<uint64_t>(hdr.str_pool_off) != pool_off || (hdr.str_pool_off & 7U) != 0U) return nullptr;
  if (static_cast<uint64_t>(hdr.total_bytes) != static_cast<uint64_t>(static_cast<uint32_t>(byte_len)) ||
      hdr.total_bytes < hdr.str_pool_off) {
    return nullptr;
  }
  const uint32_t pool_bytes = hdr.total_bytes - hdr.str_pool_off;
  if (pool_bytes > NB_AX_STR_POOL_MAX_BYTES || (pool_bytes & 1U) != 0U) return nullptr;
  if (hdr.focused_idx < -1 || hdr.focused_idx >= static_cast<int32_t>(hdr.node_count)) return nullptr;
  const uint32_t rev = hdr.rev_flags & NB_AX_REV_MASK;
  if (!nb_rev_is_newer(rev, nb_latest_rev_locked(sh))) return nullptr;
  const NbAxSnapshot *baseline = sh->candidate ? sh->candidate.get() : sh->committed.get();
  const uint8_t *rec_base = bytes + NB_AX_HEADER_BYTES;
  const uint8_t *pool = bytes + hdr.str_pool_off;
  auto snap = std::make_shared<NbAxSnapshot>();
  snap->rev = rev;
  snap->focused_idx = hdr.focused_idx;
  snap->nodes.resize(hdr.node_count);
  snap->index.reserve(hdr.node_count);
  int32_t focused_count = 0;
  int32_t focused_at = -1;
  for (uint32_t i = 0U; i < hdr.node_count; i++) {
    NbAxNodeRecord rec;
    std::memcpy(&rec, rec_base + static_cast<size_t>(i) * sizeof(NbAxNodeRecord), sizeof(rec));
    if (rec.packed_id == 0ULL) return nullptr;
    if (!snap->index.emplace(rec.packed_id, static_cast<int32_t>(i)).second) return nullptr;
    if (rec.parent_idx < -1 || rec.parent_idx >= static_cast<int32_t>(i)) return nullptr;
    if (!nb_ax_valid_role_flags(hdr.version, rec.role, rec.flags)) return nullptr;
    if (!std::isfinite(rec.x) || !std::isfinite(rec.y) || !std::isfinite(rec.w) || !std::isfinite(rec.h) ||
        rec.w < 0.0f || rec.h < 0.0f) {
      return nullptr;
    }
    if ((rec.flags & NB_AX_NODE_FLAG_FOCUSED) != 0U) {
      focused_count += 1;
      focused_at = static_cast<int32_t>(i);
    }
    if (rec.label_cu > NB_AX_MAX_LABEL_CU || (rec.label_off & 1U) != 0U ||
        static_cast<uint64_t>(rec.label_off) + static_cast<uint64_t>(rec.label_cu) * 2ULL > pool_bytes) {
      return nullptr;
    }
    NbAxNode &n = snap->nodes[i];
    const uint32_t vmode = (rec.flags >> 4) & 3U;
    if (vmode == NB_AX_VALUE_MODE_EMPTY) {
      if (rec.value_off != 0U || rec.value_cu != 0U || rec.value_total_cu != 0U) return nullptr;
    } else if (vmode == NB_AX_VALUE_MODE_INLINE) {
      if ((rec.value_off & 1U) != 0U || rec.value_cu != rec.value_total_cu ||
          static_cast<uint64_t>(rec.value_cu) * 2ULL > NB_AX_MAX_INLINE_VALUE_BYTES ||
          static_cast<uint64_t>(rec.value_off) + static_cast<uint64_t>(rec.value_cu) * 2ULL > pool_bytes) {
        return nullptr;
      }
      n.value = std::make_shared<const std::vector<uint16_t>>(nb_decode_utf16(pool + rec.value_off, rec.value_cu));
    } else if (vmode == NB_AX_VALUE_MODE_UNCHANGED) {
      if (rec.value_off != 0U || rec.value_cu != 0U || rec.value_total_cu == 0U) return nullptr;
      if (baseline == nullptr) return nullptr;
      auto it = baseline->index.find(rec.packed_id);
      if (it == baseline->index.end()) return nullptr;
      const NbAxNode &old = baseline->nodes[static_cast<size_t>(it->second)];
      if (!old.value || old.value->size() != rec.value_total_cu) return nullptr;
      n.value = old.value;
    } else {
      if (rec.value_off != 0U || rec.value_cu != 0U || rec.value_total_cu == 0U) return nullptr;
      if (sh->staged_rev != rev) return nullptr;
      auto it = sh->staged.find(rec.packed_id);
      if (it == sh->staged.end() || it->second.total_cu != rec.value_total_cu ||
          it->second.received_cu != it->second.total_cu) {
        return nullptr;
      }
      n.value = std::make_shared<const std::vector<uint16_t>>(nb_decode_utf16(
          reinterpret_cast<const uint8_t *>(it->second.data.data()), it->second.total_cu));
    }
    if (rec.sel_start < 0 || rec.sel_len < 0 ||
        static_cast<uint64_t>(rec.sel_start) + static_cast<uint64_t>(rec.sel_len) > rec.value_total_cu) {
      return nullptr;
    }
    n.packed_id = rec.packed_id;
    n.parent = rec.parent_idx;
    n.role = rec.role;
    n.x = rec.x;
    n.y = rec.y;
    n.w = rec.w;
    n.h = rec.h;
    n.flags = rec.flags;
    n.sel_start = rec.sel_start;
    n.sel_len = rec.sel_len;
    n.row_index = rec.row_index;
    n.row_count = rec.row_count;
    n.label = nb_decode_utf16(pool + rec.label_off, rec.label_cu);
    if (rec.parent_idx >= 0) {
      snap->nodes[static_cast<size_t>(rec.parent_idx)].children.push_back(static_cast<int32_t>(i));
    } else {
      snap->roots.push_back(static_cast<int32_t>(i));
    }
  }
  if (hdr.focused_idx == -1) {
    if (focused_count != 0) return nullptr;
  } else if (focused_count != 1 || focused_at != hdr.focused_idx) {
    return nullptr;
  }
  return snap;
}

void nb_invalidate_locked(NbAxShared *sh) {
  sh->committed.reset();
  sh->candidate.reset();
  sh->staged.clear();
  sh->staged_rev = 0U;
  sh->staged_bytes = 0ULL;
  sh->pending_focus = false;
  sh->pending_structure = false;
  sh->pending_checked_armed = false;
  sh->pending_checked_base.reset();
  sh->active = false;
  sh->epoch += 1U;
  if (sh->epoch == 0U) sh->epoch = 1U;
}

}  // namespace

// ---------------------------------------------------------------------------
// Lane B private helpers (window.cpp / tests)
// ---------------------------------------------------------------------------

void nb_win_uia_on_submit_begin(NbWinWindowContext *win) {
  if (win == nullptr || win->uia == nullptr) return;
  NbWinSrwWriteGuard g(&win->uia->shared->lock);
  win->uia->shared->last_submit_accepted = false;
}

void nb_win_uia_on_window_moved(NbWinWindowContext *win) {
  if (win == nullptr || win->uia == nullptr) return;
  NbAxShared *sh = win->uia->shared.get();
  NbWinSrwWriteGuard g(&sh->lock);
  if (!sh->accepted_valid || std::fabs(sh->accepted_scale - win->scale_factor) > 1e-4f) return;
  sh->accepted_origin_x = win->client_origin_x_px;
  sh->accepted_origin_y = win->client_origin_y_px;
}

void nb_win_uia_on_live_sizing_end(NbWinWindowContext *win) {
  if (win == nullptr || win->uia == nullptr) return;
  NbNotify n;
  {
    NbAxShared *sh = win->uia->shared.get();
    NbWinSrwWriteGuard g(&sh->lock);
    sh->in_live_sizing = false;
    n.focus = sh->pending_focus;
    n.structure = sh->pending_structure;
    sh->pending_focus = false;
    sh->pending_structure = false;
    if (sh->pending_checked_armed && sh->committed) {
      nb_diff_checked(sh->pending_checked_base.get(), *sh->committed, &n.checked);
    }
    sh->pending_checked_armed = false;
    sh->pending_checked_base.reset();
  }
  nb_raise(win->uia->shared, win->uia->root, n);
}

// Test-only: the fragment root of a (logical) window, AddRef'd.
IRawElementProviderFragmentRoot *nb_win_uia_test_root(NbWinWindowContext *win) {
  if (win == nullptr || win->uia == nullptr || win->uia->root == nullptr) return nullptr;
  win->uia->root->AddRef();
  return static_cast<IRawElementProviderFragmentRoot *>(win->uia->root);
}

int32_t nb_win_uia_test_notification_count(NbWinWindowContext *win) {
  if (win == nullptr || win->uia == nullptr) return 0;
  NbWinSrwReadGuard g(&win->uia->shared->lock);
  return win->uia->shared->notifications_raised;
}

// ---------------------------------------------------------------------------
// nb_win_internal.h contract
// ---------------------------------------------------------------------------

void nb_win_uia_init_window(NbWinWindowContext *win) {
  if (win == nullptr || win->uia != nullptr) return;
  NbWinUiaState *st = new NbWinUiaState();
  st->shared = std::make_shared<NbAxShared>();
  st->shared->app = win->app;
  st->shared->window_id = win->window_id;
  st->shared->window_gen = win->window_gen;
  st->shared->hwnd = win->hwnd;
  st->root = new NbUiaProvider(st->shared, st->shared->epoch, 0ULL);
  win->uia = st;
}

void nb_win_uia_shutdown_window(NbWinWindowContext *win) {
  if (win == nullptr || win->uia == nullptr) return;
  NbWinUiaState *st = win->uia;
  win->uia = nullptr;
  HWND hwnd = nullptr;
  {
    NbWinSrwWriteGuard g(&st->shared->lock);
    hwnd = st->shared->hwnd;
    nb_invalidate_locked(st->shared.get());
    st->shared->alive = false;
    st->shared->app = nullptr;
    st->shared->hwnd = nullptr;
  }
  if (hwnd != nullptr && st->root != nullptr) {
    (void)UiaReturnRawElementProvider(hwnd, 0, 0, nullptr);
    (void)UiaDisconnectProvider(static_cast<IRawElementProviderSimple *>(st->root));
  }
  if (st->root != nullptr) st->root->Release();
  delete st;
}

void nb_win_uia_on_frame_accepted(NbWinWindowContext *win) {
  if (win == nullptr || win->uia == nullptr) return;
  NbNotify n;
  {
    NbAxShared *sh = win->uia->shared.get();
    NbWinSrwWriteGuard g(&sh->lock);
    sh->last_submit_accepted = true;
    sh->accepted_valid = true;
    sh->accepted_origin_x = win->client_origin_x_px;
    sh->accepted_origin_y = win->client_origin_y_px;
    sh->accepted_scale = (win->scale_factor > 0.0f) ? win->scale_factor : 1.0f;
    sh->in_live_sizing = win->in_live_sizing;
    nb_commit_locked(sh, &n);
  }
  nb_raise(win->uia->shared, win->uia->root, n);
}

bool nb_win_uia_handle_getobject(NbWinWindowContext *win, WPARAM wparam, LPARAM lparam, LRESULT *out_result) {
  if (win == nullptr || win->uia == nullptr || out_result == nullptr || win->hwnd == nullptr) return false;
  if (static_cast<long>(lparam) != static_cast<long>(UiaRootObjectId)) return false;
  nb_mark_queried(win->uia->shared);
  *out_result = UiaReturnRawElementProvider(
      win->hwnd, wparam, lparam, static_cast<IRawElementProviderSimple *>(win->uia->root));
  return true;
}

// ---------------------------------------------------------------------------
// Public C ABI
// ---------------------------------------------------------------------------

extern "C" {

int32_t nb_host_window_ax_is_active(int64_t window_handle) {
  NbWinUiaState *st = nb_uia_of(window_handle);
  if (st == nullptr) return 0;
  NbWinSrwReadGuard g(&st->shared->lock);
  return (st->shared->alive && st->shared->active) ? 1 : 0;
}

int32_t nb_host_window_ax_check_inactivity(int64_t window_handle, uint64_t now_ns) {
  NbWinUiaState *st = nb_uia_of(window_handle);
  if (st == nullptr) return 0;
  NbAxShared *sh = st->shared.get();
  {
    NbWinSrwReadGuard g(&sh->lock);
    if (!sh->alive || !sh->active) return 0;
  }
  BOOL screen_reader = FALSE;
  (void)SystemParametersInfoW(SPI_GETSCREENREADER, 0, &screen_reader, 0);
  if (screen_reader) return 0;
  NbWinAppContext *app = nullptr;
  uint32_t window_id = 0U;
  {
    NbWinSrwWriteGuard g(&sh->lock);
    if (!sh->active || now_ns < sh->last_query_ns || now_ns - sh->last_query_ns < kAxInactivityNs) return 0;
    nb_invalidate_locked(sh);
    app = sh->app;
    window_id = sh->window_id;
  }
  if (app != nullptr) nb_win_ledger_purge_ax_actions(app, window_id);
  return 1;
}

int32_t nb_host_window_ax_stage_value_chunk(
    int64_t window_handle, uint32_t rev, uint64_t packed_id, uint32_t offset_cu,
    const uint16_t *utf16_ptr, uint32_t len_cu, uint32_t total_cu) {
  const uint32_t clean_rev = rev & NB_AX_REV_MASK;
  if (clean_rev == 0U || packed_id == 0ULL || total_cu == 0U || (len_cu > 0U && utf16_ptr == nullptr)) {
    return 0;
  }
  if (static_cast<uint64_t>(offset_cu) + len_cu > total_cu) return 0;
  const uint64_t total_bytes = static_cast<uint64_t>(total_cu) * 2ULL;
  if (total_bytes > kAxMaxStagedValueBytes) return 0;
  NbWinUiaState *st = nb_uia_of(window_handle);
  if (st == nullptr) return 0;
  NbAxShared *sh = st->shared.get();
  NbWinSrwWriteGuard g(&sh->lock);
  if (!sh->alive || !nb_rev_is_newer(clean_rev, nb_latest_rev_locked(sh))) return 0;
  if (sh->staged_rev != 0U && clean_rev != sh->staged_rev) {
    if (!nb_rev_is_newer(clean_rev, sh->staged_rev)) return 0;
    sh->staged.clear();
    sh->staged_bytes = 0ULL;
    sh->staged_rev = clean_rev;
  } else if (sh->staged_rev == 0U) {
    sh->staged_rev = clean_rev;
  }
  auto it = sh->staged.find(packed_id);
  if (offset_cu == 0U) {
    if (it != sh->staged.end()) return 0;  // Duplicate start chunk.
    if (sh->staged_bytes + total_bytes > kAxMaxStagedWindowBytes) return 0;
    NbAxStaged v;
    v.total_cu = total_cu;
    v.data.reserve(total_cu);
    it = sh->staged.emplace(packed_id, std::move(v)).first;
    sh->staged_bytes += total_bytes;
  } else if (it == sh->staged.end() || it->second.total_cu != total_cu || it->second.received_cu != offset_cu) {
    return 0;  // Non-contiguous or mismatched total.
  }
  if (len_cu > 0U) {
    it->second.data.insert(it->second.data.end(), utf16_ptr, utf16_ptr + len_cu);
    it->second.received_cu += len_cu;
  }
  return 1;
}

int32_t nb_host_window_publish_ax_snapshot(int64_t window_handle, const uint8_t *bytes, int32_t byte_len) {
  NbWinUiaState *st = nb_uia_of(window_handle);
  if (st == nullptr) return 0;
  NbNotify n;
  {
    NbAxShared *sh = st->shared.get();
    NbWinSrwWriteGuard g(&sh->lock);
    if (!sh->alive) return 0;
    NbSnapPtr snap = nb_validate(sh, bytes, byte_len);
    if (!snap) return 0;
    sh->candidate = snap;
    // A snapshot published right after an Accepted frame describes that frame.
    if (sh->last_submit_accepted) nb_commit_locked(sh, &n);
  }
  nb_raise(st->shared, st->root, n);
  return 1;
}

int32_t nb_win_test_query_uia_node_screen_rect(
    int64_t window_handle, uint64_t packed_id, int32_t *out_ltrb4, uint32_t *out_rev) {
  NbWinUiaState *st = nb_uia_of(window_handle);
  if (st == nullptr || out_ltrb4 == nullptr || packed_id == 0ULL) return 0;
  NbAxShared *sh = st->shared.get();
  NbWinSrwReadGuard g(&sh->lock);
  if (!sh->committed || !sh->accepted_valid) return 0;
  auto it = sh->committed->index.find(packed_id);
  if (it == sh->committed->index.end()) return 0;
  nb_rect_px(sh, sh->committed->nodes[static_cast<size_t>(it->second)], out_ltrb4);
  if (out_rev != nullptr) *out_rev = sh->committed->rev;
  return 1;
}

}  // extern "C"
