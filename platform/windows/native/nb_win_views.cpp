#include "nb_win_views.h"
#include <d3dcompiler.h>
#include <dcomp.h>
#include <dwmapi.h>
#include <versionhelpers.h>
#include <windowsx.h>
#include <imm.h>

#include <deque>
#include <cmath>
#include <algorithm>
#include <cstring>
#include <cstdio>
#include <memory>

#ifdef _MSC_VER
#pragma comment(lib, "dcomp.lib")
#endif

namespace {
using Microsoft::WRL::ComPtr;
#define TRY(call)                        \
  do {                                   \
    HRESULT result_ = (call);            \
    if (FAILED(result_)) return result_; \
  } while (0)

struct Placement {
  uint64_t id;
  uint32_t command;
  bool inert;
  float x, y, w, h, left, top, width, height, opacity, zoom;
  std::vector<float> regions;
};

struct Frame {
  uint32_t id = 0, metrics = 0;
  float scale = 0;
  std::vector<Placement> rows;
};

struct Slot {
  HWND hwnd;
  uint64_t packed;
  bool retired = false;
  ComPtr<IDCompositionVisual> visual;
  HWND last = nullptr;
  HFONT font = nullptr;
  UINT dpi = 0;
};

bool isEdit(HWND w) {
  wchar_t name[16]{};
  GetClassNameW(w, name, 16);
  return lstrcmpiW(name, L"EDIT") == 0;
}

bool usable(HWND w) { return (GetWindowLongPtrW(w, GWL_STYLE) & WS_VISIBLE) && IsWindowEnabled(w); }
std::vector<HWND> tabStops(HWND root) {
  std::vector<HWND> result;
  auto walk = [&](auto& self, HWND w) -> void {
    if (!usable(w)) return;
    if (GetWindowLongPtrW(w, GWL_STYLE) & WS_TABSTOP) result.push_back(w);
    for (HWND c = GetWindow(w, GW_CHILD); c; c = GetWindow(c, GW_HWNDNEXT)) self(self, c);
  };
  walk(walk, root);
  return result;
}

// First the visible clip, then the interactive regions painted after it.
bool contains(const Placement& p, float x, float y) {
  if (p.inert) return false;
  const float *a = p.regions.data(), *end = a + p.regions.size();
  bool base = true;
  while (end - a >= 5) {
    bool inside = x >= a[0] && y >= a[1] && x < a[0] + a[2] && y < a[1] + a[3];
    int rounds = int(a[4]);
    a += 5;
    if (rounds < 0 || rounds > (end - a) / 8) return false;
    for (; rounds; --rounds, a += 8) {
      float u = x - a[0], v = y - a[1];
      int c = u < a[2] / 2 ? (v < a[3] / 2 ? 4 : 7) : (v < a[3] / 2 ? 5 : 6);
      float r = std::min(a[c], std::min(a[2], a[3]) * 0.5f);
      float dx = std::max(0.f, r - std::min(u, a[2] - u)), dy = std::max(0.f, r - std::min(v, a[3] - v));
      if (dx * dx + dy * dy > r * r) inside = false;
    }
    if (inside != base) return false;
    base = false;
  }
  return !base && a == end;
}

// DWM blends encoded channels. Match the Metal correction for translucent
// scene pixels above an unknown background, exactly for black over white.
constexpr char correction[] = R"(
struct V { float4 pos : SV_Position; float2 uv : TEXCOORD; };
V vs(uint id:SV_VertexID) {
  V v;
  v.uv = float2(id & 1, id >> 1);
  v.pos=float4(v.uv*float2(2,-2)+float2(-1,1),0,1);
  return v;
}
Texture2D<float4> scene;
float enc(float x) {
  return x<=0.0031308 ? 12.92*x : 1.055*pow(max(0,x),1.0/2.4)-0.055;
}
float4 ps(V v):SV_Target {
  uint w,h;
  scene.GetDimensions(w,h);
  float4 p=scene.Load(int3(v.uv*float2(w,h),0));
  if (p.a==0 || p.a==1) discard;
  float3 c=saturate(p.rgb/p.a);
  c=float3(enc(c.r),enc(c.g),enc(c.b));
  float a=lerp(1-enc(1-p.a),enc(p.a),dot(c,float3(.2126,.7152,.0722)));
  return float4(c*a,a);
}
)";

// The wait can outlive its window. Never capture a device or a window in the worker.
struct Fence {
  HANDLE done = CreateEventW(nullptr, TRUE, TRUE, nullptr);
  HRESULT(WINAPI* wait)() = nullptr;
  HRESULT hr = S_OK;
  ~Fence() {
    if (done) CloseHandle(done);
  }
  static void CALLBACK run(PTP_CALLBACK_INSTANCE, void* data) {
    std::unique_ptr<std::shared_ptr<Fence>> job(static_cast<std::shared_ptr<Fence>*>(data));
    auto& f = **job;
    f.hr = f.wait();
    SetEvent(f.done);
  }
};
thread_local std::unordered_map<HWINEVENTHOOK, HWND> observers;
void CALLBACK changed(HWINEVENTHOOK hook, DWORD event, HWND w, LONG object, LONG, DWORD, DWORD) {
  auto it = observers.find(hook);
  if (it != observers.end() && w && (object == OBJID_WINDOW || event == EVENT_OBJECT_FOCUS) &&
      (event == EVENT_OBJECT_DESTROY || IsChild(it->second, w)))
    PostMessageW(it->second, NB_AX_REFRESH, 0, 0);
}
struct Plane final : NbWinViews {
  NbWinWindowContext* win;
  std::unordered_map<uint64_t, Slot> slots;
  Frame staged, accepted;
  ComPtr<ID3D11Device> gpu;
  ComPtr<IDCompositionDevice> device;
  ComPtr<IDCompositionTarget> target;
  ComPtr<IDCompositionVisual> root, top, backing;
  uint32_t clear = 0;
  ComPtr<IDCompositionSurface> surface;
  ComPtr<ID3D11VertexShader> vertex;
  ComPtr<ID3D11PixelShader> pixel;
  UINT width = 0, height = 0;

  std::deque<std::pair<float, float>> presses;
  HWND hover = nullptr, lastClick = nullptr;
  UINT button = 0;
  DWORD time = 0;
  POINT at{};
  bool forwarding = false, reserved[256]{};
  bool installed = false, internalTab = false;
  uint64_t wanted = 0;

  HWINEVENTHOOK hook = nullptr;
  bool trace = false;
  std::deque<uint64_t> failed;
  std::shared_ptr<Fence> fence = std::make_shared<Fence>();
  HRESULT pace() override {
    auto& f = *fence;
    LARGE_INTEGER start{}, now{}, hz{};
    QueryPerformanceFrequency(&hz);
    QueryPerformanceCounter(&start);
    HRESULT hr = E_FAIL;
    if (f.done && WaitForSingleObject(f.done, 0) == WAIT_OBJECT_0) {
      ResetEvent(f.done);
      f.wait = flush ? flush : DwmFlush;
      auto* job = new std::shared_ptr<Fence>(fence);
      if (!TrySubmitThreadpoolCallback(Fence::run, job, nullptr)) {
        delete job;
        SetEvent(f.done);
      } else {
        hr = WaitForSingleObject(f.done, 50) == WAIT_OBJECT_0 ? f.hr : HRESULT_FROM_WIN32(ERROR_TIMEOUT);
      }
    }
    if (FAILED(hr)) {
      QueryPerformanceCounter(&now);
      auto elapsed = (now.QuadPart - start.QuadPart) * 1000 / hz.QuadPart;
      if (elapsed < 16) Sleep(DWORD(16 - elapsed));
    }
    return hr;
  }
  void fail(uint64_t id) {
    Slot* s = live(id);
    if (!s) return;
    s->retired = true;
    failed.push_back(id);
    nb_win_window_notify_surface_changed(win->app);
  }
  ~Plane() override {
    if (hook) {
      observers.erase(hook);
      UnhookWinEvent(hook);
    }
    for (auto& pair : slots) {
      auto& s = pair.second;
      if (s.hwnd) DestroyWindow(s.hwnd);
      if (s.font) DeleteObject(s.font);
    }
    if (installed) --win->app->view_windows;
  }
  Slot* live(uint64_t id) {
    auto it = slots.find(id);
    return it == slots.end() || it->second.retired ? nullptr : &it->second;
  }
  Placement* interactive(uint64_t id) {
    for (auto& p : accepted.rows)
      if (p.id == id && !p.inert && live(id)) return &p;
    return nullptr;
  }
  uint64_t owner(HWND hwnd) {
    if (hwnd)
      for (auto& item : slots) {
        auto& s = item.second;
        if (hwnd == s.hwnd || IsChild(s.hwnd, hwnd)) return item.first;
      }
    return 0;
  }
  void reconcile(uint64_t id, int action = 7) {
    wanted = id;
    if (GetActiveWindow() != win->hwnd) return;
    HWND focus = GetFocus();
    if (!interactive(id)) {
      if (owner(focus)) SetFocus(win->hwnd);
      return;
    }
    Slot& s = slots.at(id);
    if (action == 7 && owner(focus) == id) return;
    auto stops = tabStops(s.hwnd);
    if (stops.empty()) return;
    HWND next = action == 5 ? stops.back() : stops.front();
    if (action == 7 && owner(s.last) == id && IsWindowEnabled(s.last) && IsWindowVisible(s.last))
      next = s.last;
    SetFocus(next);
    s.last = next;
  }

  POINT screen(const Placement& p, POINT pt) {
    RECT r{};
    GetWindowRect(slots.at(p.id).hwnd, &r);
    return {r.left + LONG(std::floor((float(pt.x) - p.x) * float(r.right - r.left) / p.w)),
            r.top + LONG(std::floor((float(pt.y) - p.y) * float(r.bottom - r.top) / p.h))};
  }
  HWND hit(POINT& pt, LRESULT& code) {
    auto walk = [&](auto& self, HWND w) -> HWND {
      RECT r{};
      if (!usable(w) || !GetWindowRect(w, &r) || !PtInRect(&r, pt)) return nullptr;
      LRESULT area = SendMessageW(w, WM_NCHITTEST, 0, MAKELPARAM(pt.x, pt.y));
      if (area <= HTNOWHERE) return nullptr;
      if (area == HTCLIENT)
        for (HWND c = GetWindow(w, GW_CHILD); c; c = GetWindow(c, GW_HWNDNEXT)) {
          if (auto targetWindow = self(self, c)) return targetWindow;
        }
      code = area;
      return w;
    };
    for (auto& p : accepted.rows) {
      Slot* s = live(p.id);
      if (!s || !contains(p, float(pt.x), float(pt.y))) continue;
      pt = screen(p, pt);
      return walk(walk, s->hwnd);
    }
    return nullptr;
  }
  bool pointer(UINT msg, WPARAM wp, LPARAM lp, LRESULT& result) override {
    if (msg == NB_AX_HIT) {
      POINT pt{LONG(wp), LONG(lp)};
      LRESULT code = 0;
      result = reinterpret_cast<LRESULT>(hit(pt, code));
      return true;
    }
    if (msg == NB_AX_REFRESH) {
      nb_win_uia_refresh_views(win);
      return true;
    }
    if (msg == WM_PARENTNOTIFY && LOWORD(wp) == WM_DESTROY) {
      for (auto& pair : slots)
        if (pair.second.hwnd == reinterpret_cast<HWND>(lp)) {
          fail(pair.first);
          pair.second.hwnd = nullptr;
        }
    }
    bool cursor = msg == WM_SETCURSOR, wheel = msg == WM_MOUSEWHEEL || msg == WM_MOUSEHWHEEL;
    if (forwarding) return cursor;
    if (msg == WM_MOUSELEAVE) {
      if (hover) SendMessageW(hover, WM_MOUSELEAVE, 0, 0);
      hover = nullptr;
      return false;
    }
    if (!cursor && (msg < WM_MOUSEFIRST || msg > WM_MOUSELAST)) return false;
    HWND parent = win->hwnd;
    if (GetCapture() == parent || (cursor && LOWORD(lp) != HTCLIENT)) return false;
    POINT point{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
    if (cursor) GetCursorPos(&point);
    if (cursor || wheel) ScreenToClient(parent, &point);
    POINT pt = point;
    LRESULT code = HTCLIENT;
    HWND w = hit(pt, code);
    if (msg == WM_MOUSEMOVE && w != hover) {
      if (hover) SendMessageW(hover, WM_MOUSELEAVE, 0, 0);
      hover = w;
      if (w) {
        TRACKMOUSEEVENT t{sizeof(t), TME_LEAVE, parent, 0};
        TrackMouseEvent(&t);
      }
    }
    if (!w) return false;
    if (msg == WM_LBUTTONDOWN || msg == WM_MBUTTONDOWN || msg == WM_RBUTTONDOWN ||
        msg == WM_XBUTTONDOWN) {
      if (msg == WM_LBUTTONDOWN) {
        presses.emplace_back(float(point.x) / accepted.scale, float(point.y) / accepted.scale);
        nb_win_window_notify_surface_changed(win->app);
      }
      // The parent class deliberately has no CS_DBLCLKS.
      DWORD now = GetTickCount();
      if ((GetClassLongPtrW(w, GCL_STYLE) & CS_DBLCLKS) && w == lastClick && button == msg &&
          now - time <= GetDoubleClickTime() &&
          2 * std::abs(point.x - at.x) <= GetSystemMetrics(SM_CXDOUBLECLK) &&
          2 * std::abs(point.y - at.y) <= GetSystemMetrics(SM_CYDOUBLECLK)) {
        msg += 2;
        lastClick = nullptr;
      } else {
        lastClick = w;
        button = msg;
        time = now;
        at = point;
      }
    }
    forwarding = true;
    if (cursor)
      result = SendMessageW(w, msg, reinterpret_cast<WPARAM>(w), MAKELPARAM(code, HIWORD(lp)));
    else if (wheel)
      result = SendMessageW(w, msg, wp, lp);
    else if (code != HTCLIENT) {
      UINT nc = msg >= WM_XBUTTONDOWN ? WM_NCXBUTTONDOWN + (msg - WM_XBUTTONDOWN)
                                      : WM_NCMOUSEMOVE + (msg - WM_MOUSEMOVE);
      result = SendMessageW(w, nc, MAKEWPARAM(code, HIWORD(wp)), MAKELPARAM(pt.x, pt.y));
    } else {
      ScreenToClient(w, &pt);
      result = SendMessageW(w, msg, wp, MAKELPARAM(pt.x, pt.y));
    }
    forwarding = false;
    return true;
  }

  // Run before TranslateMessage, so an app shortcut cannot also type into EDIT.
  bool translate(MSG& m) override {
    auto id = owner(m.hwnd);
    auto* p = interactive(id);
    if (m.message == WM_MOUSELEAVE && id && hover == m.hwnd) {
      POINT pt{};
      GetCursorPos(&pt);
      ScreenToClient(win->hwnd, &pt);
      LRESULT code = 0;
      if (hit(pt, code) == m.hwnd) return true;
    }
    if (m.message >= WM_MOUSEFIRST && m.message <= WM_MOUSELAST && id &&
        (!p || GetCapture() != m.hwnd)) {
      m.hwnd = win->hwnd;
      if (m.message != WM_MOUSEWHEEL && m.message != WM_MOUSEHWHEEL) {
        POINT pt = m.pt;
        ScreenToClient(m.hwnd, &pt);
        m.lParam = MAKELPARAM(pt.x, pt.y);
      }
      return false;
    }
    if (!p) return false;
    if (m.message == WM_MOUSEWHEEL || m.message == WM_MOUSEHWHEEL) {
      m.hwnd = win->hwnd;
      return false;
    }
    if (m.message >= WM_MOUSEFIRST && m.message <= WM_MOUSELAST && m.hwnd == GetCapture()) {
      POINT pt = m.pt;
      ScreenToClient(win->hwnd, &pt);
      pt = screen(*p, pt);
      ScreenToClient(m.hwnd, &pt);
      m.lParam = MAKELPARAM(pt.x, pt.y);
      return false;
    }
    if ((m.message == WM_SYSKEYDOWN || m.message == WM_SYSKEYUP || m.message == WM_KEYDOWN ||
         m.message == WM_KEYUP) &&
        (m.wParam == VK_MENU || m.wParam == VK_F10)) {
      // Alt+numpad emits WM_CHAR to the original EDIT on key-up.
      TranslateMessage(&m);
      SendMessageW(win->hwnd, m.message, m.wParam, m.lParam);
      return true;
    }
    if (m.message != WM_KEYDOWN && m.message != WM_KEYUP) return false;
    const auto vk = m.wParam;
    if (vk == VK_PROCESSKEY || vk >= 256 || (GetKeyState(VK_MENU) & 0x8000)) return false;
    HIMC im = ImmGetContext(m.hwnd);
    bool composing = im && ImmGetCompositionStringW(im, GCS_COMPSTR, nullptr, 0) > 0;
    if (im) ImmReleaseContext(m.hwnd, im);
    if (composing) return false;
    bool ctrl = (GetKeyState(VK_CONTROL) & 0x8000) != 0;
    if (vk == VK_TAB && !ctrl) {
      if (m.message == WM_KEYUP && internalTab) {
        internalTab = false;
        return true;
      }
      internalTab = false;
      if (m.message == WM_KEYDOWN) {
        auto stops = tabStops(slots.at(id).hwnd);
        if (GetKeyState(VK_SHIFT) & 0x8000) std::reverse(stops.begin(), stops.end());
        auto it = std::find(stops.begin(), stops.end(), m.hwnd);
        if (it != stops.end() && ++it != stops.end()) {
          internalTab = true;
          slots.at(id).last = *it;
          SetFocus(*it);
          return true;
        }
      }
    } else if (vk != VK_ESCAPE && !(ctrl && reserved[vk])) {
      if (ctrl && vk == 'A' && m.message == WM_KEYDOWN && isEdit(m.hwnd)) {
        SendMessageW(m.hwnd, EM_SETSEL, 0, -1);
        return true;
      }
      return false;
    }
    m.hwnd = win->hwnd;
    return false;
  }

  std::vector<NbWinAxChild> ax_children() override {
    std::vector<NbWinAxChild> out;
    for (auto& p : accepted.rows) {
      Slot* s = live(p.id);
      if (p.inert || !s) continue;
      RECT bounds{};
      if (!GetWindowRect(s->hwnd, &bounds) || IsRectEmpty(&bounds)) continue;
      float sx = p.w / float(bounds.right - bounds.left), sy = p.h / float(bounds.bottom - bounds.top);
      RECT visible{LONG(std::floor(p.left)), LONG(std::floor(p.top)), LONG(std::ceil(p.left + p.width)),
                   LONG(std::ceil(p.top + p.height))};
      auto visit = [&](auto& self, HWND child, HWND parent, RECT clip) -> void {
        RECT r{};
        // Signal shows a resumed slot after submit. Only descendants own their WS_VISIBLE state.
        if (parent && !(GetWindowLongPtrW(child, GWL_STYLE) & WS_VISIBLE)) return;
        if (!GetWindowRect(child, &r)) return;
        OffsetRect(&r, -bounds.left, -bounds.top);
        RECT scaled{std::lround(p.x + float(r.left) * sx), std::lround(p.y + float(r.top) * sy),
                    std::lround(p.x + float(r.right) * sx), std::lround(p.y + float(r.bottom) * sy)};
        if (!IntersectRect(&r, &scaled, &clip)) return;
        out.push_back({s->packed, p.id, child, parent, r, GetFocus() == child});
        for (HWND next = GetWindow(child, GW_CHILD); next; next = GetWindow(next, GW_HWNDNEXT))
          self(self, next, child, r);
      };
      visit(visit, s->hwnd, nullptr, visible);
    }
    return out;
  }

  explicit Plane(NbWinWindowContext* w) : win(w) {}
  HRESULT reset(ID3D11Device* dev) {
    for (auto& pair : slots) pair.second.visual.Reset();
    gpu.Reset();
    surface.Reset();
    root.Reset();
    top.Reset();
    backing.Reset();
    target.Reset();
    device.Reset();
    ComPtr<IDXGIDevice> dxgi;
    TRY(dev->QueryInterface(IID_PPV_ARGS(&dxgi)));
    TRY(DCompositionCreateDevice(dxgi.Get(), IID_PPV_ARGS(&device)));
    TRY(device->CreateTargetForHwnd(win->hwnd, TRUE, &target));
    TRY(device->CreateVisual(&root));
    TRY(device->CreateVisual(&top));
    TRY(target->SetRoot(root.Get()));
    D3D11_BLEND_DESC blend{};
    auto& b = blend.RenderTarget[0];
    b.BlendEnable = TRUE;
    b.SrcBlend = b.SrcBlendAlpha = D3D11_BLEND_ZERO;
    b.DestBlend = b.DestBlendAlpha = D3D11_BLEND_INV_SRC_ALPHA;
    b.BlendOp = b.BlendOpAlpha = D3D11_BLEND_OP_ADD;
    b.RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
    TRY(dev->CreateBlendState(&blend, erase.ReleaseAndGetAddressOf()));
    ComPtr<ID3DBlob> code;
    TRY(D3DCompile(correction, sizeof(correction) - 1, nullptr, nullptr, nullptr, "vs", "vs_5_0", 0, 0,
                   &code, nullptr));
    TRY(dev->CreateVertexShader(code->GetBufferPointer(), code->GetBufferSize(), nullptr,
                                vertex.ReleaseAndGetAddressOf()));
    TRY(D3DCompile(correction, sizeof(correction) - 1, nullptr, nullptr, nullptr, "ps", "ps_5_0", 0, 0,
                   code.ReleaseAndGetAddressOf(), nullptr));
    TRY(dev->CreatePixelShader(code->GetBufferPointer(), code->GetBufferSize(), nullptr,
                               pixel.ReleaseAndGetAddressOf()));
    gpu = dev;
    return S_OK;
  }

  HRESULT attach(Slot& s) {
    if (!IsWindow(s.hwnd)) return E_HANDLE;
    if (s.visual) return S_OK;
    ComPtr<IUnknown> content;
    ComPtr<IDCompositionVisual> v;
    TRY(device->CreateSurfaceFromHwnd(s.hwnd, &content));
    TRY(device->CreateVisual(&v));
    TRY(v->SetContent(content.Get()));
    s.visual = v;
    return S_OK;
  }
  HRESULT prepare(ID3D11Device* dev, const NbFrameHeader& h, const uint8_t* cmds,
                  const uint8_t* quads) override {
    holes.clear();
    if (staged.metrics && (staged.id != h.frame_id || staged.metrics != win->metrics_gen.load() ||
                           std::fabs(staged.scale - h.scale_factor) > 1e-4f))
      return E_INVALIDARG;
    if (dev != gpu.Get()) TRY(reset(dev));
    // Cloaked controls can temporarily have no image. Keep the window clear
    // color below the holes even when the HWND has no redirection bitmap.
    if (!backing || clear != h.clear_rgba || width != h.viewport_w_px || height != h.viewport_h_px) {
      ComPtr<IDCompositionVisual> base;
      ComPtr<IDCompositionSurface> fill;
      TRY(device->CreateVisual(&base));
      TRY(device->CreateSurface(1,1,DXGI_FORMAT_B8G8R8A8_UNORM,DXGI_ALPHA_MODE_PREMULTIPLIED,&fill));
      ComPtr<IDXGISurface> image;
      POINT off{};
      TRY(fill->BeginDraw(nullptr,IID_PPV_ARGS(&image),&off));
      ComPtr<ID3D11Texture2D> tex;
      HRESULT hr = image.As(&tex);
      if (SUCCEEDED(hr)) {
        uint32_t c = h.clear_rgba;
        uint32_t bgra = 0xff000000u | ((c & 255) << 16) | (c & 0xff00) | ((c >> 16) & 255);
        UINT x = UINT(off.x), y = UINT(off.y);
        D3D11_BOX box{x,y,0,x+1,y+1,1};
        ComPtr<ID3D11DeviceContext> ctx;
        gpu->GetImmediateContext(&ctx);
        NbWinSrwWriteGuard guard(&win->app->render_lock);
        ctx->UpdateSubresource(tex.Get(),0,&box,&bgra,4,0);
      }
      tex.Reset();
      image.Reset();
      TRY(fill->EndDraw());
      TRY(hr);
      TRY(base->SetContent(fill.Get()));
      TRY(base->SetBitmapInterpolationMode(DCOMPOSITION_BITMAP_INTERPOLATION_MODE_NEAREST_NEIGHBOR));
      D2D_MATRIX_3X2_F scale{};
      scale._11 = float(h.viewport_w_px);
      scale._22 = float(h.viewport_h_px);
      TRY(base->SetTransform(scale));
      backing = base;
      clear = h.clear_rgba;
    }
    for (auto& p : staged.rows) {
      auto it = slots.find(p.id);
      if (it == slots.end() || it->second.retired) continue;
      if (p.command >= h.cmd_count || (!holes.empty() && p.command <= holes.back().command))
        return E_INVALIDARG;
      NbCmdWire cmd;
      std::memcpy(&cmd, cmds + p.command * sizeof(cmd), sizeof(cmd));
      if (cmd.tag != NB_CMD_DRAW_QUAD_RANGE || cmd.w2 != 1 || cmd.w1 >= h.quad_count)
        return E_INVALIDARG;
      NbQuad q;
      std::memcpy(&q, quads + cmd.w1 * sizeof(q), sizeof(q));
      if (p.x != q.x || p.y != q.y || p.w != q.w || p.h != q.h) return E_INVALIDARG;
      if (FAILED(attach(it->second))) {
        if (FAILED(dev->GetDeviceRemovedReason())) return dev->GetDeviceRemovedReason();
        fail(p.id);
        continue;
      }
      holes.push_back({p.command, static_cast<uint32_t>(std::lround(p.opacity * 255))});
    }
    holes.push_back({UINT32_MAX, 0});

    if (!surface || width != h.viewport_w_px || height != h.viewport_h_px) {
      ComPtr<IDCompositionSurface> next;
      TRY(device->CreateSurface(h.viewport_w_px, h.viewport_h_px, DXGI_FORMAT_B8G8R8A8_UNORM,
                                DXGI_ALPHA_MODE_PREMULTIPLIED, &next));
      TRY(top->SetContent(next.Get()));
      surface = next;
      width = h.viewport_w_px;
      height = h.viewport_h_px;
    }
    return S_OK;
  }

  HRESULT paint(ID3D11Texture2D* scene, IDXGISurface* shared, POINT off) {
    ComPtr<ID3D11Texture2D> dst;
    TRY(shared->QueryInterface(IID_PPV_ARGS(&dst)));
    ComPtr<ID3D11DeviceContext> ctx;
    gpu->GetImmediateContext(&ctx);
    ctx->CopySubresourceRegion(dst.Get(), 0, off.x, off.y, 0, scene, 0, nullptr);
    if (holes.size() == 1) return S_OK;
    ComPtr<ID3D11RenderTargetView> out;
    TRY(gpu->CreateRenderTargetView(dst.Get(), nullptr, &out));
    D3D11_SHADER_RESOURCE_VIEW_DESC desc{};
    desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM_SRGB;
    desc.ViewDimension = D3D11_SRV_DIMENSION_TEXTURE2D;
    desc.Texture2D.MipLevels = 1;
    ComPtr<ID3D11ShaderResourceView> source;
    TRY(gpu->CreateShaderResourceView(scene, &desc, &source));
    D3D11_VIEWPORT vp{float(off.x), float(off.y), float(width), float(height), 0, 1};
    ctx->RSSetViewports(1, &vp);
    ctx->OMSetRenderTargets(1, out.GetAddressOf(), nullptr);
    ctx->OMSetBlendState(nullptr, nullptr, UINT_MAX);
    ctx->VSSetShader(vertex.Get(), nullptr, 0);
    ctx->PSSetShader(pixel.Get(), nullptr, 0);
    ctx->PSSetShaderResources(0, 1, source.GetAddressOf());
    for (auto& p : staged.rows) {
      RECT r{off.x + LONG(std::floor(p.left)), off.y + LONG(std::floor(p.top)),
             off.x + LONG(std::ceil(p.left + p.width)), off.y + LONG(std::ceil(p.top + p.height))};
      ctx->RSSetScissorRects(1, &r);
      ctx->Draw(4, 0);
    }
    ctx->OMSetRenderTargets(0, nullptr, nullptr);
    ID3D11ShaderResourceView* none = nullptr;
    ctx->PSSetShaderResources(0, 1, &none);
    return S_OK;
  }

  HRESULT present(ID3D11Texture2D* scene) override {
    TRY(root->RemoveAllVisuals());
    TRY(root->AddVisual(backing.Get(), FALSE, nullptr));
    for (auto& p : staged.rows) {
      auto it = slots.find(p.id);
      if (it == slots.end() || it->second.retired) continue;
      auto& s = it->second;
      auto& v = s.visual;
      auto w = std::max(1L, std::lround(p.w / p.zoom)), h = std::max(1L, std::lround(p.h / p.zoom));
      const float sx = p.w / float(w), sy = p.h / float(h);
      D2D_MATRIX_3X2_F transform{};
      transform._11 = sx;
      transform._22 = sy;
      transform._31 = p.x;
      transform._32 = p.y;
      TRY(v->SetTransform(transform));
      D2D_RECT_F clip{(p.left - p.x) / sx, (p.top - p.y) / sy, (p.left + p.width - p.x) / sx,
                      (p.top + p.height - p.y) / sy};
      TRY(v->SetClip(clip));
      TRY(root->AddVisual(v.Get(), FALSE, nullptr));
    }
    // Without a reference sibling FALSE puts the new visual above every sibling.
    TRY(root->AddVisual(top.Get(), FALSE, nullptr));
    ComPtr<IDXGISurface> shared;
    POINT offset{};
    TRY(surface->BeginDraw(nullptr, IID_PPV_ARGS(&shared), &offset));
    HRESULT hr;
    {
      NbWinSrwWriteGuard guard(&win->app->render_lock);
      hr = paint(scene, shared.Get(), offset);
    }
    shared.Reset();
    TRY(surface->EndDraw());
    TRY(hr);
    if (fail_before_commit) {
      fail_before_commit = false;
      return E_FAIL;
    }
    // The visual samples the HWND independently of Commit. Paint it before exposing
    // a hole, and restore the previous input geometry if publication fails.
    struct Saved {
      HWND hwnd;
      RECT rect;
      bool shown;
    };
    std::vector<Saved> saved;
    for (auto& p : staged.rows) {
      auto* s = live(p.id);
      if (!s) continue;
      HWND child = s->hwnd;
      RECT r{};
      if (!GetWindowRect(child, &r)) {
        fail(p.id);
        hr = E_INVALIDARG;
        break;
      }
      MapWindowPoints(nullptr, win->hwnd, reinterpret_cast<POINT*>(&r), 2);
      LONG w = std::max(1L, std::lround(p.w / p.zoom)), h = std::max(1L, std::lround(p.h / p.zoom));
      LONG x = std::lround(p.x), y = std::lround(p.y);
      // DWM drops a fully clipped source even if the zoomed visual overlaps
      // the client. Keep its HWND inside and apply the scroll in the visual.
      if (p.zoom > 1) {
        x = std::max(x, std::min(0L, LONG(width) - w));
        y = std::max(y, std::min(0L, LONG(height) - h));
      }
      bool shown = (GetWindowLongPtrW(child, GWL_STYLE) & WS_VISIBLE) != 0;
      UINT dpi = GetDpiForWindow(win->hwnd);
      if (shown && r.left == x && r.top == y && r.right == x + w && r.bottom == y + h && s->dpi == dpi)
        continue;
      saved.push_back({child, r, shown});
      if (!SetWindowPos(child, nullptr, x, y, w, h, SWP_NOACTIVATE | SWP_NOZORDER | SWP_SHOWWINDOW)) {
        fail(p.id);
        hr = E_INVALIDARG;
        break;
      }
      if (s->dpi != dpi) {
        NONCLIENTMETRICSW m{};
        m.cbSize = sizeof(m);
        if (SystemParametersInfoForDpi(SPI_GETNONCLIENTMETRICS, sizeof(m), &m, 0, dpi)) {
          if (auto font = CreateFontIndirectW(&m.lfMessageFont)) {
            SendMessageW(child, WM_SETFONT, reinterpret_cast<WPARAM>(font), FALSE);
            if (s->font) DeleteObject(s->font);
            s->font = font;
          }
        }
        s->dpi = dpi;
      }
      if (!RedrawWindow(child, nullptr, nullptr,
                        RDW_INVALIDATE | RDW_ERASE | RDW_FRAME | RDW_ALLCHILDREN | RDW_UPDATENOW) ||
          !live(p.id)) {
        fail(p.id);
        hr = E_INVALIDARG;
        break;
      }
    }
    if (SUCCEEDED(hr)) hr = device->Commit();
    if (FAILED(hr)) {
      for (auto& undo : saved) {
        RECT r = undo.rect;
        SetWindowPos(undo.hwnd, nullptr, r.left, r.top, r.right - r.left, r.bottom - r.top,
                     SWP_NOACTIVATE | SWP_NOZORDER | (undo.shown ? SWP_SHOWWINDOW : SWP_HIDEWINDOW));
      }
      return hr;
    }
    auto focusId = owner(GetFocus());
    if (focusId) slots.at(focusId).last = GetFocus();
    accepted = std::move(staged);
    if (focusId && !interactive(focusId)) SetFocus(win->hwnd);
    if (interactive(wanted)) reconcile(wanted);
    staged = {};
    if (IsWindowVisible(win->hwnd) && !IsIconic(win->hwnd)) {
      // Signal paces retries only. Commit is asynchronous and DWM can merge it.
      // A failed pacing wait cannot turn an already committed frame into Retry.
      HRESULT flushed = pace();
      if (trace) {
        DCOMPOSITION_FRAME_STATISTICS stats{};
        HRESULT stat = device->GetFrameStatistics(&stats);
        std::printf(
            "NB_DCOMP frame=%u gen=%u metrics=%u width=%u height=%u flush=%08lX stats_hr=%08lX "
            "rate=%u/%u last_qpc=%lld next_qpc=%lld qpc_hz=%lld\n",
            accepted.id, win->app->device_gen.load(), accepted.metrics, width, height,
            static_cast<unsigned long>(flushed), static_cast<unsigned long>(stat),
            stats.currentCompositionRate.Numerator, stats.currentCompositionRate.Denominator,
            stats.lastFrameTime.QuadPart, stats.nextEstimatedFrameTime.QuadPart,
            stats.timeFrequency.QuadPart);
      }
    }
    return S_OK;
  }
};

Plane* plane(int64_t handle) {
  return static_cast<Plane*>(reinterpret_cast<NbWinWindowContext*>(handle)->views);
}
}  // namespace

int32_t nb_views_enable(int64_t handle) {
  auto* win = reinterpret_cast<NbWinWindowContext*>(handle);
  if (!win || !win->hwnd || win->views || win->pass_through || win->material.surface ||
      IsWindowVisible(win->hwnd) || !IsWindows10OrGreater())
    return 0;
  auto next = std::make_unique<Plane>(win);
  auto dev = nb_win_surface_device(reinterpret_cast<int64_t>(win->app));
  if (!dev || FAILED(next->reset(dev.Get()))) return 0;
  next->hook = SetWinEventHook(EVENT_OBJECT_CREATE, EVENT_OBJECT_LOCATIONCHANGE, nullptr, changed,
                               GetCurrentProcessId(), GetCurrentThreadId(), WINEVENT_OUTOFCONTEXT);
  if (!next->hook) return 0;
  observers[next->hook] = win->hwnd;
  wchar_t flag[2]{};
  next->trace = GetEnvironmentVariableW(L"NB_WIN_PRESENT_STATS", flag, 2) == 1 && flag[0] == L'1';
  next->installed = true;
  ++win->app->view_windows;
  nb_win_d3d11_window_detach(win);
  win->views = next.release();
  return 1;
}

void nb_views_disable(int64_t handle) { nb_win_d3d11_window_detach(plane(handle)->win); }
extern "C" int32_t nb_views_test_close(int64_t handle, uint64_t id) {
  auto* s = plane(handle)->live(id);
  return s && DestroyWindow(s->hwnd);
}

uint64_t nb_views_failed(int64_t handle) {
  auto& q = plane(handle)->failed;
  if (q.empty()) return 0;
  auto id = q.front();
  q.pop_front();
  return id;
}
int32_t nb_views_create(int64_t handle, uint64_t id, uint64_t packed, const uint8_t* name, int32_t len,
                        uint32_t style) {
  auto* v = plane(handle);
  if (!v || !id || v->slots.count(id) || !name || len < 1 || len > 255) return -1;
  wchar_t cls[256]{};
  if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, reinterpret_cast<const char*>(name), len, cls,
                           255))
    return -1;
  style &= ~DWORD(WS_VISIBLE | WS_POPUP);
  if (!lstrcmpiW(cls, L"EDIT") && !(style & ES_MULTILINE)) style |= ES_AUTOHSCROLL;
  HWND child = CreateWindowExW(WS_EX_LAYERED, cls, L"", WS_CHILD | WS_TABSTOP | style, 0, 0, 1, 1,
                               v->win->hwnd, nullptr, GetModuleHandleW(nullptr), nullptr);
  if (!child) return -2;
  BOOL cloak = TRUE;
  if (!SetLayeredWindowAttributes(child, 0, 255, LWA_ALPHA) ||
      FAILED(DwmSetWindowAttribute(child, DWMWA_CLOAK, &cloak, sizeof(cloak)))) {
    DestroyWindow(child);
    return -3;
  }
  if (GetWindow(child, GW_CHILD) || lstrcmpiW(cls, L"STATIC") == 0)
    SetWindowLongPtrW(child, GWL_STYLE, GetWindowLongPtrW(child, GWL_STYLE) & ~LONG_PTR(WS_TABSTOP));
  ShowWindow(child, SW_SHOWNOACTIVATE);
  v->slots.emplace(id, Slot{child, packed, false, {}});
  return tabStops(child).empty() ? 0 : 1;
}

void nb_views_begin(int64_t handle, uint32_t id, uint32_t metrics, float scale) {
  plane(handle)->staged = {id, metrics, scale, {}};
}

int32_t nb_views_place(int64_t handle, uint64_t id, uint64_t packed, uint32_t command, int32_t inert,
                       const float* a, int32_t n) {
  auto* v = plane(handle);
  auto it = v->slots.find(id);
  if (it == v->slots.end() || it->second.packed != packed || n < 15 ||
      !(a[8] > 0 && a[8] <= 1 && a[9] > 0))
    return 0;
  v->staged.rows.push_back({id, command, inert != 0, a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7],
                            a[8], a[9], std::vector<float>(a + 10, a + n)});
  // Suspension is lifted only on acceptance. Preserve the previous tab-stop report until then.
  if (it->second.retired || !(GetWindowLongPtrW(it->second.hwnd, GWL_STYLE) & WS_VISIBLE)) return 3;
  return tabStops(it->second.hwnd).empty() ? 1 : 2;
}

int32_t nb_views_reserve(int64_t handle, const uint8_t* name, int32_t len) {
  if (len != 1 || name[0] < 32 || name[0] > 126) return 0;
  SHORT vk = VkKeyScanExW(wchar_t(name[0]), GetKeyboardLayout(0));
  if (vk == -1) return 0;
  plane(handle)->reserved[LOBYTE(vk)] = true;
  return 1;
}

uint64_t nb_views_focused(int64_t handle) {
  auto* v = plane(handle);
  auto id = v->owner(GetFocus());
  if (!v->interactive(id)) return 0;
  v->slots.at(id).last = GetFocus();
  return id;
}

int32_t nb_views_press(int64_t handle, float* xy) {
  auto& q = plane(handle)->presses;
  if (q.empty()) return 0;
  xy[0] = q.front().first;
  xy[1] = q.front().second;
  q.pop_front();
  return 1;
}

void nb_views_action(int64_t handle, uint64_t id, int32_t action) {
  auto* v = plane(handle);
  if (action == 7 || action == 4 || action == 5) {
    v->reconcile(id, action);
    return;
  }
  auto it = v->slots.find(id);
  if (it == v->slots.end()) return;
  if (v->wanted == id && action != 3) v->wanted = 0;
  auto& s = it->second;
  if (action != 3 && v->owner(GetFocus()) == id) {
    s.last = GetFocus();
    SetFocus(v->win->hwnd);
  }
  if (action != 3 && v->owner(GetCapture()) == id) ReleaseCapture();
  if (action == 0) {
    if (v->owner(v->hover) == id) v->hover = nullptr;
    if (v->owner(v->lastClick) == id) v->lastClick = nullptr;
    HWND w = s.hwnd;
    auto font = s.font;
    v->slots.erase(it);
    if (w) DestroyWindow(w);
    if (font) DeleteObject(font);
  } else if (action == 1)
    s.retired = true;
  else if (action == 2 || action == 3)
    ShowWindow(s.hwnd, action == 2 ? SW_HIDE : SW_SHOWNOACTIVATE);
}
