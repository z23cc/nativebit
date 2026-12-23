#include "nb_warp_probe.h"

#define NOMINMAX
#include <d3d11.h>
#include <d3dcompiler.h>
#include <wrl/client.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>

namespace {

using Microsoft::WRL::ComPtr;

constexpr size_t kMaxClipDepth = 64;
constexpr uint32_t kMaxTextureDimension = D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION;

template <typename T> T read_record(const void *bytes) {
  T result;
  std::memcpy(&result, bytes, sizeof(result));
  return result;
}

template <typename T> T read_record(const uint8_t *bytes, uint32_t index) {
  return read_record<T>(bytes + static_cast<size_t>(index) * sizeof(T));
}

int32_t validate_packet(const uint8_t *bytes, int32_t len,
                        NbFrameHeader &header) {
  if (!bytes || len < static_cast<int32_t>(sizeof(header))) {
    return NB_SUBMIT_RETRY;
  }
  header = read_record<NbFrameHeader>(bytes);
  const uint64_t cmd_end =
      sizeof(header) +
      static_cast<uint64_t>(header.cmd_count) * sizeof(NbCmdWire);
  const uint64_t quad_offset = (cmd_end + 15U) & ~uint64_t{15};
  const uint64_t total =
      quad_offset + static_cast<uint64_t>(header.quad_count) * sizeof(NbQuad);
  if (header.magic != NB_FRAME_MAGIC || header.version != NB_FRAME_VERSION ||
      (header.flags & ~1U) != 0U || !std::isfinite(header.scale_factor) ||
      header.scale_factor <= 0.0f || header.viewport_w_px == 0 ||
      header.viewport_h_px == 0 ||
      header.viewport_w_px > kMaxTextureDimension ||
      header.viewport_h_px > kMaxTextureDimension ||
      header.cmd_offset != sizeof(header) ||
      header.quad_offset != quad_offset || header.total_bytes != total ||
      total != static_cast<uint64_t>(len) || header.aux_offset != 0 ||
      header.aux_bytes != 0 || read_record<uint64_t>(header.reserved) != 0) {
    return NB_SUBMIT_RETRY;
  }
  for (size_t i = static_cast<size_t>(cmd_end); i < header.quad_offset; ++i) {
    if (bytes[i] != 0) {
      return NB_SUBMIT_RETRY;
    }
  }

  const auto *commands = bytes + header.cmd_offset;
  size_t clip_depth = 0;
  uint64_t next_quad = 0;
  bool needs_shapes = false;
  for (uint32_t i = 0; i < header.cmd_count; ++i) {
    const auto cmd = read_record<NbCmdWire>(commands, i);
    switch (cmd.tag) {
    case NB_CMD_PUSH_CLIP:
      if ((cmd.w5 | cmd.w6 | cmd.w7) != 0 || clip_depth == kMaxClipDepth) {
        return NB_SUBMIT_RETRY;
      }
      ++clip_depth;
      break;
    case NB_CMD_POP_CLIP:
      if ((cmd.w1 | cmd.w2 | cmd.w3 | cmd.w4 | cmd.w5 | cmd.w6 | cmd.w7) != 0 ||
          clip_depth == 0) {
        return NB_SUBMIT_RETRY;
      }
      --clip_depth;
      break;
    case NB_CMD_DRAW_QUAD_RANGE:
      if ((cmd.w3 | cmd.w4 | cmd.w5 | cmd.w6 | cmd.w7) != 0 || cmd.w2 == 0 ||
          cmd.w1 != next_quad || next_quad + cmd.w2 > header.quad_count) {
        return NB_SUBMIT_RETRY;
      }
      next_quad += cmd.w2;
      break;
    case NB_CMD_DRAW_SHAPE: {
      float zoom = 1.0f;
      if (!nb_wire_shape_zoom(cmd.w7, &zoom) || !std::isfinite(read_record<float>(&cmd.w4)) ||
          !std::isfinite(read_record<float>(&cmd.w5))) {
        return NB_SUBMIT_RETRY;
      }
      needs_shapes = true;
      break;
    }
    default:
      return NB_SUBMIT_RETRY;
    }
  }
  if (clip_depth != 0 || next_quad != header.quad_count) {
    return NB_SUBMIT_RETRY;
  }

  const auto *quads = bytes + header.quad_offset;
  for (uint32_t i = 0; i < header.quad_count; ++i) {
    const auto q = read_record<NbQuad>(quads, i);
    if (q.reserved != 0 || !std::isfinite(q.x) || !std::isfinite(q.y) ||
        !std::isfinite(q.w) || !std::isfinite(q.h) || !std::isfinite(q.r_tl) ||
        !std::isfinite(q.r_tr) || !std::isfinite(q.r_br) ||
        !std::isfinite(q.r_bl) || !std::isfinite(q.border_width) ||
        !std::isfinite(q.shadow_blur) || !std::isfinite(q.shadow_offset_x) ||
        !std::isfinite(q.shadow_offset_y)) {
      return NB_SUBMIT_RETRY;
    }
  }
  return needs_shapes ? NB_SUBMIT_UNSUPPORTED_FEATURE : NB_SUBMIT_ACCEPTED;
}

D3D11_RECT intersect_clip(const D3D11_RECT &parent, const NbCmdWire &cmd) {
  const int64_t x = read_record<int32_t>(&cmd.w1);
  const int64_t y = read_record<int32_t>(&cmd.w2);
  const int64_t w = read_record<int32_t>(&cmd.w3);
  const int64_t h = read_record<int32_t>(&cmd.w4);
  return {
      static_cast<LONG>(std::clamp<int64_t>(x, parent.left, parent.right)),
      static_cast<LONG>(std::clamp<int64_t>(y, parent.top, parent.bottom)),
      static_cast<LONG>(std::clamp<int64_t>(x + std::max<int64_t>(w, 0),
                                            parent.left, parent.right)),
      static_cast<LONG>(std::clamp<int64_t>(y + std::max<int64_t>(h, 0),
                                            parent.top, parent.bottom)),
  };
}

float linear_channel(float srgb) {
  return srgb <= 0.04045f ? srgb / 12.92f
                          : std::pow((srgb + 0.055f) / 1.055f, 2.4f);
}

float unpack_channel(uint32_t rgba, unsigned shift) {
  return static_cast<float>((rgba >> shift) & 255U) / 255.0f;
}

struct QuadConstants {
  NbQuad quad;
  float viewport[2];
  float padding[2];
};

static_assert(sizeof(QuadConstants) == 80,
              "Must match HLSL constant buffer packing");

constexpr char kShaders[] = R"hlsl(
cbuffer QuadConstants : register(b0) {
  float4 rect;
  float4 radii;
  uint fill_rgba;
  uint border_rgba;
  float border_width;
  float shadow_blur;
  uint shadow_rgba;
  float shadow_dy;
  float shadow_dx;
  uint reserved;
  float2 viewport;
};

float4 vs_main(uint vid : SV_VertexID) : SV_Position {
  float2 box_min = rect.xy - 1.0;
  float2 box_max = rect.xy + rect.zw + 1.0;
  if ((shadow_rgba >> 24) != 0u) {
    float pad = shadow_blur > 0.0 ? ceil(3.0 * shadow_blur) + 1.0 : 1.0;
    float2 shifted = rect.xy + float2(shadow_dx, shadow_dy);
    box_min = min(box_min, shifted - pad);
    box_max = max(box_max, shifted + rect.zw + pad);
  }
  float2 corner = float2((vid & 1u) != 0u ? box_max.x : box_min.x,
                         (vid & 2u) != 0u ? box_max.y : box_min.y);
  return float4(2.0 * corner.x / viewport.x - 1.0,
                1.0 - 2.0 * corner.y / viewport.y, 0.0, 1.0);
}

float rounded_box(float2 p, float2 half_size) {
  float2 rx = p.x > 0.0 ? radii.yz : radii.xw;
  float r = clamp(p.y > 0.0 ? rx.y : rx.x, 0.0, min(half_size.x, half_size.y));
  float2 q = abs(p) - half_size + r;
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

float4 unpack_rgba(uint packed) {
  return float4(float(packed & 255u), float((packed >> 8) & 255u),
                float((packed >> 16) & 255u), float(packed >> 24)) / 255.0;
}

float linear_channel(float srgb) {
  return srgb <= 0.04045 ? srgb / 12.92 : pow((srgb + 0.055) / 1.055, 2.4);
}

float4 premultiplied(float4 srgb, float coverage) {
  float alpha = srgb.a * coverage;
  float3 linear_rgb = float3(linear_channel(srgb.r), linear_channel(srgb.g),
                             linear_channel(srgb.b));
  return float4(linear_rgb * alpha, alpha);
}

float shadow_erf(float x) {
  float ax = abs(x);
  float t = 1.0 / (1.0 + 0.3275911 * ax);
  float y = 1.0 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t
                   - 0.284496736) * t + 0.254829592) * t * exp(-ax * ax);
  return x < 0.0 ? -y : y;
}

float4 ps_main(float4 position : SV_Position) : SV_Target {
  float2 half_size = rect.zw * 0.5;
  float2 local = position.xy - (rect.xy + half_size);
  float sd_body = rounded_box(local, half_size);
  float body = saturate(0.5 - sd_body);
  float inner = border_width > 0.0 ? saturate(0.5 - (sd_body + border_width)) : body;
  float4 color = premultiplied(unpack_rgba(fill_rgba), inner) +
                 premultiplied(unpack_rgba(border_rgba), max(0.0, body - inner));
  if ((shadow_rgba >> 24) != 0u && body < 1.0) {
    float sd_shadow = rounded_box(local - float2(shadow_dx, shadow_dy), half_size);
    float coverage = 1.0 - smoothstep(-0.5, 0.5, sd_shadow);
    if (shadow_blur > 0.0) {
      coverage = saturate(0.5 * (1.0 - shadow_erf(sd_shadow / (1.41421356 * shadow_blur))));
    }
    color += premultiplied(unpack_rgba(shadow_rgba), coverage * (1.0 - body));
  }
  return color;
}
)hlsl";

bool succeeded(HRESULT hr, const char *operation) {
  if (SUCCEEDED(hr)) {
    return true;
  }
  std::fprintf(stderr, "WARP probe: %s failed (0x%08lX)\n", operation,
               static_cast<unsigned long>(hr));
  return false;
}

bool compile_shader(const char *entry, const char *target,
                    ComPtr<ID3DBlob> &code) {
  ComPtr<ID3DBlob> diagnostics;
  const HRESULT hr =
      D3DCompile(kShaders, sizeof(kShaders) - 1, "nb_warp_probe.hlsl", nullptr,
                 nullptr, entry, target,
                 D3DCOMPILE_ENABLE_STRICTNESS | D3DCOMPILE_WARNINGS_ARE_ERRORS,
                 0, code.GetAddressOf(), diagnostics.GetAddressOf());
  if (diagnostics.Get() != nullptr) {
    std::fputs(static_cast<const char *>(diagnostics->GetBufferPointer()),
               stderr);
  }
  return succeeded(hr, entry);
}

bool render(const uint8_t *bytes, const NbFrameHeader &header, uint8_t *rgba) {
  ComPtr<ID3D11Device> device;
  ComPtr<ID3D11DeviceContext> context;
  const D3D_FEATURE_LEVEL feature_level = D3D_FEATURE_LEVEL_11_0;
  if (!succeeded(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_WARP, nullptr,
                                   D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                                   &feature_level, 1, D3D11_SDK_VERSION,
                                   device.GetAddressOf(), nullptr,
                                   context.GetAddressOf()),
                 "D3D11CreateDevice(WARP)")) {
    return false;
  }

  const UINT width = header.viewport_w_px;
  const UINT height = header.viewport_h_px;
  D3D11_TEXTURE2D_DESC texture{};
  texture.Width = width;
  texture.Height = height;
  texture.MipLevels = 1;
  texture.ArraySize = 1;
  // A typed BGRA8_UNORM offscreen texture cannot be viewed as sRGB.
  texture.Format = DXGI_FORMAT_B8G8R8A8_TYPELESS;
  texture.SampleDesc.Count = 1;
  texture.Usage = D3D11_USAGE_DEFAULT;
  texture.BindFlags = D3D11_BIND_RENDER_TARGET;
  ComPtr<ID3D11Texture2D> target;
  if (!succeeded(
          device->CreateTexture2D(&texture, nullptr, target.GetAddressOf()),
          "CreateTexture2D(target)")) {
    return false;
  }
  D3D11_RENDER_TARGET_VIEW_DESC view{};
  view.Format = DXGI_FORMAT_B8G8R8A8_UNORM_SRGB;
  view.ViewDimension = D3D11_RTV_DIMENSION_TEXTURE2D;
  ComPtr<ID3D11RenderTargetView> rtv;
  if (!succeeded(device->CreateRenderTargetView(target.Get(), &view,
                                                rtv.GetAddressOf()),
                 "CreateRenderTargetView(sRGB)")) {
    return false;
  }

  texture.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  texture.Usage = D3D11_USAGE_STAGING;
  texture.BindFlags = 0;
  texture.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  ComPtr<ID3D11Texture2D> staging;
  if (!succeeded(
          device->CreateTexture2D(&texture, nullptr, staging.GetAddressOf()),
          "CreateTexture2D(staging)")) {
    return false;
  }

  ComPtr<ID3DBlob> vs_code;
  ComPtr<ID3DBlob> ps_code;
  ComPtr<ID3D11VertexShader> vs;
  ComPtr<ID3D11PixelShader> ps;
  if (!compile_shader("vs_main", "vs_5_0", vs_code) ||
      !compile_shader("ps_main", "ps_5_0", ps_code) ||
      !succeeded(device->CreateVertexShader(vs_code->GetBufferPointer(),
                                            vs_code->GetBufferSize(), nullptr,
                                            vs.GetAddressOf()),
                 "CreateVertexShader") ||
      !succeeded(device->CreatePixelShader(ps_code->GetBufferPointer(),
                                           ps_code->GetBufferSize(), nullptr,
                                           ps.GetAddressOf()),
                 "CreatePixelShader")) {
    return false;
  }

  D3D11_BUFFER_DESC constant_desc{};
  constant_desc.ByteWidth = static_cast<UINT>(sizeof(QuadConstants));
  constant_desc.Usage = D3D11_USAGE_DEFAULT;
  constant_desc.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
  ComPtr<ID3D11Buffer> constants;
  if (!succeeded(device->CreateBuffer(&constant_desc, nullptr,
                                      constants.GetAddressOf()),
                 "CreateBuffer(quad constants)")) {
    return false;
  }

  D3D11_RASTERIZER_DESC rasterizer_desc{};
  rasterizer_desc.FillMode = D3D11_FILL_SOLID;
  rasterizer_desc.CullMode = D3D11_CULL_NONE;
  rasterizer_desc.DepthClipEnable = TRUE;
  rasterizer_desc.ScissorEnable = TRUE;
  ComPtr<ID3D11RasterizerState> rasterizer;
  if (!succeeded(device->CreateRasterizerState(&rasterizer_desc,
                                               rasterizer.GetAddressOf()),
                 "CreateRasterizerState")) {
    return false;
  }
  D3D11_BLEND_DESC blend_desc{};
  auto &blend_target = blend_desc.RenderTarget[0];
  blend_target.BlendEnable = TRUE;
  blend_target.SrcBlend = D3D11_BLEND_ONE;
  blend_target.DestBlend = D3D11_BLEND_INV_SRC_ALPHA;
  blend_target.BlendOp = D3D11_BLEND_OP_ADD;
  blend_target.SrcBlendAlpha = D3D11_BLEND_ONE;
  blend_target.DestBlendAlpha = D3D11_BLEND_INV_SRC_ALPHA;
  blend_target.BlendOpAlpha = D3D11_BLEND_OP_ADD;
  blend_target.RenderTargetWriteMask =
      static_cast<UINT8>(D3D11_COLOR_WRITE_ENABLE_ALL);
  ComPtr<ID3D11BlendState> blend;
  if (!succeeded(device->CreateBlendState(&blend_desc, blend.GetAddressOf()),
                 "CreateBlendState")) {
    return false;
  }

  const float alpha = unpack_channel(header.clear_rgba, 24);
  const float clear[] = {
      linear_channel(unpack_channel(header.clear_rgba, 0)) * alpha,
      linear_channel(unpack_channel(header.clear_rgba, 8)) * alpha,
      linear_channel(unpack_channel(header.clear_rgba, 16)) * alpha,
      alpha,
  };
  const D3D11_VIEWPORT viewport{
      0.0f, 0.0f, static_cast<float>(width), static_cast<float>(height),
      0.0f, 1.0f};
  context->ClearRenderTargetView(rtv.Get(), clear);
  context->OMSetRenderTargets(1, rtv.GetAddressOf(), nullptr);
  context->OMSetBlendState(blend.Get(), nullptr, 0xFFFFFFFFU);
  context->RSSetViewports(1, &viewport);
  context->RSSetState(rasterizer.Get());
  context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLESTRIP);
  context->VSSetShader(vs.Get(), nullptr, 0);
  context->PSSetShader(ps.Get(), nullptr, 0);
  context->VSSetConstantBuffers(0, 1, constants.GetAddressOf());
  context->PSSetConstantBuffers(0, 1, constants.GetAddressOf());

  const auto *commands = bytes + header.cmd_offset;
  const auto *quads = bytes + header.quad_offset;
  D3D11_RECT clips[kMaxClipDepth + 1]{
      {0, 0, static_cast<LONG>(width), static_cast<LONG>(height)}};
  size_t depth = 0;
  context->RSSetScissorRects(1, &clips[depth]);
  for (uint32_t i = 0; i < header.cmd_count; ++i) {
    const auto cmd = read_record<NbCmdWire>(commands, i);
    if (cmd.tag == NB_CMD_PUSH_CLIP) {
      clips[depth + 1] = intersect_clip(clips[depth], cmd);
      context->RSSetScissorRects(1, &clips[++depth]);
    } else if (cmd.tag == NB_CMD_POP_CLIP) {
      context->RSSetScissorRects(1, &clips[--depth]);
    } else {
      for (uint32_t j = 0; j < cmd.w2; ++j) {
        const auto quad = read_record<NbQuad>(quads, cmd.w1 + j);
        if (quad.w > 0.0f && quad.h > 0.0f) {
          const QuadConstants data{quad, {viewport.Width, viewport.Height}, {}};
          context->UpdateSubresource(constants.Get(), 0, nullptr, &data, 0, 0);
          context->Draw(4, 0);
        }
      }
    }
  }

  context->OMSetRenderTargets(0, nullptr, nullptr);
  context->CopyResource(staging.Get(), target.Get());
  D3D11_MAPPED_SUBRESOURCE mapped{};
  if (!succeeded(context->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &mapped),
                 "Map(staging)")) {
    return false;
  }
  for (UINT y = 0; y < height; ++y) {
    const auto *row = static_cast<const uint8_t *>(mapped.pData) +
                      static_cast<size_t>(y) * mapped.RowPitch;
    for (UINT x = 0; x < width; ++x, row += 4, rgba += 4) {
      rgba[0] = row[2];
      rgba[1] = row[1];
      rgba[2] = row[0];
      rgba[3] = row[3];
    }
  }
  context->Unmap(staging.Get(), 0);
  return true;
}

}

int32_t nb_win_probe_protocol_versions(uint32_t *out6) {
  if (!out6) {
    return 0;
  }
  constexpr uint32_t versions[] = {
      NB_FRAME_VERSION,           NB_SIDECAR_VERSION, NB_EVENT_RING_VERSION,
      NB_DISPATCH_LEDGER_VERSION, NB_AX_VERSION,      NB_WIRE_ABI_VERSION,
  };
  static_assert(sizeof(versions) == NB_PROTO_VERSION_COUNT * sizeof(*out6));
  std::memcpy(out6, versions, sizeof(versions));
  return 1;
}

uint64_t nb_win_probe_u64_roundtrip(uint64_t x) { return x; }

int32_t nb_win_probe_warp_render_nbfp(const uint8_t *packet_bytes,
                                      int32_t packet_len, uint8_t *out_rgba,
                                      int32_t out_cap, int32_t *out_w,
                                      int32_t *out_h) {
  if (!out_rgba || out_cap < 0 || !out_w || !out_h) {
    return NB_SUBMIT_RETRY;
  }
  NbFrameHeader header;
  const int32_t status = validate_packet(packet_bytes, packet_len, header);
  if (status != NB_SUBMIT_ACCEPTED) {
    return status;
  }
  const uint64_t rgba_bytes =
      static_cast<uint64_t>(header.viewport_w_px) * header.viewport_h_px * 4U;
  if (rgba_bytes > static_cast<uint64_t>(out_cap) ||
      !render(packet_bytes, header, out_rgba)) {
    return NB_SUBMIT_RETRY;
  }
  *out_w = static_cast<int32_t>(header.viewport_w_px);
  *out_h = static_cast<int32_t>(header.viewport_h_px);
  return NB_SUBMIT_ACCEPTED;
}
