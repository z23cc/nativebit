#include "nb_win_views.h"
#include <d3dcompiler.h>
#include <dcomp.h>
#include <dwmapi.h>
#include <versionhelpers.h>
#include <windowsx.h>
#include <imm.h>
#include <ole2.h>
#include <uiautomation.h>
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
};

bool isEdit(HWND w) {
  wchar_t name[16]{};
  GetClassNameW(w, name, 16);
  return lstrcmpiW(name, L"EDIT") == 0;
}

std::vector<HWND> tabStops(HWND root) {
  std::vector<HWND> result;
  if (!IsWindowEnabled(root)) return result;
  EnumChildWindows(
      root,
      [](HWND w, LPARAM arg) -> BOOL {
        if ((GetWindowLongPtrW(w, GWL_STYLE) & (WS_VISIBLE | WS_TABSTOP)) == (WS_VISIBLE | WS_TABSTOP) &&
            IsWindowEnabled(w))
          reinterpret_cast<std::vector<HWND>*>(arg)->push_back(w);
        return TRUE;
      },
      reinterpret_cast<LPARAM>(&result));
  if (result.empty() && (GetWindowLongPtrW(root, GWL_STYLE) & WS_TABSTOP)) result.push_back(root);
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

struct Plane final : NbWinViews {
  NbWinWindowContext* win;
  std::unordered_map<uint64_t, Slot> slots;
  Frame staged, accepted;
  ComPtr<ID3D11Device> gpu;
  ComPtr<IDCompositionDevice> device;
  ComPtr<IDCompositionTarget> target;
  ComPtr<IDCompositionVisual> root, top;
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

  ~Plane() override {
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

  // Keep the raw child untouched. Only the forwarded point is inverse-scaled.
  POINT local(const Placement& p, POINT pt, HWND child) {
    auto rootWindow = slots.at(p.id).hwnd;
    RECT r{};
    GetClientRect(rootWindow, &r);
    POINT q{LONG(std::floor((float(pt.x) - p.x) * float(r.right) / p.w)),
            LONG(std::floor((float(pt.y) - p.y) * float(r.bottom) / p.h))};
    MapWindowPoints(rootWindow, child, &q, 1);
    return q;
  }
  HWND hit(POINT& pt) {
    for (auto& p : accepted.rows) {
      Slot* s = live(p.id);
      if (!s || !contains(p, float(pt.x), float(pt.y))) continue;
      HWND w = s->hwnd;
      pt = local(p, pt, w);
      for (;;) {
        HWND child =
            ChildWindowFromPointEx(w, pt, CWP_SKIPINVISIBLE | CWP_SKIPDISABLED | CWP_SKIPTRANSPARENT);
        if (!child || child == w) return w;
        MapWindowPoints(w, child, &pt, 1);
        w = child;
      }
    }
    return nullptr;
  }

  bool pointer(UINT msg, WPARAM wp, LPARAM lp, LRESULT& result) override {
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
    HWND w = hit(pt);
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
      if (w == lastClick && button == msg && now - time <= GetDoubleClickTime() &&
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
      result = SendMessageW(w, msg, reinterpret_cast<WPARAM>(w), lp);
    else
      result = SendMessageW(w, msg, wp, wheel ? lp : MAKELPARAM(pt.x, pt.y));
    forwarding = false;
    return true;
  }

  // Run before TranslateMessage, so an app shortcut cannot also type into EDIT.
  bool translate(MSG& m) override {
    auto id = owner(m.hwnd);
    auto* p = interactive(id);
    if (!p) return false;
    if (m.message == WM_MOUSEWHEEL || m.message == WM_MOUSEHWHEEL) {
      m.hwnd = win->hwnd;
      return false;
    }
    if (m.message >= WM_MOUSEFIRST && m.message <= WM_MOUSELAST && m.hwnd == GetCapture()) {
      POINT pt = m.pt;
      ScreenToClient(win->hwnd, &pt);
      pt = local(*p, pt, m.hwnd);
      m.lParam = MAKELPARAM(pt.x, pt.y);
      return false;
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
      GetClientRect(s->hwnd, &bounds);
      if (bounds.right <= 0 || bounds.bottom <= 0) continue;
      float sx = p.w / float(bounds.right), sy = p.h / float(bounds.bottom);
      RECT visible{LONG(std::floor(p.left)), LONG(std::floor(p.top)), LONG(std::ceil(p.left + p.width)),
                   LONG(std::ceil(p.top + p.height))};
      auto admits = std::make_shared<const std::function<bool(float, float)>>(
          [p](float x, float y) { return contains(p, x, y); });
      auto visit = [&](auto& self, HWND child, HWND parent, RECT clip) -> void {
        RECT r{};
        // Signal shows a resumed slot after submit. Only descendants own their WS_VISIBLE state.
        if (parent && !(GetWindowLongPtrW(child, GWL_STYLE) & WS_VISIBLE)) return;
        if (!GetWindowRect(child, &r)) return;
        MapWindowPoints(nullptr, s->hwnd, reinterpret_cast<POINT*>(&r), 2);
        RECT scaled{std::lround(p.x + float(r.left) * sx), std::lround(p.y + float(r.top) * sy),
                    std::lround(p.x + float(r.right) * sx), std::lround(p.y + float(r.bottom) * sy)};
        if (!IntersectRect(&r, &scaled, &clip)) return;
        wchar_t cls[24]{};
        GetClassNameW(child, cls, 24);
        int type = isEdit(child)                    ? UIA_EditControlTypeId
                   : lstrcmpiW(cls, L"BUTTON") == 0 ? UIA_ButtonControlTypeId
                                                    : 0;
        out.push_back({s->packed, p.id, child, parent, r, type, GetFocus() == child, admits});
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

  HRESULT prepare(ID3D11Device* dev, const NbFrameHeader& h, const uint8_t* cmds,
                  const uint8_t* quads) override {
    holes.clear();
    if (staged.metrics && (staged.id != h.frame_id || staged.metrics != win->metrics_gen.load() ||
                           std::fabs(staged.scale - h.scale_factor) > 1e-4f))
      return E_INVALIDARG;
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
      holes.push_back({p.command, static_cast<uint32_t>(std::lround(p.opacity * 255))});
    }
    holes.push_back({UINT32_MAX, 0});
    if (dev != gpu.Get()) TRY(reset(dev));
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
    for (auto& p : staged.rows) {
      auto it = slots.find(p.id);
      if (it == slots.end() || it->second.retired) continue;
      auto& s = it->second;
      if (!s.visual) {
        ComPtr<IUnknown> content;
        ComPtr<IDCompositionVisual> v;
        TRY(device->CreateSurfaceFromHwnd(s.hwnd, &content));
        TRY(device->CreateVisual(&v));
        TRY(v->SetContent(content.Get()));
        s.visual = v;
      }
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
    TRY(device->Commit());
    auto focusId = owner(GetFocus());
    if (focusId) slots.at(focusId).last = GetFocus();
    accepted = std::move(staged);
    if (focusId && !interactive(focusId)) SetFocus(win->hwnd);
    if (interactive(wanted)) reconcile(wanted);
    staged = {};
    // A cloaked HWND supplies pixels, caret and accessibility geometry. Its
    // screen position never moves ahead of the accepted visual on retry.
    for (auto& p : accepted.rows) {
      auto it = slots.find(p.id);
      if (it == slots.end() || it->second.retired) continue;
      HWND hwnd = it->second.hwnd;
      RECT r{};
      GetWindowRect(hwnd, &r);
      MapWindowPoints(nullptr, win->hwnd, reinterpret_cast<POINT*>(&r), 2);
      LONG x = std::lround(p.x), y = std::lround(p.y);
      LONG w = std::max(1L, std::lround(p.w / p.zoom)), h = std::max(1L, std::lround(p.h / p.zoom));
      if (r.left != x || r.top != y || r.right != x + w || r.bottom != y + h)
        SetWindowPos(hwnd, nullptr, x, y, w, h, SWP_NOACTIVATE | SWP_NOZORDER);
    }
    if (IsWindowVisible(win->hwnd) && !IsIconic(win->hwnd)) {
      // Signal paces retries only. Commit is asynchronous and DWM can merge it.
      // A failed pacing wait cannot turn an already committed frame into Retry.
      HRESULT flushed = DwmFlush();
      wchar_t flag[2]{};
      if (GetEnvironmentVariableW(L"NB_WIN_PRESENT_STATS", flag, 2) == 1 && flag[0] == L'1') {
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
  if (!win || !win->hwnd || win->views || IsWindowVisible(win->hwnd) || !IsWindows10OrGreater())
    return 0;
  auto next = std::make_unique<Plane>(win);
  auto dev = nb_win_surface_device(reinterpret_cast<int64_t>(win->app));
  if (!dev || FAILED(next->reset(dev.Get()))) return 0;
  next->installed = true;
  ++win->app->view_windows;
  nb_win_d3d11_window_detach(win);
  win->views = next.release();
  return 1;
}

int32_t nb_views_create(int64_t handle, uint64_t id, uint64_t packed, const uint8_t* name, int32_t len) {
  auto* v = plane(handle);
  if (!v || !id || v->slots.count(id) || !name || len < 1 || len > 255) return -1;
  wchar_t cls[256]{};
  if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, reinterpret_cast<const char*>(name), len, cls,
                           255))
    return -1;
  HWND child = CreateWindowExW(WS_EX_LAYERED, cls, L"", WS_CHILD | WS_TABSTOP, 0, 0, 1, 1, v->win->hwnd,
                               nullptr, GetModuleHandleW(nullptr), nullptr);
  if (!child) return -1;
  BOOL cloak = TRUE;
  if (!SetLayeredWindowAttributes(child, 0, 255, LWA_ALPHA) ||
      FAILED(DwmSetWindowAttribute(child, DWMWA_CLOAK, &cloak, sizeof(cloak)))) {
    DestroyWindow(child);
    return -1;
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
  return tabStops(it->second.hwnd).empty() ? 1 : 2;
}

void nb_views_reserve(int64_t handle, const uint8_t* name, int32_t len) {
  if (len == 1) {
    auto key = name[0];
    plane(handle)->reserved[key >= 'a' && key <= 'z' ? key - 32 : key] = true;
  }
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
    v->slots.erase(it);
    DestroyWindow(w);
  } else if (action == 1)
    s.retired = true;
  else if (action == 2 || action == 3)
    ShowWindow(s.hwnd, action == 2 ? SW_HIDE : SW_SHOWNOACTIVATE);
}
