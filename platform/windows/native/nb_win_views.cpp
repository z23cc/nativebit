#include "nb_win_views.h"
#include <d3dcompiler.h>
#include <dcomp.h>
#include <dwmapi.h>
#include <versionhelpers.h>
#include <cmath>
#include <algorithm>
#include <cstring>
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
};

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
    TRY(device->Commit());
    accepted = std::move(staged);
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
  ShowWindow(child, SW_SHOWNOACTIVATE);
  v->slots.emplace(id, Slot{child, packed, false, {}});
  return 1;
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
  return 2;
}
