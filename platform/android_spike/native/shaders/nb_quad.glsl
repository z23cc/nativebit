#version 450
// NBFP v1 quad shader for the thin Vulkan 1.1 renderer, a line-for-line port of the D3D11 WARP
// probe HLSL (`platform/windows/native/nb_warp_probe.cpp`). Built twice by NDK glslc:
// `-fshader-stage=vert -DNB_VERTEX` and `-fshader-stage=frag`.

// 80-byte block: NbQuad (64 B) + viewport + padding, matching QuadConstants in nb_android_vk.cpp.
layout(push_constant, std430) uniform QuadConstants {
  vec4 rect;
  vec4 radii; // tl, tr, br, bl
  uint fill_rgba;
  uint border_rgba;
  float border_width;
  float shadow_blur;
  uint shadow_rgba;
  float shadow_dy;
  float shadow_dx;
  uint reserved;
  vec2 viewport;
} pc;

#ifdef NB_VERTEX

void main() {
  vec2 box_min = pc.rect.xy - 1.0;
  vec2 box_max = pc.rect.xy + pc.rect.zw + 1.0;
  if ((pc.shadow_rgba >> 24) != 0u) {
    float pad = pc.shadow_blur > 0.0 ? ceil(3.0 * pc.shadow_blur) + 1.0 : 1.0;
    vec2 shifted = pc.rect.xy + vec2(pc.shadow_dx, pc.shadow_dy);
    box_min = min(box_min, shifted - pad);
    box_max = max(box_max, shifted + pc.rect.zw + pad);
  }
  uint vid = uint(gl_VertexIndex);
  vec2 corner = vec2((vid & 1u) != 0u ? box_max.x : box_min.x,
                     (vid & 2u) != 0u ? box_max.y : box_min.y);
  // Vulkan NDC +Y points down, the same direction as NBFP pixel rows: no flip.
  gl_Position = vec4(2.0 * corner.x / pc.viewport.x - 1.0,
                     2.0 * corner.y / pc.viewport.y - 1.0, 0.0, 1.0);
}

#else

layout(location = 0) out vec4 out_color;

float rounded_box(vec2 p, vec2 half_size) {
  vec2 rx = p.x > 0.0 ? pc.radii.yz : pc.radii.xw;
  float r = clamp(p.y > 0.0 ? rx.y : rx.x, 0.0, min(half_size.x, half_size.y));
  vec2 q = abs(p) - half_size + r;
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

vec4 unpack_rgba(uint packed) {
  return vec4(float(packed & 255u), float((packed >> 8) & 255u),
              float((packed >> 16) & 255u), float(packed >> 24)) / 255.0;
}

float linear_channel(float srgb) {
  return srgb <= 0.04045 ? srgb / 12.92 : pow((srgb + 0.055) / 1.055, 2.4);
}

vec4 premultiplied(vec4 srgb, float coverage) {
  float alpha = srgb.a * coverage;
  vec3 linear_rgb = vec3(linear_channel(srgb.r), linear_channel(srgb.g),
                         linear_channel(srgb.b));
  return vec4(linear_rgb * alpha, alpha);
}

float shadow_erf(float x) {
  float ax = abs(x);
  float t = 1.0 / (1.0 + 0.3275911 * ax);
  float y = 1.0 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t
                   - 0.284496736) * t + 0.254829592) * t * exp(-ax * ax);
  return x < 0.0 ? -y : y;
}

void main() {
  // gl_FragCoord has an upper-left origin with pixel centres at .5, like SV_Position.
  vec2 half_size = pc.rect.zw * 0.5;
  vec2 local = gl_FragCoord.xy - (pc.rect.xy + half_size);
  float sd_body = rounded_box(local, half_size);
  float body = clamp(0.5 - sd_body, 0.0, 1.0);
  float inner = pc.border_width > 0.0 ? clamp(0.5 - (sd_body + pc.border_width), 0.0, 1.0)
                                      : body;
  vec4 color = premultiplied(unpack_rgba(pc.fill_rgba), inner) +
               premultiplied(unpack_rgba(pc.border_rgba), max(0.0, body - inner));
  if ((pc.shadow_rgba >> 24) != 0u && body < 1.0) {
    float sd_shadow = rounded_box(local - vec2(pc.shadow_dx, pc.shadow_dy), half_size);
    float coverage = 1.0 - smoothstep(-0.5, 0.5, sd_shadow);
    if (pc.shadow_blur > 0.0) {
      coverage = clamp(0.5 * (1.0 - shadow_erf(sd_shadow / (1.41421356 * pc.shadow_blur))),
                       0.0, 1.0);
    }
    color += premultiplied(unpack_rgba(pc.shadow_rgba), coverage * (1.0 - body));
  }
  out_color = color;
}

#endif
