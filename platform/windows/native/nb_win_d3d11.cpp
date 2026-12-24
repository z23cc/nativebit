#include "nb_win_views.h"
#include "../../common/nb_damage.h"
#include "../../common/nb_packet.h"
#include "../../common/nb_filters.h"
#include "../../common/nb_clips.h"
#include "../../common/nb_pixels.h"

#include <d3d11_1.h>

#include <dcomp.h>
#pragma comment(lib, "dcomp.lib")
#include <d3dcompiler.h>
#include <dxgi1_6.h>
#include <wincodec.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <memory>
#include <new>
#include <string>

extern "C" { __declspec(selectany) void (*nb_update_frame)(void) = nullptr; }

namespace {

using Microsoft::WRL::ComPtr;

using namespace nb_packet;
static_assert(kMaxTexture == D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION);
constexpr DXGI_FORMAT kFloat = DXGI_FORMAT_R16G16B16A16_FLOAT;
constexpr DXGI_FORMAT kColor = DXGI_FORMAT_B8G8R8A8_UNORM_SRGB;

// Those after PipelineCount draw the box of Quad. The shader of Backdrop is not in `pixels`.
enum Pipeline : unsigned {
  Quad, Glyph, Icon, Surface, Fill, GlyphFill, Stroke, PipelineCount, Hole, Backdrop, BeginGroup, EndGroup
};

struct DrawInstance {
  NbQuad quad{};
  float uv[4]{};
  float opacity = 0.0f;
  uint32_t mode = 0;
  float texture_size[2]{};
};

struct DrawUniform {
  float width;
  float height;
  uint32_t first;
  uint32_t pipeline;
};

static_assert(sizeof(DrawInstance) == 96);
static_assert(sizeof(DrawUniform) == 16);

constexpr char kShaders[] = R"hlsl(
struct Instance {
  float4 rect;
  float4 radii;
  uint fill;
  uint border;
  float border_width;
  float shadow_blur;
  uint shadow;
  float shadow_dy;
  float shadow_dx;
  uint reserved;
  float4 uv;
  float opacity;
  uint mode;
  float2 tex_size;
};
StructuredBuffer<Instance> instances : register(t0);
Texture2D<float4> image : register(t1);
SamplerState linear_clamp : register(s0);
cbuffer DrawUniform : register(b0) {
  float2 viewport;
  uint first;
  uint pipeline;
};
// NbOpenTurn of nb_clips.h, and NbClipUniform up to its turns, which have a buffer of their own.
struct OpenTurn {
  float4 axes;
  float4 inverse;
  float2 shift;
  float2 back;
  float4 clip;
};
cbuffer ClipUniform : register(b1) {
  uint clip_count;
  uint open_turns;
  uint clip_owners;
  float curve;
  float4 clip_rect[8];
  float4 clip_radii[8];
  float4 curves[2];
};
cbuffer TurnUniform : register(b5) {
  OpenTurn turns[4];
};
// TURNED makes the shaders for what is in a turned group. The others have no code for turns.
#ifdef TURNED
#define turn_count open_turns
#else
#define turn_count 0u
#endif
// NbBoxFill of nb_box_fill.h.
cbuffer FillUniform : register(b2) {
  float4 fill_f;
  float fill_f4;
  uint fill_shape;
  uint fill_count;
  uint fill_on_border;
  float4 fill_offsets[2];
  float4 fill_colors[8];
};

struct Varying {
  float4 pos : SV_Position;
  nointerpolation uint index : TEXCOORD0;
};

// The point of the window `p` in the pixels of a group: 0 is the window, n the nth open turn.
float2 to_flat(float2 p, uint group) {
  if (group != 0u) {
    OpenTurn t = turns[(group - 1u) & 3u];
    p = p.x * t.inverse.xy + p.y * t.inverse.zw + t.back;
  }
  return p;
}
// How many pixels of the group one pixel of the window is across an edge with the unit normal `n`: 1
// but under a skew.
float flat_pixel(float2 n, uint group) {
  float size = 1.0;
  if (group != 0u) {
    float4 m = turns[(group - 1u) & 3u].inverse;
    size = length(n.x * m.xz + n.y * m.yw);
  }
  return size;
}
float2 flat_pixels(uint group) {
  return float2(flat_pixel(float2(1.0, 0.0), group), flat_pixel(float2(0.0, 1.0), group));
}
// The most a pixel of the window has of what lies between edges `size` flat pixels apart. A skew
// brings both into one pixel. Without one, what is thinner than a pixel is drawn as it is upright.
float2 between_edges(float2 size, uint group) {
  float2 pixels = flat_pixels(group);
  return max(size + max(1.0 - size, 0.0) * saturate(2.0 - pixels), 0.0) / max(pixels, 1e-30);
}
// `part` of a pixel by the nearest edge of a box of `size`, held to what lies between its edges.
float box_part(float part, float2 size, uint group) {
  if (group != 0u) {
    float2 most = between_edges(size, group);
    part = min(part, min(most.x, most.y));
  }
  return part;
}
// The place in the clip space of `p`, in the pixels of what is drawn.
float4 clip_place(float2 p, float2 size) {
  if (turn_count != 0u) {
    OpenTurn t = turns[(turn_count - 1u) & 3u];
    p = p.x * t.axes.xy + p.y * t.axes.zw + t.shift;
  }
  return float4(2.0 * p.x / size.x - 1.0, 1.0 - 2.0 * p.y / size.y, 0.0, 1.0);
}

Varying vs_main(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
  Varying output;
  output.index = first + iid;
  Instance q = instances[output.index];
  bool box = pipeline == 0u || pipeline == 4u;
  float2 pad = float2(0.0, 0.0);
  if (box || pipeline == 3u || (turn_count != 0u && pipeline == 2u)) {
    pad = max(flat_pixels(turn_count), float2(1.0, 1.0));
  }
  float2 lo = q.rect.xy - pad;
  float2 hi = q.rect.xy + q.rect.zw + pad;
  if (box && (q.shadow >> 24) != 0u && (q.reserved & 1u) == 0u) {
    float2 spread = ceil(3.0 * max(q.shadow_blur, 0.0)) + pad;
    spread += max(0.0, asfloat(q.reserved));
    float2 shifted = q.rect.xy + float2(q.shadow_dx, q.shadow_dy);
    lo = min(lo, shifted - spread);
    hi = max(hi, shifted + q.rect.zw + spread);
  }
  float2 p = float2((vid & 1u) != 0u ? hi.x : lo.x, (vid & 2u) != 0u ? hi.y : lo.y);
  if (pipeline==3u && q.mode==3u) p=viewport*float2(vid&1u,vid>>1);
  output.pos = clip_place(p, viewport);
  return output;
}

)hlsl" NB_CURVE_SHADER NB_TONE(float3) R"hlsl(
float sdf(float2 p, float2 half_size, float4 radii, float bend) {
  float2 pair = p.x > 0.0 ? radii.yz : radii.xw;
  float radius = clamp(p.y > 0.0 ? pair.y : pair.x, 0.0, min(half_size.x, half_size.y));
  // FXC warns about an uninitialized result for a return inside the bend branch.
  float2 q = abs(p) - half_size + radius;
  float d = min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - radius;
  if (bend > 0.0) d = nbCurve(abs(p.x)-half_size.x,abs(p.y)-half_size.y,radius,min(half_size.x,half_size.y),bend);
  return d;
}
float distance_to_rect(float2 p, float4 rect, float4 radii, float bend) {
  float2 half_size = rect.zw * 0.5;
  return sdf(p - (rect.xy + half_size), half_size, radii, bend);
}
// What makes pixels of the window of that distance, in the group both are in.
float edge_scale(float2 p, float4 rect, float4 radii, uint group) {
  float scale = 1.0;
  if (group != 0u) {
    float2 half_size = rect.zw * 0.5;
    p -= rect.xy + half_size;
    float2 pair = p.x > 0.0 ? radii.yz : radii.xw;
    float radius = clamp(p.y > 0.0 ? pair.y : pair.x, 0.0, min(half_size.x, half_size.y));
    float2 q = abs(p) - half_size + radius;
    float2 n = q.x > q.y ? float2(1.0, 0.0) : float2(0.0, 1.0);
    if (min(q.x, q.y) > 0.0) {
      n = q / max(length(q), 1e-30);
    }
    n.x = p.x < 0.0 ? -n.x : n.x;
    n.y = p.y < 0.0 ? -n.y : n.y;
    scale = 1.0 / max(flat_pixel(n, group), 1e-30);
  }
  return scale;
}
// `window` is where the pixel is in the window.
float clip_mask(float2 window) {
  float mask = 1.0;
#ifdef TURNED
  for (uint t = 0u; t < turn_count; ++t) {
    float2 at = to_flat(window, t + 1u);
    float4 edge = turns[t & 3u].clip;
    float2 part = saturate(min(at - edge.xy, edge.zw - at) / flat_pixels(t + 1u) + 0.5);
    part = min(part, between_edges(edge.zw - edge.xy, t + 1u));
    mask *= part.x * part.y;
  }
#endif
  for (uint i = 0u; i < clip_count; ++i) {
    uint owner = turn_count != 0u ? (clip_owners >> (4u * i)) & 15u : 0u;
    float2 p = to_flat(window, owner);
    mask *= box_part(saturate(0.5 - distance_to_rect(p, clip_rect[i], clip_radii[i], curves[i/4u][i%4u]) *
                                        edge_scale(p, clip_rect[i], clip_radii[i], owner)),
                     clip_rect[i].zw, owner);
  }
  return mask;
}
float4 unpack_rgba(uint c) {
  return float4(float(c & 255u), float((c >> 8) & 255u),
                float((c >> 16) & 255u), float(c >> 24)) / 255.0;
}
float linear_ch(float c) {
  return c <= 0.04045 ? c / 12.92 : pow(max((c + 0.055) / 1.055, 0.0), 2.4);
}
float3 linear_rgb(float3 c) {
  return float3(linear_ch(c.r), linear_ch(c.g), linear_ch(c.b));
}
float4 premul(float4 c, float coverage) {
  float a = c.a * coverage;
  return float4(linear_rgb(c.rgb) * a, a);
}
float shadow_erf(float x) {
  float ax = abs(x);
  float t = 1.0 / (1.0 + 0.3275911 * ax);
  float y = 1.0 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t
                   - 0.284496736) * t + 0.254829592) * t * exp(-ax * ax);
  return x < 0.0 ? -y : y;
}
// The box at `p`, body, border and shadow. `fill` and `border` are straight sRGB.
float4 shade_box(Instance q, float2 p, float4 fill, float4 border) {
  float scale = edge_scale(p, q.rect, q.radii, turn_count);
  float sd = distance_to_rect(p, q.rect, q.radii, curve) * scale;
  float width = max(q.border_width, 0.0);
  float body = box_part(saturate(0.5 - sd), q.rect.zw, turn_count);
  float inner = box_part(saturate(0.5 - sd - width * scale), q.rect.zw - 2.0 * width, turn_count);
  float4 c = premul(fill, inner) +
             premul(border, max(0.0, body - inner));
  bool inset = (q.reserved & 1u) != 0u;
  if ((q.shadow >> 24) != 0u && (inset ? inner > 0.0 : body < 1.0)) {
    float delta = asfloat(q.reserved & ~1u);
    if (inset) delta = -delta - width;
    q.rect.xy -= delta;
    q.rect.zw += 2.0 * delta;
    q.radii = (q.radii > 0.0) ? max(q.radii + delta, 0.0) : 0.0;
    bool empty = min(q.rect.z, q.rect.w) <= 0.0;
    q.rect.zw = max(q.rect.zw, 0.0);
    float2 back = p - float2(q.shadow_dx, q.shadow_dy);
    float sh = distance_to_rect(back, q.rect, q.radii, curve);
    float edge = sh * edge_scale(back, q.rect, q.radii, turn_count);
    float cov = 1.0 - smoothstep(-0.5, 0.5, edge);
    if (turn_count != 0u) {
      // Without what lies beyond the opposite edge.
      float2 most = between_edges(q.rect.zw, turn_count);
      cov = max(cov - smoothstep(-0.5, 0.5, -min(most.x, most.y) - edge), 0.0);
    }
    if (q.shadow_blur > 0.0) {
      cov = saturate(0.5 * (1.0 - shadow_erf(sh / (1.41421356 * q.shadow_blur))));
    }
    if (empty) cov = 0.0;
    c += premul(unpack_rgba(q.shadow), inset ? (1.0 - cov) * inner : cov * (1.0 - body));
  }
  return c;
}
float4 ps_quad(Varying input) : SV_Target {
  Instance q = instances[input.index];
  float2 p = to_flat(input.pos.xy, turn_count);
  return shade_box(q, p, unpack_rgba(q.fill), unpack_rgba(q.border)) * clip_mask(input.pos.xy);
}
// How much of a stripe pattern lies between 0 and `x`.
float stripe_length(float x) {
  float width = fill_f.y;
  float period = fill_f.z;
  float k = floor(x / period);
  return k * width + min(x - k * period, width);
}
float fill_place(float2 p) {
  float t = 0.0;
  if (fill_shape == 0u) {
    t = fill_f.x + p.x * fill_f.y + p.y * fill_f.z;
  } else if (fill_shape == 1u) {
    t = fill_f.x + length((p - fill_f.yz) * float2(fill_f.w, fill_f4));
  } else if (fill_shape == 2u) {
    float2 d = p - fill_f.yz;
    // atan2 may lose the sign of -d.y at zero, and with it the side it lands on.
    float turn = d.x > 0.0 ? 0.25 : (d.x < 0.0 ? 0.75 : 0.0);
    if (d.y != 0.0) {
      turn = atan2(d.x, -d.y) / 6.28318531;
    }
    t = frac(fill_f.x + turn);
  } else {
    float a = fill_f.x + (p.x + p.y) * 0.70710678 - 0.5;
    a -= floor(a / fill_f.z) * fill_f.z;
    t = stripe_length(a + 1.0) - stripe_length(a);
  }
  return t;
}
// The straight sRGB colour of a box fill at `t`, interpolated premultiplied.
float4 fill_color(float t) {
  float4 c = fill_colors[0];
  for (uint i = 1u; i < 8u; ++i) {
    if (i < fill_count) {
      float a = fill_offsets[(i - 1u) >> 2u][(i - 1u) & 3u];
      float b = fill_offsets[i >> 2u][i & 3u];
      if (t >= b) {
        c = fill_colors[i];
      } else if (t >= a) {
        c = lerp(fill_colors[i - 1u], fill_colors[i], (t - a) / max(b - a, 1e-30));
      }
    }
  }
  float3 rgb = c.a > 0.0 ? saturate(c.rgb / max(c.a, 1e-30)) : float3(0.0, 0.0, 0.0);
  return float4(rgb, c.a);
}
float4 ps_fill(Varying input) : SV_Target {
  Instance q = instances[input.index];
  float2 p = to_flat(input.pos.xy, turn_count);
  float4 color = fill_color(fill_place(p - (q.rect.xy + q.rect.zw * 0.5)));
  float4 fill = unpack_rgba(q.fill);
  float4 border = unpack_rgba(q.border);
  if (fill_on_border != 0u) {
    border = color;
  } else {
    fill = color;
  }
  return shade_box(q, p, fill, border) * clip_mask(input.pos.xy);
}
)hlsl" // MSVC takes 16380 bytes in one piece.
                            R"hlsl(
// NbStroke and NbStrokeUniform of nb_strokes.h.
struct Stroke {
  float2 a;
  float2 b;
  float2 c;
  float2 d;
  float2 width;
  float dash;
  float gap;
  float phase;
  uint rgba;
  uint ends;
  uint zero;
};
StructuredBuffer<Stroke> strokes : register(t2);
cbuffer StrokeUniform : register(b3) {
  float2 stroke_viewport;
  float2 stroke_origin;
  float2 stroke_scale;
  float stroke_opacity;
  uint stroke_steps;
  uint stroke_first;
  uint3 stroke_pad;
};
struct StrokeVarying {
  float4 pos : SV_Position;
  // px from the middle of the line, half its width, and px from an end that is smoothed, 1 and more
  // elsewhere.
  float4 place : TEXCOORD0;
  // Units into the dash pattern, units along the line for one px of the window, and the slant of a side
  // of a taper: px across it for one across the line.
  float3 along : TEXCOORD1;
  nointerpolation float3 shape : TEXCOORD2; // dash and period in units, 1 for round ends
  nointerpolation float4 color : TEXCOORD3;
#ifdef TURNED
  float pixel : TEXCOORD4; // flat px across the line for one of the window
#endif
};
float2 cubic_at(float2 a, float2 b, float2 c, float2 d, float t) {
  float u = 1.0 - t;
  return u * u * u * a + 3.0 * u * t * (u * b + t * c) + t * t * t * d;
}
// How far the point goes for `t`, a third of it.
float2 cubic_speed(float2 a, float2 b, float2 c, float2 d, float t) {
  float u = 1.0 - t;
  return u * u * (b - a) + 2.0 * u * t * (c - b) + t * t * (d - c);
}
// The unit direction at `t`. Where a control point lies on an end, of the next point.
float2 cubic_direction(float2 a, float2 b, float2 c, float2 d, float t) {
  float2 v = cubic_speed(a, b, c, d, t);
  if (dot(v, v) < 1e-8) {
    v = t < 0.5 ? c - a : d - b;
  }
  if (dot(v, v) < 1e-8) {
    v = d - a;
  }
  float l = length(v);
  return l > 0.0 ? v / max(l, 1e-30) : float2(1.0, 0.0);
}
StrokeVarying vs_stroke(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
  Stroke s = strokes[stroke_first + iid];
  float2 a = stroke_origin + stroke_scale * s.a;
  float2 b = stroke_origin + stroke_scale * s.b;
  float2 c = stroke_origin + stroke_scale * s.c;
  float2 d = stroke_origin + stroke_scale * s.d;
  float unit = min(stroke_scale.x, stroke_scale.y);
  float2 width = s.width * unit;
  float bend = max(length(a - 2.0 * b + c), length(b - 2.0 * c + d));
  float pieces = bend < 0.01 ? 1.0 : ceil(sqrt(3.0 * (bend + max(width.x, width.y))));
  uint n = (uint)clamp(pieces, 1.0, (float)stroke_steps);
  uint i = min(vid >> 1u, n);
  float t = (float)i / (float)n;
  float2 p = cubic_at(a, b, c, d, t);
  float2 dir = cubic_direction(a, b, c, d, t);
  float half_width = 0.5 * lerp(width.x, width.y, t);
  if (s.width.x == s.width.y) {
    half_width = max(half_width, 0.5);
  }
  // From how the curve runs here: its ends may be one point. Never less than 0.5, so that the
  // smoothed side is at most a pixel wide.
  float widening = 0.5 * (width.y - width.x) / max(3.0 * length(cubic_speed(a, b, c, d, t)), 1e-3);
  float slant = max(1.0 / sqrt(1.0 + widening * widening), 0.5);
  float rate = length(dir / stroke_scale);
  bool open_start = (s.ends & 1u) == 0u;
  bool open_end = (s.ends & 2u) == 0u;
  float along = 0.0;
  if (s.dash > 0.0) {
    float2 last = a;
    [loop] for (uint k = 1u; k <= i; ++k) {
      float2 next = cubic_at(a, b, c, d, (float)k / (float)n);
      along += length((next - last) / stroke_scale);
      last = next;
    }
    along += s.phase;
  }
  bool round_ends = s.ends == 4u;
  // Flat pixels for one of the window, across the line and along it.
  float2 pixel = float2(flat_pixel(float2(-dir.y, dir.x), turn_count), flat_pixel(dir, turn_count));
  slant /= pixel.x;
  float beyond = 0.5 * pixel.y + (round_ends ? half_width : 0.0);
  float grow = 0.0;
  if (i == 0u && open_start) {
    grow = -beyond;
  }
  if (i == n && open_end) {
    grow = beyond;
  }
  float from_start = pixel.y;
  float from_end = pixel.y;
  if (open_start) {
    float first_piece = distance(a, cubic_at(a, b, c, d, 1.0 / (float)n));
    from_start = i == 0u ? -beyond : (i == 1u ? first_piece + max(grow, 0.0) : first_piece + 1.0);
  }
  if (open_end) {
    float last_piece = distance(d, cubic_at(a, b, c, d, 1.0 - 1.0 / (float)n));
    from_end = i == n ? -beyond : (i + 1u == n ? last_piece - min(grow, 0.0) : last_piece + 1.0);
  }
  along += grow * rate;
  rate *= pixel.y;
  if (!round_ends) {
    from_start /= pixel.y;
    from_end /= pixel.y;
  }
  float across = ((vid & 1u) != 0u ? 1.0 : -1.0) * (half_width + 0.5 / slant);
  p += dir * grow + float2(-dir.y, dir.x) * across;
  float4 color = unpack_rgba(s.rgba);
  StrokeVarying output;
  output.pos = clip_place(p, stroke_viewport);
  output.place = float4(across, half_width, from_start, from_end);
  output.along = float3(along, rate, slant);
  output.shape = float3(s.dash, s.dash + s.gap, round_ends ? 1.0 : 0.0);
  output.color = float4(linear_rgb(color.rgb), color.a * stroke_opacity);
#ifdef TURNED
  output.pixel = pixel.x;
#endif
  return output;
}
float dash_length(float x, float2 shape) {
  float k = floor(x / shape.y);
  return k * shape.x + min(x - k * shape.y, shape.x);
}
float4 ps_stroke(StrokeVarying input) : SV_Target {
  float half_width = input.place.y;
  bool round_ends = input.shape.z > 0.5;
  float away = abs(input.place.x);
  if (round_ends) {
    away = length(float2(away, max(0.0, -min(input.place.z, input.place.w))));
  }
  float most = 2.0 * half_width;
#ifdef TURNED
  most /= max(input.pixel, 1e-30);
#endif
  float coverage = min(saturate((half_width - away) * input.along.z + 0.5), most);
  if (!round_ends) {
    // What a pixel has of the way from end to end: nothing of a line without a length.
    coverage *= saturate(min(input.place.z, 0.5) + min(input.place.w, 0.5));
  }
  if (input.shape.x > 0.0) {
    float2 shape = float2(input.shape.x, max(input.shape.y, 1e-30));
    float rate = max(input.along.y, 1e-30);
    float a = input.along.x - 0.5 * rate;
    a -= floor(a / shape.y) * shape.y;
    coverage *= (dash_length(a + rate, shape) - dash_length(a, shape)) / rate;
  }
  float alpha = input.color.a * coverage * clip_mask(input.pos.xy);
  return float4(input.color.rgb * alpha, alpha);
}
float2 atlas_uv(float2 p, Instance q) {
  return lerp(q.uv.xy, q.uv.zw, saturate((p - q.rect.xy) / q.rect.zw));
}
// A glyph pixel covered by `coverage` in the straight sRGB `fg`.
float4 shade_glyph(float coverage, float4 fg, float opacity) {
  float3 rgb = linear_rgb(fg.rgb);
  float gamma = lerp(0.46, 1.0, smoothstep(0.0, 0.5, dot(rgb, float3(0.2126, 0.7152, 0.0722))));
  float a = pow(max(coverage, 0.0), gamma) * fg.a * opacity;
  return float4(rgb * a, a);
}
float4 ps_glyph(Varying input) : SV_Target {
  Instance q = instances[input.index];
  float2 p = to_flat(input.pos.xy, turn_count);
  float4 texel = image.Sample(linear_clamp, atlas_uv(p, q));
  float opacity = q.opacity * clip_mask(input.pos.xy);
  if (q.mode == 2u) {
    float4 fg = unpack_rgba(q.fill);
    return float4(linear_rgb(fg.rgb),1) * (fg.a * texel.r * opacity);
  }
  if (q.mode != 0u) {
    return texel * opacity;
  }
  return shade_glyph(texel.r, unpack_rgba(q.fill), opacity);
}
// Text under a fill. `tex_size` is where the places of the fill are counted from.
float4 ps_glyph_fill(Varying input) : SV_Target {
  Instance q = instances[input.index];
  float2 p = to_flat(input.pos.xy, turn_count);
  float coverage = image.Sample(linear_clamp, atlas_uv(p, q)).r;
  return shade_glyph(coverage, fill_color(fill_place(p - q.tex_size)),
                     q.opacity * clip_mask(input.pos.xy));
}
float4 ps_icon(Varying input) : SV_Target {
  Instance q = instances[input.index];
  float2 p = to_flat(input.pos.xy, turn_count);
  float part = 1.0;
  if (turn_count != 0u) {
    // The edge is that of its quad. The ink is that of the upright pixel nearest to here.
    float2 middle = q.rect.xy + 0.5 * q.rect.zw;
    float2 inside = max(0.5 * q.rect.zw - 0.5, 0.0);
    float edge = distance_to_rect(p, q.rect, float4(0.0, 0.0, 0.0, 0.0),0.0) *
                 edge_scale(p, q.rect, float4(0.0, 0.0, 0.0, 0.0), turn_count);
    part = box_part(saturate(0.5 - edge), q.rect.zw, turn_count);
    p = middle + clamp(p - middle, -inside, inside);
  }
  float coverage = image.Sample(linear_clamp, atlas_uv(p, q)).r;
  return premul(unpack_rgba(q.fill), coverage * q.opacity * clip_mask(input.pos.xy) * part);
}
float4 surface_tap(int2 xy, int2 limit) {
  float4 c = image.Load(int3(clamp(xy, int2(0, 0), limit), 0));
  return float4(c.rgb * c.a, c.a);
}
float4 sample_surface(float2 uv, Instance q) {
  float4 result = float4(0.0, 0.0, 0.0, 0.0);
  if ((q.mode & 4u) != 0u) {
    float4 c = image.Load(int3(min(int2(uv * q.tex_size), int2(q.tex_size) - 1), 0));
    result = (q.mode & 256u) != 0u ? float4(c.rgb * c.a, c.a) : c;
  } else if ((q.mode & 256u) == 0u) {
    result = image.SampleLevel(linear_clamp, uv, 0.0);
  } else {
    float2 p = uv * q.tex_size - 0.5;
    int2 base = int2(floor(p));
    int2 limit = int2(q.tex_size) - 1;
    float2 fraction = frac(p);
    float4 a = lerp(surface_tap(base, limit), surface_tap(base + int2(1, 0), limit), fraction.x);
    float4 b = lerp(surface_tap(base + int2(0, 1), limit),
                    surface_tap(base + int2(1, 1), limit), fraction.x);
    result = lerp(a, b, fraction.y);
  }
  return result;
}
cbuffer FxUniform : register(b6) {float4 fx[29];};
Texture2D<float4> fxOther : register(t3);
Texture2D<float4> pathMask : register(t4);
#define FXPARAM
#define FXTEX
#define FXARG
#define FXPATH(q) pathMask.Load(int3(q,0)).a
// Projection without color operations interpolates the original linear values, including HDR.
#define FXREAD(q) (all(fx[16]==0) ? image.Load(int3(q,0)) : fxSrgb(image.Load(int3(q,0))))
#define FXOTHER(q) fxSrgb(fxOther.Load(int3(q,0)))
)hlsl" NB_FILTER_SHADER R"hlsl(
float4 fxLinear(float4 c) {return float4(linear_rgb(c.rgb/max(0.000001,c.a)),1.0)*c.a;}
float4 ps_surface(Varying input) : SV_Target {
  Instance q = instances[input.index];
  float4 result = float4(0.0, 0.0, 0.0, 0.0);
  if (q.mode == 3u) {
    float2 d = input.pos.xy - q.rect.xy;
    float4 mask = saturate(float4(d, q.rect.zw - d) / max(q.radii, 0.00001));
    mask=q.radii>0?mask:1.0;
    float cover=clip_mask(input.pos.xy)*q.opacity*min(mask.x,mask.z)*min(mask.y,mask.w);
    if (fx[18].x<0 && fx[28].w==0) cover*=pathMask.Load(int3(input.pos.xy,0)).a;
    float4 resolved = fxPass(input.pos.xy,cover);
    result = all(fx[16]==0) ? resolved : fxLinear(resolved);
  } else {
  float2 p = to_flat(input.pos.xy, turn_count);
  float edge = distance_to_rect(p, q.rect, q.radii, curve) * edge_scale(p, q.rect, q.radii, turn_count);
  float coverage = box_part(saturate(0.5 - edge), q.rect.zw, turn_count) * clip_mask(input.pos.xy);
  float2 local = p - q.rect.xy;
  float4 fill = unpack_rgba(q.fill);
  float2 uv = saturate(local / q.rect.zw);
  bool clip_out = false;
  if ((q.mode & 1u) != 0u) {
    if (any(local < 0.0) || any(local >= q.tex_size)) {
      clip_out = true;
    } else {
      uv = local / q.tex_size;
    }
  } else if ((q.mode & 2u) != 0u) {
    uv = frac(local / q.tex_size);
  }
  if (clip_out) {
    result = premul(fill, coverage);
  } else {
    float4 c = sample_surface(uv, q);
    if (c.a > 0 && (q.shadow_dx != 0 || q.shadow_dy != 0))
      c.rgb = nbTone(c.rgb/c.a,q.shadow_dx,q.shadow_dy)*c.a;
    if ((q.uv.w==1 || q.uv.w==3) && c.a>0) {
      float3 lin = saturate(c.rgb / c.a);
      float3 rgb = lin > 0.0031308 ? 1.055 * pow(lin, 1.0 / 2.4) - 0.055 : 12.92 * lin;
      rgb = lerp(rgb, dot(rgb, float3(0.2126, 0.7152, 0.0722)), q.uv.z);
      c.rgb = linear_rgb(saturate((rgb * q.uv.x - 0.5) * q.uv.y + 0.5)) * c.a;
    }
    if (q.uv.w>=2) c=fxLinear(fxColors(fxSrgb(c)));
    float background_alpha = q.opacity > 1e-5 ? saturate(fill.a / q.opacity) : 0.0;
    fill.a = background_alpha;
    result = (c + premul(fill, 1.0 - c.a)) * (q.opacity * coverage);
  }
  }
  return result;
}
)hlsl";

// Compiled with the shaders above by the first packet that blurs, so other apps start without it.
constexpr char kBlurShaders[] = R"hlsl(
// NbBlurPass and NbBlurPanel of nb_backdrop_blur.h.
cbuffer BlurUniform : register(b4) {
  int2 blur_origin;
  int2 blur_size;
  int2 blur_along;
  int blur_radius;
  int blur_pad;
  float4 blur_weights[7];
  float4 blur_source;
  float4 blur_tint;
  float blur_opacity;
};
float4 vs_blur(uint vid : SV_VertexID) : SV_Position {
  return float4(vid == 1u ? 3.0 : -1.0, vid == 2u ? -3.0 : 1.0, 0.0, 1.0);
}
float3 blur_tap(int2 p) {
  float4 c = image.Load(int3(blur_origin + clamp(p, int2(0, 0), blur_size - 1), 0));
  return blur_pad ? fxSrgb(c).rgb : c.rgb;
}
// Only the first pass of a float target needs encoding before averaging.
float4 ps_blur(float4 pos : SV_Position) : SV_Target {
  int2 p = int2(pos.xy);
  float3 sum = float3(0.0, 0.0, 0.0);
  if (blur_along.x == 0 && blur_along.y == 0) {
    int2 a = p * 2, b = a + 1, last = blur_size - 1;
    float2 part = float2(b.x < last.x ? 1.0 : b.x == last.x ? blur_weights[0].x : 0.0,
                         b.y < last.y ? 1.0 : b.y == last.y ? blur_weights[0].y : 0.0);
    sum = blur_tap(a) + blur_tap(int2(b.x, a.y)) * part.x +
          (blur_tap(int2(a.x, b.y)) + blur_tap(b) * part.x) * part.y;
    sum /= (1.0 + part.x) * (1.0 + part.y);
  } else {
    sum = blur_tap(p) * blur_weights[0].x;
    for (int i = 1; i <= blur_radius; ++i) {
      sum += (blur_tap(p - blur_along * i) + blur_tap(p + blur_along * i)) *
             blur_weights[uint(i) >> 2u][uint(i) & 3u];
    }
  }
  return float4(sum, 1.0);
}
float4 ps_backdrop(Varying input) : SV_Target {
  Instance q = instances[input.index];
  float2 p = input.pos.xy;
  float3 behind = image.SampleLevel(linear_clamp, (p - blur_source.xy) * blur_source.zw, 0.0).rgb;
  float4 fill = float4(lerp(behind, blur_tint.rgb, blur_tint.a), blur_opacity);
  return shade_box(q, p, fill, unpack_rgba(q.border)) * clip_mask(p);
}
)hlsl";

struct BlurUniform {
  NbBlurPass pass{};
  NbBlurPanel panel{};
};

struct BlurTexture {
  ComPtr<ID3D11Texture2D> texture;
  ComPtr<ID3D11ShaderResourceView> srv;
  ComPtr<ID3D11RenderTargetView> rtv;
};

// The blur behind one panel. `steps` are a copy of the source, the halvings, the blur along the
// rows, and that along the columns too, each made from the one before it. There are none where one
// of them could not be made.
struct BackdropBlur {
  bool floating = false;
  NbBackdropBlur blur{};
  std::vector<BlurTexture> steps;
  bool ready = false;

  // What the texels of step `i` have been halved to.
  uint32_t halvings(size_t i) const { return std::min(static_cast<uint32_t>(i), blur.halvings); }
};

struct Target {
  bool floating = false;
  ComPtr<ID3D11Texture2D> texture;
  ComPtr<ID3D11RenderTargetView> rtv;
  uint32_t width = 0;
  uint32_t height = 0;
  std::vector<BackdropBlur> blurs; // of the last packet
  // Both views retain their texture. Resize replaces the whole fixed-format target.
  struct Layer {
    ComPtr<ID3D11Texture2D> texture;
    ComPtr<ID3D11ShaderResourceView> srv;
    ComPtr<ID3D11RenderTargetView> rtv;
  } layers[13];
  uint64_t pictureOwners[13]{};
  ComPtr<ID3D11Buffer> program;
  uint64_t group_allocations = 0;
};

struct Damage {
  nb_damage::Frame previous;
  Target backing;
  std::array<uint64_t, 5> counts{};

  static std::unique_ptr<Damage> from_environment() {
    wchar_t flag[2]{};
    if (GetEnvironmentVariableW(L"NATIVEBIT_D3D11_DAMAGE", flag, 2) == 1 && flag[0] == L'1')
      return std::make_unique<Damage>();
    return {};
  }

  void accept(uint64_t area, uint64_t total) {
    ++counts[area == total ? 0 : area ? 1 : 2];
    counts[3] += area;
    counts[4] += total;
  }

  ~Damage() {
    if (counts[4])
      std::fprintf(stderr, "NB_D3D11_DAMAGE full=%llu partial=%llu unchanged=%llu "
                   "paintedPixels=%llu totalPixels=%llu\n",
                   counts[0], counts[1], counts[2], counts[3], counts[4]);
  }
};

struct Offscreen {
  std::unique_ptr<Damage> damage = Damage::from_environment();
  NbWinAppContext *app;
  uint32_t generation;
  Target target;
  ComPtr<ID3D11Texture2D> staging;
  bool accepted = false;
};

struct SurfaceSlot {
  Target target;
  ComPtr<ID3D11ShaderResourceView> srv;
  ComPtr<ID3D11Query> completion;
  bool in_flight = false;
};

struct SurfaceRing {
  std::array<SurfaceSlot, 3> slots;
  uint32_t storage = 0;
  uint32_t backing = 1;
  uint64_t revision = 1;
  int32_t published = -1;
  int32_t leased = -1;
  uint32_t force_busy = 0;
};

struct Batch {
  ComPtr<ID3D11ShaderResourceView> view;
  D3D11_RECT scissor{};
  NbClipUniform clip{};
  uint32_t first = 0;
  uint32_t count = 0;
  Pipeline pipeline = Quad;
  uint32_t fill = 0; // of FrameDraws::fills, stroke_uniforms or blurs, for those that have one
};

D3D11_RECT intersect_scissor(const D3D11_RECT &parent, const NbCmdWire &cmd) {
  const auto x = read_wire<int32_t>(&cmd.w1);
  const auto y = read_wire<int32_t>(&cmd.w2);
  const auto w = read_wire<int32_t>(&cmd.w3);
  const auto h = read_wire<int32_t>(&cmd.w4);
  return {
      static_cast<LONG>(std::clamp<int64_t>(x, parent.left, parent.right)),
      static_cast<LONG>(std::clamp<int64_t>(y, parent.top, parent.bottom)),
      static_cast<LONG>(
          std::clamp<int64_t>(int64_t{x} + std::max(w, 0), parent.left, parent.right)),
      static_cast<LONG>(
          std::clamp<int64_t>(int64_t{y} + std::max(h, 0), parent.top, parent.bottom)),
  };
}

float channel(uint32_t rgba, unsigned shift) {
  return static_cast<float>((rgba >> shift) & 255U) / 255.0f;
}

float linear(float c) { return c <= 0.04045f ? c / 12.92f : std::pow((c + 0.055f) / 1.055f, 2.4f); }

void clear_color(ID3D11DeviceContext *context, ID3D11RenderTargetView *rtv, uint32_t rgba,
                 ID3D11DeviceContext1 *partial = nullptr, const D3D11_RECT *region = nullptr) {
  const float a = channel(rgba, 24);
  const float color[] = {
      linear(channel(rgba, 0)) * a,
      linear(channel(rgba, 8)) * a,
      linear(channel(rgba, 16)) * a,
      a,
  };
  if (partial) {
    partial->ClearView(rtv, color, region, 1);
  } else {
    context->ClearRenderTargetView(rtv, color);
  }
}

bool compile(const char *entry, const char *target, ComPtr<ID3DBlob> &blob,
             std::string_view source = kShaders, bool turned = false) {
  static const D3D_SHADER_MACRO macros[]{{"TURNED", "1"}, {nullptr, nullptr}};
  ComPtr<ID3DBlob> errors;
  const HRESULT hr =
      D3DCompile(source.data(), source.size(), "NativeBit D3D11", turned ? macros : nullptr, nullptr,
                 entry, target,
                 D3DCOMPILE_ENABLE_STRICTNESS | D3DCOMPILE_WARNINGS_ARE_ERRORS, 0,
                 blob.GetAddressOf(), errors.GetAddressOf());
  if (FAILED(hr) && errors) {
    std::fputs(static_cast<const char *>(errors->GetBufferPointer()), stderr);
  }
  return SUCCEEDED(hr);
}

D3D11_TEXTURE2D_DESC texture_desc(uint32_t w, uint32_t h) {
  D3D11_TEXTURE2D_DESC desc{};
  desc.Width = w;
  desc.Height = h;
  desc.MipLevels = 1;
  desc.ArraySize = 1;
  desc.Format = DXGI_FORMAT_B8G8R8A8_TYPELESS;
  desc.SampleDesc.Count = 1;
  return desc;
}

HRESULT make_rtv(ID3D11Device *device, Target &target) {
  D3D11_RENDER_TARGET_VIEW_DESC desc{};
  desc.Format = target.floating ? kFloat : kColor;
  desc.ViewDimension = D3D11_RTV_DIMENSION_TEXTURE2D;
  return device->CreateRenderTargetView(target.texture.Get(), &desc, target.rtv.GetAddressOf());
}

HRESULT make_target(ID3D11Device *device, uint32_t w, uint32_t h, UINT bind, Target &target) {
  auto desc = texture_desc(w, h);
  if (target.floating) desc.Format = kFloat;
  desc.BindFlags = bind | D3D11_BIND_RENDER_TARGET;
  HRESULT hr = device->CreateTexture2D(&desc, nullptr, target.texture.GetAddressOf());
  if (SUCCEEDED(hr)) {
    hr = make_rtv(device, target);
  }
  if (SUCCEEDED(hr)) {
    target.width = w;
    target.height = h;
  }
  return hr;
}

NbWinAppContext *app_from(int64_t handle) {
  return reinterpret_cast<NbWinAppContext *>(static_cast<intptr_t>(handle));
}

Offscreen *offscreen_from(int64_t handle) {
  return reinterpret_cast<Offscreen *>(static_cast<intptr_t>(handle));
}

} // namespace

namespace {

// A structured buffer that grows.
struct Table {
  ComPtr<ID3D11Buffer> buffer;
  ComPtr<ID3D11ShaderResourceView> view;
  UINT capacity = 0;
};

struct Shaders {
  ComPtr<ID3D11VertexShader> vertex;
  ComPtr<ID3D11VertexShader> stroke_vertex;
  std::array<ComPtr<ID3D11PixelShader>, PipelineCount> pixels;
};

} // namespace

struct NbWinD3D11State {
  std::vector<NbWinInk> tiles;
  ComPtr<ID3D11Device> device;
  ComPtr<ID3D11DeviceContext> context;
  Shaders shaders[2]; // the second for what is in a turned group, made for the first one
  ComPtr<ID3D11Buffer> turn_uniform;
  ComPtr<ID3D11SamplerState> sampler;
  ComPtr<ID3D11BlendState> blend;
  ComPtr<ID3D11RasterizerState> rasterizer;
  ComPtr<ID3D11Buffer> draw_uniform;
  ComPtr<ID3D11Buffer> clip_uniform;
  ComPtr<ID3D11Buffer> fill_uniform;
  ComPtr<ID3D11Buffer> stroke_uniform;
  ComPtr<ID3D11VertexShader> blur_vertex;
  ComPtr<ID3D11PixelShader> blur_pixels;
  ComPtr<ID3D11PixelShader> backdrop_pixels;
  ComPtr<ID3D11Buffer> blur_uniform; // the last one made, so the others are there when it is
  bool tried_blur = false;
  int32_t fail_blur = -1; // for tests: how many things are still made for a blur before one fails
  Table instances;
  Table strokes;
  std::unordered_map<uint32_t, SurfaceRing> surfaces;
  uint32_t next_surface_id = 1;
  bool warp = false;
  bool lost = false;

  ComPtr<ID3D11DeviceContext1> clear_context;
  bool checked_clear = false;

  bool supports_partial_clear() {
    if (!checked_clear) {
      checked_clear = true;
      D3D11_FEATURE_DATA_D3D11_OPTIONS options{};
      if (SUCCEEDED(device->CheckFeatureSupport(D3D11_FEATURE_D3D11_OPTIONS, &options,
                                                sizeof(options))) && options.ClearView) {
        context.As(&clear_context);
      }
    }
    return clear_context.Get() != nullptr;
  }
};

struct NbWinSwapchainState {
  ComPtr<IDCompositionDevice> composition;
  ComPtr<IDCompositionTarget> root;
  ComPtr<IDCompositionVisual> visual;
  bool scaled = false;
  bool floating = false, wanted = false, unsupported = false;
  float white = 1, limit = 1;
  ComPtr<ID3D11Buffer> material;
  ComPtr<ID3D11VertexShader> cover;
  ComPtr<ID3D11PixelShader> resolve;
  ComPtr<ID3D11ShaderResourceView> scene;
  ComPtr<ID3D11RenderTargetView> output;
  ComPtr<IDXGISurface1> surface;
  std::unique_ptr<Damage> damage = Damage::from_environment();
  ComPtr<IDXGISwapChain1> swap;
  Target target;
  uint32_t generation = 0;
  bool resize = false;
  bool trace_present = false;
};

namespace {

bool make_shaders(NbWinD3D11State &d, bool turned) {
  auto &made = d.shaders[turned ? 1 : 0];
  if (made.pixels.back()) {
    return true;
  }
  made = {};
  ComPtr<ID3DBlob> code;
  if (!compile("vs_main", "vs_5_0", code, kShaders, turned) ||
      FAILED(d.device->CreateVertexShader(code->GetBufferPointer(), code->GetBufferSize(), nullptr,
                                          made.vertex.GetAddressOf()))) {
    return false;
  }
  code.Reset();
  if (!compile("vs_stroke", "vs_5_0", code, kShaders, turned) ||
      FAILED(d.device->CreateVertexShader(code->GetBufferPointer(), code->GetBufferSize(), nullptr,
                                          made.stroke_vertex.GetAddressOf()))) {
    return false;
  }
  const char *const entries[] = {"ps_quad",    "ps_glyph", "ps_icon",
                                 "ps_surface", "ps_fill",  "ps_glyph_fill",
                                 "ps_stroke"};
  for (unsigned i = 0; i < PipelineCount; ++i) {
    code.Reset();
    if (!compile(entries[i], "ps_5_0", code, kShaders, turned) ||
        FAILED(d.device->CreatePixelShader(code->GetBufferPointer(), code->GetBufferSize(), nullptr,
                                           made.pixels[i].GetAddressOf()))) {
      return false;
    }
  }
  return true;
}

bool make_pipelines(NbWinD3D11State &d) {
  if (!make_shaders(d, false)) {
    return false;
  }
  D3D11_BLEND_DESC blend{};
  auto &rt = blend.RenderTarget[0];
  rt.BlendEnable = TRUE;
  rt.SrcBlend = D3D11_BLEND_ONE;
  rt.DestBlend = D3D11_BLEND_INV_SRC_ALPHA;
  rt.BlendOp = D3D11_BLEND_OP_ADD;
  rt.SrcBlendAlpha = D3D11_BLEND_ONE;
  rt.DestBlendAlpha = D3D11_BLEND_INV_SRC_ALPHA;
  rt.BlendOpAlpha = D3D11_BLEND_OP_ADD;
  rt.RenderTargetWriteMask = static_cast<UINT8>(D3D11_COLOR_WRITE_ENABLE_ALL);
  D3D11_RASTERIZER_DESC raster{};
  raster.FillMode = D3D11_FILL_SOLID;
  raster.CullMode = D3D11_CULL_NONE;
  raster.DepthClipEnable = TRUE;
  raster.ScissorEnable = TRUE;
  D3D11_SAMPLER_DESC sampler{};
  sampler.Filter = D3D11_FILTER_MIN_MAG_LINEAR_MIP_POINT;
  sampler.AddressU = D3D11_TEXTURE_ADDRESS_CLAMP;
  sampler.AddressV = D3D11_TEXTURE_ADDRESS_CLAMP;
  sampler.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
  sampler.ComparisonFunc = D3D11_COMPARISON_NEVER;
  sampler.MaxAnisotropy = 1;
  sampler.MaxLOD = D3D11_FLOAT32_MAX;
  D3D11_BUFFER_DESC constant{};
  constant.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
  constant.ByteWidth = static_cast<UINT>(sizeof(DrawUniform));
  if (FAILED(d.device->CreateBlendState(&blend, d.blend.GetAddressOf())) ||
      FAILED(d.device->CreateRasterizerState(&raster, d.rasterizer.GetAddressOf())) ||
      FAILED(d.device->CreateSamplerState(&sampler, d.sampler.GetAddressOf())) ||
      FAILED(d.device->CreateBuffer(&constant, nullptr, d.draw_uniform.GetAddressOf()))) {
    return false;
  }
  constant.ByteWidth = static_cast<UINT>(offsetof(NbClipUniform, turn));
  if (FAILED(d.device->CreateBuffer(&constant, nullptr, d.clip_uniform.GetAddressOf()))) {
    return false;
  }
  constant.ByteWidth = static_cast<UINT>(sizeof(NbClipUniform::turn));
  if (FAILED(d.device->CreateBuffer(&constant, nullptr, d.turn_uniform.GetAddressOf()))) {
    return false;
  }
  constant.ByteWidth = static_cast<UINT>(sizeof(NbBoxFill));
  if (FAILED(d.device->CreateBuffer(&constant, nullptr, d.fill_uniform.GetAddressOf()))) {
    return false;
  }
  constant.ByteWidth = static_cast<UINT>(sizeof(NbStrokeUniform));
  return SUCCEEDED(d.device->CreateBuffer(&constant, nullptr, d.stroke_uniform.GetAddressOf()));
}

bool make_blur_pipelines(NbWinD3D11State &d) {
  if (d.tried_blur) {
    return d.blur_uniform.Get() != nullptr;
  }
  d.tried_blur = true;
  const std::string source = std::string(kShaders) + kBlurShaders;
  ComPtr<ID3DBlob> code;
  if (!compile("vs_blur", "vs_5_0", code, source) ||
      FAILED(d.device->CreateVertexShader(code->GetBufferPointer(), code->GetBufferSize(), nullptr,
                                          d.blur_vertex.GetAddressOf()))) {
    return false;
  }
  code.Reset();
  if (!compile("ps_blur", "ps_5_0", code, source) ||
      FAILED(d.device->CreatePixelShader(code->GetBufferPointer(), code->GetBufferSize(), nullptr,
                                         d.blur_pixels.GetAddressOf()))) {
    return false;
  }
  code.Reset();
  if (!compile("ps_backdrop", "ps_5_0", code, source) ||
      FAILED(d.device->CreatePixelShader(code->GetBufferPointer(), code->GetBufferSize(), nullptr,
                                         d.backdrop_pixels.GetAddressOf()))) {
    return false;
  }
  D3D11_BUFFER_DESC constant{};
  constant.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
  constant.ByteWidth = static_cast<UINT>(sizeof(BlurUniform));
  return SUCCEEDED(d.device->CreateBuffer(&constant, nullptr, d.blur_uniform.GetAddressOf()));
}

bool make_device(NbWinD3D11State &state, bool warp) {
  const auto driver = warp ? D3D_DRIVER_TYPE_WARP : D3D_DRIVER_TYPE_HARDWARE;
  constexpr auto level = D3D_FEATURE_LEVEL_11_0;
  state.warp = warp;
  auto create = [&](UINT flags) {
    return SUCCEEDED(D3D11CreateDevice(nullptr, driver, nullptr, flags, &level, 1,
        D3D11_SDK_VERSION, state.device.ReleaseAndGetAddressOf(), nullptr,
        state.context.ReleaseAndGetAddressOf()));
  };
  if (warp && GetEnvironmentVariableW(L"NATIVEBIT_TEST_D3D_DEBUG", nullptr, 0) &&
      create(D3D11_CREATE_DEVICE_BGRA_SUPPORT | D3D11_CREATE_DEVICE_DEBUG)) return true;
  // MFCreateDXGIDeviceManager expects video support. Older display drivers
  // must still be able to open an ordinary window.
  return create(D3D11_CREATE_DEVICE_BGRA_SUPPORT | D3D11_CREATE_DEVICE_VIDEO_SUPPORT) ||
         create(D3D11_CREATE_DEVICE_BGRA_SUPPORT);
}

bool mark_device_result(NbWinAppContext *app, HRESULT hr) {
  auto &d = *app->d3d;
  if (hr == DXGI_ERROR_DEVICE_REMOVED || hr == DXGI_ERROR_DEVICE_RESET ||
      FAILED(d.device->GetDeviceRemovedReason())) {
    if (!d.lost) {
      d.lost = true;
      ++app->device_gen;
      d.context->ClearState();
      d.surfaces.clear();
      d.tiles.clear();
      nb_win_dwrite_on_device_reset(app);
    }
    return false;
  }
  return SUCCEEDED(hr) && !d.lost;
}

SurfaceRing *find_surface(NbWinAppContext *app, uint32_t id, uint32_t gen) {
  if (!app->d3d || app->d3d->lost || gen != app->device_gen.load()) {
    return nullptr;
  }
  const auto it = app->d3d->surfaces.find(id);
  return it == app->d3d->surfaces.end() ? nullptr : &it->second;
}

HRESULT make_surface_ring(ID3D11Device *device, uint32_t w, uint32_t h, SurfaceRing &ring) {
  D3D11_SHADER_RESOURCE_VIEW_DESC srv{};
  srv.Format = ring.storage == 16 ? kFloat : kColor;
  srv.ViewDimension = D3D11_SRV_DIMENSION_TEXTURE2D;
  srv.Texture2D.MipLevels = 1;
  const D3D11_QUERY_DESC query{D3D11_QUERY_EVENT, 0};
  for (auto &slot : ring.slots) {
    slot.target.floating = ring.storage == 16;
    HRESULT hr = make_target(device, w, h, D3D11_BIND_SHADER_RESOURCE, slot.target);
    if (SUCCEEDED(hr)) {
      hr = device->CreateShaderResourceView(slot.target.texture.Get(), &srv,
                                            slot.srv.GetAddressOf());
    }
    // Completion queries protect a slot's next writer. Linear uploads are immutable.
    if (SUCCEEDED(hr) && !slot.target.floating) {
      hr = device->CreateQuery(&query, slot.completion.GetAddressOf());
    }
    if (FAILED(hr)) {
      return hr;
    }
    if (slot.target.floating) break;
  }
  return S_OK;
}

void end_slot(ID3D11DeviceContext *context, SurfaceSlot &slot) {
  context->End(slot.completion.Get());
  slot.in_flight = true;
}

bool slot_busy(ID3D11DeviceContext *context, SurfaceSlot &slot) {
  if (slot.in_flight &&
      context->GetData(slot.completion.Get(), nullptr, 0, D3D11_ASYNC_GETDATA_DONOTFLUSH) == S_OK) {
    slot.in_flight = false;
  }
  return slot.in_flight;
}

int32_t lease_slot(ID3D11DeviceContext *context, SurfaceRing &ring) {
  for (int32_t i = 0; i < static_cast<int32_t>(ring.slots.size()); ++i) {
    if (i != ring.published && i != ring.leased &&
        (ring.force_busy & (1U << static_cast<unsigned>(i))) == 0 &&
        !slot_busy(context, ring.slots[static_cast<size_t>(i)])) {
      ring.leased = i;
      return i;
    }
  }
  // Keep DONOTFLUSH polling live even when no window is presenting.
  context->Flush();
  return -1;
}

float opacity(uint32_t value) { return static_cast<float>(value) / 65535.0f; }

void append_atlas(std::vector<DrawInstance> &draws, const NbWinAtlasQuad &atlas, uint32_t color,
                  float alpha, const NbQuad *icon_rect, bool turned) {
  DrawInstance draw{};
  if (icon_rect) {
    draw.quad = *icon_rect;
  } else {
    draw.quad.x = atlas.rect[0];
    draw.quad.y = atlas.rect[1];
    draw.quad.w = atlas.rect[2];
    draw.quad.h = atlas.rect[3];
  }
  draw.quad.fill_rgba = color;
  draw.opacity = alpha;
  draw.mode = atlas.shadow ? 2U : atlas.color ? 1U : 0U;
  std::copy_n(atlas.uv, 4, draw.uv);
  if (turned && draw.uv[2] > draw.uv[0] && draw.uv[3] > draw.uv[1]) {
    // Half a texel into the clear ones around it, where ink up to the edge fades out.
    const float half = 0.5f * atlas.texel;
    const float dx = half * draw.quad.w / (draw.uv[2] - draw.uv[0]);
    const float dy = half * draw.quad.h / (draw.uv[3] - draw.uv[1]);
    draw.quad.x -= dx;
    draw.quad.y -= dy;
    draw.quad.w += 2.0f * dx;
    draw.quad.h += 2.0f * dy;
    for (size_t i = 0; i < 4; ++i) {
      draw.uv[i] += i < 2 ? -half : half;
    }
  }
  draws.push_back(draw);
}

int32_t preflight(NbWinAppContext *app, const Packet &p) {
  if ((p.sidecar.required_caps & NB_CAP_TURN) != 0U && !make_shaders(*app->d3d, true)) {
    mark_device_result(app, E_FAIL);
    return app->d3d->lost ? NB_SUBMIT_RETRY : NB_SUBMIT_UNSUPPORTED_FEATURE;
  }
  for (uint32_t i = 0; i < p.header.cmd_count; ++i) {
    const auto cmd = record<NbCmdWire>(p.commands, i);
    if (cmd.tag == NB_CMD_DRAW_SHAPE) {
      const auto status = nb_win_dwrite_check_shape(app, cmd);
      if (status != NB_SUBMIT_ACCEPTED) {
        return status;
      }
    }
  }
  for (uint32_t i = 0; i < p.sidecar.entry_count; ++i) {
    const auto e = record<NbSidecarEntry>(p.entries, i);
    if (e.kind == NB_EXT_ICON_QUAD) {
      const auto status = nb_win_dwrite_check_icon(app, e.p[0], p.sidecar.icon_epoch);
      if (status != NB_SUBMIT_ACCEPTED) {
        return status;
      }
    }
  }
  return NB_SUBMIT_ACCEPTED;
}

struct FrameDraws {
  std::vector<DrawInstance> instances;
  std::vector<Batch> batches;
  std::vector<NbBoxFill> fills;
  std::vector<NbStroke> strokes;
  std::vector<NbStrokeUniform> stroke_uniforms;
  std::vector<SurfaceSlot *> sampled_slots;
  std::vector<BackdropBlur> blurs;
};

void batch_draw(FrameDraws &frame, size_t first, Pipeline pipeline,
                const ComPtr<ID3D11ShaderResourceView> &view, const D3D11_RECT &scissor,
                const NbClipUniform &clip, uint32_t fill = 0) {
  if (frame.instances.size() == first) {
    return;
  }
  const auto count = static_cast<uint32_t>(frame.instances.size() - first);
  if (!frame.batches.empty()) {
    auto &last = frame.batches.back();
    const auto clip_bytes = 16U + static_cast<size_t>(clip.count) * sizeof(clip.rects[0]);
    if (last.pipeline == pipeline && last.fill == fill && last.view.Get() == view.Get() &&
        std::memcmp(&last.scissor, &scissor, sizeof(scissor)) == 0 &&
        std::memcmp(&last.clip, &clip, clip_bytes) == 0 &&
        std::memcmp(last.clip.radii, clip.radii, clip_bytes - 16U) == 0 &&
        std::memcmp(last.clip.curves, clip.curves, clip.count*sizeof(float)) == 0 &&
        std::memcmp(last.clip.turn, clip.turn, clip.turns * sizeof(clip.turn[0])) == 0) {
      last.count += count;
      return;
    }
  }
  frame.batches.push_back(
      {view, scissor, clip, static_cast<uint32_t>(first), count, pipeline, fill});
}

bool prepare_draws(NbWinAppContext *app, const Packet &p, FrameDraws &frame,
                   nb_damage::Frame *snapshot, const NbWinHole *hole) {
  auto &d = *app->d3d;
  D3D11_RECT scissors[kMaxClipDepth + 1]{
      {0, 0, static_cast<LONG>(p.header.viewport_w_px), static_cast<LONG>(p.header.viewport_h_px)}};
  size_t used = 0;
  uint32_t room = 4U << 20;
  size_t group_depth[2]{},level=0;
  uint32_t begin[2]{};
  NbClipUniform group_parent[2]{};
  DrawInstance groups[2]{};
  NbClipMark marks[kMaxClipDepth]{};
  size_t depth = 0;
  NbClipUniform clip{};
  uint32_t ei = 0;
  std::vector<NbWinAtlasQuad> glyphs;
  for (uint32_t i = 0; i < p.header.cmd_count; ++i) {
    const auto cmd = record<NbCmdWire>(p.commands, i);
    NbSidecarEntry e{};
    if (ei < p.sidecar.entry_count) {
      const auto next = record<NbSidecarEntry>(p.entries, ei);
      if (next.cmd_ordinal == i) {
        e = next;
        ++ei;
      }
    }
    clip.curve = nb_curve_at(nb_effects(p.extra,p.sidecar),i);
    if (cmd.tag == NB_CMD_PUSH_CLIP) {
      // In a turned group the shaders cut at the flat clips. The scissor stays that of the group.
      scissors[depth + 1] = clip.turns != 0 && e.kind != NB_EXT_TURN
                                ? scissors[depth]
                                : intersect_scissor(scissors[depth], cmd);
      if (e.kind==NB_EXT_GROUP && nb_projected(nb_effects(p.extra,p.sidecar),i))
        scissors[depth+1]=intersect_scissor(scissors[0],cmd);
      const auto &box = scissors[depth + 1];
      if (e.kind == NB_EXT_GROUP && box.right > box.left && box.bottom > box.top) {
        group_depth[level]=depth+1;
        group_parent[level]=clip;
        begin[level]=i;
        auto &group=groups[level++];
        std::memcpy(&group.quad.x, e.p, sizeof(float) * 4);
        std::memcpy(&group.quad.r_tl, e.p + 4, sizeof(float) * 4);
        group.opacity = read_wire<float>(e.p + 8);
        group.mode = 3;
        // Match the resolve scissor so damage skips both ends of a layer together.
        frame.batches.push_back({{}, scissors[depth], clip, 0, 0, BeginGroup, 0});
      }
      marks[depth++] = nb_clip_mark(&clip);
      if (level && depth==group_depth[level-1]) clip={};
      if (nb_clip_push(&clip, &cmd, e.kind != 0 ? &e : nullptr) == 0) {
        scissors[depth].right = scissors[depth].left;
      }
      continue;
    }
    if (cmd.tag == NB_CMD_POP_CLIP) {
      if (level && depth==group_depth[level-1]) {
        clip=group_parent[--level];
        frame.instances.push_back(groups[level]);
        batch_draw(frame,frame.instances.size()-1,EndGroup,{},scissors[depth-1],clip,begin[level]);
      }
      nb_clip_pop(&clip, &marks[--depth]);
      continue;
    }
    const auto &scissor = scissors[depth];
    if (scissor.left == scissor.right || scissor.top == scissor.bottom) {
      continue;
    }
    const size_t first = frame.instances.size();
    if (hole && hole->command == i) {
      DrawInstance draw{};
      draw.quad = record<NbQuad>(p.quads, cmd.w1);
      draw.quad.fill_rgba = hole->alpha << 24;
      draw.quad.border_width = 0;
      draw.quad.shadow_rgba = 0;
      frame.instances.push_back(draw);
      batch_draw(frame, first, Hole, {}, scissor, clip);
      ++hole;
      continue;
    }
    if (cmd.tag == NB_CMD_DRAW_SHAPE) {
      glyphs.clear();
      if (!nb_win_dwrite_shape_quads(app, d.device.Get(), d.context.Get(), cmd,
                                     p.header.scale_factor, glyphs, nb_effects_at(nb_effects(p.extra, p.sidecar), i), room, d.tiles, used)) {
        return false;
      }
      const auto fill_index = static_cast<uint32_t>(frame.fills.size());
      NbBoxFill fill{};
      const bool filled =
          e.kind == NB_EXT_FILL_QUAD &&
          nb_read_box_fill(p.extra, &p.sidecar, &e, cmd.tag, e.p[1], &fill) != 0;
      if (filled) {
        frame.fills.push_back(fill);
      }
      for (const auto &g : glyphs) {
        const size_t position = frame.instances.size();
        append_atlas(frame.instances, g, g.tint, opacity(cmd.w7 & 0xFFFFU), nullptr,
                     clip.turns != 0);
        if (snapshot) snapshot->ink[i].include(snapshot->bounds(frame.instances.back().quad));
        if (filled && !g.color && !g.own_tint) {
          std::memcpy(frame.instances.back().texture_size, &cmd.w4, 2 * sizeof(float));
          batch_draw(frame, position, GlyphFill, g.view, scissor, clip, fill_index);
        } else {
          batch_draw(frame, position, Glyph, g.view, scissor, clip);
        }
      }
      continue;
    }
    if (e.kind == NB_EXT_ICON_QUAD) {
      NbWinAtlasQuad atlas;
      if (!nb_win_dwrite_icon_quad(app, d.device.Get(), d.context.Get(), e.p[0], atlas)) {
        return false;
      }
      const auto q = record<NbQuad>(p.quads, cmd.w1);
      append_atlas(frame.instances, atlas, e.p[1], opacity(e.p[2]), &q, false);
      batch_draw(frame, first, Icon, atlas.view, scissor, clip);
      continue;
    }
    if (e.kind == NB_EXT_SURFACE_QUAD) {
      auto *ring = find_surface(app, e.p[0], e.p[1]);
      if (ring && ring->published >= 0) {
        if (snapshot) snapshot->revision[i] = ring->revision;
        auto &slot = ring->slots[static_cast<size_t>(ring->published)];
        DrawInstance draw{};
        draw.quad = record<NbQuad>(p.quads, cmd.w1);
        draw.texture_size[0] = static_cast<float>(slot.target.width);
        draw.texture_size[1] = static_cast<float>(slot.target.height);
        const auto tone = nb_tone(nb_effects(p.extra,p.sidecar),i);
        draw.quad.shadow_offset_x = tone.sigma;
        draw.quad.shadow_offset_y = float(tone.start);
        draw.opacity = opacity(e.p[2]);
        draw.mode = e.p[3] | ((e.p[3] & NB_SURFACE_NEAREST) ? 4U : 0U);
        if (e.p[4]) {
          std::memcpy(draw.uv, e.p + 5, sizeof(float) * 3);
          draw.uv[3] = 1;
        }
        auto effects=nb_effects(p.extra,p.sidecar);
        auto list=nb_effects_at(effects,i);
        bool post=list.n && nb_effect(list,list.n-1).op==3;
        if (post) draw.uv[3]+=2;
        frame.instances.push_back(draw);
        batch_draw(frame,first,Surface,slot.srv,scissor,clip,post?i+1:0);
        if (slot.completion) frame.sampled_slots.push_back(&slot);
        continue;
      }
    }
    if (e.kind == NB_EXT_STROKES) {
      auto uniform = nb_stroke_uniform(p.extra, &p.sidecar, &e,
                                       static_cast<float>(p.header.viewport_w_px),
                                       static_cast<float>(p.header.viewport_h_px));
      const size_t start = frame.strokes.size();
      uniform.first = static_cast<uint32_t>(start);
      frame.strokes.resize(start + e.p[0]);
      std::memcpy(frame.strokes.data() + start, nb_stroke_records(p.extra, &p.sidecar, e.p[1]),
                  static_cast<size_t>(e.p[0]) * sizeof(NbStroke));
      frame.batches.push_back({{}, scissor, clip, 0, e.p[0], Stroke,
                               static_cast<uint32_t>(frame.stroke_uniforms.size())});
      frame.stroke_uniforms.push_back(uniform);
      continue;
    }
    // Should its shaders fail, the box is drawn as any other, in its flat colour.
    if (e.kind == NB_EXT_BACKDROP_BLUR && make_blur_pipelines(d)) {
      BackdropBlur behind;
      nb_read_backdrop_blur(&e, p.header.viewport_w_px, p.header.viewport_h_px, &behind.blur);
      DrawInstance draw{};
      draw.quad = record<NbQuad>(p.quads, cmd.w1);
      frame.instances.push_back(draw);
      frame.batches.push_back({{}, scissor, clip, static_cast<uint32_t>(first), 1, Backdrop,
                               static_cast<uint32_t>(frame.blurs.size())});
      frame.blurs.push_back(std::move(behind));
      continue;
    }
    if (e.kind == NB_EXT_FILL_QUAD) {
      NbBoxFill fill;
      if (nb_read_box_fill(p.extra, &p.sidecar, &e, cmd.tag, e.p[1], &fill) != 0) {
        DrawInstance draw{};
        draw.quad = record<NbQuad>(p.quads, cmd.w1);
        frame.instances.push_back(draw);
        // Never merged into a batch: each has a constant buffer of its own.
        frame.batches.push_back({{}, scissor, clip, static_cast<uint32_t>(first), 1, Fill,
                                 static_cast<uint32_t>(frame.fills.size())});
        frame.fills.push_back(fill);
        continue;
      }
    }
    for (uint32_t q = cmd.w1; q < cmd.w1 + cmd.w2; ++q) {
      DrawInstance draw{};
      draw.quad = record<NbQuad>(p.quads, q);
      if (e.kind == NB_EXT_SHADOW) nb_shadow_instance(&draw.quad, e.p);
      if (draw.quad.w > 0.0f && draw.quad.h > 0.0f) {
        frame.instances.push_back(draw);
      }
    }
    batch_draw(frame, first, Quad, {}, scissor, clip);
  }
  d.tiles.resize(used);
  return true;
}

void make_blur_steps(NbWinD3D11State &d, BackdropBlur &item) {
  const auto &b = item.blur;
  const auto fails = [&d] { return d.fail_blur >= 0 && d.fail_blur-- == 0; };
  item.steps.resize(size_t{b.halvings} + 3U);
  for (size_t i = 0; i < item.steps.size(); ++i) {
    auto &step = item.steps[i];
    auto desc = texture_desc(static_cast<uint32_t>(nb_blur_texels(b.w, item.halvings(i))),
                             static_cast<uint32_t>(nb_blur_texels(b.h, item.halvings(i))));
    // Two bits more than the window for each colour: what the passes round off would show as steps.
    desc.Format = i == 0 ? (item.floating ? kFloat : DXGI_FORMAT_B8G8R8A8_UNORM) : DXGI_FORMAT_R10G10B10A2_UNORM;
    desc.BindFlags = D3D11_BIND_SHADER_RESOURCE | D3D11_BIND_RENDER_TARGET;
    if (fails() || FAILED(d.device->CreateTexture2D(&desc, nullptr, step.texture.GetAddressOf())) ||
        fails() || FAILED(d.device->CreateShaderResourceView(step.texture.Get(), nullptr,
                                                             step.srv.GetAddressOf())) ||
        fails() || FAILED(d.device->CreateRenderTargetView(step.texture.Get(), nullptr,
                                                           step.rtv.GetAddressOf()))) {
      item.steps.clear();
      return;
    }
  }
}

// Those `known` from the last packet are ready; the others take over the textures of one that is
// gone, where it has the size. What is left of `known` goes before anything new is made.
void plan_blurs(NbWinD3D11State &d, std::vector<BackdropBlur> &known,
                std::vector<BackdropBlur> &blurs) {
  const auto take = [&known](BackdropBlur &item, bool ready, auto fits) {
    const auto old = std::find_if(known.begin(), known.end(), [&](const BackdropBlur &k) {
      return !k.steps.empty() && fits(k.blur, item.blur);
    });
    if (old != known.end()) {
      item.steps = std::move(old->steps);
      item.ready = ready;
      known.erase(old);
    }
  };
  for (auto &item : blurs) {
    take(item, true, [](const auto &a, const auto &b) { return nb_same_blur(&a, &b) != 0; });
  }
  for (auto &item : blurs) {
    if (item.steps.empty()) {
      take(item, false, [](const auto &a, const auto &b) {
        return a.w == b.w && a.h == b.h && a.step == b.step;
      });
    }
  }
  known.clear();
  for (auto &item : blurs) {
    if (item.steps.empty()) {
      make_blur_steps(d, item);
    }
  }
}

// Blurs what `scene` holds by now. Leaves the target, the viewport and the blending its own.
void draw_blur(NbWinD3D11State &d, ID3D11Texture2D *scene, BackdropBlur &item) {
  auto *ctx = d.context.Get();
  const auto &b = item.blur;
  const D3D11_BOX box{static_cast<UINT>(b.x),       static_cast<UINT>(b.y),       0,
                      static_cast<UINT>(b.x + b.w), static_cast<UINT>(b.y + b.h), 1};
  // A copy, for a scene is not always made to be read by a shader.
  ctx->CopySubresourceRegion(item.steps[0].texture.Get(), 0, 0, 0, 0, scene, 0, &box);
  auto *uniform_buffer = d.blur_uniform.Get();
  ctx->OMSetBlendState(nullptr, nullptr, UINT_MAX);
  ctx->VSSetShader(d.blur_vertex.Get(), nullptr, 0);
  ctx->PSSetShader(d.blur_pixels.Get(), nullptr, 0);
  ctx->PSSetConstantBuffers(4, 1, &uniform_buffer);
  BlurUniform uniform{};
  for (size_t i = 1; i < item.steps.size(); ++i) {
    const auto from = item.halvings(i - 1), to = item.halvings(i);
    uniform.pass.pad = item.floating && i == 1;
    nb_blur_halving(&b, from, &uniform.pass);
    if (from == to) {
      const bool rows = i + 2 == item.steps.size();
      nb_blur_weights(&b, &uniform.pass);
      uniform.pass.along[0] = rows ? 1 : 0;
      uniform.pass.along[1] = rows ? 0 : 1;
    }
    ctx->UpdateSubresource(uniform_buffer, 0, nullptr, &uniform, 0, 0);
    const D3D11_RECT all{0, 0, nb_blur_texels(b.w, to), nb_blur_texels(b.h, to)};
    const D3D11_VIEWPORT viewport{
        0.0f, 0.0f, static_cast<float>(all.right), static_cast<float>(all.bottom), 0.0f, 1.0f};
    ID3D11ShaderResourceView *none = nullptr;
    ctx->PSSetShaderResources(1, 1, &none);
    ctx->OMSetRenderTargets(1, item.steps[i].rtv.GetAddressOf(), nullptr);
    ctx->PSSetShaderResources(1, 1, item.steps[i - 1].srv.GetAddressOf());
    ctx->RSSetViewports(1, &viewport);
    ctx->RSSetScissorRects(1, &all);
    ctx->Draw(3, 0);
  }
  item.ready = true;
}

template <typename T>
HRESULT upload(NbWinD3D11State &d, Table &table, const std::vector<T> &records) {
  if (records.empty()) {
    return S_OK;
  }
  constexpr UINT stride = static_cast<UINT>(sizeof(T));
  constexpr UINT max_capacity = (1U << 27U) / stride;
  if (records.size() > max_capacity) {
    return E_OUTOFMEMORY;
  }
  const UINT count = static_cast<UINT>(records.size());
  if (table.capacity < count) {
    const UINT capacity =
        std::max(count, std::max(256U, std::min(table.capacity * 2U, max_capacity)));
    D3D11_BUFFER_DESC buffer{};
    buffer.ByteWidth = capacity * stride;
    buffer.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    buffer.MiscFlags = D3D11_RESOURCE_MISC_BUFFER_STRUCTURED;
    buffer.StructureByteStride = stride;
    ComPtr<ID3D11Buffer> next;
    HRESULT hr = d.device->CreateBuffer(&buffer, nullptr, next.GetAddressOf());
    if (FAILED(hr)) {
      return hr;
    }
    D3D11_SHADER_RESOURCE_VIEW_DESC srv{};
    srv.ViewDimension = D3D11_SRV_DIMENSION_BUFFER;
    srv.Buffer.NumElements = capacity;
    ComPtr<ID3D11ShaderResourceView> view;
    hr = d.device->CreateShaderResourceView(next.Get(), &srv, view.GetAddressOf());
    if (FAILED(hr)) {
      return hr;
    }
    table.buffer = std::move(next);
    table.view = std::move(view);
    table.capacity = capacity;
  }
  D3D11_BOX box{0, 0, 0, count * stride, 1, 1};
  d.context->UpdateSubresource(table.buffer.Get(), 0, &box, records.data(), 0, 0);
  return S_OK;
}

bool capture(NbWinAppContext *app, const Packet &p, nb_damage::Frame &next) {
  // A blur reads the pixels around its panel, which a partial repaint does not have. What changed in a
  // turned group is not where its boxes say.
  if (!nb_damage::bounded(p.header) ||
      (p.sidecar.required_caps & (NB_CAP_BACKDROP_BLUR | NB_CAP_TURN)))
    return false;
  next.header = p.header;
  next.epochs.device = app->device_gen.load();
  next.epochs.color = kColor;
  next.capture_effects(nb_effects(p.extra, p.sidecar));
  if (p.sidecar.required_caps & NB_CAP_OFFSCREEN_SURFACE) next.revision.resize(p.header.cmd_count);
  next.commands.resize(p.header.cmd_count);
  next.ink.resize(p.header.cmd_count);
  next.quads.resize(p.header.quad_count);
  next.entries.resize(p.sidecar.entry_count);
  next.stops.resize(p.sidecar.stop_count);
  if (!next.commands.empty())
    std::memcpy(next.commands.data(), p.commands, next.commands.size() * sizeof(NbCmdWire));
  if (!next.quads.empty())
    std::memcpy(next.quads.data(), p.quads, next.quads.size() * sizeof(NbQuad));
  if (!next.entries.empty())
    std::memcpy(next.entries.data(), p.entries, next.entries.size() * sizeof(NbSidecarEntry));
  if (!next.stops.empty())
    std::memcpy(next.stops.data(), p.entries + next.entries.size() * sizeof(NbSidecarEntry),
                next.stops.size() * sizeof(NbSidecarStop));
  return nb_damage::eligible(next);
}

int32_t render(NbWinAppContext *app, Target &target, const Packet &p,
               Damage *damage, bool window, uint64_t &painted, NbWinViews *plane = nullptr,
               nb_damage::Frame *pending = nullptr, RECT *changed = nullptr) {
  auto &d = *app->d3d;
  const int32_t status = preflight(app, p);
  if (status != NB_SUBMIT_ACCEPTED) {
    return status;
  }
  FrameDraws frame;
  nb_damage::Frame next;
  bool retain = !target.floating && damage && d.supports_partial_clear() && capture(app, p, next);
  if (!prepare_draws(app, p, frame, retain ? &next : nullptr, plane ? plane->holes.data() : nullptr)) {
    mark_device_result(app, E_FAIL);
    return NB_SUBMIT_RETRY;
  }
  const nb_damage::Rect full{0, 0, static_cast<int>(target.width), static_cast<int>(target.height)};
  if (retain) nb_win_dwrite_epochs_locked(app, next.epochs.font, next.epochs.icon, next.epochs.atlas);
  auto region = retain ? nb_damage::plan(damage->previous, next) : full;
  // A broad repaint goes straight to the swap chain. Keep its geometry so
  // continuous scrolling need not alternate between a full copy and a direct draw.
  const bool direct = window && retain && region.area() == full.area() &&
                      damage->previous.header.viewport_w_px != 0;
  if (window && retain && !damage->backing.texture) region = full;
  auto *partial = region.area() < full.area() ? d.clear_context.Get() : nullptr;
  if (region.area() && (!mark_device_result(app, upload(d, d.instances, frame.instances)) ||
                        !mark_device_result(app, upload(d, d.strokes, frame.strokes)))) {
    return NB_SUBMIT_RETRY;
  }
  if (!frame.blurs.empty() || !target.blurs.empty()) {
    for (auto &panel : frame.blurs) panel.floating = target.floating;
    plan_blurs(d, target.blurs, frame.blurs);
    if (!mark_device_result(app, S_OK)) {
      return NB_SUBMIT_RETRY;
    }
  }
  auto *ctx = d.context.Get();
  auto *rtv = target.rtv.Get();
  // Offscreen textures persist. Flip-discard buffers do not. Keep the window's
  // complete image on the same serialized immediate context as the draw calls.
  if (window && damage && (direct || !retain)) damage->backing = {};
  if (retain && window && !direct) {
    auto &backing = damage->backing;
    if (backing.width != target.width || backing.height != target.height) {
      backing = {};
      if (FAILED(make_target(d.device.Get(), target.width, target.height, 0, backing))) {
        backing = {};
        retain = false;
      }
    }
    if (retain) rtv = backing.rtv.Get();
  }
  const D3D11_RECT dirty{region.left, region.top, region.right, region.bottom};
  // An immediate-context error after the first write leaves no known base.
  if (damage) damage->previous = {};
  if (changed) *changed = dirty;
  painted = region.area();
  if (painted) clear_color(ctx, rtv, p.header.clear_rgba, partial, &dirty);
  if (painted && !frame.batches.empty()) {
    const float w = static_cast<float>(target.width);
    const float h = static_cast<float>(target.height);
    const D3D11_VIEWPORT viewport{0.0f, 0.0f, w, h, 0.0f, 1.0f};
    const auto aim = [&] {
      ctx->OMSetRenderTargets(1, &rtv, nullptr);
      ctx->OMSetBlendState(d.blend.Get(), nullptr, UINT_MAX);
      ctx->RSSetViewports(1, &viewport);
    };
    aim();
    ctx->RSSetState(d.rasterizer.Get());
    ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLESTRIP);
    auto *sampler = d.sampler.Get();
    ctx->PSSetSamplers(0, 1, &sampler);
    ID3D11Buffer *const buffers[]{d.draw_uniform.Get(), d.clip_uniform.Get(),
                                  d.fill_uniform.Get()};
    const bool turns = (p.sidecar.required_caps & NB_CAP_TURN) != 0U;
    ctx->VSSetConstantBuffers(0, turns ? 2 : 1, buffers);
    ctx->PSSetConstantBuffers(0, 3, buffers);
    if (turns) {
      auto *turn_uniform = d.turn_uniform.Get();
      ctx->VSSetConstantBuffers(5, 1, &turn_uniform);
      ctx->PSSetConstantBuffers(5, 1, &turn_uniform);
    }
    auto *stroke_uniform = d.stroke_uniform.Get();
    ctx->VSSetConstantBuffers(3, 1, &stroke_uniform);
    auto *instance_view = d.instances.view.Get();
    ID3D11ShaderResourceView *const tables[]{instance_view, nullptr, d.strokes.view.Get()};
    ctx->VSSetShaderResources(0, 3, tables);
    int level=0;
    auto *layer=target.layers;
    auto ensure=[&](int i) {
      if (layer[i].texture) return true;
      Target scratch{};
      D3D11_SHADER_RESOURCE_VIEW_DESC srv{};
      scratch.floating = target.floating && i != 12; // Raster coverage is always four bytes per pixel.
      srv.Format=scratch.floating ? kFloat : kColor; srv.ViewDimension=D3D11_SRV_DIMENSION_TEXTURE2D; srv.Texture2D.MipLevels=1;
      if (FAILED(make_target(d.device.Get(),target.width,target.height,D3D11_BIND_SHADER_RESOURCE,scratch)) ||
          FAILED(d.device->CreateShaderResourceView(scratch.texture.Get(),&srv,layer[i].srv.GetAddressOf()))) return false;
      ++target.group_allocations;
      layer[i].texture=std::move(scratch.texture);
      layer[i].rtv=std::move(scratch.rtv);
      return true;
    };
    auto aimLayer=[&](ID3D11RenderTargetView *view,bool clear) {
      ID3D11ShaderResourceView *none[4]{};
      ctx->PSSetShaderResources(1,4,none);
      const float zero[4]{};
      if (clear) ctx->ClearRenderTargetView(view,zero);
      ctx->OMSetRenderTargets(1,&view,nullptr);
    };
    for (const auto &batch : frame.batches) {
      auto scissor = batch.scissor;
      if (partial) {
        scissor.left = std::max(scissor.left, dirty.left);
        scissor.top = std::max(scissor.top, dirty.top);
        scissor.right = std::min(scissor.right, dirty.right);
        scissor.bottom = std::min(scissor.bottom, dirty.bottom);
        if (scissor.left >= scissor.right || scissor.top >= scissor.bottom) continue;
      }
      auto *image = batch.view.Get();
      if (batch.pipeline==BeginGroup) {
        if (!ensure(level)) return NB_SUBMIT_RETRY;
        aimLayer(layer[level++].rtv.Get(),true);
        continue;
      }
      const Pipeline shape = batch.pipeline == EndGroup ? Surface :
                             batch.pipeline < PipelineCount ? batch.pipeline : Quad;
      const auto &shaders = d.shaders[batch.clip.turns != 0U ? 1 : 0];
      auto *pixels = shaders.pixels[shape].Get();
      if (batch.pipeline == Backdrop && !frame.blurs[batch.fill].steps.empty()) {
        // `target` and not a backing: a frame that blurs is never retained.
        auto &behind = frame.blurs[batch.fill];
        if (!behind.ready) {
          draw_blur(d, target.texture.Get(), behind);
          aim();
        }
        BlurUniform uniform{};
        nb_blur_panel(&behind.blur, &uniform.panel);
        auto *buffer = d.blur_uniform.Get();
        ctx->UpdateSubresource(buffer, 0, nullptr, &uniform, 0, 0);
        ctx->PSSetConstantBuffers(4, 1, &buffer);
        image = behind.steps.back().srv.Get();
        pixels = d.backdrop_pixels.Get();
      }
      const bool hole = batch.pipeline == Hole;
      if (hole) ctx->OMSetBlendState(plane->erase.Get(), nullptr, UINT_MAX);
      const DrawUniform u{w, h, batch.first, shape};
      ctx->UpdateSubresource(d.draw_uniform.Get(), 0, nullptr, &u, 0, 0);
      ctx->UpdateSubresource(d.clip_uniform.Get(), 0, nullptr, &batch.clip, 0, 0);
      if (batch.clip.turns != 0U) {
        ctx->UpdateSubresource(d.turn_uniform.Get(), 0, nullptr, batch.clip.turn, 0, 0);
      }
      if (batch.pipeline == Fill || batch.pipeline == GlyphFill) {
        ctx->UpdateSubresource(d.fill_uniform.Get(), 0, nullptr, &frame.fills[batch.fill], 0, 0);
      }
      UINT vertices = 4;
      if (batch.pipeline == Stroke) {
        const auto &uniform = frame.stroke_uniforms[batch.fill];
        ctx->UpdateSubresource(stroke_uniform, 0, nullptr, &uniform, 0, 0);
        vertices = 2U * (uniform.steps + 1U);
      }
      ctx->VSSetShader((batch.pipeline == Stroke ? shaders.stroke_vertex : shaders.vertex).Get(),
                       nullptr, 0);
      ctx->RSSetScissorRects(1, &scissor);
      ctx->PSSetShader(pixels, nullptr, 0);
      if (batch.pipeline==EndGroup || (batch.pipeline==Surface && batch.fill)) {
        if (!target.program) {
          D3D11_BUFFER_DESC desc{};
          desc.ByteWidth=sizeof(NbFilter); desc.BindFlags=D3D11_BIND_CONSTANT_BUFFER;
          if (FAILED(d.device->CreateBuffer(&desc,nullptr,target.program.GetAddressOf()))) return NB_SUBMIT_RETRY;
        }
        const bool end=batch.pipeline==EndGroup;
        if (end) --level;
        auto fx=nb_program(nb_effects(p.extra,p.sidecar),end?batch.fill:batch.fill-1,
          &frame.instances[batch.first].quad.x,level,int(w),int(h));
        auto &pic=fx.picture;
        if (pic.id) {
          auto *parent=level?layer[0].texture.Get():rtv==target.rtv.Get()?target.texture.Get():damage->backing.texture.Get();
          if (!ensure(pic.dst)) return NB_SUBMIT_RETRY;
          aimLayer(layer[pic.dst].rtv.Get(),true);
          if (pic.mask&2) {
            if (!ensure(5)) return NB_SUBMIT_RETRY;
            ctx->CopyResource(layer[5].texture.Get(),parent);
          }
          auto a=nb_fx_rect(&fx);
          D3D11_RECT r{a.x,a.y,a.r,a.b};
          ctx->RSSetScissorRects(1,&r);
          nb_picture_slots(&pic,target.pictureOwners);
          auto *content=layer[level].srv.Get();
          ID3D11ShaderResourceView *inputs[]{content,(pic.mask&2)?layer[5].srv.Get():content,
            pic.prev?layer[pic.prev].srv.Get():content,pic.from?layer[pic.from].srv.Get():content};
          if (!nb_win_picture_draw(app,ctx,pic,inputs)) return NB_SUBMIT_UNSUPPORTED_FEATURE;
          ctx->OMSetBlendState(d.blend.Get(),nullptr,UINT_MAX);
          ctx->PSSetConstantBuffers(0,3,buffers);
          ctx->VSSetShader(shaders.vertex.Get(),nullptr,0);
          ctx->PSSetShader(pixels,nullptr,0);
          fx.source=int(pic.dst);
        }
        for (;;) {
          int src,other;
          int dst=nb_pass(&fx,&src,&other);
          if (end) {
            if (dst>=0 && !ensure(dst)) return NB_SUBMIT_RETRY;
            if (dst<0 && fx.blend) {
              if (!ensure(5)) return NB_SUBMIT_RETRY;
              ctx->CopyResource(layer[5].texture.Get(),level?layer[0].texture.Get():rtv==target.rtv.Get()?target.texture.Get():damage->backing.texture.Get());
              other=5;
            }
            aimLayer(dst>=0?layer[dst].rtv.Get():level?layer[0].rtv.Get():rtv,dst>=0);
            auto a=nb_fx_rect(&fx);
            D3D11_RECT r{a.x,a.y,a.r,a.b};
            if (dst<0) r={std::max(r.left,scissor.left),std::max(r.top,scissor.top),
                          std::min(r.right,scissor.right),std::min(r.bottom,scissor.bottom)};
            if (r.left>=r.right || r.top>=r.bottom) break;
            ctx->RSSetScissorRects(1,&r);
            if (dst<0 && fx.path.n) {
              a=nb_local_rect(&fx);
              if (a.r<=a.x || a.b<=a.y || !ensure(12)) return NB_SUBMIT_RETRY;
              UINT stride=nb_mask_row_bytes(a);
              std::vector<uint8_t> coverage(stride*(a.b-a.y));
              nb_raster_path(&fx,a,coverage.data());
              D3D11_BOX box{UINT(a.x),UINT(a.y),0,UINT(a.r),UINT(a.b),1};
              ctx->UpdateSubresource(layer[12].texture.Get(),0,&box,coverage.data(),stride,0);
            }
            image=layer[src].srv.Get();
          }
          auto *buffer=target.program.Get();
          ctx->UpdateSubresource(buffer,0,nullptr,&fx.data,0,0);
          ctx->PSSetConstantBuffers(6,1,&buffer);
          ID3D11ShaderResourceView *const views[]{instance_view,image,nullptr,other<0?image:layer[other].srv.Get(),
            dst<0 && fx.path.n ? layer[12].srv.Get() : image};
          ctx->PSSetShaderResources(0,5,views);
          if (other==5) ctx->OMSetBlendState(nullptr,nullptr,UINT_MAX);
          ctx->DrawInstanced(vertices,batch.count,0,0);
          if (other==5) ctx->OMSetBlendState(d.blend.Get(),nullptr,UINT_MAX);
          if (dst<0) break;
        }
        continue;
      }
      ID3D11ShaderResourceView *const views[]{instance_view, image};
      ctx->PSSetShaderResources(0, 2, views);
      ctx->DrawInstanced(vertices, batch.count, 0, 0);
      if (hole) ctx->OMSetBlendState(d.blend.Get(), nullptr, UINT_MAX);
    }
    ID3D11ShaderResourceView *const no_views[5]{};
    ctx->PSSetShaderResources(0, 5, no_views);
    ctx->VSSetShaderResources(0, 3, no_views);
    ctx->OMSetRenderTargets(0, nullptr, nullptr);
    std::sort(frame.sampled_slots.begin(), frame.sampled_slots.end(), std::less<SurfaceSlot *>{});
    const auto end = std::unique(frame.sampled_slots.begin(), frame.sampled_slots.end());
    for (auto it = frame.sampled_slots.begin(); it != end; ++it) {
      end_slot(ctx, **it);
    }
  }
  if (retain && window && !direct)
    ctx->CopyResource(target.texture.Get(), damage->backing.texture.Get());
  if (!mark_device_result(app, S_OK)) return NB_SUBMIT_RETRY;
  target.blurs = std::move(frame.blurs);
  if (retain) {
    if (pending) *pending = std::move(next);
    else damage->previous = std::move(next);
  }
  return NB_SUBMIT_ACCEPTED;
}

HRESULT make_swapchain(ID3D11Device *, NbWinWindowContext *, uint32_t, uint32_t, ComPtr<IDXGISwapChain1> &);

int64_t create_app(bool warp) {
  auto app = std::make_unique<NbWinAppContext>();
  app->ui_thread_id = GetCurrentThreadId();
  app->force_warp = warp;
  if (!nb_win_d3d11_init(app.get(), warp)) {
    return 0;
  }
  if (!nb_win_dwrite_init(app.get())) {
    nb_win_d3d11_shutdown(app.get());
    return 0;
  }
  // WS_EX_NOREDIRECTIONBITMAP is a creation-time choice, shared by all peers.
  ComPtr<IDXGISwapChain1> probe;
  app->composition = SUCCEEDED(make_swapchain(app->d3d->device.Get(), nullptr, 1, 1, probe));
  nb_win_ledger_init(app.get());
  return static_cast<int64_t>(reinterpret_cast<intptr_t>(app.release()));
}

bool offscreen_valid(const Offscreen &off) {
  return off.app->d3d && !off.app->d3d->lost && off.generation == off.app->device_gen.load();
}

bool map_offscreen(Offscreen &off, D3D11_MAPPED_SUBRESOURCE &mapped) {
  if (!offscreen_valid(off) || !off.accepted) {
    return false;
  }
  auto &d = *off.app->d3d;
  d.context->CopyResource(off.staging.Get(), off.target.texture.Get());
  const HRESULT hr = d.context->Map(off.staging.Get(), 0, D3D11_MAP_READ, 0, &mapped);
  if (FAILED(hr)) {
    mark_device_result(off.app, hr);
    return false;
  }
  return true;
}

uint8_t straight_channel(uint8_t color, uint8_t alpha) {
  if (alpha == 0 || alpha == 255) {
    return alpha == 0 ? uint8_t{0} : color;
  }
  const float linear_straight = std::min(1.0f, linear(static_cast<float>(color) / 255.0f) * 255.0f /
                                                   static_cast<float>(alpha));
  const float srgb = linear_straight <= 0.0031308f
                         ? linear_straight * 12.92f
                         : 1.055f * std::pow(linear_straight, 1.0f / 2.4f) - 0.055f;
  return static_cast<uint8_t>(std::lround(srgb * 255.0f));
}

struct ComApartment {
  HRESULT result = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  ~ComApartment() {
    if (SUCCEEDED(result)) {
      CoUninitialize();
    }
  }
};

HRESULT swap_target(ID3D11Device *device, NbWinSwapchainState &state, uint32_t w, uint32_t h) {
  if (!state.target.rtv) {
    Target next{};
    HRESULT hr = state.swap->GetBuffer(0, IID_PPV_ARGS(next.texture.GetAddressOf()));
    if (SUCCEEDED(hr)) {
      hr = make_rtv(device, next);
    }
    if (FAILED(hr)) {
      return hr;
    }
    next.width = w;
    next.height = h;
    state.target = std::move(next);
  }
  return S_OK;
}

HRESULT make_swapchain(ID3D11Device *device, NbWinWindowContext *win, uint32_t w, uint32_t h,
                       ComPtr<IDXGISwapChain1> &swap) {
  const HWND hwnd = win ? win->hwnd : nullptr;
  ComPtr<IDXGIDevice> dxgi;
  HRESULT hr = device->QueryInterface(IID_PPV_ARGS(dxgi.GetAddressOf()));
  ComPtr<IDXGIAdapter> adapter;
  if (SUCCEEDED(hr)) {
    hr = dxgi->GetAdapter(adapter.GetAddressOf());
  }
  ComPtr<IDXGIFactory2> factory;
  if (SUCCEEDED(hr)) {
    hr = adapter->GetParent(IID_PPV_ARGS(factory.GetAddressOf()));
  }
  if (FAILED(hr)) {
    return hr;
  }
  DXGI_SWAP_CHAIN_DESC1 desc{};
  desc.Width = w;
  desc.Height = h;
  desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  desc.SampleDesc.Count = 1;
  desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
  desc.BufferCount = 2;
  desc.Scaling = DXGI_SCALING_STRETCH;
  // A flip chain presented directly to an HWND disables GDI on it permanently,
  // even after release. Keep the HWND available for UpdateLayeredWindowIndirect.
  const bool popup = win && win->popup_owner;
  if (!win || popup || win->app->composition) {
    desc.SwapEffect = DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL;
    desc.AlphaMode = popup || (win && win->material.surface) ? DXGI_ALPHA_MODE_PREMULTIPLIED : DXGI_ALPHA_MODE_IGNORE;
    hr = factory->CreateSwapChainForComposition(device, &desc, nullptr, &swap);
    ComPtr<IDCompositionDevice> d;
    if (SUCCEEDED(hr)) hr = DCompositionCreateDevice(dxgi.Get(), IID_PPV_ARGS(&d));
    if (!win || FAILED(hr)) return hr;
    auto &s = *win->swapchain;
    s.composition = d;
    hr = d->CreateTargetForHwnd(hwnd, popup, &s.root);
    if (SUCCEEDED(hr)) hr = d->CreateVisual(&s.visual);
    if (SUCCEEDED(hr)) hr = s.visual->SetContent(swap.Get());
    if (SUCCEEDED(hr)) hr = s.root->SetRoot(s.visual.Get());
    if (SUCCEEDED(hr)) hr = d->Commit();
    if (SUCCEEDED(hr)) return factory->MakeWindowAssociation(hwnd, DXGI_MWA_NO_ALT_ENTER);
    s.visual.Reset();
    s.root.Reset();
    d.Reset();
    swap.Reset();
    s.composition.Reset();
    return hr;
  }
  desc.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
  desc.AlphaMode = DXGI_ALPHA_MODE_IGNORE;
  hr = factory->CreateSwapChainForHwnd(device, hwnd, &desc, nullptr, nullptr, swap.GetAddressOf());
  if (SUCCEEDED(hr)) {
    hr = factory->MakeWindowAssociation(hwnd, DXGI_MWA_NO_ALT_ENTER);
  }
  return hr;
}

// Query outside render_lock. Statistics can lag Present, so retain both IDs and HRESULTs.
void trace_present(IDXGISwapChain1 *swap, const NbFrameHeader &frame, uint32_t gen,
                   uint32_t metrics, bool warp, HRESULT presented) {
  DXGI_FRAME_STATISTICS stats{};
  UINT last = 0;
  const HRESULT last_hr = swap->GetLastPresentCount(&last);
  const HRESULT stats_hr = swap->GetFrameStatistics(&stats);
  LARGE_INTEGER frequency{};
  QueryPerformanceFrequency(&frequency);
  std::printf("NB_DXGI frame=%u gen=%u metrics=%u width=%u height=%u scale=%.3f warp=%d "
              "present=%08lX last_hr=%08lX last=%u stats_hr=%08lX count=%u refresh=%u "
              "sync_refresh=%u sync_qpc=%lld qpc_hz=%lld\n",
              frame.frame_id, gen, metrics, frame.viewport_w_px, frame.viewport_h_px,
              static_cast<double>(frame.scale_factor), static_cast<int>(warp),
              static_cast<unsigned long>(presented), static_cast<unsigned long>(last_hr), last,
              static_cast<unsigned long>(stats_hr), stats.PresentCount, stats.PresentRefreshCount,
              stats.SyncRefreshCount, stats.SyncQPCTime.QuadPart, frequency.QuadPart);
}

// The STA owns window lifetime. DXGI can enter the window procedure during swapchain creation.
bool ensure_swapchain(NbWinWindowContext *win, uint32_t w, uint32_t h) {
  auto *app = win->app;
  auto &state = *win->swapchain;
  ComPtr<ID3D11Device> device;
  uint32_t gen = 0;
  {
    NbWinSrwWriteGuard lock(&app->render_lock);
    if (!app->d3d || app->d3d->lost) {
      return false;
    }
    gen = app->device_gen.load();
    if (state.generation != gen) {
      ComPtr<ID3D11Device> stale_device;
      if (state.swap) {
        state.swap->GetDevice(IID_PPV_ARGS(stale_device.GetAddressOf()));
      }
      state = {};
      state.generation = gen;
      if (stale_device) {
        // Flip-model destruction can be deferred until the owning context flushes.
        ComPtr<ID3D11DeviceContext> stale_context;
        stale_device->GetImmediateContext(stale_context.GetAddressOf());
        stale_context->Flush();
      }
    }
    if (win->is_logical_test || win->views || win->pass_through || state.swap) {
      return true;
    }
    device = app->d3d->device;
  }
  if (!win->hwnd) {
    return false;
  }
  ComPtr<IDXGISwapChain1> swap;
  const HRESULT hr = make_swapchain(device.Get(), win, w, h, swap);
  NbWinSrwWriteGuard lock(&app->render_lock);
  if (gen != app->device_gen.load() || !mark_device_result(app, hr)) {
    return false;
  }
  wchar_t flag[2]{};
  state.trace_present = GetEnvironmentVariableW(L"NB_WIN_PRESENT_STATS", flag, 2) == 1 &&
                        flag[0] == L'1';
  state.swap = std::move(swap);
  return true;
}

} // namespace

bool nb_win_d3d11_init(NbWinAppContext *app, bool force_warp) {
  auto state = std::make_unique<NbWinD3D11State>();
  if (!force_warp && !make_device(*state, false)) {
    state = std::make_unique<NbWinD3D11State>();
    force_warp = true;
  }
  if ((force_warp && !make_device(*state, true)) || !make_pipelines(*state)) {
    return false;
  }
  app->d3d = state.release();
  return true;
}

void nb_win_d3d11_shutdown(NbWinAppContext *app) {
  if (app->d3d) {
    app->d3d->context->ClearState();
    app->d3d->context->Flush();
    delete app->d3d;
    app->d3d = nullptr;
  }
}

int64_t nb_host_app_create(void) { return create_app(false); }

int64_t nb_host_app_create_warp(void) { return create_app(true); }

void nb_host_app_destroy(int64_t app_handle) {
  auto *app = app_from(app_handle);
  if (app) {
    nb_win_image_shutdown(app);
    nb_win_effect_shutdown(app);
    nb_win_window_cleanup_all_on_app_destroy(app);
    nb_win_dwrite_shutdown(app); // Join font loaders before closing the wake event.
    nb_win_ledger_shutdown(app);
    nb_win_d3d11_shutdown(app);
    delete app;
  }
}

uint32_t nb_host_app_caps(int64_t app_handle) {
  auto *app = app_from(app_handle);
  if (!app) {
    return NB_CAP_NONE;
  }
  NbWinSrwWriteGuard lock(&app->render_lock);
  if (!app->d3d || !mark_device_result(app, S_OK)) {
    return NB_CAP_NONE;
  }
  // WARP can blur, but on the CPU: apps are told not to ask for it.
  return app->d3d->warp ? NB_CAP_ALL & ~NB_CAP_BACKDROP_BLUR : NB_CAP_ALL;
}

int32_t nb_host_app_d3d11_available(int64_t app_handle) {
  return nb_host_app_caps(app_handle) != NB_CAP_NONE ? 1 : 0;
}

int32_t nb_host_app_is_warp(int64_t app_handle) {
  auto *app = app_from(app_handle);
  if (!app) {
    return 0;
  }
  NbWinSrwReadGuard lock(&app->render_lock);
  return app->d3d && app->d3d->warp ? 1 : 0;
}

uint32_t nb_host_app_device_gen(int64_t app_handle) {
  auto *app = app_from(app_handle);
  return app ? app->device_gen.load() : 0U;
}

int32_t nb_host_app_simulate_device_lost(int64_t app_handle) {
  auto *app = app_from(app_handle);
  if (!app) {
    return 0;
  }
  NbWinSrwWriteGuard lock(&app->render_lock);
  if (!app->d3d) {
    return 0;
  }
  mark_device_result(app, DXGI_ERROR_DEVICE_REMOVED);
  return 1;
}

int32_t nb_host_app_recover_device(int64_t app_handle) {
  auto *app = app_from(app_handle);
  if (!app) {
    return 0;
  }
  {
    NbWinSrwWriteGuard lock(&app->render_lock);
    if (app->d3d && mark_device_result(app, S_OK)) {
      return 1;
    }
    std::unique_ptr<NbWinD3D11State> old(app->d3d);
    app->d3d = nullptr;
    if (!nb_win_d3d11_init(app, app->force_warp)) {
      app->d3d = old.release();
      return 0;
    }
    if (old) {
      app->d3d->next_surface_id = old->next_surface_id;
    }
  }
  nb_win_window_notify_surface_changed(app);
  return 1;
}

extern "C" int64_t nb_test_offscreen(int64_t app_handle, int32_t w, int32_t h, bool floating) {
  auto *app = app_from(app_handle);
  if (!app || w <= 0 || h <= 0 ||
      !good_dimensions(static_cast<uint32_t>(w), static_cast<uint32_t>(h))) {
    return 0;
  }
  NbWinSrwWriteGuard lock(&app->render_lock);
  if (!app->d3d || !mark_device_result(app, S_OK)) {
    return 0;
  }
  auto off = std::make_unique<Offscreen>();
  off->target.floating = floating;
  off->app = app;
  off->generation = app->device_gen.load();
  const auto width = static_cast<uint32_t>(w);
  const auto height = static_cast<uint32_t>(h);
  auto *device = app->d3d->device.Get();
  if (!mark_device_result(app, make_target(device, width, height, 0, off->target))) {
    return 0;
  }
  auto desc = texture_desc(width, height);
  desc.Format = floating ? kFloat : DXGI_FORMAT_B8G8R8A8_UNORM;
  desc.Usage = D3D11_USAGE_STAGING;
  desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  if (!mark_device_result(app,
                          device->CreateTexture2D(&desc, nullptr, off->staging.GetAddressOf()))) {
    return 0;
  }
  return static_cast<int64_t>(reinterpret_cast<intptr_t>(off.release()));
}

int64_t nb_host_offscreen_create(int64_t app_handle, int32_t w, int32_t h) {
  return nb_test_offscreen(app_handle, w, h, false);
}

extern "C" int nb_test_float_scene(int64_t handle, uint16_t *out) {
  auto *off = offscreen_from(handle);
  D3D11_MAPPED_SUBRESOURCE mapped{};
  if (!off || !off->target.floating || !map_offscreen(*off,mapped)) return 0;
  for (UINT y=0;y<off->target.height;++y)
    std::memcpy(out+size_t(y)*off->target.width*4,static_cast<const uint8_t *>(mapped.pData)+size_t(y)*mapped.RowPitch,size_t(off->target.width)*8);
  off->app->d3d->context->Unmap(off->staging.Get(),0);
  return 1;
}

extern "C" bool nb_test_float_pixel(int64_t handle, int x, int y, uint16_t *pixel) {
  auto *off = offscreen_from(handle);
  D3D11_MAPPED_SUBRESOURCE mapped{};
  if (!off || !off->target.floating || UINT(x) >= off->target.width || UINT(y) >= off->target.height ||
      !map_offscreen(*off, mapped)) return false;
  std::memcpy(pixel, static_cast<const uint8_t *>(mapped.pData) + size_t(y)*mapped.RowPitch + size_t(x)*8, 8);
  off->app->d3d->context->Unmap(off->staging.Get(), 0);
  return true;
}

extern "C" uint64_t nb_test_group_allocations(int64_t handle) {
  return offscreen_from(handle)->target.group_allocations;
}

void nb_host_offscreen_destroy(int64_t target_handle) { delete offscreen_from(target_handle); }

int32_t nb_host_offscreen_submit_ext(int64_t target_handle, const uint8_t *base, int32_t base_len,
                                     const uint8_t *extra, int32_t extra_len) {
  auto *off = offscreen_from(target_handle);
  if (!off) {
    return NB_SUBMIT_RETRY;
  }
  Packet p{};
  const auto status = validate(base, base_len, extra, extra_len, p);
  if (status != NB_SUBMIT_ACCEPTED) {
    return status;
  }
  NbWinSrwWriteGuard lock(&off->app->render_lock);
  if (!offscreen_valid(*off)) {
    return NB_SUBMIT_RETRY;
  }
  if (p.header.viewport_w_px != off->target.width || p.header.viewport_h_px != off->target.height) {
    return NB_SUBMIT_NEED_FULL;
  }
  uint64_t painted = 0;
  const auto result = render(off->app, off->target, p, off->damage.get(), false, painted);
  if (result == NB_SUBMIT_ACCEPTED) {
    if (off->damage) off->damage->accept(painted, uint64_t{off->target.width} * off->target.height);
    off->accepted = true;
    ++off->app->submits_accepted;
  }
  return result;
}

int32_t nb_host_offscreen_submit(int64_t target_handle, const uint8_t *base, int32_t base_len) {
  return nb_host_offscreen_submit_ext(target_handle, base, base_len, nullptr, 0);
}

uint32_t nb_host_offscreen_read_pixel(int64_t target_handle, int32_t x, int32_t y) {
  auto *off = offscreen_from(target_handle);
  if (!off || x < 0 || y < 0 || static_cast<uint32_t>(x) >= off->target.width ||
      static_cast<uint32_t>(y) >= off->target.height) {
    return 0;
  }
  NbWinSrwWriteGuard lock(&off->app->render_lock);
  D3D11_MAPPED_SUBRESOURCE mapped{};
  if (!map_offscreen(*off, mapped)) {
    return 0;
  }
  const auto *p = static_cast<const uint8_t *>(mapped.pData) +
                  static_cast<size_t>(y) * mapped.RowPitch + static_cast<size_t>(x) * 4U;
  const uint32_t rgba =
      uint32_t{p[2]} | (uint32_t{p[1]} << 8U) | (uint32_t{p[0]} << 16U) | (uint32_t{p[3]} << 24U);
  off->app->d3d->context->Unmap(off->staging.Get(), 0);
  return rgba;
}

int32_t nb_host_offscreen_read_rgba(int64_t target_handle, uint8_t *out, int32_t capacity) {
  auto *off = offscreen_from(target_handle);
  if (!off || !out || capacity <= 0) {
    return 0;
  }
  const size_t stride = static_cast<size_t>(off->target.width) * 4U;
  const size_t total = stride * off->target.height;
  if (total > static_cast<size_t>(capacity)) {
    return 0;
  }
  NbWinSrwWriteGuard lock(&off->app->render_lock);
  D3D11_MAPPED_SUBRESOURCE mapped{};
  if (!map_offscreen(*off, mapped)) {
    return 0;
  }
  for (size_t y = 0; y < off->target.height; ++y) {
    const auto *row = static_cast<const uint8_t *>(mapped.pData) + y * mapped.RowPitch;
    for (size_t x = 0; x < stride; x += 4) {
      auto *p = out + y * stride + x;
      p[0] = row[x + 2];
      p[1] = row[x + 1];
      p[2] = row[x];
      p[3] = row[x + 3];
    }
  }
  off->app->d3d->context->Unmap(off->staging.Get(), 0);
  return static_cast<int32_t>(total);
}

int32_t nb_host_offscreen_save_png(int64_t target_handle, const uint8_t *path, int32_t path_len) {
  auto *off = offscreen_from(target_handle);
  if (!off || !path || path_len <= 0 || std::memchr(path, 0, static_cast<size_t>(path_len))) {
    return 0;
  }
  const auto *utf8 = reinterpret_cast<const char *>(path);
  const int chars = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8, path_len, nullptr, 0);
  if (chars <= 0) {
    return 0;
  }
  std::wstring filename(static_cast<size_t>(chars), L'\0');
  if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8, path_len, filename.data(), chars) !=
      chars) {
    return 0;
  }
  const UINT stride = off->target.width * 4U;
  const UINT bytes = stride * off->target.height;
  std::vector<uint8_t> pixels(bytes);
  if (nb_host_offscreen_read_rgba(target_handle, pixels.data(), static_cast<int32_t>(bytes)) == 0) {
    return 0;
  }
  for (size_t i = 0; i < pixels.size(); i += 4) {
    for (size_t c = 0; c < 3; ++c) {
      pixels[i + c] = straight_channel(pixels[i + c], pixels[i + 3]);
    }
    std::swap(pixels[i], pixels[i + 2]);
  }

  ComApartment apartment;
  if (FAILED(apartment.result) && apartment.result != RPC_E_CHANGED_MODE) {
    return 0;
  }
  ComPtr<IWICImagingFactory> factory;
  ComPtr<IWICStream> stream;
  ComPtr<IWICBitmapEncoder> encoder;
  ComPtr<IWICBitmapFrameEncode> frame;
  ComPtr<IWICMetadataQueryWriter> metadata;
  GUID format = GUID_WICPixelFormat32bppBGRA;
  PROPVARIANT intent{};
  intent.vt = VT_UI1;
  intent.bVal = 0;
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(factory.GetAddressOf()))) ||
      FAILED(factory->CreateStream(stream.GetAddressOf())) ||
      FAILED(stream->InitializeFromFilename(filename.c_str(), GENERIC_WRITE)) ||
      FAILED(factory->CreateEncoder(GUID_ContainerFormatPng, nullptr, encoder.GetAddressOf())) ||
      FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) ||
      FAILED(encoder->CreateNewFrame(frame.GetAddressOf(), nullptr)) ||
      FAILED(frame->Initialize(nullptr)) ||
      FAILED(frame->SetSize(off->target.width, off->target.height)) ||
      FAILED(frame->SetPixelFormat(&format)) ||
      !IsEqualGUID(format, GUID_WICPixelFormat32bppBGRA) ||
      FAILED(frame->GetMetadataQueryWriter(metadata.GetAddressOf())) ||
      FAILED(metadata->SetMetadataByName(L"/sRGB/RenderingIntent", &intent)) ||
      FAILED(frame->WritePixels(off->target.height, stride, bytes, pixels.data())) ||
      FAILED(frame->Commit()) || FAILED(encoder->Commit())) {
    return 0;
  }
  return 1;
}

extern "C" uint64_t nb_host_linear(int64_t handle, int w, int h, const uint16_t *pixels, int n) {
  auto *app = app_from(handle);
  if (!app || !pixels || w <= 0 || h <= 0 || !good_dimensions(UINT(w), UINT(h)) || n != w*h*4) return 0;
  NbWinSrwWriteGuard lock(&app->render_lock);
  if (!app->d3d || !mark_device_result(app, S_OK) || !app->d3d->next_surface_id) return 0;
  auto &d = *app->d3d;
  SurfaceRing ring{};
  ring.storage = 16;
  if (!mark_device_result(app, make_surface_ring(d.device.Get(), UINT(w), UINT(h), ring))) return 0;
  d.context->UpdateSubresource(ring.slots[0].target.texture.Get(), 0, nullptr, pixels, UINT(w)*8, 0);
  ring.published = 0;
  const auto id = d.next_surface_id++;
  d.surfaces.emplace(id, std::move(ring));
  return (uint64_t(app->device_gen.load()) << 32) | id;
}

int32_t nb_host_surface_create(int64_t app_handle, int32_t w, int32_t h, uint32_t storage,
                               uint32_t *ref) {
  auto *app = app_from(app_handle);
  if (!app || !ref || w <= 0 || h <= 0 ||
      !good_dimensions(static_cast<uint32_t>(w), static_cast<uint32_t>(h)) ||
      (storage != NB_SURFACE_STORAGE_SHARED && storage != NB_SURFACE_STORAGE_PRIVATE)) {
    return 0;
  }
  NbWinSrwWriteGuard lock(&app->render_lock);
  if (!app->d3d || !mark_device_result(app, S_OK) || app->d3d->next_surface_id == 0) {
    return 0;
  }
  auto &d = *app->d3d;
  SurfaceRing ring{};
  const HRESULT hr =
      make_surface_ring(d.device.Get(), static_cast<uint32_t>(w), static_cast<uint32_t>(h), ring);
  if (!mark_device_result(app, hr)) {
    return 0;
  }
  const uint32_t id = d.next_surface_id++;
  ring.storage = storage;
  d.surfaces.emplace(id, std::move(ring));
  ref[0] = id;
  ref[1] = app->device_gen.load();
  return 1;
}

void nb_host_surface_destroy(int64_t app_handle, uint32_t id, uint32_t gen) {
  auto *app = app_from(app_handle);
  if (!app) {
    return;
  }
  bool removed = false;
  {
    NbWinSrwWriteGuard lock(&app->render_lock);
    if (find_surface(app, id, gen)) {
      app->d3d->surfaces.erase(id);
      removed = true;
    }
  }
  if (removed) {
    nb_win_window_notify_surface_changed(app);
  }
}

int32_t nb_host_surface_is_alive(int64_t app_handle, uint32_t id, uint32_t gen) {
  auto *app = app_from(app_handle);
  if (!app) {
    return 0;
  }
  NbWinSrwReadGuard lock(&app->render_lock);
  return find_surface(app, id, gen) ? 1 : 0;
}

int32_t nb_host_surface_size_px(int64_t app_handle, uint32_t id, uint32_t gen, int32_t *wh) {
  auto *app = app_from(app_handle);
  if (!app || !wh) {
    return 0;
  }
  NbWinSrwReadGuard lock(&app->render_lock);
  const auto *ring = find_surface(app, id, gen);
  if (!ring) {
    return 0;
  }
  wh[0] = static_cast<int32_t>(ring->slots[0].target.width);
  wh[1] = static_cast<int32_t>(ring->slots[0].target.height);
  return 1;
}

uint64_t nb_host_surface_revision(int64_t app_handle, uint32_t id, uint32_t gen) {
  auto *app = app_from(app_handle);
  if (!app) {
    return 0;
  }
  NbWinSrwReadGuard lock(&app->render_lock);
  const auto *ring = find_surface(app, id, gen);
  return ring ? ring->revision : 0;
}

int32_t nb_host_surface_resize(int64_t app_handle, uint32_t id, uint32_t gen, int32_t w,
                               int32_t h) {
  auto *app = app_from(app_handle);
  if (!app || w <= 0 || h <= 0 ||
      !good_dimensions(static_cast<uint32_t>(w), static_cast<uint32_t>(h))) {
    return 0;
  }
  {
    NbWinSrwWriteGuard lock(&app->render_lock);
    auto *ring = find_surface(app, id, gen);
    if (!ring || ring->storage == 16) return 0;
    SurfaceRing next{};
    const HRESULT hr = make_surface_ring(app->d3d->device.Get(), static_cast<uint32_t>(w),
                                         static_cast<uint32_t>(h), next);
    if (!mark_device_result(app, hr)) {
      return 0;
    }
    next.backing = ring->backing + 1U;
    next.revision = ring->revision + 1U;
    next.storage = ring->storage;
    *ring = std::move(next);
  }
  nb_win_window_notify_surface_changed(app);
  return 1;
}

namespace {

template <typename WriteSlot>
int32_t write_surface(NbWinAppContext *app, uint32_t id, uint32_t gen, uint32_t storage,
                      WriteSlot write_slot) {
  if (!app) {
    return 0;
  }
  {
    // The lease and all D3D commands are serialized by the immediate-context lock.
    NbWinSrwWriteGuard lock(&app->render_lock);
    auto *ring = find_surface(app, id, gen);
    if (!ring || ring->storage != storage || storage == 16 || !mark_device_result(app, S_OK)) {
      return 0;
    }
    auto *context = app->d3d->context.Get();
    const int32_t lease = lease_slot(context, *ring);
    if (lease < 0) {
      mark_device_result(app, S_OK);
      return 0;
    }
    auto &slot = ring->slots[static_cast<size_t>(lease)];
    const Target *shown =
        ring->published < 0 ? nullptr : &ring->slots[static_cast<size_t>(ring->published)].target;
    const bool written = write_slot(context, slot.target, shown);
    ring->leased = -1;
    if (!written) {
      return 0;
    }
    end_slot(context, slot);
    if (!mark_device_result(app, S_OK)) {
      return 0;
    }
    ring->published = lease;
    ++ring->revision;
  }
  nb_win_window_notify_surface_changed(app);
  return 1;
}

} // namespace

ComPtr<ID3D11Device> nb_win_surface_device(int64_t app_handle) {
  auto *app = app_from(app_handle);
  if (!app) return {};
  NbWinSrwWriteGuard lock(&app->render_lock);
  if (!app->d3d || app->d3d->lost) return {};
  return app->d3d->device;
}

int32_t nb_win_write_gpu(int64_t app_handle, uint32_t id, uint32_t gen, uint32_t storage, void *owner,
                         bool (*write)(void *, ID3D11Texture2D *, ID3D11RenderTargetView *)) {
  return write_surface(app_from(app_handle), id, gen, storage,
                       [owner, write](ID3D11DeviceContext *, const Target &target, const Target *) {
                         return write(owner, target.texture.Get(), target.rtv.Get());
                       });
}

int32_t nb_host_surface_upload_bgra8(int64_t app_handle, uint32_t id, uint32_t gen,
                                     const uint8_t *data, int32_t len, int32_t w, int32_t h,
                                     int32_t pitch) {
  if (!data || len <= 0 || w <= 0 || h <= 0 || pitch <= 0 || int64_t{w} * 4 > pitch ||
      int64_t{h - 1} * pitch + int64_t{w} * 4 > len) {
    return 0;
  }
  return write_surface(
      app_from(app_handle), id, gen, NB_SURFACE_STORAGE_SHARED,
      [&](ID3D11DeviceContext *ctx, const Target &target, const Target *) {
        if (target.width != static_cast<uint32_t>(w) || target.height != static_cast<uint32_t>(h)) {
          return false;
        }
        ctx->UpdateSubresource(target.texture.Get(), 0, nullptr, data, static_cast<UINT>(pitch), 0);
        return true;
      });
}

int32_t nb_host_surface_upload_pixels(int64_t app_handle, uint32_t id, uint32_t gen,
                                      const uint8_t *data, int32_t len, int32_t offset,
                                      int32_t stride, int32_t x, int32_t y, int32_t w, int32_t h) {
  const NbPixelRect rect{x, y, w, h};
  if (!data) {
    return 0;
  }
  return write_surface(
      app_from(app_handle), id, gen, NB_SURFACE_STORAGE_SHARED,
      [&](ID3D11DeviceContext *ctx, const Target &target, const Target *shown) {
        if (!nb_pixel_rows_fit(rect, static_cast<int32_t>(target.width),
                               static_cast<int32_t>(target.height), len, offset, stride)) {
          return false;
        }
        const size_t row = static_cast<size_t>(w) * 4U;
        const std::unique_ptr<uint8_t[]> rows(
            new (std::nothrow) uint8_t[row * static_cast<size_t>(h)]);
        if (!rows) {
          return false;
        }
        for (int32_t i = 0; i < h; ++i) {
          nb_unpremultiply_row(rows.get() + static_cast<size_t>(i) * row,
                               data + offset + int64_t{i} * stride, w);
        }
        if (shown) {
          ctx->CopyResource(target.texture.Get(), shown->texture.Get());
        } else {
          clear_color(ctx, target.rtv.Get(), 0);
        }
        const D3D11_BOX box{static_cast<UINT>(x),     static_cast<UINT>(y),     0,
                            static_cast<UINT>(x + w), static_cast<UINT>(y + h), 1};
        ctx->UpdateSubresource(target.texture.Get(), 0, &box, rows.get(), static_cast<UINT>(row),
                               0);
        return true;
      });
}

int32_t nb_host_surface_gpu_fill_rgba(int64_t app_handle, uint32_t id, uint32_t gen,
                                      uint32_t rgba) {
  return write_surface(app_from(app_handle), id, gen, NB_SURFACE_STORAGE_PRIVATE,
                       [rgba](ID3D11DeviceContext *ctx, const Target &target, const Target *) {
                         clear_color(ctx, target.rtv.Get(), rgba);
                         return true;
                       });
}

int32_t nb_host_surface_debug_state(int64_t app_handle, uint32_t id, uint32_t gen, int32_t *stats) {
  auto *app = app_from(app_handle);
  if (!app || !stats) {
    return 0;
  }
  NbWinSrwWriteGuard lock(&app->render_lock);
  auto *ring = find_surface(app, id, gen);
  if (!ring) {
    return 0;
  }
  stats[0] = ring->published;
  stats[1] = ring->leased;
  for (size_t i = 0; i < ring->slots.size(); ++i) {
    stats[i + 2] = slot_busy(app->d3d->context.Get(), ring->slots[i]) ? 1 : 0;
  }
  stats[5] = static_cast<int32_t>(ring->backing & 0x7FFFFFFFU);
  return 1;
}

int32_t nb_host_app_resource_counts(int64_t app_handle, uint32_t *out5) {
  auto *app = app_from(app_handle);
  if (!app || !out5 || !app->d3d || !app->dwrite) {
    return 0;
  }
  NbWinSrwWriteGuard lock(&app->render_lock);
  nb_win_dwrite_atlas_counts(app, out5);
  uint32_t busy = 0;
  if (!app->d3d->lost) {
    for (auto &entry : app->d3d->surfaces) {
      for (auto &slot : entry.second.slots) {
        busy += slot_busy(app->d3d->context.Get(), slot) ? 1U : 0U;
      }
    }
  }
  out5[3] = busy;
  out5[4] = app->submits_accepted.load();
  return 1;
}

bool nb_win_test_damage(int64_t handle, uint64_t *out5) {
  auto *off = offscreen_from(handle);
  if (!off || !off->damage || !out5) return false;
  NbWinSrwReadGuard lock(&off->app->render_lock);
  std::copy_n(off->damage->counts.data(), 5, out5);
  return true;
}

void nb_win_test_set_force_surface_busy(int64_t app_handle, uint32_t id, uint32_t gen,
                                        int32_t mask) {
  auto *app = app_from(app_handle);
  if (app) {
    NbWinSrwWriteGuard lock(&app->render_lock);
    auto *ring = find_surface(app, id, gen);
    if (ring) {
      ring->force_busy = static_cast<uint32_t>(mask) & 7U;
    }
  }
}

int32_t nb_win_test_fail_blur(int64_t app_handle, int32_t n) {
  auto *app = app_from(app_handle);
  NbWinSrwWriteGuard lock(&app->render_lock);
  const int32_t failed = app->d3d->fail_blur < 0 ? 1 : 0;
  app->d3d->fail_blur = n;
  return failed;
}

bool nb_win_d3d11_window_attach(NbWinWindowContext *win) {
  if (!win || !win->app) {
    return false;
  }
  if (!win->swapchain) {
    win->swapchain = new NbWinSwapchainState();
  }
  const auto w = static_cast<uint32_t>(std::max(win->width_px, 1));
  const auto h = static_cast<uint32_t>(std::max(win->height_px, 1));
  if (good_dimensions(w, h) && ensure_swapchain(win, w, h)) {
    return true;
  }
  nb_win_d3d11_window_detach(win);
  return false;
}

void nb_win_d3d11_window_detach(NbWinWindowContext *win) {
  if (win && win->views) {
    auto *views = win->views;
    win->views = nullptr;
    delete views;
  }
  if (win && win->swapchain) {
    NbWinSrwWriteGuard lock(&win->app->render_lock);
    delete win->swapchain;
    win->swapchain = nullptr;
    if (win->app->d3d) {
      win->app->d3d->context->Flush();
    }
  }
}

void nb_win_d3d11_window_on_resize(NbWinWindowContext *win, int32_t w, int32_t h) {
  if (!win || !win->swapchain || w <= 0 || h <= 0) return;
  auto &s = *win->swapchain;
  s.resize = true;
  if (s.visual && s.target.width && s.target.height) {
    D2D_MATRIX_3X2_F scale{};
    scale._11 = float(w) / float(s.target.width);
    scale._22 = float(h) / float(s.target.height);
    s.visual->SetTransform(scale);
    s.scaled = true;
    s.composition->Commit();
  }
}

// Keep the retained texture linear-premultiplied. User32 blends premultiplied sRGB bytes.
static float nb_sdr_white(const WCHAR *name) {
  UINT n = 0, m = 0;
  if (GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS, &n, &m)) return -1;
  std::vector<DISPLAYCONFIG_PATH_INFO> paths(n);
  std::vector<DISPLAYCONFIG_MODE_INFO> modes(m);
  if (QueryDisplayConfig(QDC_ONLY_ACTIVE_PATHS, &n, paths.data(), &m, modes.data(), nullptr)) return -1;
  for (UINT i = 0; i < n; ++i) {
    const auto &p = paths[i];
    DISPLAYCONFIG_SOURCE_DEVICE_NAME source{};
    source.header = {DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME, sizeof(source), p.sourceInfo.adapterId, p.sourceInfo.id};
    if (DisplayConfigGetDeviceInfo(&source.header) || _wcsicmp(source.viewGdiDeviceName, name)) continue;
    DISPLAYCONFIG_SDR_WHITE_LEVEL value{};
    value.header = {DISPLAYCONFIG_DEVICE_INFO_GET_SDR_WHITE_LEVEL, sizeof(value), p.targetInfo.adapterId, p.targetInfo.id};
    if (!DisplayConfigGetDeviceInfo(&value.header) && value.SDRWhiteLevel)
      return 80.f * float(value.SDRWhiteLevel) / 1000.f;
  }
  return -1;
}

// A composition swap chain has no HWND. Match the monitor, including on a second adapter.
extern "C" void nb_host_display(int64_t handle, uint32_t id, int mode, float *v) {
  auto *app = app_from(handle);
  if (!app) return;
  NbWinWindowContext *win;
  {
    NbWinSrwReadGuard lock(&app->windows_lock);
    auto it = app->windows.find(id);
    if (it == app->windows.end()) return;
    win = it->second;
  }
  if (!win->alive || !win->swapchain) return;
  auto &s = *win->swapchain;
  s.wanted = false;
  if (s.floating) v[6] = 1;
  auto monitor = MonitorFromWindow(win->hwnd, MONITOR_DEFAULTTONULL);
  ComPtr<IDXGIFactory1> factory;
  if (!monitor || FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) return;
  ComPtr<IDXGIAdapter1> adapter;
  for (UINT i = 0; SUCCEEDED(factory->EnumAdapters1(i, &adapter)); ++i) {
    ComPtr<IDXGIOutput> output;
    for (UINT j = 0; SUCCEEDED(adapter->EnumOutputs(j, &output)); ++j) {
      ComPtr<IDXGIOutput6> out;
      DXGI_OUTPUT_DESC1 d{};
      if (FAILED(output.As(&out)) || FAILED(out->GetDesc1(&d)) || d.Monitor != monitor) continue;
      const bool hdr = d.ColorSpace == DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020;
      v[5] = hdr ? 1.f : 0.f;
      if (d.RedPrimary[0] > 0) v[1] = d.RedPrimary[0] >= .67f && d.GreenPrimary[1] >= .68f ? 1.f : 0.f;
      v[4] = nb_sdr_white(d.DeviceName);
      if (v[4] > 0 && d.MaxLuminance >= v[4]) v[3] = d.MaxLuminance / v[4];
      ComPtr<IDXGISwapChain3> swap;
      UINT support = 0;
      s.wanted = mode && !s.unsupported && (hdr ? v[4] > 0 : v[1] > 0) && !win->views &&
        !win->popup_owner && !win->pass_through && !win->material.surface && s.swap &&
        SUCCEEDED(s.swap.As(&swap)) && SUCCEEDED(swap->CheckColorSpaceSupport(DXGI_COLOR_SPACE_RGB_FULL_G10_NONE_P709, &support)) &&
        (support & DXGI_SWAP_CHAIN_COLOR_SPACE_SUPPORT_FLAG_PRESENT);
      s.white = hdr && v[4] > 0 ? v[4]/80.f : 1;
      const bool extended = hdr && mode == 2 && v[3] > 1;
      s.limit = extended ? std::min(s.limit + .5f, v[3]) : 1;
      v[6] = s.floating != s.wanted || (extended && s.wanted && s.limit < v[3]) ? 1.f : 0.f;
      v[0] = s.floating && s.wanted ? (extended ? 2.f : 1.f) : 0.f;
      return;
    }
  }
}

static HRESULT nb_layer_target(ID3D11Device *device, Target &target, NbWinSwapchainState &s) {
  if (!s.resolve) {
    static constexpr char src[] = R"(
      Texture2D<float4> scene : register(t0);
      cbuffer Material : register(b0) { float4 bounds; float4 tint; float4 outside; };
      float4 cover(uint id : SV_VertexID) : SV_Position {
        return float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 0, 1);
      }
      float4 resolve(float4 p : SV_Position) : SV_Target {
        float4 c = scene.Load(int3(int2(p.xy), 0));
        if (tint.a < 0) {
          float y = dot(c.rgb, float3(.2126, .7152, .0722));
          if (y > 1) c.rgb *= (1 + (y-1)*(tint.y-1)/(y-1 + tint.y-1)) / y;
          return float4(c.rgb*tint.x, c.a);
        }
        bool inside = all(p.xy >= bounds.xy) && all(p.xy < bounds.zw);
        c += (inside ? tint : outside) * (1 - c.a);
        float3 x = saturate(c.rgb / max(c.a, 1.0 / 255.0));
        float3 encoded = x <= .0031308 ? 12.92 * x : 1.055 * pow(x, 1.0 / 2.4) - .055;
        return float4(encoded * c.a, c.a);
      }
    )";
    ComPtr<ID3DBlob> vs, ps;
    if (!compile("cover", "vs_5_0", vs, src) || !compile("resolve", "ps_5_0", ps, src) ||
        FAILED(device->CreateVertexShader(vs->GetBufferPointer(), vs->GetBufferSize(), nullptr, &s.cover)) ||
        FAILED(device->CreatePixelShader(ps->GetBufferPointer(), ps->GetBufferSize(), nullptr, &s.resolve)))
      return E_FAIL;
  }
  D3D11_SHADER_RESOURCE_VIEW_DESC view{};
  view.Format = target.floating ? kFloat : kColor;
  view.ViewDimension = D3D11_SRV_DIMENSION_TEXTURE2D;
  view.Texture2D.MipLevels = 1;
  auto hr = device->CreateShaderResourceView(target.texture.Get(), &view, &s.scene);
  if (FAILED(hr)) return hr;
  if (s.composition || target.floating) {
    D3D11_BUFFER_DESC b{};
    b.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
    b.ByteWidth = 48;
    if (!s.material) hr = device->CreateBuffer(&b, nullptr, &s.material);
    ComPtr<ID3D11Texture2D> back;
    if (SUCCEEDED(hr)) hr = s.swap->GetBuffer(0, IID_PPV_ARGS(&back));
    return FAILED(hr) ? hr : device->CreateRenderTargetView(back.Get(), nullptr, &s.output);
  }
  auto desc = texture_desc(target.width, target.height);
  desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  desc.BindFlags = D3D11_BIND_RENDER_TARGET;
  desc.MiscFlags = D3D11_RESOURCE_MISC_GDI_COMPATIBLE;
  ComPtr<ID3D11Texture2D> image;
  hr = device->CreateTexture2D(&desc, nullptr, &image);
  if (SUCCEEDED(hr)) hr = device->CreateRenderTargetView(image.Get(), nullptr, &s.output);
  if (SUCCEEDED(hr)) hr = image.As(&s.surface);
  return hr;
}

static void nb_layer_resolve(NbWinWindowContext *win, NbWinSwapchainState &s, RECT dirty, uint32_t clear) {
  auto *d = win->app->d3d;
  auto *ctx = d->context.Get();
  if (s.material) {
    const auto &m = win->material;
    const float scale = win->scale_factor, a = m.reduced ? 1.f : m.tint;
    dirty = {0, 0, LONG(s.target.width), LONG(s.target.height)};
    float v[12] = {m.x * scale, m.y * scale, m.w ? (m.x + m.w) * scale : float(dirty.right),
                   m.h ? (m.y + m.h) * scale : float(dirty.bottom), 0,0,0,a, 0,0,0,1};
    for (unsigned i = 0; i < 3; ++i) {
      v[i+4] = linear(channel(m.surface, i*8)) * a;
      v[i+8] = linear(channel(clear, i*8));
    }
    if (s.floating) { v[4] = s.white; v[5] = s.limit; v[7] = -1; }
    ctx->UpdateSubresource(s.material.Get(), 0, nullptr, v, 0, 0);
  }
  ctx->PSSetConstantBuffers(0, 1, s.material.GetAddressOf());
  const D3D11_VIEWPORT viewport{0, 0, float(s.target.width), float(s.target.height), 0, 1};
  ctx->OMSetRenderTargets(1, s.output.GetAddressOf(), nullptr);
  ctx->OMSetBlendState(nullptr, nullptr, UINT_MAX);
  ctx->RSSetViewports(1, &viewport);
  ctx->RSSetState(d->rasterizer.Get());
  ctx->RSSetScissorRects(1, &dirty);
  ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
  ctx->VSSetShader(s.cover.Get(), nullptr, 0);
  ctx->PSSetShader(s.resolve.Get(), nullptr, 0);
  ctx->PSSetShaderResources(0, 1, s.scene.GetAddressOf());
  ctx->Draw(3, 0);
  ID3D11ShaderResourceView *none = nullptr;
  ctx->PSSetShaderResources(0, 1, &none);
  ctx->OMSetRenderTargets(0, nullptr, nullptr);
}

static bool nb_layer_present(NbWinWindowContext *win, NbWinSwapchainState &s, RECT dirty) {
  POINT origin{};
  SIZE size{win->width_px, win->height_px};
  BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
  UPDATELAYEREDWINDOWINFO info{};
  info.cbSize = sizeof(info);
  info.psize = &size;
  info.pptSrc = &origin;
  info.pblend = &blend;
  info.dwFlags = ULW_ALPHA | ULW_EX_NORESIZE;
  info.prcDirty = &dirty;
  auto surface = s.surface;
  HDC dc = nullptr;
  if (FAILED(surface->GetDC(FALSE, &dc))) return false;
  info.hdcSrc = dc;
  const bool ok = UpdateLayeredWindowIndirect(win->hwnd, &info) != FALSE;
  RECT unchanged{};
  return SUCCEEDED(surface->ReleaseDC(&unchanged)) && ok;
}

int32_t nb_win_d3d11_window_submit_ext(NbWinWindowContext *win, const uint8_t *base,
                                       int32_t base_len, const uint8_t *extra, int32_t extra_len) {
  if (!win || !win->alive || !win->app) {
    return NB_SUBMIT_RETRY;
  }
  if (win->force_next_submit_retry) {
    win->force_next_submit_retry = false;
    return NB_SUBMIT_RETRY;
  }
  if (win->in_live_sizing || win->width_px <= 0 || win->height_px <= 0) {
    return NB_SUBMIT_RETRY;
  }
  Packet p{};
  const auto status = validate(base, base_len, extra, extra_len, p);
  if (status != NB_SUBMIT_ACCEPTED) {
    return status;
  }
  const auto w = static_cast<uint32_t>(win->width_px);
  const auto h = static_cast<uint32_t>(win->height_px);
  if (w != p.header.viewport_w_px || h != p.header.viewport_h_px ||
      std::fabs(win->scale_factor - p.header.scale_factor) > 1e-4f ||
      (!win->is_logical_test && (p.header.flags & 1U) == 0)) {
    return NB_SUBMIT_NEED_FULL;
  }
  if (!win->swapchain) {
    win->swapchain = new NbWinSwapchainState();
  }
  const uint32_t metrics = win->metrics_gen.load();
  if (!ensure_swapchain(win, w, h) || metrics != win->metrics_gen.load() || win->in_live_sizing ||
      !win->alive) {
    return NB_SUBMIT_RETRY;
  }
  auto *app = win->app;
  auto &state = *win->swapchain;
  const uint32_t gen = state.generation;
  {
    NbWinSrwWriteGuard lock(&app->render_lock);
    if (gen != app->device_gen.load() || !mark_device_result(app, S_OK)) {
      return NB_SUBMIT_RETRY;
    }
    const int32_t resources = preflight(app, p);
    if (resources != NB_SUBMIT_ACCEPTED) {
      return resources;
    }
  }
  if (state.swap && state.target.rtv && (state.target.width != w || state.target.height != h)) {
    state.resize = true;
  }
  if (state.floating != state.wanted) state.resize = true;
  if (state.swap && state.resize) {
    state.target = {};
    state.output.Reset();
    state.scene.Reset();
    // DXGI may synchronously enter the window procedure.
    ComPtr<IDXGISwapChain3> swap;
    const bool changed = state.floating != state.wanted;
    const auto bgra = DXGI_FORMAT_B8G8R8A8_UNORM;
    HRESULT hr = state.swap->ResizeBuffers(0, w, h, state.wanted ? kFloat : bgra, 0);
    if (state.wanted) {
      if (SUCCEEDED(hr)) hr = state.swap.As(&swap);
      if (SUCCEEDED(hr)) hr = swap->SetColorSpace1(DXGI_COLOR_SPACE_RGB_FULL_G10_NONE_P709);
      if (FAILED(hr)) {
        state.unsupported = true;
        state.wanted = false;
        hr = state.swap->ResizeBuffers(0, w, h, bgra, 0);
      }
    }
    if (!state.wanted && (changed || state.floating) && SUCCEEDED(hr) && SUCCEEDED(state.swap.As(&swap)))
      hr = swap->SetColorSpace1(DXGI_COLOR_SPACE_RGB_FULL_G22_NONE_P709);
    if (changed && state.damage) state.damage->previous = {};
    state.floating = state.wanted;
    NbWinSrwWriteGuard lock(&app->render_lock);
    if (gen != app->device_gen.load() || !mark_device_result(app, hr)) {
      return NB_SUBMIT_RETRY;
    }
    state.resize = false;
    if (metrics != win->metrics_gen.load() || win->in_live_sizing || !win->alive) {
      return NB_SUBMIT_RETRY;
    }
  }
  // CreateTargetForHwnd on recovery must not re-enter the shell under render_lock.
  auto *views = win->views;
  if (views) {
    auto gpu = nb_win_surface_device(reinterpret_cast<int64_t>(app));
    if (!gpu) return NB_SUBMIT_RETRY;
    const HRESULT hr = views->prepare(gpu.Get(), p.header, p.commands, p.quads);
    if (hr == E_INVALIDARG) return NB_SUBMIT_NEED_FULL;
    if (FAILED(hr)) {
      NbWinSrwWriteGuard lock(&app->render_lock);
      mark_device_result(app, hr);
      return NB_SUBMIT_RETRY;
    }
  }
  uint64_t painted = 0;
  nb_damage::Frame pending;
  RECT dirty{};
  const bool alpha = win->pass_through || win->material.surface != 0;
  const auto clear = p.header.clear_rgba;
  if (alpha) p.header.clear_rgba = 0;
  ComPtr<IDXGISwapChain1> present;
  bool warp = false;
  {
    NbWinSrwWriteGuard lock(&app->render_lock);
    if (gen != app->device_gen.load() || !mark_device_result(app, S_OK)) {
      return NB_SUBMIT_RETRY;
    }
    auto *device = app->d3d->device.Get();
    HRESULT hr = S_OK;
    if (win->is_logical_test || win->views || alpha || state.floating) {
      if (state.resize || !state.target.rtv || state.target.width != w ||
          state.target.height != h) {
        Target next{};
        next.floating = state.floating;
        hr = make_target(device, w, h, (win->views || alpha || state.floating) ? D3D11_BIND_SHADER_RESOURCE : 0, next);
        if (SUCCEEDED(hr) && (alpha || state.floating)) {
          hr = nb_layer_target(device, next, state);
          if (state.damage) state.damage->previous = {};
        }
        if (SUCCEEDED(hr)) {
          state.target = std::move(next);
          state.resize = false;
        }
      }
    } else {
      hr = swap_target(device, state, w, h);
    }
    if (!mark_device_result(app, hr)) {
      return NB_SUBMIT_RETRY;
    }
    const int32_t result = render(app, state.target, p, views ? nullptr : state.damage.get(),
                                  !alpha, painted, views, &pending, alpha ? &dirty : nullptr);
    if (result != NB_SUBMIT_ACCEPTED) {
      return result;
    }
    if (state.floating || (alpha && (painted || state.composition))) nb_layer_resolve(win, state, dirty, clear);
    present = state.swap;
    warp = app->d3d->warp;
  }
  if (win->views) {
    if (metrics != win->metrics_gen.load() || !win->alive) return NB_SUBMIT_RETRY;
    const HRESULT hr = win->views->present(state.target.texture.Get());
    if (hr == E_INVALIDARG) return NB_SUBMIT_NEED_FULL;
    if (FAILED(hr)) {
      NbWinSrwWriteGuard lock(&app->render_lock);
      mark_device_result(app, hr);
      return NB_SUBMIT_RETRY;
    }
  } else if (present) {
    const bool trace = state.trace_present;
    const HRESULT hr = present->Present(1, 0);
    if (state.scaled && hr == S_OK) {
      D2D_MATRIX_3X2_F identity{};
      identity._11 = identity._22 = 1;
      state.visual->SetTransform(identity);
      state.composition->Commit();
      state.scaled = false;
    }
    if (trace) {
      trace_present(present.Get(), p.header, gen, metrics, warp, hr);
    }
    NbWinSrwWriteGuard lock(&app->render_lock);
    if (gen != app->device_gen.load() || !mark_device_result(app, hr) || hr != S_OK ||
        metrics != win->metrics_gen.load() || !win->alive) {
      if (win->swapchain && win->swapchain->damage) win->swapchain->damage->previous = {};
      return NB_SUBMIT_RETRY;
    }
  }
  if (win->pass_through && painted && (!nb_layer_present(win, state, dirty) ||
      gen != app->device_gen.load() || metrics != win->metrics_gen.load())) return NB_SUBMIT_RETRY;
  if (state.damage) {
    state.damage->previous = std::move(pending);
    state.damage->accept(painted, uint64_t{w} * h);
  }
  ++app->submits_accepted;
  if ((present || win->views || win->pass_through) && nb_update_frame) nb_update_frame();
  nb_win_tsf_on_frame_accepted(win);
  nb_win_uia_on_frame_accepted(win);
  return NB_SUBMIT_ACCEPTED;
}
