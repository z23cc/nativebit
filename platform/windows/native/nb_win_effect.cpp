// Programs an app writes with `@effect.Effect`, drawn into its offscreen surfaces.
//
// Every entry point runs on the UI thread. A program compiles on the system thread pool, owns what
// it needs for that and reaches the app only through `Waker`, which `nb_win_effect_shutdown` cuts.

#include "nb_win_render_internal.h"

#include <d3dcompiler.h>

#include <algorithm>
#include <cstring>
#include <memory>
#include <new>
#include <string>

namespace {

using Microsoft::WRL::ComPtr;

// `Effect::source` goes between these two, and its `i` is the block of `Effect::block`.
constexpr char kHead[] = R"hlsl(
cbuffer Effect : register(b0) { float4 i[18]; };
#define SHADE_INPUTS
float4 vs_effect(uint id : SV_VertexID) : SV_Position {
  return float4(id == 1 ? 3.0 : -1.0, id == 2 ? -3.0 : 1.0, 0.0, 1.0);
}
)hlsl";

// A surface holds straight sRGB, and its view encodes what is written.
constexpr char kTail[] = R"hlsl(
float4 ps_effect(float4 at : SV_Position) : SV_Target {
  float4 c = saturate(shade(at.x / i[0].x, at.y / i[0].y));
  return float4(c.rgb <= 0.04045 ? c.rgb / 12.92 : pow((c.rgb + 0.055) / 1.055, 2.4), c.a);
}
)hlsl";

constexpr char kPictureInputs[] = R"hlsl(
Texture2D<float4> tex0:register(t0);
Texture2D<float4> tex1:register(t1);
Texture2D<float4> tex2:register(t2);
Texture2D<float4> tex3:register(t3);
#define PICTURE_INPUTS Texture2D<float4> image,
#define IMAGE_ARG(t) t,
#define READ_IMAGE(p) encoded(image.Load(int3(int2(p),0)))
)hlsl";
constexpr char kPictureTail[] = R"hlsl(
float4 ps_effect(float4 at:SV_Position):SV_Target {
  float2 uv=(at.xy-i[16].xy)/i[16].zw;
  return linearColor(shade(uv.x,uv.y));
}
)hlsl";

struct Waker {
  SRWLOCK lock = SRWLOCK_INIT;
  NbWinAppContext *app = nullptr;
};

struct Program {
  std::shared_ptr<Waker> waker;
  ComPtr<ID3D11Device> device;
  uint32_t device_gen = 0;
  std::string source;
  ComPtr<ID3D11VertexShader> vertex;
  ComPtr<ID3D11PixelShader> pixels;
  ComPtr<ID3D11Buffer> uniform;
  float block[72]{};
  bool picture=false;
  std::string reason;
  std::atomic<int32_t> state{0}; // 0 compiling, 1 ready, -1 refused. The compiler writes it last.
};

bool compile(Program &p, const char *entry, const char *target, ComPtr<ID3DBlob> &code) {
  ComPtr<ID3DBlob> said;
  if (SUCCEEDED(D3DCompile(p.source.data(), p.source.size(), "effect", nullptr, nullptr, entry,
                           target, D3DCOMPILE_ENABLE_STRICTNESS | D3DCOMPILE_IEEE_STRICTNESS, 0,
                           code.GetAddressOf(), said.GetAddressOf()))) {
    return true;
  }
  p.reason = said ? static_cast<const char *>(said->GetBufferPointer()) : "the compiler failed";
  // Warnings about lines that are fine may come before what is wrong.
  const size_t at = p.reason.find("error");
  p.reason.erase(0, at == std::string::npos ? 0 : at);
  return false;
}

bool build(Program &p) {
  ComPtr<ID3DBlob> vertex;
  ComPtr<ID3DBlob> pixels;
  if (!compile(p, "vs_effect", "vs_5_0", vertex) || !compile(p, "ps_effect", "ps_5_0", pixels)) {
    return false;
  }
  p.reason = "the graphics device did not take the program";
  D3D11_BUFFER_DESC uniform{};
  uniform.ByteWidth = sizeof(p.block);
  uniform.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
  return SUCCEEDED(p.device->CreateVertexShader(vertex->GetBufferPointer(), vertex->GetBufferSize(),
                                                nullptr, p.vertex.GetAddressOf())) &&
         SUCCEEDED(p.device->CreatePixelShader(pixels->GetBufferPointer(), pixels->GetBufferSize(),
                                               nullptr, p.pixels.GetAddressOf())) &&
         SUCCEEDED(p.device->CreateBuffer(&uniform, nullptr, p.uniform.GetAddressOf()));
}

void CALLBACK run_task(PTP_CALLBACK_INSTANCE, void *context) {
  const std::unique_ptr<std::shared_ptr<Program>> task(
      static_cast<std::shared_ptr<Program> *>(context));
  Program &p = **task;
  bool built = false;
  try {
    built = build(p);
  } catch (const std::bad_alloc &) {
  }
  p.state = built ? 1 : -1;
  NbWinSrwReadGuard guard(&p.waker->lock);
  if (p.waker->app != nullptr) {
    nb_win_window_notify_surface_changed(p.waker->app);
  }
}

bool draw(void *owner, ID3D11Texture2D *texture, ID3D11RenderTargetView *view) {
  const auto &p = *static_cast<const Program *>(owner);
  D3D11_TEXTURE2D_DESC desc{};
  texture->GetDesc(&desc);
  const D3D11_VIEWPORT all{
      0.0f, 0.0f, static_cast<float>(desc.Width), static_cast<float>(desc.Height), 0.0f, 1.0f};
  ComPtr<ID3D11DeviceContext> ctx;
  p.device->GetImmediateContext(ctx.GetAddressOf());
  ctx->UpdateSubresource(p.uniform.Get(), 0, nullptr, p.block, 0, 0);
  // A frame sets its own state. Only the target must go, for the frame reads it.
  ctx->OMSetRenderTargets(1, &view, nullptr);
  ctx->OMSetBlendState(nullptr, nullptr, UINT_MAX);
  ctx->RSSetState(nullptr);
  ctx->RSSetViewports(1, &all);
  ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
  ctx->VSSetShader(p.vertex.Get(), nullptr, 0);
  ctx->PSSetShader(p.pixels.Get(), nullptr, 0);
  ctx->PSSetConstantBuffers(0, 1, p.uniform.GetAddressOf());
  ctx->Draw(3, 0);
  ctx->OMSetRenderTargets(0, nullptr, nullptr);
  return true;
}

} // namespace

struct NbWinEffectState {
  std::unordered_map<uint32_t, std::shared_ptr<Program>> programs;
  std::shared_ptr<Waker> waker = std::make_shared<Waker>();
  uint32_t last_id = 0;
};

namespace {

NbWinAppContext *app_from(int64_t handle) {
  return reinterpret_cast<NbWinAppContext *>(static_cast<intptr_t>(handle));
}

Program *program_from(int64_t app_handle, uint32_t id) {
  const auto *app = app_from(app_handle);
  if (app == nullptr || app->effects == nullptr) {
    return nullptr;
  }
  const auto it = app->effects->programs.find(id);
  return it == app->effects->programs.end() ? nullptr : it->second.get();
}

} // namespace

void nb_win_effect_shutdown(NbWinAppContext *app) {
  if (app->effects != nullptr) {
    {
      NbWinSrwWriteGuard guard(&app->effects->waker->lock);
      app->effects->waker->app = nullptr;
    }
    delete app->effects;
    app->effects = nullptr;
  }
}

uint32_t nb_host_effect_open(int64_t app_handle, const uint8_t *source, int32_t len) {
  auto *app = app_from(app_handle);
  const auto device = nb_win_surface_device(app_handle);
  if (!device || source == nullptr || len <= 0) {
    return 0;
  }
  try {
    if (app->effects == nullptr) {
      app->effects = new NbWinEffectState();
      app->effects->waker->app = app;
    }
    auto p = std::make_shared<Program>();
    p->waker = app->effects->waker;
    p->device = device;
    p->device_gen = app->device_gen.load();
    std::string text(source,source+len);
    p->picture=text.rfind("//nb-picture",0)==0;
    p->source=kHead+(p->picture?kPictureInputs+text+kPictureTail:text+kTail);
    auto task = std::make_unique<std::shared_ptr<Program>>(p);
    app->effects->programs.emplace(++app->effects->last_id, p);
    if (TrySubmitThreadpoolCallback(run_task, task.get(), nullptr)) {
      (void)task.release();
    } else {
      p->state = -1;
    }
    return app->effects->last_id;
  } catch (const std::bad_alloc &) {
    return 0;
  }
}

int32_t nb_host_effect_state(int64_t app_handle, uint32_t id, uint8_t *reason, int32_t cap) {
  const auto *p = program_from(app_handle, id);
  const int32_t state = p == nullptr ? -1 : p->state.load();
  if (state >= 0 || p == nullptr || reason == nullptr || cap <= 0) {
    return state;
  }
  const size_t bytes = p->reason.copy(reinterpret_cast<char *>(reason), static_cast<size_t>(cap));
  return -1 - static_cast<int32_t>(bytes);
}

void nb_host_effect_close(int64_t app_handle, uint32_t id) {
  if (program_from(app_handle, id) != nullptr) {
    app_from(app_handle)->effects->programs.erase(id);
  }
}

int32_t nb_host_effect_draw(int64_t app_handle, uint32_t id, uint32_t surface_id,
                            uint32_t surface_gen, const float *block, int32_t floats) {
  auto *p = program_from(app_handle, id);
  // A surface is of the device there is now. The shaders of a lost one must not meet it.
  if (p == nullptr || p->state != 1 || p->picture || p->device_gen != surface_gen || block == nullptr ||
      floats < 4 || floats > 64) {
    return 0;
  }
  std::copy_n(block, floats, p->block);
  return nb_win_write_gpu(app_handle, surface_id, surface_gen, NB_SURFACE_STORAGE_PRIVATE, p, draw);
}

bool nb_win_picture_draw(NbWinAppContext *app,ID3D11DeviceContext *ctx,
                         const NbPicturePass &pic,ID3D11ShaderResourceView *const *inputs) {
  auto *p=program_from(reinterpret_cast<int64_t>(app),pic.id);
  if (!p || !p->picture || p->state!=1 || p->device_gen!=app->device_gen.load()) return false;
  auto *uniform=p->uniform.Get();
  ctx->UpdateSubresource(uniform,0,nullptr,pic.data,0,0);
  ctx->PSSetConstantBuffers(0,1,&uniform);
  ctx->VSSetShader(p->vertex.Get(),nullptr,0);
  ctx->PSSetShader(p->pixels.Get(),nullptr,0);
  ctx->PSSetShaderResources(0,4,inputs);
  ctx->OMSetBlendState(nullptr,nullptr,UINT_MAX);
  ctx->Draw(3,0);
  ID3D11ShaderResourceView *none[4]{};
  ctx->PSSetShaderResources(0,4,none);
  return true;
}
