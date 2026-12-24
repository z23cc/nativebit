#import "nb_apple_internal.h"
#include "../../common/nb_backdrop_blur.h"
#include "../../common/nb_box_fill.h"
#include "../../common/nb_clips.h"
#include "../../common/nb_damage.h"
#include "../../common/nb_filters.h"
#include "../../common/nb_pixels.h"
#include "../../common/nb_strokes.h"
#import <ImageIO/ImageIO.h>
#include <TargetConditionals.h>
#include <limits.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

#if TARGET_OS_OSX
// The optional update stub supplies the strong definition.
__attribute__((weak,noinline)) void nb_update_presented(void) {}
#endif

static NSString *const kNbMetalShaders = @R"(
#include <metal_stdlib>
using namespace metal;

struct NbQuad {
  float x;
  float y;
  float w;
  float h;
  float r_tl;
  float r_tr;
  float r_br;
  float r_bl;
  uint fill_rgba;
  uint border_rgba;
  float border_width;
  float shadow_blur;
  uint shadow_rgba;
  float shadow_offset_y;
  float shadow_offset_x;
  uint reserved;
};

struct NbGlyphInstance {
  float x;
  float y;
  float w;
  float h;
  float u0;
  float v0;
  float u1;
  float v1;
  uint color_rgba;
  float opacity;
  uint is_color; // 0 tinted, 1 in its own colours, 2 tinted by the fill of its command
  uint page_index;
};

// Whether these are the pipelines for what is in a turned group. The others have no code for turns.
constant bool nb_turned [[function_constant(0)]];

// NbOpenTurn of nb_clips.h, and NbClipUniform up to its turns, which have a buffer of their own.
struct NbOpenTurn {
  float4 axes;
  float4 inverse;
  float2 shift;
  float2 back;
  float4 clip;

  float2 to_window(float2 p) const constant { return p.x * axes.xy + p.y * axes.zw + shift; }
  float2 to_flat(float2 p) const constant { return p.x * inverse.xy + p.y * inverse.zw + back; }
  // How many flat pixels one pixel of the window is across an edge with the unit normal `n`: 1 but
  // under a skew.
  float pixel(float2 n) const constant { return length(n.x * inverse.xz + n.y * inverse.yw); }
  float2 pixels() const constant { return float2(length(inverse.xz), length(inverse.yw)); }
};

struct NbClipUniform {
  uint count;
  uint turns;
  uint owners;
  float curve;
  float4 rects[8];
  float4 radii[8];
  float curves[8];

  // Of all open turns the one that is drawn in.
  constant NbOpenTurn &last(constant NbOpenTurn *all) const constant { return all[min(turns, 4u) - 1u]; }
};

// The place in the clip space of `at`, in the pixels of what is drawn.
inline float4 clip_place(float2 at, float2 viewport, constant NbOpenTurn &turn) {
  if (nb_turned) at = turn.to_window(at);
  return float4((at.x / viewport.x) * 2.0f - 1.0f, 1.0f - (at.y / viewport.y) * 2.0f, 0.0f, 1.0f);
}

// How far a box must be drawn beyond its edges to smooth them.
inline float2 edge_room(constant NbOpenTurn &turn) {
  return nb_turned ? max(turn.pixels(), 1.0f) : float2(1.0f);
}

// The most a pixel of the window has of what lies between edges `size` flat pixels apart. A skew
// brings both into one pixel. Without one, what is thinner than a pixel is drawn as it is upright.
inline float2 between_edges(float2 size, constant NbOpenTurn &turn) {
  float2 pixels = turn.pixels();
  return max(size + max(1.0f - size, 0.0f) * saturate(2.0f - pixels), 0.0f) / pixels;
}

inline float srgb_ch_to_linear(float c) {
  return (c <= 0.04045f) ? (c / 12.92f) : pow((c + 0.055f) / 1.055f, 2.4f);
}

inline float3 srgb_to_linear(float3 c) {
  return float3(srgb_ch_to_linear(c.r), srgb_ch_to_linear(c.g), srgb_ch_to_linear(c.b));
}

inline float4 unpack_rgba8(uint packed) {
  return float4(
    float(packed & 0xFFu) / 255.0f,
    float((packed >> 8) & 0xFFu) / 255.0f,
    float((packed >> 16) & 0xFFu) / 255.0f,
    float((packed >> 24) & 0xFFu) / 255.0f
  );
}

)" NB_CURVE_SHADER NB_TONE(float3) R"(
inline float sd_rounded_box(float2 p, float2 b, float4 r_tl_tr_br_bl, float curve) {
  float2 rx = (p.x > 0.0f) ? float2(r_tl_tr_br_bl.y, r_tl_tr_br_bl.z)
                           : float2(r_tl_tr_br_bl.x, r_tl_tr_br_bl.w);
  float r = (p.y > 0.0f) ? rx.y : rx.x;
  r = clamp(r, 0.0f, min(b.x, b.y));
  if (curve > 0.0f) return nbCurve(abs(p.x)-b.x,abs(p.y)-b.y,r,min(b.x,b.y),curve);
  float2 q = abs(p) - b + r;
  return min(max(q.x, q.y), 0.0f) + length(max(q, 0.0f)) - r;
}

// The distance `sd` of `p` from such a box, in pixels of the window.
inline float box_edge(float sd, float2 p, float2 b, float4 radii, constant NbOpenTurn &turn) {
  float2 rx = (p.x > 0.0f) ? radii.yz : radii.xw;
  float2 q = abs(p) - b + clamp((p.y > 0.0f) ? rx.y : rx.x, 0.0f, min(b.x, b.y));
  float2 n = (min(q.x, q.y) > 0.0f) ? normalize(q) : (q.x > q.y) ? float2(1.0f, 0.0f) : float2(0.0f, 1.0f);
  return sd / turn.pixel(select(n, -n, p < 0.0f));
}

// What a pixel has of a box of twice `b`, `sd` pixels of the window outside of its nearest edge.
inline float box_part(float sd, float2 b, constant NbOpenTurn &turn) {
  float2 most = between_edges(2.0f * b, turn);
  return min(saturate(0.5f - sd), min(most.x, most.y));
}

// `px_pos` is where `window` is in the pixels of what is drawn.
inline float eval_clip_mask(float2 window, float2 px_pos, constant NbClipUniform &cu,
                            constant NbOpenTurn *turns) {
  float mask = 1.0f;
  if (nb_turned) {
    for (uint i = 0u; i < min(cu.turns, 4u); i++) {
      constant NbOpenTurn &turn = turns[i];
      float2 p = turn.to_flat(window);
      float2 part = min(saturate(min(p - turn.clip.xy, turn.clip.zw - p) / turn.pixels() + 0.5f),
                        between_edges(turn.clip.zw - turn.clip.xy, turn));
      mask *= part.x * part.y;
    }
  }
  uint n = min(cu.count, 8u);
  for (uint i = 0u; i < n; i++) {
    float4 rc = cu.rects[i];
    float2 half_size = rc.zw * 0.5f;
    float2 center = rc.xy + half_size;
    uint owner = nb_turned ? (cu.owners >> (4u * i)) & 7u : 0u;
    if (owner > 0u) {
      constant NbOpenTurn &turn = turns[(owner - 1u) & 3u];
      float2 p = ((owner == cu.turns) ? px_pos : turn.to_flat(window)) - center;
      float sd = sd_rounded_box(p, half_size, cu.radii[i], cu.curves[i]);
      mask *= box_part(box_edge(sd, p, half_size, cu.radii[i], turn), half_size, turn);
    } else {
      float sd = sd_rounded_box((nb_turned ? window : px_pos) - center, half_size, cu.radii[i], cu.curves[i]);
      mask *= clamp(0.5f - sd, 0.0f, 1.0f);
    }
    if (mask <= 0.0f) {
      return 0.0f;
    }
  }
  return mask;
}

// Abramowitz & Stegun erf approximation (max abs error < 1.5e-7)
inline float nb_erf(float x) {
  float s = (x < 0.0f) ? -1.0f : 1.0f;
  float ax = abs(x);
  float t = 1.0f / (1.0f + 0.3275911f * ax);
  float y = 1.0f - (((((1.061405429f * t - 1.453152027f) * t) + 1.421413741f) * t
                     - 0.284496736f) * t + 0.254829592f) * t * exp(-ax * ax);
  return s * y;
}

struct QuadVarying {
  float4 position [[position]];
  float2 px_pos;
  uint instance_id [[flat]];
};

vertex QuadVarying nb_quad_vertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    device const NbQuad *quads [[buffer(0)]],
    constant float2 &viewport [[buffer(1)]],
    constant NbOpenTurn &turn [[buffer(2), function_constant(nb_turned)]]) {
  NbQuad q = quads[iid];
  QuadVarying out;
  out.instance_id = iid;
  if (!(q.w > 0.0f && q.h > 0.0f)) {
    out.position = float4(-2.0f, -2.0f, 0.0f, 1.0f);
    out.px_pos = float2(0.0f);
    return out;
  }
  float2 room = edge_room(turn);
  float2 body_min = float2(q.x, q.y) - room;
  float2 body_max = float2(q.x + q.w, q.y + q.h) + room;
  float2 box_min = body_min;
  float2 box_max = body_max;
  uint sh_a = (q.shadow_rgba >> 24) & 0xFFu;
  if (sh_a > 0u && (q.reserved & 1u) == 0u) {
    float2 pad = (q.shadow_blur > 0.0f) ? float2(ceil(3.0f * q.shadow_blur) + 1.0f) : room;
    pad += max(0.0f, as_type<float>(q.reserved));
    float2 sh_min = float2(q.x + q.shadow_offset_x, q.y + q.shadow_offset_y) - pad;
    float2 sh_max = float2(q.x + q.w + q.shadow_offset_x, q.y + q.h + q.shadow_offset_y) + pad;
    box_min = min(body_min, sh_min);
    box_max = max(body_max, sh_max);
  }
  float2 corner = float2((vid & 1u) ? box_max.x : box_min.x,
                         (vid & 2u) ? box_max.y : box_min.y);
  out.position = clip_place(corner, viewport, turn);
  out.px_pos = corner;
  return out;
}

// The box at `px_pos`, body, border and shadow. `fill` and `border` are linear, alpha apart.
inline float4 shade_quad(NbQuad q, float2 px_pos, float4 fill, float4 border, float clip_mask,
                         constant NbClipUniform &cu, constant NbOpenTurn *turns) {
  float2 half_size = float2(q.w, q.h) * 0.5f;
  float2 center = float2(q.x, q.y) + half_size;
  float4 radii = float4(q.r_tl, q.r_tr, q.r_br, q.r_bl);

  float sd_body = sd_rounded_box(px_pos - center, half_size, radii, cu.curve);
  float body_cov = clamp(0.5f - sd_body, 0.0f, 1.0f);

  float bw = max(0.0f, q.border_width);
  float inner_cov = (bw > 0.0f) ? clamp(0.5f - (sd_body + bw), 0.0f, 1.0f) : body_cov;
  if (nb_turned) {
    float edge = box_edge(1.0f, px_pos - center, half_size, radii, cu.last(turns));
    body_cov = box_part(sd_body * edge, half_size, cu.last(turns));
    inner_cov = box_part((sd_body + bw) * edge, half_size - bw, cu.last(turns));
  }
  float border_cov = max(0.0f, body_cov - inner_cov);

  float fill_a = fill.a * inner_cov;
  float border_a = border.a * border_cov;

  float3 out_rgb = fill.rgb * fill_a + border.rgb * border_a;
  float out_a = fill_a + border_a;

  float4 shadow = unpack_rgba8(q.shadow_rgba);
  bool inset = (q.reserved & 1u) != 0u;
  if (shadow.a > 0.0f && (inset ? inner_cov > 0.0f : body_cov < 1.0f)) {
    float delta = as_type<float>(q.reserved & ~1u);
    if (inset) delta = -delta - bw;
    half_size += delta;
    radii = select(float4(0.0f), max(radii + delta, 0.0f), radii > 0.0f);
    bool empty = min(half_size.x, half_size.y) <= 0.0f;
    half_size = max(half_size, 0.0f);
    float2 sh_center = center + float2(q.shadow_offset_x, q.shadow_offset_y);
    float sd_sh = sd_rounded_box(px_pos - sh_center, half_size, radii, cu.curve);
    float sh_cov = 0.0f;
    if (q.shadow_blur <= 0.0f) {
      if (nb_turned) sd_sh = box_edge(sd_sh, px_pos - sh_center, half_size, radii, cu.last(turns));
      sh_cov = 1.0f - smoothstep(-0.5f, 0.5f, sd_sh);
      if (nb_turned) {
        // Without what lies beyond the opposite edge.
        float2 most = between_edges(2.0f * half_size, cu.last(turns));
        sh_cov = max(sh_cov - smoothstep(-0.5f, 0.5f, -min(most.x, most.y) - sd_sh), 0.0f);
      }
    } else {
      float z = sd_sh / (1.41421356f * q.shadow_blur);
      sh_cov = clamp(0.5f * (1.0f - nb_erf(z)), 0.0f, 1.0f);
    }
    if (empty) sh_cov = 0.0f;
    float sh_out_a = shadow.a * (inset ? (1.0f - sh_cov) * inner_cov : sh_cov * (1.0f - body_cov));
    out_rgb += srgb_to_linear(shadow.rgb) * sh_out_a;
    out_a += sh_out_a;
  }

  return float4(out_rgb * clip_mask, out_a * clip_mask);
}

inline float4 unpack_linear(uint packed) {
  float4 c = unpack_rgba8(packed);
  return float4(srgb_to_linear(c.rgb), c.a);
}

fragment float4 nb_quad_fragment(
    QuadVarying in [[stage_in]],
    device const NbQuad *quads [[buffer(0)]],
    constant NbOpenTurn *turns [[buffer(4), function_constant(nb_turned)]],
    constant NbClipUniform &clipUniform [[buffer(2)]]) {
  float clip_mask = eval_clip_mask(in.position.xy, in.px_pos, clipUniform, turns);
  if (clip_mask <= 0.0f) {
    discard_fragment();
  }
  NbQuad q = quads[in.instance_id];
  if (!(q.w > 0.0f && q.h > 0.0f)) {
    discard_fragment();
  }
  return shade_quad(q, in.px_pos, unpack_linear(q.fill_rgba), unpack_linear(q.border_rgba),
                    clip_mask, clipUniform, turns);
}

// NbBoxFill of nb_box_fill.h.
struct NbFillUniform {
  float4 f;
  float f4;
  uint shape;
  uint count;
  uint on_border;
  float4 offsets[2];
  float4 colors[8];
};

// How much of a stripe pattern lies between 0 and `x`.
inline float fill_line_length(float x, float width, float period) {
  float k = floor(x / period);
  return k * width + min(x - k * period, width);
}

inline float fill_position(constant NbFillUniform &u, float2 p) {
  if (u.shape == 0u) {
    return u.f.x + p.x * u.f.y + p.y * u.f.z;
  }
  if (u.shape == 1u) {
    return u.f.x + length((p - u.f.yz) * float2(u.f.w, u.f4));
  }
  if (u.shape == 2u) {
    float2 d = p - u.f.yz;
    // Fast math loses the sign of -d.y at zero, and with it the side atan2 lands on.
    float turn = (d.y == 0.0f) ? sign(d.x) * 0.25f : atan2(d.x, -d.y) / 6.28318531f;
    return fract(u.f.x + turn);
  }
  float a = u.f.x + (p.x + p.y) * 0.70710678f - 0.5f;
  a -= floor(a / u.f.z) * u.f.z;
  return fill_line_length(a + 1.0f, u.f.y, u.f.z) - fill_line_length(a, u.f.y, u.f.z);
}

// The colour of a box fill at `p`, linear, alpha apart. The stops are premultiplied sRGB.
inline float4 fill_color(constant NbFillUniform &u, float2 p) {
  float t = fill_position(u, p);
  float4 color = u.colors[0];
  uint n = min(u.count, 8u);
  for (uint i = 1u; i < n; i++) {
    float from = u.offsets[(i - 1u) >> 2][(i - 1u) & 3u];
    float to = u.offsets[i >> 2][i & 3u];
    if (t >= to) {
      color = u.colors[i];
    } else if (t >= from) {
      color = mix(u.colors[i - 1u], u.colors[i], (t - from) / (to - from));
    }
  }
  float3 rgb = (color.a > 0.0f) ? clamp(color.rgb / color.a, 0.0f, 1.0f) : float3(0.0f);
  return float4(srgb_to_linear(rgb), color.a);
}

fragment float4 nb_fill_fragment(
    QuadVarying in [[stage_in]],
    device const NbQuad *quads [[buffer(0)]],
    constant NbFillUniform &u [[buffer(1)]],
    constant NbOpenTurn *turns [[buffer(4), function_constant(nb_turned)]],
    constant NbClipUniform &clipUniform [[buffer(2)]]) {
  float clip_mask = eval_clip_mask(in.position.xy, in.px_pos, clipUniform, turns);
  if (clip_mask <= 0.0f) {
    discard_fragment();
  }
  NbQuad q = quads[in.instance_id];
  float4 color = fill_color(u, in.px_pos - float2(q.x + q.w * 0.5f, q.y + q.h * 0.5f));
  bool on_border = u.on_border != 0u;
  return shade_quad(q, in.px_pos, on_border ? unpack_linear(q.fill_rgba) : color,
                    on_border ? color : unpack_linear(q.border_rgba), clip_mask, clipUniform, turns);
}

// NbStroke and NbStrokeUniform of nb_strokes.h.
struct NbStroke {
  float p[8];
  float width[2];
  float dash;
  float gap;
  float phase;
  uint rgba;
  uint ends;
  uint zero;
};

struct NbStrokeUniform {
  float2 viewport;
  float2 origin;
  float2 scale;
  float opacity;
  uint steps;
  uint first;
};

struct StrokeVarying {
  float4 position [[position]];
  float2 px_pos;
  float across;      // px from the middle of the line
  float half_width;
  float from_start;  // px along it from an end that is smoothed, 1 and more elsewhere
  float from_end;
  float along;       // units into the dash pattern
  float rate;        // units along the line for one px of the window
  float slant;       // of a side of a taper there: px across it for one across the line
  float pixel [[function_constant(nb_turned)]]; // flat px across the line for one of the window
  bool round [[flat]]; // the ends are half circles
  float2 dash [[flat]]; // dash and period, units
  float4 color [[flat]];
};

struct NbCubic {
  float2 a, b, c, d;
  float2 at(float t) const {
    float u = 1.0f - t;
    return u * u * u * a + 3.0f * u * t * (u * b + t * c) + t * t * t * d;
  }
  // How far the point goes for `t`, a third of it.
  float2 speed(float t) const {
    float u = 1.0f - t;
    return u * u * (b - a) + 2.0f * u * t * (c - b) + t * t * (d - c);
  }
  // The unit direction at `t`. Where a control point lies on an end, of the next point.
  float2 direction(float t) const {
    float2 v = speed(t);
    if (dot(v, v) < 1e-8f) v = (t < 0.5f) ? c - a : d - b;
    if (dot(v, v) < 1e-8f) v = d - a;
    float l = length(v);
    return (l > 0.0f) ? v / l : float2(1.0f, 0.0f);
  }
};

vertex StrokeVarying nb_stroke_vertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    device const NbStroke *strokes [[buffer(0)]],
    constant NbStrokeUniform &u [[buffer(1)]],
    constant NbOpenTurn &turn [[buffer(2), function_constant(nb_turned)]]) {
  device const NbStroke &s = strokes[iid];
  NbCubic q;
  q.a = u.origin + u.scale * float2(s.p[0], s.p[1]);
  q.b = u.origin + u.scale * float2(s.p[2], s.p[3]);
  q.c = u.origin + u.scale * float2(s.p[4], s.p[5]);
  q.d = u.origin + u.scale * float2(s.p[6], s.p[7]);
  float unit = min(u.scale.x, u.scale.y);
  float w0 = s.width[0] * unit;
  float w1 = s.width[1] * unit;
  float bend = max(length(q.a - 2.0f * q.b + q.c), length(q.b - 2.0f * q.c + q.d));
  float pieces = (bend < 0.01f) ? 1.0f : ceil(sqrt(3.0f * (bend + max(w0, w1))));
  uint n = uint(clamp(pieces, 1.0f, float(u.steps)));
  uint i = min(vid >> 1, n);
  float t = float(i) / float(n);
  float2 pos = q.at(t);
  float2 dir = q.direction(t);
  float half_width = 0.5f * mix(w0, w1, t);
  if (s.width[0] == s.width[1]) half_width = max(half_width, 0.5f);
  bool ends_start = (s.ends & 1u) == 0u;
  bool ends_end = (s.ends & 2u) == 0u;

  StrokeVarying out;
  // From how the curve runs here: its ends may be one point. Never less than 0.5, so that the
  // smoothed side is at most a pixel wide.
  float widening = 0.5f * (w1 - w0) / max(3.0f * length(q.speed(t)), 1e-3f);
  out.slant = max(rsqrt(1.0f + widening * widening), 0.5f);
  out.rate = length(dir / u.scale);
  out.along = 0.0f;
  if (s.dash > 0.0f) {
    float2 last = q.a;
    for (uint k = 1u; k <= i; k++) {
      float2 next = q.at(float(k) / float(n));
      out.along += length((next - last) / u.scale);
      last = next;
    }
    out.along += s.phase;
  }
  out.round = s.ends == 4u;
  // Flat pixels for one of the window, across the line and along it.
  float2 pixel = 1.0f;
  if (nb_turned) {
    pixel = float2(turn.pixel(float2(-dir.y, dir.x)), turn.pixel(dir));
    out.slant /= pixel.x;
    out.pixel = pixel.x;
  }
  float beyond = 0.5f * pixel.y + (out.round ? half_width : 0.0f);
  float grow = 0.0f;
  if (i == 0u && ends_start) grow = -beyond;
  if (i == n && ends_end) grow = beyond;
  out.from_start = pixel.y;
  out.from_end = pixel.y;
  if (ends_start) {
    float first = distance(q.a, q.at(1.0f / float(n)));
    out.from_start = (i == 0u) ? -beyond : (i == 1u) ? first + max(grow, 0.0f) : first + 1.0f;
  }
  if (ends_end) {
    float last = distance(q.d, q.at(1.0f - 1.0f / float(n)));
    out.from_end = (i == n) ? -beyond : (i + 1u == n) ? last - min(grow, 0.0f) : last + 1.0f;
  }
  out.along += grow * out.rate;
  if (nb_turned) {
    out.rate *= pixel.y;
    if (!out.round) {
      out.from_start /= pixel.y;
      out.from_end /= pixel.y;
    }
  }
  out.half_width = half_width;
  out.across = ((vid & 1u) ? 1.0f : -1.0f) * (half_width + 0.5f / out.slant);
  pos += dir * grow + float2(-dir.y, dir.x) * out.across;
  out.px_pos = pos;
  out.position = clip_place(pos, u.viewport, turn);
  out.dash = float2(s.dash, s.dash + s.gap);
  float4 color = unpack_rgba8(s.rgba);
  out.color = float4(srgb_to_linear(color.rgb), color.a * u.opacity);
  return out;
}

fragment float4 nb_stroke_fragment(
    StrokeVarying in [[stage_in]],
    constant NbOpenTurn *turns [[buffer(4), function_constant(nb_turned)]],
    constant NbClipUniform &clipUniform [[buffer(2)]]) {
  float away = abs(in.across);
  if (in.round) away = length(float2(away, max(0.0f, -min(in.from_start, in.from_end))));
  float coverage = saturate((in.half_width - away) * in.slant + 0.5f);
  coverage = min(coverage, nb_turned ? 2.0f * in.half_width / in.pixel : 2.0f * in.half_width);
  // What a pixel has of the way from end to end: nothing of a line without a length.
  if (!in.round) coverage *= saturate(min(in.from_start, 0.5f) + min(in.from_end, 0.5f));
  if (in.dash.x > 0.0f) {
    float a = in.along - 0.5f * in.rate;
    a -= floor(a / in.dash.y) * in.dash.y;
    coverage *= (fill_line_length(a + in.rate, in.dash.x, in.dash.y) -
                 fill_line_length(a, in.dash.x, in.dash.y)) / in.rate;
  }
  float alpha = in.color.a * coverage * eval_clip_mask(in.position.xy, in.px_pos, clipUniform, turns);
  return float4(in.color.rgb * alpha, alpha);
}

struct GlyphVarying {
  float4 position [[position]];
  float2 px_pos;
  float2 uv;
  float4 color_srgb [[flat]];
  float opacity [[flat]];
  uint is_color [[flat]];
};

vertex GlyphVarying nb_glyph_vertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    device const NbGlyphInstance *glyphs [[buffer(0)]],
    constant float2 &viewport [[buffer(1)]],
    constant NbOpenTurn &turn [[buffer(2), function_constant(nb_turned)]]) {
  NbGlyphInstance g = glyphs[iid];
  float2 pos = float2((vid & 1u) ? (g.x + g.w) : g.x,
                      (vid & 2u) ? (g.y + g.h) : g.y);
  float2 uv = float2((vid & 1u) ? g.u1 : g.u0,
                     (vid & 2u) ? g.v1 : g.v0);
  GlyphVarying out;
  out.position = clip_place(pos, viewport, turn);
  out.px_pos = pos;
  out.uv = uv;
  out.color_srgb = unpack_rgba8(g.color_rgba);
  out.opacity = g.opacity;
  out.is_color = g.is_color;
  return out;
}

// A glyph pixel covered by `cov` in `color`, linear, alpha apart.
inline float4 shade_glyph(float cov, float4 color, float opacity) {
  float fg_luma = dot(color.rgb, float3(0.2126f, 0.7152f, 0.0722f));
  float text_gamma = mix(0.46f, 1.0f, smoothstep(0.0f, 0.5f, fg_luma));
  float adj_cov = (cov > 0.0f && cov < 1.0f) ? pow(cov, text_gamma) : cov;
  float out_a = adj_cov * color.a * opacity;
  return float4(color.rgb * out_a, out_a);
}

fragment float4 nb_glyph_fragment(
    GlyphVarying in [[stage_in]],
    texture2d<float> atlasTex [[texture(0)]],
    sampler atlasSampler [[sampler(0)]],
    constant NbOpenTurn *turns [[buffer(4), function_constant(nb_turned)]],
    constant NbClipUniform &clipUniform [[buffer(2)]]) {
  float clip_mask = eval_clip_mask(in.position.xy, in.px_pos, clipUniform, turns);
  if (clip_mask <= 0.0f) {
    discard_fragment();
  }
  if (in.is_color == 3u) {
    float a = atlasTex.sample(atlasSampler, in.uv).r * in.color_srgb.a * in.opacity * clip_mask;
    return float4(srgb_to_linear(in.color_srgb.rgb) * a, a);
  }
  if (in.is_color == 0u) {
    float4 color = float4(srgb_to_linear(in.color_srgb.rgb), in.color_srgb.a);
    return shade_glyph(atlasTex.sample(atlasSampler, in.uv).r, color, in.opacity * clip_mask);
  } else {
    float4 tex = atlasTex.sample(atlasSampler, in.uv);
    float a = tex.a;
    float3 srgb = (a > 1e-5f) ? clamp(tex.rgb / a, 0.0f, 1.0f) : float3(0.0f);
    float3 lin = srgb_to_linear(srgb);
    float out_a = a * in.opacity * clip_mask;
    return float4(lin * out_a, out_a);
  }
}

// Text under a fill. `origin` is where the places of the fill are counted from.
fragment float4 nb_glyph_fill_fragment(
    GlyphVarying in [[stage_in]],
    texture2d<float> atlasTex [[texture(0)]],
    sampler atlasSampler [[sampler(0)]],
    constant NbFillUniform &u [[buffer(1)]],
    constant NbOpenTurn *turns [[buffer(4), function_constant(nb_turned)]],
    constant NbClipUniform &clipUniform [[buffer(2)]],
    constant float2 &origin [[buffer(3)]]) {
  float clip_mask = eval_clip_mask(in.position.xy, in.px_pos, clipUniform, turns);
  if (clip_mask <= 0.0f) {
    discard_fragment();
  }
  return shade_glyph(atlasTex.sample(atlasSampler, in.uv).r, fill_color(u, in.px_pos - origin),
                     in.opacity * clip_mask);
}

// Linear R8 icon coverage shader (bypasses text pow(cov, 0.46) stem darkening).
fragment float4 nb_icon_fragment(
    GlyphVarying in [[stage_in]],
    texture2d<float> atlasTex [[texture(0)]],
    sampler iconSampler [[sampler(0)]],
    constant NbGlyphInstance &icon [[buffer(0), function_constant(nb_turned)]],
    constant NbOpenTurn *turns [[buffer(4), function_constant(nb_turned)]],
    constant NbClipUniform &clipUniform [[buffer(2)]]) {
  float clip_mask = eval_clip_mask(in.position.xy, in.px_pos, clipUniform, turns);
  if (clip_mask <= 0.0f) {
    discard_fragment();
  }
  float2 uv = in.uv;
  if (nb_turned) {
    // The edge is that of its quad. The ink is that of the upright pixel nearest to here.
    constant NbOpenTurn &turn = clipUniform.last(turns);
    float2 half_size = float2(icon.w, icon.h) * 0.5f;
    float2 p = in.px_pos - float2(icon.x, icon.y) - half_size;
    float2 inside = max(half_size - 0.5f, 0.0f);
    clip_mask *= box_part(box_edge(sd_rounded_box(p, half_size, 0.0f, 0.0f), p, half_size, 0.0f, turn), half_size, turn);
    uv = mix(float2(icon.u0, icon.v0), float2(icon.u1, icon.v1),
             (clamp(p, -inside, inside) + half_size) / float2(icon.w, icon.h));
  }
  float cov = atlasTex.sample(iconSampler, uv).r;
  float3 lin_rgb = srgb_to_linear(in.color_srgb.rgb);
  float out_a = cov * in.color_srgb.a * in.opacity * clip_mask;
  return float4(lin_rgb * out_a, out_a);
}

struct NbSurfaceUniform {
  float4 rect;          // x, y, w, h (physical px)
  float4 radii;         // r_tl, r_tr, r_br, r_bl (physical px)
  float2 tex_size;      // source texture width, height (physical px)
  uint fill_rgba;       // placeholder bg (already scaled by eff_opacity in base NbQuad)
  float opacity;        // p2 / 65535.0
  uint fit;             // 0 = Stretch, 1 = TopLeft1to1, 2 = Tile
  uint straight_alpha;  // bit 0 straight alpha, bit 1 nearest
  float headroom;
  uint pad1;
  float4 adjust;
  float4 tone;
};

struct SurfaceVarying {
  float4 position [[position]];
  float2 px_pos;
};

vertex SurfaceVarying nb_surface_vertex(
    uint vid [[vertex_id]],
    constant NbSurfaceUniform &su [[buffer(0)]],
    constant float2 &viewport [[buffer(1)]],
    constant NbOpenTurn &turn [[buffer(2), function_constant(nb_turned)]]) {
  SurfaceVarying out;
  if (!(su.rect.z > 0.0f && su.rect.w > 0.0f)) {
    out.position = float4(-2.0f, -2.0f, 0.0f, 1.0f);
    out.px_pos = float2(0.0f);
    return out;
  }
  float2 room = edge_room(turn);
  float2 box_min = su.rect.xy - room;
  float2 box_max = su.rect.xy + su.rect.zw + room;
  float2 corner = float2((vid & 1u) ? box_max.x : box_min.x,
                         (vid & 2u) ? box_max.y : box_min.y);
  if (su.fit==3u) corner=float2((vid&1u)?viewport.x:0.0f,(vid&2u)?viewport.y:0.0f);
  out.position = clip_place(corner, viewport, turn);
  out.px_pos = corner;
  return out;
}

static inline float4 sample_surface_premul_linear(
    texture2d<float> tex,
    sampler samp,
    float2 uv,
    float2 tex_size,
    uint straight_alpha) {
  if (straight_alpha > 1u) {
    float4 c = tex.read(uint2(min(floor(uv * tex_size), tex_size - 1.0f)));
    return straight_alpha == 3u ? float4(c.rgb * c.a, c.a) : c;
  }
  if (straight_alpha == 0u) {
    // Texture already stores premultiplied linear-sRGB; hardware linear filter is exact.
    return tex.sample(samp, uv);
  }
  // Straight-alpha: hardware linear filtering would blend straight RGB before multiplying
  // by alpha, leaking hidden RGB from transparent texels across edges. Fetch the 4 bilinear
  // taps (BGRA8Unorm_sRGB hardware-decodes each tap to linear), premultiply each tap, then filter.
  int2 dim = int2(int(tex.get_width()), int(tex.get_height()));
  int2 max_c = max(dim - int2(1, 1), int2(0, 0));
  float2 p = uv * tex_size - float2(0.5f, 0.5f);
  float2 fl = floor(p);
  float2 f = p - fl;
  int2 c0 = int2(fl);
  int2 c00 = clamp(c0, int2(0, 0), max_c);
  int2 c10 = clamp(c0 + int2(1, 0), int2(0, 0), max_c);
  int2 c01 = clamp(c0 + int2(0, 1), int2(0, 0), max_c);
  int2 c11 = clamp(c0 + int2(1, 1), int2(0, 0), max_c);
  float4 t00 = tex.read(uint2(c00));
  float4 t10 = tex.read(uint2(c10));
  float4 t01 = tex.read(uint2(c01));
  float4 t11 = tex.read(uint2(c11));
  float4 p00 = float4(t00.rgb * t00.a, t00.a);
  float4 p10 = float4(t10.rgb * t10.a, t10.a);
  float4 p01 = float4(t01.rgb * t01.a, t01.a);
  float4 p11 = float4(t11.rgb * t11.a, t11.a);
  float4 top = mix(p00, p10, f.x);
  float4 bot = mix(p01, p11, f.x);
  return mix(top, bot, f.y);
}

#define FXPARAM ,constant float4 *fx
#define FXARG ,fx
#define FXTEX ,texture2d<float> src,texture2d<float> other,texture2d<float> path
#define FXPATH(q) path.read(uint2(q)).a
// Projection without color operations interpolates the original linear values, including HDR.
#define FXREAD(q) (all(fx[16]==0) ? src.read(uint2(q)) : fxSrgb(src.read(uint2(q))))
#define FXOTHER(q) fxSrgb(other.read(uint2(q)))
)" NB_FILTER_SHADER R"(
float4 fxLinear(float4 c) {return float4(srgb_to_linear(c.rgb/max(c.a,0.000001f)),1.0f)*c.a;}
fragment float4 nb_surface_fragment(
    constant float4 *fx [[buffer(1)]], texture2d<float> other [[texture(1)]], texture2d<float> path [[texture(2)]],
    SurfaceVarying in [[stage_in]],
    constant NbSurfaceUniform &su [[buffer(0)]],
    texture2d<float> surfaceTex [[texture(0)]],
    sampler surfaceSampler [[sampler(0)]],
    constant NbOpenTurn *turns [[buffer(4), function_constant(nb_turned)]],
    constant NbClipUniform &clipUniform [[buffer(2)]]) {
  if (su.fit == 3u) {
    float2 d = in.position.xy - su.rect.xy;
    float4 mask = saturate(float4(d, su.rect.zw - d) / max(su.radii, 0.00001f));
    mask=select(float4(1),mask,su.radii>0);
    float cover=eval_clip_mask(in.position.xy,in.px_pos,clipUniform,turns)*su.opacity*min(mask.x,mask.z)*min(mask.y,mask.w);
    if (fx[18].x<0 && fx[28].w==0) cover*=path.read(uint2(in.position.xy)).a;
    float4 resolved = fxPass(in.position.xy,cover,fx,surfaceTex,other,path);
    return all(fx[16]==0) ? resolved : fxLinear(resolved);
  }
  float clip_mask = eval_clip_mask(in.position.xy, in.px_pos, clipUniform, turns);
  if (clip_mask <= 0.0f) {
    discard_fragment();
  }
  float2 half_size = su.rect.zw * 0.5f;
  float2 center = su.rect.xy + half_size;
  float sd_body = sd_rounded_box(in.px_pos - center, half_size, su.radii, clipUniform.curve);
  float body_cov = clamp(0.5f - sd_body, 0.0f, 1.0f);
  if (nb_turned) {
    constant NbOpenTurn &turn = clipUniform.last(turns);
    body_cov = box_part(box_edge(sd_body, in.px_pos - center, half_size, su.radii, turn), half_size, turn);
  }
  if (body_cov <= 0.0f) {
    discard_fragment();
  }

  float4 fill = unpack_rgba8(su.fill_rgba);
  float3 bg_lin = srgb_to_linear(fill.rgb);
  float2 local = in.px_pos - su.rect.xy;

  float2 uv;
  if (su.fit == 1u) {
    // TopLeft1to1: intersect source texture with destination quad in physical pixels;
    // uncovered area falls back strictly to placeholder background.
    if (local.x < 0.0f || local.y < 0.0f ||
        local.x >= su.tex_size.x || local.y >= su.tex_size.y) {
      float bg_a = fill.a * body_cov * clip_mask;
      return float4(bg_lin * bg_a, bg_a);
    }
    uv = local / su.tex_size;
  } else if (su.fit == 2u) {
    uv = fract(local / su.tex_size);
  } else {
    uv = clamp(local / su.rect.zw, 0.0f, 1.0f);
  }
  float4 surf_premul =
      sample_surface_premul_linear(surfaceTex, surfaceSampler, uv, su.tex_size, su.straight_alpha);
  float3 surf_lin_premul = surf_premul.rgb;
  float surf_a = surf_premul.a;
  if (su.tone.z > 0 && surf_a > 0)
    surf_lin_premul = nbTone(surf_lin_premul/surf_a,su.tone.x,su.tone.y)*surf_a;
  if (su.headroom > 0 && surf_a > 0) {
    float y = dot(surf_lin_premul, float3(0.2126f,0.7152f,0.0722f));
    if (y > surf_a * su.headroom) surf_lin_premul *= surf_a * su.headroom / y;
  }
  if (su.adjust.w > 0 && surf_a > 0) {
    float3 lin = saturate(surf_lin_premul / surf_a);
    float3 rgb = select(12.92f * lin, 1.055f * pow(lin, float3(1.0f / 2.4f)) - 0.055f, lin > 0.0031308f);
    rgb = mix(rgb, float3(dot(rgb, float3(0.2126f, 0.7152f, 0.0722f))), su.adjust.z);
    rgb = (rgb * su.adjust.x - 0.5f) * su.adjust.y + 0.5f;
    surf_lin_premul = srgb_to_linear(saturate(rgb)) * surf_a;
  }
  if (fx[16].y>0) {
    float4 c=fxLinear(fxColors(fxSrgb(float4(surf_lin_premul,surf_a)),fx));
    surf_lin_premul=c.rgb; surf_a=c.a;
  }
  float bg_a_raw = (fill.a > 0.0f && su.opacity > 1e-5f)
                       ? clamp(fill.a / su.opacity, 0.0f, 1.0f)
                       : 0.0f;
  float3 comp_rgb = surf_lin_premul + bg_lin * bg_a_raw * (1.0f - surf_a);
  float comp_a = surf_a + bg_a_raw * (1.0f - surf_a);
  float eff = su.opacity * body_cov * clip_mask;
  return float4(comp_rgb * eff, comp_a * eff);
}
)";

// Compiled with the shaders above by the first packet that blurs, so other apps start without it.
static NSString *const kNbBlurShaders = @R"(
// NbBlurPass of nb_backdrop_blur.h.
struct NbBlurPassUniform {
  int2 origin;
  int2 size;
  int2 along;
  int radius;
  int pad;
  float4 weights[7];
};

vertex float4 nb_blur_vertex(uint id [[vertex_id]]) {
  return float4(id == 1 ? 3.0f : -1.0f, id == 2 ? -3.0f : 1.0f, 0.0f, 1.0f);
}

// The first pass reads the linear target, all later passes read encoded values.
float3 nb_blur_tap(texture2d<float> src, int2 pos, int linear) {
  float4 c = src.read(uint2(pos));
  return linear ? fxSrgb(c).rgb : c.rgb;
}
fragment float4 nb_blur_fragment(
    float4 position [[position]],
    texture2d<float> from [[texture(0)]],
    constant NbBlurPassUniform &u [[buffer(0)]]) {
  int2 p = int2(position.xy);
  int2 last = u.size - 1;
  if (all(u.along == 0)) {
    int2 a = p * 2;
    int2 b = min(a + 1, last);
    float2 part = select(select(float2(1.0f), u.weights[0].xy, a + 1 == last), 0.0f, a == last);
    float3 upper = nb_blur_tap(from, u.origin + a, u.pad) +
                   nb_blur_tap(from, u.origin + int2(b.x, a.y), u.pad) * part.x;
    float3 lower = nb_blur_tap(from, u.origin + int2(a.x, b.y), u.pad) +
                   nb_blur_tap(from, u.origin + b, u.pad) * part.x;
    return float4((upper + lower * part.y) / ((1.0f + part.x) * (1.0f + part.y)), 1.0f);
  }
  float3 sum = nb_blur_tap(from, u.origin + p, u.pad) * u.weights[0].x;
  for (int i = 1; i <= u.radius; i++) {
    float weight = u.weights[i >> 2][i & 3];
    sum += (nb_blur_tap(from, u.origin + clamp(p - u.along * i, int2(0), last), u.pad) +
            nb_blur_tap(from, u.origin + clamp(p + u.along * i, int2(0), last), u.pad)) * weight;
  }
  return float4(sum, 1.0f);
}

// NbBlurPanel of nb_backdrop_blur.h.
struct NbBlurPanelUniform {
  float4 source;
  float4 tint;
  float opacity;
};

fragment float4 nb_blur_panel_fragment(
    QuadVarying in [[stage_in]],
    device const NbQuad *quads [[buffer(0)]],
    constant NbBlurPanelUniform &u [[buffer(1)]],
    constant NbOpenTurn *turns [[buffer(4), function_constant(nb_turned)]],
    constant NbClipUniform &clipUniform [[buffer(2)]],
    texture2d<float> blurred [[texture(0)]],
    sampler blurSampler [[sampler(0)]]) {
  float clip_mask = eval_clip_mask(in.position.xy, in.px_pos, clipUniform, turns);
  if (clip_mask <= 0.0f) {
    discard_fragment();
  }
  NbQuad q = quads[in.instance_id];
  float3 behind = blurred.sample(blurSampler, (in.px_pos - u.source.xy) * u.source.zw).rgb;
  float3 color = mix(behind, u.tint.rgb, u.tint.a);
  return shade_quad(q, in.px_pos, float4(srgb_to_linear(color), u.opacity),
                    unpack_linear(q.border_rgba), clip_mask, clipUniform, turns);
}
)";

typedef struct {
  float rect[4];
  float radii[4];
  float tex_size[2];
  uint32_t fill_rgba;
  float opacity;
  uint32_t fit;
  uint32_t straight_alpha;
  float headroom;
  uint32_t pad1;
  float adjust[4];
  float tone[4];
} NbSurfaceUniform;

_Static_assert(sizeof(NbSurfaceUniform) == 96, "NbSurfaceUniform must be 96 bytes");

@implementation NbSurfaceBacking
@end

@implementation NbOffscreenSurface
- (instancetype)init {
  self = [super init];
  if (self != nil) {
    _lock = OS_UNFAIR_LOCK_INIT;
  }
  return self;
}
@end

@interface NbPinnedSurfaceSlot : NSObject
@property(nonatomic, assign) uint64_t revision;
@property(nonatomic, strong) NbOffscreenSurface *surface;
@property(nonatomic, strong) NbSurfaceBacking *backing;
@property(nonatomic, assign) int32_t slotIndex;
@property(nonatomic, strong) id<MTLTexture> texture;
@property(nonatomic, assign) int32_t texWidthPx;
@property(nonatomic, assign) int32_t texHeightPx;
@property(nonatomic, assign) float opacity;
@property(nonatomic, assign) uint32_t fit;
@property(nonatomic, assign) uint32_t straightAlpha;
@end

@implementation NbPinnedSurfaceSlot
@end

static double nb_srgb_u8_to_linear(uint8_t ch) {
  double c = (double)ch / 255.0;
  return (c <= 0.04045) ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4);
}

static uint8_t nb_linear_to_srgb_u8(double lin) {
  if (!isfinite(lin) || lin <= 0.0) {
    return 0;
  }
  if (lin >= 1.0) {
    return 255;
  }
  double s = (lin <= 0.0031308) ? (12.92 * lin) : (1.055 * pow(lin, 1.0 / 2.4) - 0.055);
  long v = lround(s * 255.0);
  if (v < 0) v = 0;
  if (v > 255) v = 255;
  return (uint8_t)v;
}

static id<MTLBuffer> nb_ensure_shared_buffer(
    id<MTLDevice> device, id<MTLBuffer> existing, NSUInteger needed_bytes) {
  if (needed_bytes == 0) {
    needed_bytes = 256;
  }
  if (existing != nil && existing.length >= needed_bytes) {
    return existing;
  }
  NSUInteger alloc_size = 4096;
  while (alloc_size < needed_bytes) {
    if (alloc_size > (NSUIntegerMax / 2U)) {
      alloc_size = needed_bytes;
      break;
    }
    alloc_size *= 2;
  }
  return [device newBufferWithLength:alloc_size options:MTLResourceStorageModeShared];
}

// Core Animation composites encoded components. Approximate linear light with
// one alpha between the black-over-white and white-over-black exact solutions.
// Compile framebuffer fetch only for a window that requests native views.
id<MTLRenderPipelineState> nb_metal_plane_pipeline(id<MTLDevice> device) {
  NSString *src = @R"(
#include <metal_stdlib>
using namespace metal;
vertex float4 cover(uint i [[vertex_id]]) {
  return float4(i == 1 ? 3 : -1, i == 2 ? 3 : -1, 0, 1);
}
float3 encode(float3 c) {
  return select(1.055f * pow(c,float3(1.0f/2.4f)) - 0.055f, c * 12.92f, c <= 0.0031308f);
}
fragment float4 correct(float4 dst [[color(0)]]) {
  if (dst.a <= 0 || dst.a >= 1) return dst;
  float3 rgb = encode(saturate(dst.rgb/dst.a));
  float y = dot(rgb, float3(0.2126f, 0.7152f, 0.0722f));
  float3 ends = encode(float3(1.0f-dst.a, dst.a, 0));
  float a = mix(1.0f-ends.x, ends.y, y);
  float3 c = rgb*a;
  return float4(select(pow((c+0.055f)/1.055f,float3(2.4f)), c/12.92f, c <= 0.04045f), a);
}
)";
  id<MTLLibrary> lib = [device newLibraryWithSource:src options:nil error:NULL];
  MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new];
  p.vertexFunction = [lib newFunctionWithName:@"cover"];
  p.fragmentFunction = [lib newFunctionWithName:@"correct"];
  if (!p.vertexFunction || !p.fragmentFunction) return nil;
  p.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm_sRGB;
  return [device newRenderPipelineStateWithDescriptor:p error:NULL];
}

void nb_metal_correct_holes(id<MTLRenderCommandEncoder> enc, const NbMetalHoles *holes, CGRect region) {
  [enc setRenderPipelineState:holes->correction];
  for (const NbHole *h = holes->rows; h->command != UINT32_MAX; h++) {
    CGRect r = CGRectIntersection(region, h->scissor);
    if (CGRectIsEmpty(r)) continue;
    [enc setScissorRect:(MTLScissorRect){r.origin.x,r.origin.y,r.size.width,r.size.height}];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
  }
}

static id<MTLFunction> nb_metal_function(id<MTLLibrary> lib, NSString *name, BOOL turned) {
  MTLFunctionConstantValues *values = [MTLFunctionConstantValues new];
  [values setConstantValue:&turned type:MTLDataTypeBool atIndex:0];
  return [lib newFunctionWithName:name constantValues:values error:NULL];
}

// The pipeline of `desc` with these functions of `lib`. Its twin for turned groups goes to
// `turnedPSOs`.
static id<MTLRenderPipelineState> nb_metal_pipeline(NbAppContext *app, id<MTLLibrary> lib,
                                                    MTLRenderPipelineDescriptor *desc,
                                                    NSString *vertex, NSString *fragment) {
  id<MTLRenderPipelineState> made[2];
  for (int turned = 0; turned < 2; turned++) {
    desc.vertexFunction = nb_metal_function(lib, vertex, turned != 0);
    desc.fragmentFunction = nb_metal_function(lib, fragment, turned != 0);
    made[turned] = [app.device newRenderPipelineStateWithDescriptor:desc error:NULL];
  }
  if (made[0] != nil && made[1] != nil) [app.turnedPSOs setObject:made[1] forKey:made[0]];
  return made[0];
}

id<MTLRenderPipelineState> nb_metal_hole_pipeline(id<MTLDevice> device) {
  id<MTLLibrary> lib = [device newLibraryWithSource:kNbMetalShaders options:nil error:NULL];
  MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new];
  p.vertexFunction = nb_metal_function(lib, @"nb_quad_vertex", NO);
  p.fragmentFunction = nb_metal_function(lib, @"nb_quad_fragment", NO);
  if (!p.vertexFunction || !p.fragmentFunction) return nil;
  MTLRenderPipelineColorAttachmentDescriptor *a = p.colorAttachments[0];
  a.pixelFormat = MTLPixelFormatBGRA8Unorm_sRGB;
  a.blendingEnabled = YES;
  a.sourceRGBBlendFactor = a.sourceAlphaBlendFactor = MTLBlendFactorZero;
  a.destinationRGBBlendFactor = a.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  return [device newRenderPipelineStateWithDescriptor:p error:NULL];
}

BOOL nb_metal_wide(NbAppContext *app) {
  os_unfair_lock_lock(&app->_lock);
  if (!app.widePipelines && [app ensurePipelinesReady]) {
    NbAppContext *pipes = [[NbAppContext alloc] initWide:app.device];
    if (nb_metal_init_pipelines(pipes) && pipes.supportedCaps == app.supportedCaps)
      app.widePipelines = pipes;
  }
  BOOL ready = app.widePipelines != nil;
  os_unfair_lock_unlock(&app->_lock);
  return ready;
}

BOOL nb_metal_init_pipelines(NbAppContext *app) {
  app.pipelinesAttempted = YES;
  app.corePipelinesReady = NO;
  app.supportedCaps = NB_CAP_NONE;
  NSError *err = nil;
  id<MTLLibrary> lib = [app.device newLibraryWithSource:kNbMetalShaders options:nil error:&err];
  if (lib == nil) {
    return NO;
  }

  app.turnedPSOs = [NSMapTable strongToStrongObjectsMapTable];

  MTLRenderPipelineDescriptor *qdesc = [[MTLRenderPipelineDescriptor alloc] init];
  qdesc.colorAttachments[0].pixelFormat = app.floating ? MTLPixelFormatRGBA16Float : MTLPixelFormatBGRA8Unorm_sRGB;
  qdesc.colorAttachments[0].blendingEnabled = YES;
  qdesc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
  qdesc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  qdesc.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
  qdesc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
  qdesc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  qdesc.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
  app.quadPSO = nb_metal_pipeline(app, lib, qdesc, @"nb_quad_vertex", @"nb_quad_fragment");
  if (app.quadPSO == nil) {
    return NO;
  }

  MTLRenderPipelineDescriptor *gdesc = [[MTLRenderPipelineDescriptor alloc] init];
  gdesc.colorAttachments[0].pixelFormat = app.floating ? MTLPixelFormatRGBA16Float : MTLPixelFormatBGRA8Unorm_sRGB;
  gdesc.colorAttachments[0].blendingEnabled = YES;
  gdesc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
  gdesc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  gdesc.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
  gdesc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
  gdesc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  gdesc.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
  app.glyphPSO = nb_metal_pipeline(app, lib, gdesc, @"nb_glyph_vertex", @"nb_glyph_fragment");
  if (app.glyphPSO == nil) {
    return NO;
  }

  MTLSamplerDescriptor *sdesc = [[MTLSamplerDescriptor alloc] init];
  sdesc.minFilter = MTLSamplerMinMagFilterNearest;
  sdesc.magFilter = MTLSamplerMinMagFilterNearest;
  sdesc.sAddressMode = MTLSamplerAddressModeClampToEdge;
  sdesc.tAddressMode = MTLSamplerAddressModeClampToEdge;
  app.glyphSampler = [app.device newSamplerStateWithDescriptor:sdesc];
  if (app.glyphSampler == nil) {
    return NO;
  }

  // Core pipelines ready -> base rendering & rounded-clip SDF always work even if optional PSOs fail.
  app.corePipelinesReady = YES;
  uint32_t caps = NB_CAP_ROUNDED_CLIP | NB_CAP_SHADOW;

  app.fillPSO = nb_metal_pipeline(app, lib, qdesc, @"nb_quad_vertex", @"nb_fill_fragment");
  if (app.fillPSO != nil) {
    caps |= NB_CAP_BOX_FILL;
  }
  app.glyphFillPSO = nb_metal_pipeline(app, lib, gdesc, @"nb_glyph_vertex", @"nb_glyph_fill_fragment");
  if (app.fillPSO != nil && app.glyphFillPSO != nil) {
    caps |= NB_CAP_INK_FILL;
  }
  app.strokePSO = nb_metal_pipeline(app, lib, qdesc, @"nb_stroke_vertex", @"nb_stroke_fragment");
  if (app.strokePSO != nil) {
    caps |= NB_CAP_STROKES;
  }

  MTLSamplerDescriptor *isdesc = [[MTLSamplerDescriptor alloc] init];
  isdesc.minFilter = MTLSamplerMinMagFilterLinear;
  isdesc.magFilter = MTLSamplerMinMagFilterLinear;
  isdesc.sAddressMode = MTLSamplerAddressModeClampToEdge;
  isdesc.tAddressMode = MTLSamplerAddressModeClampToEdge;
  app.iconSampler = [app.device newSamplerStateWithDescriptor:isdesc];

  if (app.iconSampler != nil) {
    MTLRenderPipelineDescriptor *idesc = [[MTLRenderPipelineDescriptor alloc] init];
    idesc.colorAttachments[0].pixelFormat = app.floating ? MTLPixelFormatRGBA16Float : MTLPixelFormatBGRA8Unorm_sRGB;
    idesc.colorAttachments[0].blendingEnabled = YES;
    idesc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
    idesc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    idesc.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
    idesc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
    idesc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    idesc.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
    app.iconPSO = nb_metal_pipeline(app, lib, idesc, @"nb_glyph_vertex", @"nb_icon_fragment");
    if (app.iconPSO != nil) {
      caps |= NB_CAP_R8_ICON_ATLAS;
    }

    MTLRenderPipelineDescriptor *sfdesc = [[MTLRenderPipelineDescriptor alloc] init];
    sfdesc.colorAttachments[0].pixelFormat = app.floating ? MTLPixelFormatRGBA16Float : MTLPixelFormatBGRA8Unorm_sRGB;
    sfdesc.colorAttachments[0].blendingEnabled = YES;
    sfdesc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
    sfdesc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    sfdesc.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
    sfdesc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
    sfdesc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    sfdesc.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
    app.surfacePSO = nb_metal_pipeline(app, lib, sfdesc, @"nb_surface_vertex", @"nb_surface_fragment");
    sfdesc.colorAttachments[0].blendingEnabled=NO;
    // An isolated group is never turned. No turned pipeline is needed for its resolve.
    sfdesc.vertexFunction=nb_metal_function(lib,@"nb_surface_vertex",NO);
    sfdesc.fragmentFunction=nb_metal_function(lib,@"nb_surface_fragment",NO);
    app.blendPSO=[app.device newRenderPipelineStateWithDescriptor:sfdesc error:NULL];
    if (app.surfacePSO != nil && app.blendPSO != nil) {
      caps |= NB_CAP_OFFSCREEN_SURFACE | NB_CAP_SURFACE_TILE | NB_CAP_GROUP | NB_CAP_PICTURE_MATRIX | NB_CAP_VISUAL;
    }
    // Its pipelines wait for the first blur. Should they fail then, the panels stay flat.
    caps |= NB_CAP_BACKDROP_BLUR;
    // Turned glyphs need the sampler, and each pipeline above its twin.
    if (app.turnedPSOs.count == 7U) caps |= NB_CAP_TURN;
  }

  app.supportedCaps = caps;
  return YES;
}

typedef struct {
  int32_t glyph_start;
  int32_t glyph_count;
  uint8_t is_icon;
} NbCmdSpan;

typedef struct {
  int32_t x;
  int32_t y;
  int32_t w;
  int32_t h;
} NbClipRect;

@implementation NbMetalBlurs
@end

// The blur behind one panel. `output` is what it blurs, until it has, `half[i]` are the halvings,
// `row` is blurred along the rows only.
@interface NbMetalBlur : NSObject {
@public
  NbBackdropBlur blur;
  id<MTLTexture> output;
  id<MTLTexture> half[4];
  id<MTLTexture> row;
  id<MTLTexture> result;
}
@property(nonatomic, assign) BOOL ready;
@property(atomic, assign) BOOL failed; // on the GPU, so its textures hold nothing
@end
@implementation NbMetalBlur
@end

static BOOL nb_metal_blur_pipelines(NbAppContext *app) {
  if (!app.blurAttempted) {
    app.blurAttempted = YES;
    NSError *err = nil;
    NSString *source = [kNbMetalShaders stringByAppendingString:kNbBlurShaders];
    id<MTLLibrary> lib = [app.device newLibraryWithSource:source options:nil error:&err];
    if (lib != nil) {
      MTLRenderPipelineDescriptor *desc = [[MTLRenderPipelineDescriptor alloc] init];
      desc.vertexFunction = [lib newFunctionWithName:@"nb_blur_vertex"];
      desc.fragmentFunction = [lib newFunctionWithName:@"nb_blur_fragment"];
      desc.colorAttachments[0].pixelFormat = MTLPixelFormatRGB10A2Unorm;
      app.blurPassPSO = [app.device newRenderPipelineStateWithDescriptor:desc error:&err];
      desc.vertexFunction = nb_metal_function(lib, @"nb_quad_vertex", NO);
      desc.fragmentFunction = nb_metal_function(lib, @"nb_blur_panel_fragment", NO);
      desc.colorAttachments[0].pixelFormat = app.floating ? MTLPixelFormatRGBA16Float : MTLPixelFormatBGRA8Unorm_sRGB;
      desc.colorAttachments[0].blendingEnabled = YES;
      desc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
      desc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
      desc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
      desc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
      app.blurPanelPSO = [app.device newRenderPipelineStateWithDescriptor:desc error:&err];
    }
  }
  return app.blurPassPSO != nil && app.blurPanelPSO != nil && app.iconSampler != nil;
}

static id<MTLTexture> nb_metal_blur_texture(id<MTLDevice> device, int32_t w, int32_t h) {
  // Two bits more than the window for each colour: what the passes round off would show as steps.
  MTLTextureDescriptor *desc = [MTLTextureDescriptor
      texture2DDescriptorWithPixelFormat:MTLPixelFormatRGB10A2Unorm
                                   width:(NSUInteger)w
                                  height:(NSUInteger)h
                               mipmapped:NO];
  desc.storageMode = MTLStorageModePrivate;
  desc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
  return [device newTextureWithDescriptor:desc];
}

// One for each blur of the packet, in order. Those `known` from the last packet are ready; the
// others take over the textures of one that is gone, where it has the size. `nil` when the packet
// has no blur or the device cannot draw one, and an item without a `result` where a texture could
// not be made: the panels then show their flat colour.
static NSArray<NbMetalBlur *> *nb_metal_plan_blurs(
    NbAppContext *app, id<MTLTexture> output, const NbSidecarHeader *header,
    const uint8_t *entries, NSArray<NbMetalBlur *> *known) {
  if ((header->required_caps & NB_CAP_BACKDROP_BLUR) == 0U || output.framebufferOnly ||
      !nb_metal_blur_pipelines(app)) {
    return nil;
  }
  NSMutableArray<NbMetalBlur *> *plan = [NSMutableArray array];
  NSMutableArray<NbMetalBlur *> *spare = [NSMutableArray arrayWithArray:known ?: @[]];
  for (uint32_t ei = 0; ei < header->entry_count; ei++) {
    NbSidecarEntry ent;
    memcpy(&ent, entries + (size_t)ei * sizeof(ent), sizeof(ent));
    NbBackdropBlur blur;
    if (ent.kind != NB_EXT_BACKDROP_BLUR ||
        !nb_read_backdrop_blur(&ent, (uint32_t)output.width, (uint32_t)output.height, &blur)) {
      continue;
    }
    NbMetalBlur *item = nil;
    for (NbMetalBlur *old in spare) {
      if (!old.failed && nb_same_blur(&old->blur, &blur)) {
        item = old;
        [spare removeObjectIdenticalTo:old];
        break;
      }
    }
    item = item ?: [[NbMetalBlur alloc] init];
    item->blur = blur;
    [plan addObject:item];
  }
  for (NbMetalBlur *item in plan) {
    if (item.ready) {
      continue;
    }
    const NbBackdropBlur *b = &item->blur;
    const int32_t w = nb_blur_texels(b->w, b->halvings), h = nb_blur_texels(b->h, b->halvings);
    for (NbMetalBlur *old in spare) {
      if (old->blur.w == b->w && old->blur.h == b->h && old->blur.step == b->step) {
        item->result = old->result;
        item->row = old->row;
        for (int i = 0; i < 4; i++) item->half[i] = old->half[i];
        [spare removeObjectIdenticalTo:old];
        break;
      }
    }
    item->output = app.floating ? output : [output newTextureViewWithPixelFormat:MTLPixelFormatBGRA8Unorm];
    BOOL made = item->output != nil;
    if (item->result == nil) {
      item->result = nb_metal_blur_texture(app.device, w, h);
      item->row = nb_metal_blur_texture(app.device, w, h);
      made = made && item->row != nil;
      for (uint32_t i = 0; i < b->halvings; i++) {
        item->half[i] = nb_metal_blur_texture(app.device, nb_blur_texels(b->w, i + 1U),
                                              nb_blur_texels(b->h, i + 1U));
        made = made && item->half[i] != nil;
      }
    }
    if (!made) item->result = nil;
  }
  return plan;
}

static BOOL nb_metal_blur_pass(NbAppContext *app, id<MTLCommandBuffer> cb, id<MTLTexture> from,
                               id<MTLTexture> to, const NbBlurPass *pass) {
  MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
  rp.colorAttachments[0].texture = to;
  rp.colorAttachments[0].loadAction = MTLLoadActionDontCare;
  rp.colorAttachments[0].storeAction = MTLStoreActionStore;
  id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
  if (enc == nil) {
    return NO;
  }
  [enc setRenderPipelineState:app.blurPassPSO];
  [enc setFragmentTexture:from atIndex:0];
  [enc setFragmentBytes:pass length:sizeof(*pass) atIndex:0];
  [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
  [enc endEncoding];
  return YES;
}

// Blurs what the output holds by now. No encoder may be open on `cb`.
static BOOL nb_metal_draw_blur(NbAppContext *app, id<MTLCommandBuffer> cb, NbMetalBlur *item) {
  const NbBackdropBlur *b = &item->blur;
  id<MTLTexture> from = item->output;
  item->output = nil;
  NbBlurPass pass;
  memset(&pass, 0, sizeof(pass));
  pass.origin[0] = b->x;
  pass.origin[1] = b->y;
  pass.pad = app.floating;
  nb_blur_halving(b, 0U, &pass);
  for (uint32_t i = 0; i < b->halvings; i++) {
    if (!nb_metal_blur_pass(app, cb, from, item->half[i], &pass)) return NO;
    pass.pad = 0;
    from = item->half[i];
    pass.origin[0] = pass.origin[1] = 0;
    nb_blur_halving(b, i + 1U, &pass);
  }
  nb_blur_weights(b, &pass);
  pass.along[0] = 1;
  if (!nb_metal_blur_pass(app, cb, from, item->row, &pass)) return NO;
  pass.origin[0] = pass.origin[1] = 0;
  pass.along[0] = 0;
  pass.pad = 0;
  pass.along[1] = 1;
  return nb_metal_blur_pass(app, cb, item->row, item->result, &pass);
}

// The drawable is not persistent. Only a completed private backing can supply
// pixels outside the scissor, and only for this target and resource domain.
@interface NbDamageFrame : NSObject
@property(nonatomic, strong) id<MTLTexture> backing;
@property(nonatomic, strong) NSData *packet;
@property(nonatomic, strong) NSData *extensions;
@property(nonatomic, strong) NSMutableData *ink;
@property(nonatomic, strong) NSMutableData *revisions;
@property(nonatomic, assign) NbDamageView view;
@property(atomic, assign) BOOL ready;
@end
@implementation NbDamageFrame
@end

id<MTLRenderPipelineState> nb_metal_cover_pipeline(id<MTLDevice> device, BOOL alpha) {
  NSString *source = @R"(
#include <metal_stdlib>
using namespace metal;
vertex float4 nb_cover_vertex(uint id [[vertex_id]]) {
  return float4(id == 1 ? 3.0f : -1.0f, id == 2 ? 3.0f : -1.0f, 0.0f, 1.0f);
}

fragment float4 nb_clear_fragment(constant float4 &color [[buffer(0)]]) {
  return color;
}

// Blend in linear light. Core Animation expects premultiplication after sRGB encoding.
struct Region { float4 bounds, clip; uint surface; float tint, radius, pad; };
struct Material { Region slots[8]; uint clear, count; uint2 pad; };
fragment float4 nb_alpha_fragment(float4 p [[position]], texture2d<float, access::read> image [[texture(0)]],
                                  constant Material &m [[buffer(0)]]) {
  float4 c = image.read(uint2(p.xy));
  if (m.count && c.a < 1) {
    uint q = m.clear;
    float tint = 1;
    for (int i = int(m.count) - 1; i >= 0; --i) {
      constant Region &r = m.slots[i];
      if (!r.surface || any(p.xy < r.clip.xy) || any(p.xy >= r.clip.zw)) continue;
      float2 d = max(max(r.bounds.xy - p.xy, p.xy - r.bounds.zw) + r.radius, 0.f);
      if (dot(d,d) > r.radius * r.radius) continue;
      q = r.surface;
      tint = r.tint;
      break;
    }
    float3 rgb = float3(q & 255, (q >> 8) & 255, (q >> 16) & 255) / 255.f;
    float3 linear = select(pow((rgb + 0.055f) / 1.055f, float3(2.4f)), rgb / 12.92f, rgb <= 0.04045f);
    c += float4(linear, 1) * (tint * (1.f - c.a));
  }
  if (c.a == 0 || c.a == 1) return c;
  float3 x = saturate(c.rgb / c.a);
  float3 s = c.a * select(1.055f * pow(x, float3(1.f / 2.4f)) - 0.055f, 12.92f * x, x <= 0.0031308f);
  return float4(select(pow((s + 0.055f) / 1.055f, float3(2.4f)), s / 12.92f, s <= 0.04045f), c.a);
}

)";
  NSError *err = nil;
  id<MTLLibrary> lib = [device newLibraryWithSource:source options:nil error:&err];
  if (lib == nil) return nil;
  // Replacement, not source-over: transparent clears must erase the old pixels.
  MTLRenderPipelineDescriptor *clear = [[MTLRenderPipelineDescriptor alloc] init];
  clear.vertexFunction = [lib newFunctionWithName:@"nb_cover_vertex"];
  clear.fragmentFunction = [lib newFunctionWithName:alpha ? @"nb_alpha_fragment" : @"nb_clear_fragment"];
  clear.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm_sRGB;
  return [device newRenderPipelineStateWithDescriptor:clear error:&err];
}

@interface NbMetalDamage ()
@property(nonatomic, assign) BOOL attempted;
@property(nonatomic, strong) id<MTLRenderPipelineState> clearPSO;
@property(nonatomic, strong) NbDamageFrame *previous;
@end

@implementation NbMetalDamage
+ (instancetype)fromEnvironment {
#if TARGET_OS_OSX
  const char *value = getenv("NATIVEBIT_METAL_DAMAGE");
  if (value && strcmp(value, "1") == 0) return [self new];
#endif
  return nil;
}

- (void)dealloc {
  if (_totalPixels) {
    fprintf(stderr, "NB_METAL_DAMAGE full=%llu partial=%llu unchanged=%llu paintedPixels=%llu totalPixels=%llu\n",
            _full, _partial, _unchanged, _paintedPixels, _totalPixels);
  }
}
@end

static NbDamageFrame *nb_prepare_damage(
    NbMetalDamage *damage, id<MTLTexture> output, NbResourceDomain *domain,
    NbFrameHeader hdr, const uint8_t *base, const uint8_t *sidecar, NbSidecarHeader sc,
    NSDictionary<NSNumber *, NbPinnedSurfaceSlot *> *surfaces,
    const NbCmdSpan *spans, const NbGlyphInstance *glyphs, CGRect *region) {
  if (!nb_damage_bounded(hdr) || output.framebufferOnly) return nil;

  if (!damage.attempted) {
    damage.attempted = YES;
    damage.clearPSO = nb_metal_cover_pipeline(output.device, NO);
  }
  if (!damage.clearPSO) return nil;

  NbDamageFrame *old = damage.previous;
  NbDamageFrame *next = [NbDamageFrame new];
  next.packet = [NSData dataWithBytes:base length:hdr.total_bytes];
  next.ink = [NSMutableData dataWithLength:sizeof(NbDamageRect) * hdr.cmd_count];
  if (sc.entry_count || sc.flags)
    next.extensions = [NSData dataWithBytes:sidecar + sizeof(sc) length:sc.total_bytes - sizeof(sc)];
  if (sc.required_caps & NB_CAP_OFFSCREEN_SURFACE)
    next.revisions = [NSMutableData dataWithLength:sizeof(uint64_t) * hdr.cmd_count];
  const uint8_t *bytes = next.packet.bytes;
  const NbSidecarEntry *entries = next.extensions.bytes;
  NbDamageRect *ink = next.ink.mutableBytes;
  uint64_t *revisions = next.revisions.mutableBytes;
  const NbDamageView f = {
      hdr, {(uintptr_t)(__bridge void *)output.device, output.pixelFormat, domain.fontEpoch,
            domain.iconEpoch, domain.atlasEvictions},
      (const NbCmdWire *)(bytes + hdr.cmd_offset), (const NbQuad *)(bytes + hdr.quad_offset),
      entries, sc.entry_count, entries ? (const NbSidecarStop *)(entries + sc.entry_count) : NULL,
      ink, revisions, {(sc.flags ? (const uint8_t *)next.extensions.bytes + next.extensions.length - sc.flags * sizeof(NbVisual) : NULL), sc.flags}};
  if (!nb_damage_eligible(f)) return nil;
  next.view = f;
  for (NSNumber *key in surfaces) revisions[key.unsignedIntValue] = surfaces[key].revision;
  NbDamageRect view = {0, 0, (int)hdr.viewport_w_px, (int)hdr.viewport_h_px};
  for (uint32_t i = 0; i < hdr.cmd_count; i++) {
    if (f.cmd[i].tag != NB_CMD_DRAW_SHAPE) continue;
    for (int32_t j = 0; j < spans[i].glyph_count; j++) {
      NbGlyphInstance g = glyphs[spans[i].glyph_start + j];
      nb_damage_add(ink + i, nb_damage_bounds(view, g.x, g.y, g.w, g.h));
    }
  }
  // A completed direct draw can predict another broad change, but only a
  // completed backing can supply pixels outside the scissor.
  if (old) {
    if (!old.ready) return next;
    const NbDamageRect r = nb_damage_plan(old.view, f);
    if (nb_damage_area(r) == nb_damage_area(view)) return next;
    if (old.backing) {
      *region = CGRectMake(r.left, r.top, r.right - r.left, r.bottom - r.top);
      next.backing = old.backing;
      return next;
    }
  }
  MTLTextureDescriptor *desc = [MTLTextureDescriptor
      texture2DDescriptorWithPixelFormat:output.pixelFormat width:output.width
                                 height:output.height mipmapped:NO];
  desc.storageMode = MTLStorageModePrivate;
  desc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
  next.backing = [output.device newTextureWithDescriptor:desc];
  if (!next.backing) return nil;
  return next;
}

static BOOL nb_validate_packet_v1(const uint8_t *bytes, int32_t len, NbFrameHeader *out_hdr) {
  if (bytes == NULL || len < (int32_t)sizeof(NbFrameHeader)) {
    return NO;
  }
  memcpy(out_hdr, bytes, sizeof(NbFrameHeader));
  if (out_hdr->magic != NB_FRAME_MAGIC || out_hdr->version != NB_FRAME_VERSION) {
    return NO;
  }
  if ((out_hdr->flags & ~1U) != 0U) {
    return NO;
  }
  if (!isfinite(out_hdr->scale_factor) || out_hdr->scale_factor <= 0.0f) {
    return NO;
  }
  if (out_hdr->cmd_offset != (uint32_t)sizeof(NbFrameHeader)) {
    return NO;
  }
  if (out_hdr->aux_offset != 0U || out_hdr->aux_bytes != 0U) {
    return NO;
  }
  for (size_t i = 0; i < sizeof(out_hdr->reserved); i++) {
    if (out_hdr->reserved[i] != 0) {
      return NO;
    }
  }
  uint64_t cmd_bytes = (uint64_t)out_hdr->cmd_count * sizeof(NbCmdWire);
  uint64_t expected_quad_offset = ((uint64_t)sizeof(NbFrameHeader) + cmd_bytes + 15ULL) & ~15ULL;
  uint64_t quad_bytes = (uint64_t)out_hdr->quad_count * sizeof(NbQuad);
  uint64_t expected_total = expected_quad_offset + quad_bytes;
  if ((uint64_t)out_hdr->quad_offset != expected_quad_offset ||
      (uint64_t)out_hdr->total_bytes != expected_total ||
      expected_total != (uint64_t)(uint32_t)len) {
    return NO;
  }

  const uint8_t *cmd_base = bytes + out_hdr->cmd_offset;
  int32_t clip_depth = 0;
  for (uint32_t ci = 0; ci < out_hdr->cmd_count; ci++) {
    NbCmdWire cmd;
    memcpy(&cmd, cmd_base + (size_t)ci * sizeof(NbCmdWire), sizeof(NbCmdWire));
    if (cmd.tag == NB_CMD_PUSH_CLIP) {
      if (cmd.w5 != 0U || cmd.w6 != 0U || cmd.w7 != 0U || clip_depth >= NB_MAX_CLIP_DEPTH) {
        return NO;
      }
      clip_depth++;
    } else if (cmd.tag == NB_CMD_POP_CLIP) {
      if (cmd.w1 != 0U || cmd.w2 != 0U || cmd.w3 != 0U || cmd.w4 != 0U ||
          cmd.w5 != 0U || cmd.w6 != 0U || cmd.w7 != 0U || clip_depth <= 0) {
        return NO;
      }
      clip_depth--;
    } else if (cmd.tag == NB_CMD_DRAW_QUAD_RANGE) {
      if (cmd.w3 != 0U || cmd.w4 != 0U || cmd.w5 != 0U || cmd.w6 != 0U || cmd.w7 != 0U) {
        return NO;
      }
      uint64_t end_q = (uint64_t)cmd.w1 + (uint64_t)cmd.w2;
      if (end_q > (uint64_t)out_hdr->quad_count) {
        return NO;
      }
    } else if (cmd.tag == NB_CMD_DRAW_SHAPE) {
      float zoom = 1.0f;
      if (!nb_wire_shape_zoom(cmd.w7, &zoom)) {
        return NO;
      }
      float ox = 0.0f;
      float oy = 0.0f;
      memcpy(&ox, &cmd.w4, sizeof(float));
      memcpy(&oy, &cmd.w5, sizeof(float));
      if (!isfinite(ox) || !isfinite(oy)) {
        return NO;
      }
    } else {
      return NO;
    }
  }
  if (clip_depth != 0) {
    return NO;
  }

  const uint8_t *quad_base = bytes + out_hdr->quad_offset;
  for (uint32_t qi = 0; qi < out_hdr->quad_count; qi++) {
    uint32_t q_reserved = 0;
    memcpy(&q_reserved, quad_base + (size_t)qi * sizeof(NbQuad) + 60U, sizeof(uint32_t));
    if (q_reserved != 0U) {
      return NO;
    }
  }
  return YES;
}

// Unified pure preflight (Stages P1, P1.5, P2 — zero locks, zero allocations, zero drawables).
// Bijectively mirrors MoonBit engine::decode_sidecar_ext for all non-empty NBEX frames.
static int32_t nb_validate_ext_packet(
    const uint8_t *base_bytes,
    int32_t base_len,
    const uint8_t *sidecar_bytes,
    int32_t sidecar_len,
    uint32_t host_supported_caps,
    NbFrameHeader *out_base_hdr,
    NbSidecarHeader *out_sc_hdr,
    BOOL *out_has_sidecar) {
  *out_has_sidecar = NO;
  memset(out_sc_hdr, 0, sizeof(NbSidecarHeader));

  // Stage P1a: Legacy base v1 structural validation
  if (!nb_validate_packet_v1(base_bytes, base_len, out_base_hdr)) {
    return NB_SUBMIT_RETRY;
  }
  if (sidecar_len == 0) {
    return NB_SUBMIT_ACCEPTED;
  }

  // Stage P1b: Sidecar header magic, version, flags/reserved, overflow-free size, frame_id, caps
  // (runs BEFORE Stage P1.5 per frozen spec §2.3 so unsupported NBEX version/caps classify as
  // NB_SUBMIT_UNSUPPORTED_FEATURE before strict viewport/quad checks).
  if (sidecar_bytes == NULL || sidecar_len < (int32_t)sizeof(NbSidecarHeader)) {
    return NB_SUBMIT_RETRY;
  }
  NbSidecarHeader sh;
  memcpy(&sh, sidecar_bytes, sizeof(NbSidecarHeader));
  if (sh.magic != NB_SIDECAR_MAGIC) {
    return NB_SUBMIT_RETRY;
  }
  if (sh.version != NB_SIDECAR_VERSION) {
    return NB_SUBMIT_UNSUPPORTED_FEATURE;
  }
  if ((sh.flags != 0) != ((sh.required_caps & NB_CAP_VISUAL) != 0) ||
      !nb_sidecar_table_allowed(&sh)) {
    return NB_SUBMIT_RETRY;
  }
  uint64_t expected_total = nb_sidecar_expected_bytes(&sh);
  if (sh.entry_count > out_base_hdr->cmd_count ||
      (uint64_t)sh.total_bytes != expected_total ||
      expected_total != (uint64_t)(uint32_t)sidecar_len) {
    return NB_SUBMIT_RETRY;
  }
  if (sh.frame_id != out_base_hdr->frame_id) {
    return NB_SUBMIT_RETRY;
  }
  if ((sh.required_caps & ~host_supported_caps) != 0U) {
    return NB_SUBMIT_UNSUPPORTED_FEATURE;
  }

  // Stage P1.5: Strict non-empty NBEX base-packet alignment with MoonBit decode_packet
  if (out_base_hdr->viewport_w_px > (uint32_t)INT32_MAX ||
      out_base_hdr->viewport_h_px > (uint32_t)INT32_MAX) {
    return NB_SUBMIT_RETRY;
  }
  const uint8_t *quad_base = base_bytes + out_base_hdr->quad_offset;
  static const size_t kQuadFloatOffsets[12] = {
      0, 4, 8, 12, 16, 20, 24, 28, 40, 44, 52, 56};
  for (uint32_t qi = 0; qi < out_base_hdr->quad_count; qi++) {
    const uint8_t *qp = quad_base + (size_t)qi * sizeof(NbQuad);
    for (size_t fi = 0; fi < 12; fi++) {
      float fv = 0.0f;
      memcpy(&fv, qp + kQuadFloatOffsets[fi], sizeof(float));
      if (!isfinite(fv)) {
        return NB_SUBMIT_RETRY;
      }
    }
  }
  const uint8_t *cmd_base = base_bytes + out_base_hdr->cmd_offset;
  uint64_t expected_next_quad = 0ULL;
  for (uint32_t ci = 0; ci < out_base_hdr->cmd_count; ci++) {
    NbCmdWire cmd;
    memcpy(&cmd, cmd_base + (size_t)ci * sizeof(NbCmdWire), sizeof(NbCmdWire));
    if (cmd.tag == NB_CMD_DRAW_QUAD_RANGE) {
      uint64_t first = (uint64_t)cmd.w1;
      uint64_t count = (uint64_t)cmd.w2;
      if (count == 0ULL || first != expected_next_quad ||
          first + count > (uint64_t)out_base_hdr->quad_count) {
        return NB_SUBMIT_RETRY;
      }
      expected_next_quad = first + count;
    }
  }
  if (expected_next_quad != (uint64_t)out_base_hdr->quad_count) {
    return NB_SUBMIT_RETRY;
  }

  // Stage P2: Synchronized base-cmd + sidecar-entry scan
  const uint8_t *entry_base = sidecar_bytes + sizeof(NbSidecarHeader);
  uint8_t clip_kinds[NB_MAX_CLIP_DEPTH]; // of the entry on each, 0 without one
  int32_t clip_depth = 0;
  int32_t rounded_depth = 0;
  int32_t turn_depth = 0, grouped = 0, groups = 0;
  if (!nb_validate_effects(nb_effects(sidecar_bytes, sh), cmd_base, out_base_hdr->cmd_count,entry_base,sh.entry_count)) return NB_SUBMIT_RETRY;
  uint32_t seen_caps = sh.flags ? NB_CAP_VISUAL : 0U;
  uint32_t prev_ordinal = 0U;
  uint32_t next_stop = 0U;
  uint32_t frame_strokes = 0U;
  NbBlurBudget blur_budget = {0};
  uint32_t ci = 0U;

  for (uint32_t ei = 0; ei < sh.entry_count; ei++) {
    NbSidecarEntry ent;
    memcpy(&ent, entry_base + (size_t)ei * sizeof(NbSidecarEntry), sizeof(NbSidecarEntry));
    if (ent.cmd_ordinal >= out_base_hdr->cmd_count ||
        (ei > 0 && ent.cmd_ordinal <= prev_ordinal)) {
      return NB_SUBMIT_RETRY;
    }
    while (ci < ent.cmd_ordinal) {
      NbCmdWire cmd;
      memcpy(&cmd, cmd_base + (size_t)ci * sizeof(NbCmdWire), sizeof(NbCmdWire));
      if (cmd.tag == NB_CMD_PUSH_CLIP) {
        clip_kinds[clip_depth++] = 0U;
      } else if (cmd.tag == NB_CMD_POP_CLIP) {
        --clip_depth;
        rounded_depth -= clip_kinds[clip_depth] == NB_EXT_ROUNDED_CLIP;
        grouped -= clip_kinds[clip_depth] == NB_EXT_GROUP;
        turn_depth -= clip_kinds[clip_depth] == NB_EXT_TURN;
      }
      ci++;
    }

    NbCmdWire target;
    memcpy(&target, cmd_base + (size_t)ent.cmd_ordinal * sizeof(NbCmdWire), sizeof(NbCmdWire));

    if (ent.kind == NB_EXT_ROUNDED_CLIP) {
      seen_caps |= NB_CAP_ROUNDED_CLIP;
      if (target.tag != NB_CMD_PUSH_CLIP) {
        return NB_SUBMIT_RETRY;
      }
      if (ent.p[8] != 0U || ent.p[9] != 0U) {
        return NB_SUBMIT_RETRY;
      }
      float vals[8];
      for (int k = 0; k < 8; k++) {
        memcpy(&vals[k], &ent.p[k], sizeof(float));
        if (!isfinite(vals[k])) {
          return NB_SUBMIT_RETRY;
        }
      }
      if (!(vals[2] > 0.0f && vals[3] > 0.0f)) {
        return NB_SUBMIT_RETRY;
      }
      if (vals[4] < 0.0f || vals[5] < 0.0f || vals[6] < 0.0f || vals[7] < 0.0f ||
          !(vals[4] > 0.0f || vals[5] > 0.0f || vals[6] > 0.0f || vals[7] > 0.0f)) {
        return NB_SUBMIT_RETRY;
      }
      if (rounded_depth >= NB_MAX_ROUNDED_CLIP_DEPTH) {
        return NB_SUBMIT_UNSUPPORTED_FEATURE;
      }
      clip_kinds[clip_depth++] = NB_EXT_ROUNDED_CLIP;
      rounded_depth++;
      ci = ent.cmd_ordinal + 1U;
    } else if (ent.kind == NB_EXT_ICON_QUAD) {
      seen_caps |= NB_CAP_R8_ICON_ATLAS;
      if (target.tag != NB_CMD_DRAW_QUAD_RANGE || target.w2 != 1U) {
        return NB_SUBMIT_RETRY;
      }
      NbQuad iq;
      memcpy(&iq, quad_base + (size_t)target.w1 * sizeof(NbQuad), sizeof(NbQuad));
      if (!(iq.w > 0.0f && iq.h > 0.0f)) {
        return NB_SUBMIT_RETRY;
      }
      if (ent.p[0] == 0U || (ent.p[2] >> 16) != 0U) {
        return NB_SUBMIT_RETRY;
      }
      for (int k = 3; k < 10; k++) {
        if (ent.p[k] != 0U) {
          return NB_SUBMIT_RETRY;
        }
      }
      ci = ent.cmd_ordinal + 1U;
    } else if (ent.kind == NB_EXT_SURFACE_QUAD) {
      seen_caps |= NB_CAP_OFFSCREEN_SURFACE;
      if (target.tag != NB_CMD_DRAW_QUAD_RANGE || target.w2 != 1U) {
        return NB_SUBMIT_RETRY;
      }
      NbQuad sq;
      memcpy(&sq, quad_base + (size_t)target.w1 * sizeof(NbQuad), sizeof(NbQuad));
      if (!(sq.w > 0.0f && sq.h > 0.0f)) {
        return NB_SUBMIT_RETRY;
      }
      if (ent.p[0] == 0U || ent.p[1] == 0U || (ent.p[2] >> 16) != 0U ||
          (ent.p[3] & ~(0x100U | NB_SURFACE_NEAREST)) > NB_SURFACE_FIT_TILE) {
        return NB_SUBMIT_RETRY;
      }
      if ((ent.p[3] & 0xFFU) == NB_SURFACE_FIT_TILE) {
        seen_caps |= NB_CAP_SURFACE_TILE;
      }
      if (!nb_wire_matrix(ent.p, &seen_caps)) return NB_SUBMIT_RETRY;
      ci = ent.cmd_ordinal + 1U;
    } else if (ent.kind == NB_EXT_FILL_QUAD) {
      seen_caps |= NB_CAP_BOX_FILL;
      NbBoxFill fill;
      if (!nb_read_box_fill(sidecar_bytes, &sh, &ent, target.tag, next_stop, &fill)) {
        return NB_SUBMIT_UNSUPPORTED_FEATURE;
      }
      if (target.tag == NB_CMD_DRAW_QUAD_RANGE) {
        NbQuad fq = {0};
        if (target.w2 == 1U) {
          memcpy(&fq, quad_base + (size_t)target.w1 * sizeof(NbQuad), sizeof(NbQuad));
        }
        if (!(fq.w > 0.0f && fq.h > 0.0f)) {
          return NB_SUBMIT_UNSUPPORTED_FEATURE;
        }
      }
      if (target.tag == NB_CMD_DRAW_SHAPE || fill.on_border != 0U) {
        seen_caps |= NB_CAP_INK_FILL;
      }
      next_stop += fill.count;
      ci = ent.cmd_ordinal + 1U;
    } else if (ent.kind == NB_EXT_STROKES) {
      seen_caps |= NB_CAP_STROKES;
      if (target.tag != NB_CMD_DRAW_QUAD_RANGE || target.w2 != 1U) {
        return NB_SUBMIT_UNSUPPORTED_FEATURE;
      }
      NbQuad box;
      memcpy(&box, quad_base + (size_t)target.w1 * sizeof(NbQuad), sizeof(NbQuad));
      uint32_t slots = nb_check_strokes(sidecar_bytes, &sh, &ent, next_stop, &frame_strokes);
      if (!(box.w > 0.0f && box.h > 0.0f) || slots == 0U) {
        return NB_SUBMIT_UNSUPPORTED_FEATURE;
      }
      next_stop += slots;
      ci = ent.cmd_ordinal + 1U;
    } else if (ent.kind == NB_EXT_BACKDROP_BLUR) {
      seen_caps |= NB_CAP_BACKDROP_BLUR;
      NbQuad bq = {0};
      if (target.tag == NB_CMD_DRAW_QUAD_RANGE && target.w2 == 1U) {
        memcpy(&bq, quad_base + (size_t)target.w1 * sizeof(NbQuad), sizeof(NbQuad));
      }
      if (!(bq.w > 0.0f && bq.h > 0.0f) || grouped || turn_depth != 0 ||
          !nb_check_backdrop_blur(&ent, out_base_hdr, &blur_budget)) {
        return NB_SUBMIT_UNSUPPORTED_FEATURE;
      }
      ci = ent.cmd_ordinal + 1U;
    } else if (ent.kind == NB_EXT_SHADOW) {
      seen_caps |= NB_CAP_SHADOW;
      NbQuad q = {0};
      if (target.tag == NB_CMD_DRAW_QUAD_RANGE && target.w2 == 1U)
        memcpy(&q, quad_base + (size_t)target.w1 * sizeof(q), sizeof(q));
      if (!nb_wire_shadow(ent.p, &q)) return NB_SUBMIT_UNSUPPORTED_FEATURE;
      ci = ent.cmd_ordinal + 1U;
    } else if (ent.kind == NB_EXT_GROUP) {
      seen_caps |= NB_CAP_GROUP;
      if (target.tag != NB_CMD_PUSH_CLIP || grouped>=2 || turn_depth || ++groups > 64 ||
          !nb_wire_group(ent.p)) return NB_SUBMIT_UNSUPPORTED_FEATURE;
      clip_kinds[clip_depth++] = NB_EXT_GROUP;
      grouped++;
      ci = ent.cmd_ordinal + 1U;
    } else if (ent.kind == NB_EXT_TURN) {
      seen_caps |= NB_CAP_TURN;
      NbTurnWire turn;
      if (target.tag != NB_CMD_PUSH_CLIP || turn_depth >= NB_MAX_TURN_DEPTH ||
          !nb_wire_turn(ent.p, &turn)) {
        return NB_SUBMIT_UNSUPPORTED_FEATURE;
      }
      clip_kinds[clip_depth++] = NB_EXT_TURN;
      turn_depth++;
      ci = ent.cmd_ordinal + 1U;
    } else {
      return NB_SUBMIT_UNSUPPORTED_FEATURE;
    }
    prev_ordinal = ent.cmd_ordinal;
  }

  if (next_stop != sh.stop_count) {
    return NB_SUBMIT_UNSUPPORTED_FEATURE;
  }
  if (seen_caps != sh.required_caps) {
    return NB_SUBMIT_RETRY;
  }
  BOOL uses_icons = (sh.required_caps & NB_CAP_R8_ICON_ATLAS) != 0U;
  if ((!uses_icons && sh.icon_epoch != 0U) || (uses_icons && sh.icon_epoch == 0U)) {
    return NB_SUBMIT_RETRY;
  }

  *out_sc_hdr = sh;
  *out_has_sidecar = YES;
  return NB_SUBMIT_ACCEPTED;
}

int64_t nb_host_offscreen_create(int64_t app_handle, int32_t width_px, int32_t height_px) {
  if (app_handle == 0 || width_px <= 0 || height_px <= 0) {
    return 0;
  }
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(app_handle);
    if (domain == nil || domain.app == nil) {
      return 0;
    }
    NbAppContext *app = domain.app;
    if (app.device == nil || app.commandQueue == nil) {
      return 0;
    }
    os_unfair_lock_lock(&app->_lock);
    BOOL ok = [app ensurePipelinesReady];
    os_unfair_lock_unlock(&app->_lock);
    if (!ok) {
      return 0;
    }

    MTLTextureDescriptor *tdesc = [MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB
                                     width:(NSUInteger)width_px
                                    height:(NSUInteger)height_px
                                 mipmapped:NO];
    tdesc.storageMode = MTLStorageModePrivate;
    tdesc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    id<MTLTexture> tex = [app.device newTextureWithDescriptor:tdesc];
    if (tex == nil) {
      return 0;
    }

    NSUInteger rb_len = (NSUInteger)width_px * (NSUInteger)height_px * 4U;
    id<MTLBuffer> rb = [app.device newBufferWithLength:rb_len options:MTLResourceStorageModeShared];
    if (rb == nil) {
      return 0;
    }

    NbOffscreenTarget *target = [[NbOffscreenTarget alloc] init];
    target.app = app;
    target.domain = domain;
    target.colorTexture = tex;
    target.damage = [NbMetalDamage fromEnvironment];
    target.blurs = [[NbMetalBlurs alloc] init];
    target.readbackBuffer = rb;
    target.widthPx = width_px;
    target.heightPx = height_px;
    return (int64_t)(uintptr_t)CFBridgingRetain(target);
  }
}

uint64_t nb_test_group_allocations(int64_t handle) {
  NbOffscreenTarget *target = (__bridge NbOffscreenTarget *)(void *)(uintptr_t)handle;
  return target.blurs.groupAllocations;
}

void nb_host_offscreen_destroy(int64_t target_handle) {
  if (target_handle == 0) {
    return;
  }
  @autoreleasepool {
    CFTypeRef ref = (CFTypeRef)(uintptr_t)target_handle;
    CFRelease(ref);
  }
}

static id<MTLTexture> nb_resolve_atlas_texture(
    NbResourceDomain *domain,
    NSArray<NbAtlasPage *> *transientMonoPages,
    NSArray<NbAtlasPage *> *transientColorPages,
    BOOL is_color,
    int32_t page_index) {
  int32_t max_pages = domain.atlasMaxPages;
  if (page_index < 0) {
    return nil;
  }
  if (page_index < max_pages) {
    NSMutableArray<NbAtlasPage *> *pages = is_color ? domain.colorPages : domain.monoPages;
    if (page_index < (int32_t)pages.count) {
      return pages[(NSUInteger)page_index].texture;
    }
    return nil;
  }
  int32_t tidx = page_index - max_pages;
  NSArray<NbAtlasPage *> *tpages = is_color ? transientColorPages : transientMonoPages;
  if (tidx >= 0 && tidx < (int32_t)tpages.count) {
    return tpages[(NSUInteger)tidx].texture;
  }
  return nil;
}

// ============================================================================
// Phase 4 P4.2: lock-free background GPU submission gate
// ============================================================================

BOOL nb_apple_gpu_submit_begin(NbGpuSubmitGate *gate) {
  if (gate == nil) {
    return NO;
  }
  // Increment-then-check: a concurrent set_allowed(0) either observes this reservation in
  // _inFlight or we observe the cleared flag and back out. Never blocks.
  atomic_fetch_add_explicit(&gate->_inFlight, 1, memory_order_seq_cst);
  if (!atomic_load_explicit(&gate->_allowed, memory_order_seq_cst)) {
    atomic_fetch_sub_explicit(&gate->_inFlight, 1, memory_order_seq_cst);
    return NO;
  }
  return YES;
}

void nb_apple_gpu_submit_end(NbGpuSubmitGate *gate) {
  if (gate == nil) {
    return;
  }
  atomic_fetch_sub_explicit(&gate->_inFlight, 1, memory_order_seq_cst);
}

void nb_apple_app_set_gpu_submission_allowed(int64_t app_handle, int32_t allowed) {
  if (app_handle == 0) {
    return;
  }
  NbGpuSubmitGate *gate = ((__bridge NbAppContext *)(void *)(uintptr_t)app_handle).gpuGate;
  atomic_store_explicit(&gate->_allowed, allowed != 0, memory_order_seq_cst);
}

int32_t nb_apple_app_gpu_submission_allowed(int64_t app_handle) {
  if (app_handle == 0) {
    return 0;
  }
  NbGpuSubmitGate *gate = ((__bridge NbAppContext *)(void *)(uintptr_t)app_handle).gpuGate;
  return atomic_load_explicit(&gate->_allowed, memory_order_seq_cst) ? 1 : 0;
}

int32_t nb_apple_app_in_flight_cb_count(int64_t app_handle) {
  if (app_handle == 0) {
    return 0;
  }
  NbGpuSubmitGate *gate = ((__bridge NbAppContext *)(void *)(uintptr_t)app_handle).gpuGate;
  return atomic_load_explicit(&gate->_inFlight, memory_order_seq_cst);
}

int32_t nb_metal_precheck_window_packet_ext(
    const uint8_t *base_bytes,
    int32_t base_len,
    const uint8_t *sidecar_bytes,
    int32_t sidecar_len,
    uint32_t host_caps,
    int32_t expected_w_px,
    int32_t expected_h_px,
    float expected_scale) {
  NbFrameHeader hdr;
  NbSidecarHeader sc_hdr;
  BOOL has_sc = NO;
  int32_t val = nb_validate_ext_packet(
      base_bytes, base_len, sidecar_bytes, sidecar_len, host_caps, &hdr, &sc_hdr, &has_sc);
  if (val != NB_SUBMIT_ACCEPTED) {
    return val;
  }
  if (expected_w_px > 0 && expected_h_px > 0 &&
      (hdr.viewport_w_px != (uint32_t)expected_w_px ||
       hdr.viewport_h_px != (uint32_t)expected_h_px)) {
    return NB_SUBMIT_NEED_FULL;
  }
  if (expected_scale > 0.0f && fabsf(hdr.scale_factor - expected_scale) > 1e-4f) {
    return NB_SUBMIT_NEED_FULL;
  }
  if ((hdr.flags & 1U) == 0U) {
    return NB_SUBMIT_NEED_FULL;
  }
  return NB_SUBMIT_ACCEPTED;
}

// The color at UTF-16 offset `at`, with the range around it that shares it. `own` tells a range
// with a color of its own from the gap between two.
static NbHostColorRange nb_color_range_at(
    NbHostShapedParagraph *para, int32_t at, uint32_t fallback, BOOL *own) {
  int32_t lo = 0;
  int32_t hi = para.colorCount;
  while (lo < hi) {
    int32_t mid = lo + (hi - lo) / 2;
    if (para.colors[mid].end <= at) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  *own = lo < para.colorCount && para.colors[lo].start <= at;
  if (*own) {
    return para.colors[lo];
  }
  return (NbHostColorRange){
      lo > 0 ? para.colors[lo - 1].end : 0,
      lo < para.colorCount ? para.colors[lo].start : INT32_MAX,
      fallback,
  };
}

static void nb_metal_bind_clips(id<MTLRenderCommandEncoder> enc, const NbClipUniform *clips) {
  [enc setFragmentBytes:clips length:offsetof(NbClipUniform, turn) atIndex:2];
  if (clips->turns > 0U) {
    [enc setFragmentBytes:clips->turn length:clips->turns * sizeof(clips->turn[0]) atIndex:4];
    [enc setVertexBytes:&clips->turn[clips->turns - 1U] length:sizeof(clips->turn[0]) atIndex:2];
  }
}

static void nb_metal_use(id<MTLRenderCommandEncoder> enc, NbAppContext *app,
                         const NbClipUniform *clips, id<MTLRenderPipelineState> pipeline) {
  [enc setRenderPipelineState:clips->turns > 0U ? [app.turnedPSOs objectForKey:pipeline] : pipeline];
}

// Inner body: must only be called while holding one GPU gate reservation. Sets *out_committed = YES
// exactly when it committed a CB whose completion handler releases that reservation.
static int32_t nb_metal_submit_ext_to_texture_gated(
    NbAppContext *app,
    NbResourceDomain *domain,
    id<MTLTexture> colorTexture,
    id<CAMetalDrawable> drawable,
    int32_t width_px,
    int32_t height_px,
    float expected_scale,
    BOOL present_with_transaction,
    const uint8_t *base_bytes,
    int32_t base_len,
    const uint8_t *sidecar_bytes,
    int32_t sidecar_len,
    NbOffscreenTarget *offscreen_target,
    NbPresentTracker *present_tracker,
    BOOL *out_committed) {
  *out_committed = NO;
  if (app == nil || domain == nil || app.device == nil || app.commandQueue == nil ||
      colorTexture == nil || width_px <= 0 || height_px <= 0) {
    return NB_SUBMIT_RETRY;
  }

  os_unfair_lock_lock(&app->_lock);
  BOOL wide = colorTexture.pixelFormat == MTLPixelFormatRGBA16Float;
  NbAppContext *pipes = wide ? app.widePipelines : app;
  BOOL pipes_ok = wide ? pipes.corePipelinesReady : [app ensurePipelinesReady];
  uint32_t host_caps = pipes_ok ? app.supportedCaps : NB_CAP_NONE;
  os_unfair_lock_unlock(&app->_lock);

  NbFrameHeader hdr;
  NbSidecarHeader sc_hdr;
  BOOL has_sidecar = NO;
  int32_t pre = nb_validate_ext_packet(
      base_bytes, base_len, sidecar_bytes, sidecar_len, host_caps, &hdr, &sc_hdr, &has_sidecar);
  if (pre != NB_SUBMIT_ACCEPTED) {
    return pre;
  }
  if (hdr.viewport_w_px != (uint32_t)width_px ||
      hdr.viewport_h_px != (uint32_t)height_px) {
    return NB_SUBMIT_NEED_FULL;
  }
  if (expected_scale > 0.0f && fabsf(hdr.scale_factor - expected_scale) > 1e-4f) {
    return NB_SUBMIT_NEED_FULL;
  }
  if (drawable != nil && (hdr.flags & 1U) == 0U) {
    return NB_SUBMIT_NEED_FULL;
  }
  if (!pipes_ok) {
    return NB_SUBMIT_RETRY;
  }

  float scale = hdr.scale_factor;
  const uint8_t *cmd_base = base_bytes + hdr.cmd_offset;
  const uint8_t *quad_base = base_bytes + hdr.quad_offset;
  const uint8_t *entry_base = has_sidecar ? (sidecar_bytes + sizeof(NbSidecarHeader)) : NULL;

  os_unfair_lock_lock(&domain->_lock);

  // Stage P4: Resource preflight BEFORE acquiring upload slot or mutating atlas state.
  // Rejecting here guarantees zero upload slot contention, zero page pins, zero evictions.
  for (uint32_t ci = 0; ci < hdr.cmd_count; ci++) {
    NbCmdWire cmd;
    memcpy(&cmd, cmd_base + (size_t)ci * sizeof(NbCmdWire), sizeof(NbCmdWire));
    if (cmd.tag != NB_CMD_DRAW_SHAPE) {
      continue;
    }
    uint32_t shape_id = cmd.w1;
    uint32_t line_start = cmd.w2;
    uint32_t line_count = cmd.w3;
    NbHostShapedParagraph *para = domain.shapeTable[@(shape_id)];
    if (para == nil || para.fontEpoch != domain.fontEpoch) {
      os_unfair_lock_unlock(&domain->_lock);
      return NB_SUBMIT_NEED_RESHAPE;
    }
    if (para.lineCount < 0 ||
        line_start > (uint32_t)para.lineCount ||
        line_count > (uint32_t)para.lineCount - line_start) {
      os_unfair_lock_unlock(&domain->_lock);
      return NB_SUBMIT_RETRY;
    }
  }
  if (has_sidecar && (sc_hdr.required_caps & NB_CAP_R8_ICON_ATLAS) != 0U) {
    if (sc_hdr.icon_epoch != domain.iconEpoch) {
      os_unfair_lock_unlock(&domain->_lock);
      return NB_SUBMIT_NEED_ICON_REFRESH;
    }
    for (uint32_t ei = 0; ei < sc_hdr.entry_count; ei++) {
      NbSidecarEntry ent;
      memcpy(&ent, entry_base + (size_t)ei * sizeof(NbSidecarEntry), sizeof(NbSidecarEntry));
      if (ent.kind == NB_EXT_ICON_QUAD) {
        NbHostIconEntry *icon = domain.iconTable[@(ent.p[0])];
        if (icon == nil || icon.iconEpoch != domain.iconEpoch) {
          os_unfair_lock_unlock(&domain->_lock);
          return NB_SUBMIT_NEED_ICON_REFRESH;
        }
      }
    }
  }

  NbUploadSlot *slot = nil;
  for (NbUploadSlot *candidate in domain.uploadRing) {
    if (!candidate.inUse) {
      slot = candidate;
      slot.inUse = YES;
      break;
    }
  }
  if (slot == nil) {
    os_unfair_lock_unlock(&domain->_lock);
    return NB_SUBMIT_RETRY;
  }

  NSMutableSet<NbAtlasPage *> *pinnedPages = [NSMutableSet set];
  NSMutableArray<NbPinnedSurfaceSlot *> *pinnedSurfaces = [NSMutableArray array];
  NSMutableDictionary<NSNumber *, NbPinnedSurfaceSlot *> *surfaceDraws =
      [NSMutableDictionary dictionary];
  NSMutableDictionary<NSString *, NSNumber *> *stagedTokens = [NSMutableDictionary dictionary];
  NSMutableDictionary<NSString *, NSValue *> *evictedGlyphs = [NSMutableDictionary dictionary];
  NSMutableArray<NbAtlasPage *> *transientMonoPages = [NSMutableArray array];
  NSMutableArray<NbAtlasPage *> *transientColorPages = [NSMutableArray array];
  NSMutableDictionary<NSString *, NSValue *> *transientGlyphCache = [NSMutableDictionary dictionary];
  NSMutableData *stagingData = [NSMutableData data];
  NbPendingBlit *pendingBlits = NULL;
  int32_t pendingBlitCount = 0;
  int32_t pendingBlitCap = 0;

  BOOL hasAtlasSnapshot = NO;
  NSUInteger savedMonoCount = 0;
  NSUInteger savedColorCount = 0;
  uint64_t savedUseSeq = 0;
  uint32_t savedEvictions = 0;
  NbAtlasPageState *savedMonoStates = NULL;
  NbAtlasPageState *savedColorStates = NULL;

  uint32_t room = 4U << 20;
  NSUInteger tiles = 0;
  NSMutableDictionary *inkCache = nil;
  NbGlyphInstance *glyphs = NULL;
  int32_t glyphCount = 0;
  int32_t glyphCap = 0;

  NbCmdSpan *cmdSpans = NULL;
  id<MTLCommandBuffer> submittedCB = nil;
  NbCommandTiming *submittedTiming = nil;
  int32_t abort_result = NB_SUBMIT_ACCEPTED;
  BOOL submitted = NO;

  do {
    if (hdr.cmd_count > 0) {
      cmdSpans = (NbCmdSpan *)calloc(hdr.cmd_count, sizeof(NbCmdSpan));
      if (cmdSpans == NULL) {
        abort_result = NB_SUBMIT_RETRY;
        break;
      }
    }

    savedMonoCount = domain.monoPages.count;
    savedColorCount = domain.colorPages.count;
    savedUseSeq = domain.useSeq;
    savedEvictions = domain.atlasEvictions;
    if (savedMonoCount > 0) {
      savedMonoStates = (NbAtlasPageState *)malloc(savedMonoCount * sizeof(NbAtlasPageState));
      if (savedMonoStates == NULL) {
        abort_result = NB_SUBMIT_RETRY;
        break;
      }
      for (NSUInteger pi = 0; pi < savedMonoCount; pi++) {
        NbAtlasPage *p = domain.monoPages[pi];
        savedMonoStates[pi] = (NbAtlasPageState){
            p.cursorX, p.cursorY, p.shelfH, p.lastUsedSeq};
      }
    }
    if (savedColorCount > 0) {
      savedColorStates = (NbAtlasPageState *)malloc(savedColorCount * sizeof(NbAtlasPageState));
      if (savedColorStates == NULL) {
        abort_result = NB_SUBMIT_RETRY;
        break;
      }
      for (NSUInteger pi = 0; pi < savedColorCount; pi++) {
        NbAtlasPage *p = domain.colorPages[pi];
        savedColorStates[pi] = (NbAtlasPageState){
            p.cursorX, p.cursorY, p.shelfH, p.lastUsedSeq};
      }
    }
    hasAtlasSnapshot = YES;

    float inv = 1.0f / (float)domain.atlasDim;

    // Phase A1a: expand DrawShape lines into glyphs, rasterize & pin atlas pages
    uint32_t text_entries =
        has_sidecar && (sc_hdr.required_caps & NB_CAP_INK_FILL) != 0U ? sc_hdr.entry_count : 0U;
    uint32_t text_entry = 0U;
    for (uint32_t ci = 0; ci < hdr.cmd_count; ci++) {
      NbCmdWire cmd;
      memcpy(&cmd, cmd_base + (size_t)ci * sizeof(NbCmdWire), sizeof(NbCmdWire));
      if (cmd.tag != NB_CMD_DRAW_SHAPE) {
        continue;
      }
      NbSidecarEntry fill_ent = {.cmd_ordinal = UINT32_MAX};
      for (; text_entry < text_entries; text_entry++) {
        memcpy(&fill_ent, entry_base + (size_t)text_entry * sizeof(fill_ent), sizeof(fill_ent));
        if (fill_ent.cmd_ordinal >= ci) {
          break;
        }
      }
      // Only a fill can name a DrawShape.
      BOOL filled = text_entry < text_entries && fill_ent.cmd_ordinal == ci;
      uint32_t shape_id = cmd.w1;
      uint32_t line_start = cmd.w2;
      uint32_t line_count = cmd.w3;
      float origin_x_px = 0.0f;
      float origin_y_px = 0.0f;
      memcpy(&origin_x_px, &cmd.w4, sizeof(float));
      memcpy(&origin_y_px, &cmd.w5, sizeof(float));
      uint32_t color_rgba = cmd.w6;
      uint16_t op_u16 = (uint16_t)(cmd.w7 & 0xFFFFU);
      float node_opacity = (float)op_u16 / 65535.0f;
      float zoom = 1.0f;
      (void)nb_wire_shape_zoom(cmd.w7, &zoom);
      const float text_scale = scale * zoom;

      NbHostShapedParagraph *para = domain.shapeTable[@(shape_id)];
      if (para == nil || para.fontEpoch != domain.fontEpoch) {
        abort_result = NB_SUBMIT_NEED_RESHAPE;
        break;
      }

      NbEffects fx = nb_effects_at(nb_effects(sidecar_bytes, sc_hdr), ci);
      NSMutableData *ink = fx.n ? [NSMutableData data] : nil;
      int32_t span_start = glyphCount;
      uint32_t end_line = line_start + line_count;
      for (uint32_t li = line_start; li < end_line; li++) {
        const NbHostShapedLine *ln = &para.lines[li];
        if (ln->ct_line == NULL) {
          continue;
        }
        float baseline_y_px = roundf(origin_y_px + ln->baseline_y_pt * text_scale);
        CFArrayRef runs = CTLineGetGlyphRuns(ln->ct_line);
        CFIndex run_count = CFArrayGetCount(runs);
        for (CFIndex ri = 0; ri < run_count; ri++) {
          CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, ri);
          CFIndex rc = CTRunGetGlyphCount(run);
          if (rc <= 0) {
            continue;
          }
          CFDictionaryRef attrs = CTRunGetAttributes(run);
          CTFontRef run_font = (CTFontRef)CFDictionaryGetValue(attrs, kCTFontAttributeName);
          if (run_font == NULL ||
              CFDictionaryContainsKey(attrs, (__bridge CFStringRef)nb_box_attribute)) {
            continue;
          }
          CGGlyph *rg = (CGGlyph *)malloc((size_t)rc * sizeof(CGGlyph));
          CGPoint *rp = (CGPoint *)malloc((size_t)rc * sizeof(CGPoint));
          BOOL colored = para.colorCount > 0 || fx.n;
          CFIndex *rs = colored ? (CFIndex *)malloc((size_t)rc * sizeof(CFIndex)) : NULL;
          if (rg == NULL || rp == NULL || (colored && rs == NULL)) {
            free(rg);
            free(rp);
            free(rs);
            abort_result = NB_SUBMIT_RETRY;
            break;
          }
          CTRunGetGlyphs(run, CFRangeMake(0, rc), rg);
          CTRunGetPositions(run, CFRangeMake(0, rc), rp);
          if (colored) {
            CTRunGetStringIndices(run, CFRangeMake(0, rc), rs);
          }
          NbHostColorRange tint = {0, 0, color_rgba};
          BOOL own_tint = NO;

          NSString *font_prefix = nb_font_cache_prefix(run_font, text_scale);
          id instance = (__bridge id)CFDictionaryGetValue(attrs, CFSTR("NBInstance"));
          if (instance) font_prefix = [font_prefix stringByAppendingFormat:@"#%@", instance];
          for (CFIndex gi = 0; gi < rc; gi++) {
            NbCachedGlyph cg;
            NSData *mask = nil;
            if (!nb_atlas_lookup_or_rasterize(
                    domain,
                    run_font,
                    font_prefix,
                    rg[gi],
                    text_scale,
                    stagingData,
                    &pendingBlits,
                    &pendingBlitCount,
                    &pendingBlitCap,
                    pinnedPages,
                    stagedTokens,
                    evictedGlyphs,
                    transientMonoPages,
                    transientColorPages,
                    transientGlyphCache,
                    fx.n ? &mask : NULL, &cg)) {
              abort_result = NB_SUBMIT_RETRY;
              break;
            }
            if (cg.tex_w <= 0 || cg.tex_h <= 0) {
              continue;
            }
            if (glyphCount >= glyphCap) {
              int32_t next_cap = (glyphCap == 0) ? 256 : (glyphCap * 2);
              NbGlyphInstance *grown = (NbGlyphInstance *)realloc(
                  glyphs, (size_t)next_cap * sizeof(NbGlyphInstance));
              if (grown == NULL) {
                abort_result = NB_SUBMIT_RETRY;
                break;
              }
              glyphs = grown;
              glyphCap = next_cap;
            }
            float x_pt = (float)rp[gi].x - ln->left_pt;
            float gx = roundf(origin_x_px + x_pt * text_scale) + cg.bearing_x_px;
            float gy = roundf(baseline_y_px - (float)rp[gi].y * text_scale) - cg.bearing_y_px;
            NbGlyphInstance inst;
            inst.x = gx;
            inst.y = gy;
            inst.w = cg.draw_w_px;
            inst.h = cg.draw_h_px;
            inst.u0 = (float)cg.tex_x * inv;
            inst.v0 = (float)cg.tex_y * inv;
            inst.u1 = (float)(cg.tex_x + cg.tex_w) * inv;
            inst.v1 = (float)(cg.tex_y + cg.tex_h) * inv;
            if (colored) {
              // The `…` of a cut line sits past the shown text and takes its last color.
              int32_t shown = ln->utf16_start + MAX(ln->utf16_len, 1) - 1;
              int32_t at = (int32_t)MIN(rs[gi], (CFIndex)shown);
              if (mask) {
                NbInkGlyph g = {mask.bytes, cg.tex_w, cg.tex_h, (uint32_t)at, gx, gy};
                [ink appendBytes:&g length:sizeof(g)];
              }
              if (at < tint.start || at >= tint.end) {
                tint = nb_color_range_at(para, at, color_rgba, &own_tint);
              }
            }
            inst.color_rgba = tint.rgba;
            inst.opacity = node_opacity;
            inst.is_color = cg.is_color ? 1U : (filled && !own_tint) ? 2U : 0U;
            inst.page_index = (uint32_t)cg.page_index;
            glyphs[glyphCount++] = inst;
          }
          free(rg);
          free(rp);
          free(rs);
          if (abort_result != NB_SUBMIT_ACCEPTED) {
            break;
          }
        }
        if (abort_result != NB_SUBMIT_ACCEPTED) {
          break;
        }
      }
      if (abort_result != NB_SUBMIT_ACCEPTED) {
        break;
      }
      if (ink.length) {
        if (!slot.inkTiles) slot.inkTiles = [NSMutableArray array];
        if (glyphCap - glyphCount < (int32_t)fx.n) {
          glyphCap = glyphCount + (int32_t)fx.n;
          void *grown = realloc(glyphs,(size_t)glyphCap*sizeof(*glyphs));
          if (!grown) { abort_result = NB_SUBMIT_RETRY; break; }
          glyphs = grown;
        }
        for (uint32_t j = 0; j < fx.n; ++j) {
          NbVisual e = nb_effect(fx, j);
          // Immutable R8 coverage can be in flight on another upload slot.
          NSArray *key = @[para,@(line_start),@(line_count),@(origin_x_px),@(origin_y_px),@(text_scale),
                           @(e.start),@(e.end),@(e.sigma)];
          NSArray *hit = domain.inkCache[key];
          NbInkTile t;
          id<MTLTexture> tex;
          if (hit) {
            tex = hit[0];
            [hit[1] getValue:&t size:sizeof(t)];
            if ((unsigned)(t.w*t.h)>room) continue;
            room -= (unsigned)(t.w*t.h);
          } else {
            NbVisual mask = e;
            mask.x = mask.y = 0;
            t = nb_ink_tile(mask, ink.bytes, ink.length/sizeof(NbInkGlyph), &room);
            if (!t.pixels) continue;
            tex = [app.device newTextureWithDescriptor:[MTLTextureDescriptor
                texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm width:t.w height:t.h mipmapped:NO]];
            [tex replaceRegion:MTLRegionMake2D(0,0,t.w,t.h) mipmapLevel:0 withBytes:t.pixels bytesPerRow:t.w];
            free(t.pixels);
            if (!tex) continue;
            t.pixels = NULL;
            hit = @[tex,[NSValue value:&t withObjCType:@encode(NbInkTile)]];
          }
          if (!inkCache) inkCache = [NSMutableDictionary dictionary];
          inkCache[key] = hit;
          slot.inkTiles[tiles] = tex;
          t.x += e.x; t.y += e.y;
          memmove(glyphs + span_start + 1, glyphs + span_start, (size_t)(glyphCount++ - span_start)*sizeof(*glyphs));
          glyphs[span_start] = (NbGlyphInstance){t.x,t.y,t.width,t.height,0,0,1,1,e.color,node_opacity,3,(uint32_t)tiles++};
        }
      }
      cmdSpans[ci].glyph_start = span_start;
      cmdSpans[ci].glyph_count = glyphCount - span_start;
    }

    if (abort_result != NB_SUBMIT_ACCEPTED) {
      break;
    }

    while (slot.inkTiles.count > tiles) [slot.inkTiles removeLastObject];
    // Phase A1b: expand NB_EXT_ICON_QUAD entries into R8 icon instances
    if (has_sidecar && (sc_hdr.required_caps & NB_CAP_R8_ICON_ATLAS) != 0U) {
      for (uint32_t ei = 0; ei < sc_hdr.entry_count; ei++) {
        NbSidecarEntry ent;
        memcpy(&ent, entry_base + (size_t)ei * sizeof(NbSidecarEntry), sizeof(NbSidecarEntry));
        if (ent.kind != NB_EXT_ICON_QUAD) {
          continue;
        }
        NbHostIconEntry *icon = domain.iconTable[@(ent.p[0])];
        if (icon == nil || icon.iconEpoch != domain.iconEpoch) {
          abort_result = NB_SUBMIT_NEED_ICON_REFRESH;
          break;
        }
        NbCachedGlyph cg;
        if (!nb_atlas_lookup_or_rasterize_icon(
                domain,
                icon,
                scale,
                stagingData,
                &pendingBlits,
                &pendingBlitCount,
                &pendingBlitCap,
                pinnedPages,
                stagedTokens,
                evictedGlyphs,
                transientMonoPages,
                transientColorPages,
                transientGlyphCache,
                &cg)) {
          abort_result = NB_SUBMIT_RETRY;
          break;
        }
        if (glyphCount >= glyphCap) {
          int32_t next_cap = (glyphCap == 0) ? 256 : (glyphCap * 2);
          NbGlyphInstance *grown = (NbGlyphInstance *)realloc(
              glyphs, (size_t)next_cap * sizeof(NbGlyphInstance));
          if (grown == NULL) {
            abort_result = NB_SUBMIT_RETRY;
            break;
          }
          glyphs = grown;
          glyphCap = next_cap;
        }
        NbCmdWire cmd;
        memcpy(&cmd, cmd_base + (size_t)ent.cmd_ordinal * sizeof(NbCmdWire), sizeof(NbCmdWire));
        NbQuad iq;
        memcpy(&iq, quad_base + (size_t)cmd.w1 * sizeof(NbQuad), sizeof(NbQuad));
        NbGlyphInstance inst;
        inst.x = iq.x;
        inst.y = iq.y;
        inst.w = iq.w;
        inst.h = iq.h;
        inst.u0 = (float)cg.tex_x * inv;
        inst.v0 = (float)cg.tex_y * inv;
        inst.u1 = (float)(cg.tex_x + cg.tex_w) * inv;
        inst.v1 = (float)(cg.tex_y + cg.tex_h) * inv;
        inst.color_rgba = ent.p[1];
        inst.opacity = (float)(ent.p[2] & 0xFFFFU) / 65535.0f;
        inst.is_color = 0U;
        inst.page_index = (uint32_t)cg.page_index;
        int32_t idx = glyphCount++;
        glyphs[idx] = inst;
        cmdSpans[ent.cmd_ordinal].glyph_start = idx;
        cmdSpans[ent.cmd_ordinal].glyph_count = 1;
        cmdSpans[ent.cmd_ordinal].is_icon = 1U;
      }
    }

    if (abort_result != NB_SUBMIT_ACCEPTED) {
      break;
    }

    // Phase A1c: pin published slots of NB_EXT_SURFACE_QUAD entries strictly inside Phase A
    // (never during P4 preflight). Destroyed/unpublished surfaces gracefully fall back to base NbQuad.
    if (has_sidecar && (sc_hdr.required_caps & NB_CAP_OFFSCREEN_SURFACE) != 0U) {
      for (uint32_t ei = 0; ei < sc_hdr.entry_count; ei++) {
        NbSidecarEntry ent;
        memcpy(&ent, entry_base + (size_t)ei * sizeof(NbSidecarEntry), sizeof(NbSidecarEntry));
        if (ent.kind != NB_EXT_SURFACE_QUAD) {
          continue;
        }
        NbOffscreenSurface *surf = nil;
        os_unfair_lock_lock(&app->_lock);
        NbOffscreenSurface *cand = app.surfaces[@(ent.p[0])];
        if (cand != nil && cand.surfaceGen == ent.p[1]) {
          surf = cand;
        }
        os_unfair_lock_unlock(&app->_lock);
        if (surf == nil) {
          continue;
        }
        os_unfair_lock_lock(&surf->_lock);
        NbSurfaceBacking *b = surf.backing;
        if (surf.alive && b != nil && b.publishedSlot >= 0 && b.publishedSlot < 3) {
          int32_t pslot = b.publishedSlot;
          id<MTLTexture> tex = b.slots[(NSUInteger)pslot];
          if (tex != nil) {
            b->inFlight[pslot] += 1;
            NbPinnedSurfaceSlot *ps = [[NbPinnedSurfaceSlot alloc] init];
            ps.revision = surf.revision;
            ps.surface = surf;
            ps.backing = b;
            ps.slotIndex = pslot;
            ps.texture = tex;
            ps.texWidthPx = b.widthPx;
            ps.texHeightPx = b.heightPx;
            ps.opacity = (float)(ent.p[2] & 0xFFFFU) / 65535.0f;
            ps.fit = ent.p[3] & 0xFFU;
            ps.straightAlpha = (ent.p[3] & (0x100U | NB_SURFACE_NEAREST)) >> 8;
            [pinnedSurfaces addObject:ps];
            surfaceDraws[@(ent.cmd_ordinal)] = ps;
          }
        }
        os_unfair_lock_unlock(&surf->_lock);
      }
    }

    if (g_nb_test_force_post_pin_retry) {
      abort_result = NB_SUBMIT_RETRY;
      break;
    }

    // Upload Quads, Glyphs/Icons, and Staging pixels into this slot's MTLBuffers
    if (hdr.quad_count > 0) {
      NSUInteger qbytes = (NSUInteger)hdr.quad_count * sizeof(NbQuad);
      id<MTLBuffer> qb = nb_ensure_shared_buffer(app.device, slot.quadBuffer, qbytes);
      if (qb == nil || qb.contents == NULL) {
        abort_result = NB_SUBMIT_RETRY;
        break;
      }
      slot.quadBuffer = qb;
      memcpy(qb.contents, quad_base, qbytes);
    }
    if (glyphCount > 0) {
      NSUInteger gbytes = (NSUInteger)glyphCount * sizeof(NbGlyphInstance);
      id<MTLBuffer> gb = nb_ensure_shared_buffer(app.device, slot.glyphBuffer, gbytes);
      if (gb == nil || gb.contents == NULL) {
        abort_result = NB_SUBMIT_RETRY;
        break;
      }
      slot.glyphBuffer = gb;
      memcpy(gb.contents, glyphs, gbytes);
    }
    if (has_sidecar && (sc_hdr.required_caps & NB_CAP_STROKES) != 0U) {
      // The whole table, stops of fills too, so that an entry's first slot is its place here.
      NSUInteger sbytes = (NSUInteger)sc_hdr.stop_count * sizeof(NbSidecarStop);
      id<MTLBuffer> tb = nb_ensure_shared_buffer(app.device, slot.strokeBuffer, sbytes);
      if (tb == nil || tb.contents == NULL) {
        abort_result = NB_SUBMIT_RETRY;
        break;
      }
      slot.strokeBuffer = tb;
      memcpy(tb.contents, nb_stroke_records(sidecar_bytes, &sc_hdr, 0U), sbytes);
    }
    if (pendingBlitCount > 0 && stagingData.length > 0) {
      id<MTLBuffer> sb =
          nb_ensure_shared_buffer(app.device, slot.stagingBuffer, stagingData.length);
      if (sb == nil || sb.contents == NULL) {
        abort_result = NB_SUBMIT_RETRY;
        break;
      }
      slot.stagingBuffer = sb;
      memcpy(sb.contents, stagingData.bytes, stagingData.length);
    }

    // Phase B: Ordered Blit + Paint-Order Render Pass + Completion Handler Release
    id<MTLCommandBuffer> cb = [app.commandQueue commandBuffer];
    if (cb == nil) {
      abort_result = NB_SUBMIT_RETRY;
      break;
    }

    if (pendingBlitCount > 0) {
      id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
      if (blit == nil) {
        abort_result = NB_SUBMIT_RETRY;
        break;
      }
      for (int32_t bi = 0; bi < pendingBlitCount; bi++) {
        const NbPendingBlit *b = &pendingBlits[bi];
        id<MTLTexture> dst = nb_resolve_atlas_texture(
            domain, transientMonoPages, transientColorPages, b->is_color, b->page_index);
        if (dst != nil) {
          [blit copyFromBuffer:slot.stagingBuffer
                  sourceOffset:b->staging_offset
             sourceBytesPerRow:b->bytes_per_row
           sourceBytesPerImage:(b->bytes_per_row * (NSUInteger)b->height)
                    sourceSize:MTLSizeMake((NSUInteger)b->width, (NSUInteger)b->height, 1)
                     toTexture:dst
              destinationSlice:0
              destinationLevel:0
             destinationOrigin:MTLOriginMake((NSUInteger)b->dst_x, (NSUInteger)b->dst_y, 0)];
        }
      }
      [blit endEncoding];
    }

    NbMetalDamage *damage = wide ? nil : offscreen_target ? offscreen_target.damage : present_tracker.damage;
    CGRect viewportRect = CGRectMake(0, 0, width_px, height_px);
    CGRect region = viewportRect;
    NbDamageFrame *candidate = nil;
    if (damage && !present_tracker.holes) {
      candidate = nb_prepare_damage(damage, colorTexture, domain, hdr, base_bytes,
                                    sidecar_bytes, sc_hdr, surfaceDraws,
                                    cmdSpans, glyphs, &region);
    }
    BOOL partial = !CGRectEqualToRect(region, viewportRect);
    BOOL unchanged = CGRectIsEmpty(region);
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    id<MTLTexture> scene = candidate.backing;
    id<MTLRenderPipelineState> alpha = present_tracker.alphaPSO;
    if (alpha && !scene) {
      scene = present_tracker.alphaBacking;
      if (scene.width != colorTexture.width || scene.height != colorTexture.height) {
        MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:colorTexture.pixelFormat
            width:colorTexture.width height:colorTexture.height mipmapped:NO];
        desc.storageMode = MTLStorageModePrivate;
        desc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        scene = [colorTexture.device newTextureWithDescriptor:desc];
        if (!scene) { abort_result = NB_SUBMIT_RETRY; break; }
        present_tracker.alphaBacking = scene;
      }
    }
    rp.colorAttachments[0].texture = scene ?: colorTexture;
    rp.colorAttachments[0].loadAction =
        (hdr.flags & 1U) && !partial ? MTLLoadActionClear : MTLLoadActionLoad;
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    double ca = (double)((hdr.clear_rgba >> 24) & 0xFFU) / 255.0;
    double cr = nb_srgb_u8_to_linear((uint8_t)(hdr.clear_rgba & 0xFFU)) * ca;
    double cg = nb_srgb_u8_to_linear((uint8_t)((hdr.clear_rgba >> 8) & 0xFFU)) * ca;
    double cb_c = nb_srgb_u8_to_linear((uint8_t)((hdr.clear_rgba >> 16) & 0xFFU)) * ca;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(cr, cg, cb_c, ca);

    id<MTLRenderCommandEncoder> enc = unchanged ? nil : [cb renderCommandEncoderWithDescriptor:rp];
    if (!unchanged && enc == nil) {
      abort_result = NB_SUBMIT_RETRY;
      break;
    }

    NbMetalBlurs *blurs = offscreen_target ? offscreen_target.blurs : present_tracker.blurs;
    MTLRenderPassDescriptor *passes[2]={nil,nil};
    NbSurfaceUniform groups[2]={0};
    int groupDepth[2], level=0;
    NbClipUniform groupParent[2];
    NbProgram programs[2];
    id<MTLTexture> (^layer)(int)=^id<MTLTexture>(int slot) {
      id<MTLTexture> scratch=blurs->layers[slot];
      MTLPixelFormat fmt=slot==12 ? MTLPixelFormatBGRA8Unorm_sRGB : colorTexture.pixelFormat;
      if (scratch.width != colorTexture.width || scratch.height != colorTexture.height ||
          scratch.pixelFormat != fmt) {
        MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt
                                            width:colorTexture.width height:colorTexture.height mipmapped:NO];
        desc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        desc.storageMode = MTLStorageModePrivate;
        scratch = [app.device newTextureWithDescriptor:desc];
        blurs->layers[slot]=scratch;
        blurs->pictureOwners[slot]=0;
        if (scratch) blurs.groupAllocations++;
      }
      return scratch;
    };
    float viewport[2] = {(float)width_px, (float)height_px};
    NbClipUniform clipUniform;
    memset(&clipUniform, 0, sizeof(clipUniform));
    // Bind zeroed NbClipUniform at [[buffer(2)]] BEFORE ANY draw (even when sidecar_len == 0).
    nb_metal_bind_clips(enc, &clipUniform);

    NSArray<NbMetalBlur *> *blurPlan =
        has_sidecar ? nb_metal_plan_blurs(pipes, rp.colorAttachments[0].texture, &sc_hdr, entry_base, blurs.shown) : nil;
    NSMutableArray<NbMetalBlur *> *blursShown = blurPlan ? [NSMutableArray array] : nil;
    uint32_t blurIdx = 0U;
    uint64_t blursDrawn = 0U;

    NbClipRect clipStack[NB_MAX_CLIP_DEPTH];
    NbClipMark clipMarks[NB_MAX_CLIP_DEPTH];
    int32_t clipDepth = 0;
    int32_t emptyClipDepth = 0;
    uint32_t sidecarIdx = 0U;
    MTLScissorRect fullScissor = {(NSUInteger)region.origin.x, (NSUInteger)region.origin.y,
                                  (NSUInteger)region.size.width, (NSUInteger)region.size.height};
    [enc setScissorRect:fullScissor];
    if (partial && !unchanged) {
      float rgba[4] = {(float)cr, (float)cg, (float)cb_c, (float)ca};
      [enc setRenderPipelineState:damage.clearPSO];
      [enc setFragmentBytes:rgba length:sizeof(rgba) atIndex:0];
      [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    }

    const NbMetalHoles *holes = present_tracker.holes;
    const NbHole *hole = holes ? holes->rows : NULL;
    for (uint32_t ci = 0; !unchanged && ci < hdr.cmd_count; ci++) {
      NbCmdWire cmd;
      memcpy(&cmd, cmd_base + (size_t)ci * sizeof(NbCmdWire), sizeof(NbCmdWire));
      const float curve = nb_curve_at(nb_effects(sidecar_bytes,sc_hdr),ci);
      if (curve != clipUniform.curve) {
        clipUniform.curve = curve;
        nb_metal_bind_clips(enc, &clipUniform);
      }
      if (cmd.tag == NB_CMD_PUSH_CLIP) {
        int32_t x = (int32_t)cmd.w1;
        int32_t y = (int32_t)cmd.w2;
        int32_t w = (int32_t)cmd.w3;
        int32_t h = (int32_t)cmd.w4;
        // Always advance sidecar cursor even when emptyClipDepth > 0 so Push/Pop stay paired!
        const NbSidecarEntry *clipEntry = NULL;
        NbSidecarEntry ent;
        if (has_sidecar && sidecarIdx < sc_hdr.entry_count) {
          memcpy(&ent, entry_base + (size_t)sidecarIdx * sizeof(NbSidecarEntry), sizeof(NbSidecarEntry));
          if (ent.cmd_ordinal == ci) {
            sidecarIdx++;
            clipEntry = &ent;
          }
        }
        if (clipUniform.turns > 0U && (clipEntry == NULL || clipEntry->kind != NB_EXT_TURN)) {
          // Flat pixels, which the shaders cut at. The scissor stays that of the group.
          x = y = 0;
          w = width_px;
          h = height_px;
        }
        int64_t x0 = x;
        int64_t y0 = y;
        int64_t x1 = (w <= 0) ? x0 : (x0 + (int64_t)w);
        int64_t y1 = (h <= 0) ? y0 : (y0 + (int64_t)h);
        if (x0 < region.origin.x) x0 = region.origin.x;
        if (y0 < region.origin.y) y0 = region.origin.y;
        if (x1 > CGRectGetMaxX(region)) x1 = CGRectGetMaxX(region);
        if (y1 > CGRectGetMaxY(region)) y1 = CGRectGetMaxY(region);
        if (clipDepth > 0 && !(clipEntry && ent.kind==NB_EXT_GROUP && nb_projected(nb_effects(sidecar_bytes,sc_hdr),ci))) {
          NbClipRect top = clipStack[clipDepth - 1];
          int64_t tx0 = top.x;
          int64_t ty0 = top.y;
          int64_t tx1 = tx0 + top.w;
          int64_t ty1 = ty0 + top.h;
          if (tx0 > x0) x0 = tx0;
          if (ty0 > y0) y0 = ty0;
          if (tx1 < x1) x1 = tx1;
          if (ty1 < y1) y1 = ty1;
        }
        NbClipRect next;
        next.x = (int32_t)x0;
        next.y = (int32_t)y0;
        next.w = (x1 > x0) ? (int32_t)(x1 - x0) : 0;
        next.h = (y1 > y0) ? (int32_t)(y1 - y0) : 0;
        clipMarks[clipDepth] = nb_clip_mark(&clipUniform);
        if (nb_clip_push(&clipUniform, &cmd, clipEntry) == 0) {
          next.w = 0;
        }
        if (blurs && clipEntry && clipEntry->kind==NB_EXT_GROUP && next.w>0 && next.h>0 && !emptyClipDepth) {
          groupDepth[level]=clipDepth;
          groupParent[level]=clipUniform;
          memset(&clipUniform,0,sizeof(clipUniform));
          programs[level]=nb_program(nb_effects(sidecar_bytes,sc_hdr),ci,ent.p,level,width_px,height_px);
          NbSurfaceUniform *g=&groups[level];
          memcpy(g->rect,ent.p,16); memcpy(g->radii,ent.p+4,16); memcpy(&g->opacity,ent.p+8,4); g->fit=3;
          MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
          pass.colorAttachments[0].texture=layer(level);
          if (!pass.colorAttachments[0].texture) { abort_result=NB_SUBMIT_RETRY; break; }
          pass.colorAttachments[0].loadAction=MTLLoadActionClear;
          pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0);
          pass.colorAttachments[0].storeAction=MTLStoreActionStore;
          passes[level++]=pass;
          [enc endEncoding];
          enc=[cb renderCommandEncoderWithDescriptor:pass];
          if (!enc) { abort_result = NB_SUBMIT_RETRY; break; }
        }
        if (clipEntry != NULL || clipUniform.turns > 0U) {
          nb_metal_bind_clips(enc, &clipUniform);
        }
        clipStack[clipDepth] = next;
        clipDepth++;
        if (next.w <= 0 || next.h <= 0) {
          emptyClipDepth++;
        } else if (emptyClipDepth == 0) {
          MTLScissorRect sc = {(NSUInteger)next.x, (NSUInteger)next.y, (NSUInteger)next.w,
                               (NSUInteger)next.h};
          [enc setScissorRect:sc];
        }
      } else if (cmd.tag == NB_CMD_POP_CLIP) {
        clipDepth--;
        NbClipRect popped = clipStack[clipDepth];
        BOOL resolve=level && groupDepth[level-1]==clipDepth;
        if (resolve) clipUniform=groupParent[--level];
        if (clipUniform.turns > 0U || clipUniform.count != clipMarks[clipDepth].count) {
          nb_clip_pop(&clipUniform, &clipMarks[clipDepth]);
          nb_metal_bind_clips(enc, &clipUniform);
        }
        if (resolve) {
          NbProgram *program=&programs[level];
          MTLRenderPassDescriptor *parent=level?passes[level-1]:rp;
          parent.colorAttachments[0].loadAction=MTLLoadActionLoad;
          NbPicturePass *pic=&program->picture;
          if (pic->id) {
            extern id<MTLRenderPipelineState> nb_picture_pipeline(NbAppContext *,uint32_t,MTLPixelFormat);
            id<MTLRenderPipelineState> pipe=nb_picture_pipeline(app,pic->id,colorTexture.pixelFormat);
            if (!pipe) {abort_result=NB_SUBMIT_UNSUPPORTED_FEATURE; break;}
            [enc endEncoding];
            if (pic->mask&2) {
              id<MTLBlitCommandEncoder> copy=[cb blitCommandEncoder];
              if (!copy || !layer(5) || parent.colorAttachments[0].texture.framebufferOnly) {abort_result=NB_SUBMIT_RETRY; break;}
              [copy copyFromTexture:parent.colorAttachments[0].texture toTexture:layer(5)];
              [copy endEncoding];
            }
            MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
            pass.colorAttachments[0].texture=layer(pic->dst);
            pass.colorAttachments[0].loadAction=MTLLoadActionClear;
            pass.colorAttachments[0].storeAction=MTLStoreActionStore;
            if (!pass.colorAttachments[0].texture) {abort_result=NB_SUBMIT_RETRY; break;}
            enc=[cb renderCommandEncoderWithDescriptor:pass];
            if (!enc) {abort_result=NB_SUBMIT_RETRY; break;}
            if (pic->prev) layer((int)pic->prev);
            if (pic->from) layer((int)pic->from);
            nb_picture_slots(pic,blurs->pictureOwners);
            [enc setRenderPipelineState:pipe];
            [enc setFragmentBytes:pic->data length:sizeof(pic->data) atIndex:0];
            [enc setFragmentTexture:layer(level) atIndex:0];
            [enc setFragmentTexture:layer((pic->mask&2)?5:level) atIndex:1];
            [enc setFragmentTexture:layer(pic->prev?(int)pic->prev:level) atIndex:2];
            [enc setFragmentTexture:layer(pic->from?(int)pic->from:level) atIndex:3];
            NbFxRect r=nb_fx_rect(program);
            [enc setScissorRect:(MTLScissorRect){r.x,r.y,r.r-r.x,r.b-r.y}];
            [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            program->source=(int)pic->dst;
          }
          for (;;) {
            [enc endEncoding];
            int src,other;
            int dst=nb_pass(program,&src,&other);
            MTLRenderPassDescriptor *pass=parent;
            if (dst>=0) {
              pass=[MTLRenderPassDescriptor renderPassDescriptor];
              pass.colorAttachments[0].texture=layer(dst);
              pass.colorAttachments[0].loadAction=MTLLoadActionClear;
              pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0);
              pass.colorAttachments[0].storeAction=MTLStoreActionStore;
              if (!pass.colorAttachments[0].texture) {abort_result=NB_SUBMIT_RETRY; break;}
            } else if (program->blend && !parent.colorAttachments[0].texture.framebufferOnly) {
              id<MTLBlitCommandEncoder> copy=[cb blitCommandEncoder];
              if (!copy || !layer(5)) {abort_result=NB_SUBMIT_RETRY; break;}
              [copy copyFromTexture:parent.colorAttachments[0].texture toTexture:layer(5)];
              [copy endEncoding]; other=5;
            }
            BOOL masked=dst<0 && program->path.n;
            if (masked) {
              NbFxRect a=nb_local_rect(program);
              if (a.r<=a.x || a.b<=a.y) {abort_result=NB_SUBMIT_RETRY; break;}
              NSUInteger stride=nb_mask_row_bytes(a);
              id<MTLBuffer> buf=[app.device newBufferWithLength:stride*(a.b-a.y) options:MTLResourceStorageModeShared];
              id<MTLBlitCommandEncoder> copy=[cb blitCommandEncoder];
              if (!copy || !buf || !layer(12)) {abort_result=NB_SUBMIT_RETRY; break;}
              nb_raster_path(program,a,buf.contents);
              [copy copyFromBuffer:buf sourceOffset:0 sourceBytesPerRow:stride sourceBytesPerImage:0
                sourceSize:MTLSizeMake(a.r-a.x,a.b-a.y,1) toTexture:layer(12) destinationSlice:0
                destinationLevel:0 destinationOrigin:MTLOriginMake(a.x,a.y,0)];
              [copy endEncoding];
            }
            enc=[cb renderCommandEncoderWithDescriptor:pass];
            if (!enc) {abort_result=NB_SUBMIT_RETRY; break;}
            nb_metal_bind_clips(enc,&clipUniform);
            nb_metal_use(enc,pipes,&clipUniform,other==5 ? pipes.blendPSO : pipes.surfacePSO);
            NbFxRect r=nb_fx_rect(program);
            if (dst<0) {
              NbClipRect c=clipDepth?clipStack[clipDepth-1]:(NbClipRect){region.origin.x,region.origin.y,region.size.width,region.size.height};
              r.x=MAX(r.x,c.x); r.y=MAX(r.y,c.y); r.r=MIN(r.r,c.x+c.w); r.b=MIN(r.b,c.y+c.h);
            }
            [enc setScissorRect:(MTLScissorRect){r.x,r.y,r.r-r.x,r.b-r.y}];
            [enc setVertexBytes:&groups[level] length:sizeof(NbSurfaceUniform) atIndex:0];
            [enc setVertexBytes:viewport length:sizeof(viewport) atIndex:1];
            [enc setFragmentBytes:&groups[level] length:sizeof(NbSurfaceUniform) atIndex:0];
            [enc setFragmentBytes:&program->data length:sizeof(NbFilter) atIndex:1];
            [enc setFragmentTexture:layer(src) atIndex:0];
            [enc setFragmentTexture:layer(masked?12:src) atIndex:2];
            [enc setFragmentTexture:layer(other<0?src:other) atIndex:1];
            [enc setFragmentSamplerState:app.iconSampler atIndex:0];
            [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
            if (dst<0) break;
          }
          if (abort_result!=NB_SUBMIT_ACCEPTED) break;
        }
        if (popped.w <= 0 || popped.h <= 0) {
          emptyClipDepth--;
        }
        if (emptyClipDepth == 0) {
          if (clipDepth == 0) {
            [enc setScissorRect:fullScissor];
          } else {
            NbClipRect top = clipStack[clipDepth - 1];
            MTLScissorRect sc = {(NSUInteger)top.x, (NSUInteger)top.y, (NSUInteger)top.w,
                                 (NSUInteger)top.h};
            [enc setScissorRect:sc];
          }
        }
      } else if (cmd.tag == NB_CMD_DRAW_QUAD_RANGE) {
        uint32_t matched_kind = 0U;
        NbMetalBlur *behind = nil;
        NbBoxFill fill;
        NbSidecarEntry ent;
        if (has_sidecar && sidecarIdx < sc_hdr.entry_count) {
          memcpy(&ent, entry_base + (size_t)sidecarIdx * sizeof(NbSidecarEntry), sizeof(NbSidecarEntry));
          if (ent.cmd_ordinal == ci &&
              (ent.kind == NB_EXT_ICON_QUAD || ent.kind == NB_EXT_SURFACE_QUAD ||
               ent.kind == NB_EXT_STROKES || ent.kind == NB_EXT_SHADOW ||
               ent.kind == NB_EXT_BACKDROP_BLUR ||
               (ent.kind == NB_EXT_FILL_QUAD &&
                nb_read_box_fill(sidecar_bytes, &sc_hdr, &ent, cmd.tag, ent.p[1], &fill)))) {
            sidecarIdx++;
            matched_kind = ent.kind;
            if (matched_kind == NB_EXT_BACKDROP_BLUR && blurIdx < blurPlan.count) {
              behind = blurPlan[blurIdx++];
              if (behind->result == nil) behind = nil;
            }
          }
        }
        if (hole && hole->command == ci) {
          // Destination-out at the isolated command. Quad SDF and ancestor clips
          // provide coverage once. All later menu and backdrop draws remain intact.
          if (!emptyClipDepth) {
            NbQuad q;
            memcpy(&q, quad_base + (size_t)cmd.w1 * sizeof(q), sizeof(q));
            q.fill_rgba = (uint32_t)hole->opacity << 24;
            q.border_width = q.shadow_blur = 0;
            q.shadow_rgba = q.border_rgba = 0;
            [enc setRenderPipelineState:holes->pipeline];
            [enc setVertexBytes:&q length:sizeof(q) atIndex:0];
            [enc setVertexBytes:viewport length:sizeof(viewport) atIndex:1];
            [enc setFragmentBytes:&q length:sizeof(q) atIndex:0];
            [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
          }
          ++hole;
          continue;
        }
        if (behind != nil && emptyClipDepth == 0) {
          if (!behind.ready) {
            [enc endEncoding];
            behind.ready = nb_metal_draw_blur(pipes, cb, behind);
            blursDrawn += behind.ready;
            rp.colorAttachments[0].loadAction = MTLLoadActionLoad;
            enc = [cb renderCommandEncoderWithDescriptor:rp];
            if (enc == nil) {
              abort_result = NB_SUBMIT_RETRY;
              break;
            }
            // All that outlives a draw in this loop: the clips.
            nb_metal_bind_clips(enc, &clipUniform);
            MTLScissorRect sc = fullScissor;
            if (clipDepth > 0) {
              NbClipRect top = clipStack[clipDepth - 1];
              sc = (MTLScissorRect){(NSUInteger)top.x, (NSUInteger)top.y, (NSUInteger)top.w,
                                    (NSUInteger)top.h};
            }
            [enc setScissorRect:sc];
          }
          if (behind.ready) {
            [blursShown addObject:behind];
          } else {
            behind = nil;
          }
        }
        if (emptyClipDepth == 0 && cmd.w2 > 0) {
          if (matched_kind == NB_EXT_ICON_QUAD && cmdSpans != NULL && cmdSpans[ci].is_icon != 0U &&
              cmdSpans[ci].glyph_count == 1) {
            int32_t g_idx = cmdSpans[ci].glyph_start;
            id<MTLTexture> atlasTex = nb_resolve_atlas_texture(
                domain,
                transientMonoPages,
                transientColorPages,
                NO,
                (int32_t)glyphs[g_idx].page_index);
            if (atlasTex != nil) {
              nb_metal_use(enc, pipes, &clipUniform, pipes.iconPSO);
              [enc setVertexBytes:viewport length:sizeof(viewport) atIndex:1];
              if (clipUniform.turns > 0U) {
                // Room around it to smooth its edges, as for a box.
                NbGlyphInstance icon = glyphs[g_idx];
                const float *m = clipUniform.turn[clipUniform.turns - 1U].inverse;
                const float dx = fmaxf(hypotf(m[0], m[2]), 1.0f);
                const float dy = fmaxf(hypotf(m[1], m[3]), 1.0f);
                [enc setFragmentBytes:&icon length:sizeof(icon) atIndex:0];
                icon.x -= dx;
                icon.y -= dy;
                icon.w += 2.0f * dx;
                icon.h += 2.0f * dy;
                [enc setVertexBytes:&icon length:sizeof(icon) atIndex:0];
              } else {
                [enc setVertexBuffer:slot.glyphBuffer
                              offset:((NSUInteger)g_idx * sizeof(NbGlyphInstance))
                             atIndex:0];
              }
              [enc setFragmentTexture:atlasTex atIndex:0];
              [enc setFragmentSamplerState:app.iconSampler atIndex:0];
              [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip
                      vertexStart:0
                      vertexCount:4
                    instanceCount:1];
            }
          } else if (matched_kind == NB_EXT_SURFACE_QUAD && surfaceDraws[@(ci)] != nil &&
                     pipes.surfacePSO != nil && app.iconSampler != nil) {
            NbPinnedSurfaceSlot *ps = surfaceDraws[@(ci)];
            NbQuad sq;
            memcpy(&sq, quad_base + (size_t)cmd.w1 * sizeof(NbQuad), sizeof(NbQuad));
            NbSurfaceUniform su;
            memset(&su, 0, sizeof(su));
            su.rect[0] = sq.x;
            su.rect[1] = sq.y;
            su.rect[2] = sq.w;
            su.rect[3] = sq.h;
            su.radii[0] = sq.r_tl;
            su.radii[1] = sq.r_tr;
            su.radii[2] = sq.r_br;
            su.radii[3] = sq.r_bl;
            su.tex_size[0] = (float)ps.texWidthPx;
            su.tex_size[1] = (float)ps.texHeightPx;
            su.fill_rgba = sq.fill_rgba;
            su.opacity = ps.opacity;
            su.fit = ps.fit;
            NbVisual tone = nb_tone(nb_effects(sidecar_bytes,sc_hdr),ci);
            su.tone[0] = tone.sigma;
            su.tone[1] = (float)tone.start;
            su.tone[2] = (float)tone.op;
            if (ps.texture.pixelFormat == MTLPixelFormatRGBA16Float)
              su.headroom = wide ? present_tracker.headroom : 1.0f;
            su.straight_alpha = ps.straightAlpha;
            if (ent.p[4]) {
              memcpy(su.adjust, ent.p + 5, sizeof(float) * 3);
              su.adjust[3] = 1;
            }
            nb_metal_use(enc, pipes, &clipUniform, pipes.surfacePSO);
            [enc setVertexBytes:&su length:sizeof(su) atIndex:0];
            [enc setVertexBytes:viewport length:sizeof(viewport) atIndex:1];
            [enc setFragmentBytes:&su length:sizeof(su) atIndex:0];
            NbProgram fx=nb_program(nb_effects(sidecar_bytes,sc_hdr),ci,NULL,0,width_px,height_px);
            fx.data.p[16][1]=(float)fx.count;
            [enc setFragmentBytes:&fx.data length:sizeof(NbFilter) atIndex:1];
            [enc setFragmentTexture:ps.texture atIndex:1];
            [enc setFragmentTexture:ps.texture atIndex:2];
            [enc setFragmentTexture:ps.texture atIndex:0];
            [enc setFragmentSamplerState:app.iconSampler atIndex:0];
            [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip
                    vertexStart:0
                    vertexCount:4
                  instanceCount:1];
          } else if (matched_kind == NB_EXT_SHADOW) {
            NbQuad q;
            memcpy(&q, quad_base + (size_t)cmd.w1 * sizeof(q), sizeof(q));
            nb_shadow_instance(&q, ent.p);
            nb_metal_use(enc, pipes, &clipUniform, pipes.quadPSO);
            [enc setVertexBytes:&q length:sizeof(q) atIndex:0];
            [enc setVertexBytes:viewport length:sizeof(viewport) atIndex:1];
            [enc setFragmentBytes:&q length:sizeof(q) atIndex:0];
            [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
          } else if (matched_kind == NB_EXT_STROKES) {
            NbStrokeUniform su = nb_stroke_uniform(sidecar_bytes, &sc_hdr, &ent, viewport[0], viewport[1]);
            nb_metal_use(enc, pipes, &clipUniform, pipes.strokePSO);
            [enc setVertexBuffer:slot.strokeBuffer
                          offset:(NSUInteger)ent.p[1] * sizeof(NbSidecarStop)
                         atIndex:0];
            [enc setVertexBytes:&su length:sizeof(su) atIndex:1];
            [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip
                    vertexStart:0
                    vertexCount:2 * (su.steps + 1U)
                  instanceCount:ent.p[0]];
          } else {
            BOOL filled = matched_kind == NB_EXT_FILL_QUAD && pipes.fillPSO != nil;
            if (behind != nil) {
              NbBlurPanel panel;
              nb_blur_panel(&behind->blur, &panel);
              [enc setRenderPipelineState:pipes.blurPanelPSO];
              [enc setFragmentBytes:&panel length:sizeof(panel) atIndex:1];
              [enc setFragmentTexture:behind->result atIndex:0];
              [enc setFragmentSamplerState:app.iconSampler atIndex:0];
            } else {
              nb_metal_use(enc, pipes, &clipUniform, filled ? pipes.fillPSO : pipes.quadPSO);
            }
            if (filled) {
              [enc setFragmentBytes:&fill length:sizeof(fill) atIndex:1];
            }
            [enc setVertexBuffer:slot.quadBuffer
                          offset:((NSUInteger)cmd.w1 * sizeof(NbQuad))
                         atIndex:0];
            [enc setVertexBytes:viewport length:sizeof(viewport) atIndex:1];
            [enc setFragmentBuffer:slot.quadBuffer
                            offset:((NSUInteger)cmd.w1 * sizeof(NbQuad))
                           atIndex:0];
            [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip
                    vertexStart:0
                    vertexCount:4
                  instanceCount:cmd.w2];
          }
        }
      } else if (cmd.tag == NB_CMD_DRAW_SHAPE) {
        NbBoxFill fill;
        BOOL filled = NO;
        if (has_sidecar && sidecarIdx < sc_hdr.entry_count) {
          NbSidecarEntry ent;
          memcpy(&ent, entry_base + (size_t)sidecarIdx * sizeof(NbSidecarEntry), sizeof(NbSidecarEntry));
          if (ent.cmd_ordinal == ci) {
            sidecarIdx++;
            filled = nb_read_box_fill(sidecar_bytes, &sc_hdr, &ent, cmd.tag, ent.p[1], &fill) != 0;
          }
        }
        if (emptyClipDepth == 0 && cmdSpans != NULL && cmdSpans[ci].glyph_count > 0) {
          if (filled) {
            const uint32_t origin[2] = {cmd.w4, cmd.w5}; // the bits of two floats
            [enc setFragmentBytes:&fill length:sizeof(fill) atIndex:1];
            [enc setFragmentBytes:origin length:sizeof(origin) atIndex:3];
          }
          [enc setVertexBytes:viewport length:sizeof(viewport) atIndex:1];
          // Turned glyphs lie between the texels. Around each is a clear one.
          [enc setFragmentSamplerState:clipUniform.turns > 0U ? app.iconSampler : app.glyphSampler
                               atIndex:0];
          int32_t g_idx = cmdSpans[ci].glyph_start;
          int32_t g_end = g_idx + cmdSpans[ci].glyph_count;
          while (g_idx < g_end) {
            uint32_t cur_color = glyphs[g_idx].is_color;
            uint32_t cur_page = glyphs[g_idx].page_index;
            int32_t run_end = g_idx + 1;
            while (run_end < g_end &&
                   glyphs[run_end].is_color == cur_color &&
                   glyphs[run_end].page_index == cur_page) {
              run_end++;
            }
            if (tiles) [enc setFragmentSamplerState:(cur_color == 3 || clipUniform.turns) ? app.iconSampler : app.glyphSampler atIndex:0];
            id<MTLTexture> atlasTex = cur_color == 3 ? slot.inkTiles[cur_page] : nb_resolve_atlas_texture(
                domain,
                transientMonoPages,
                transientColorPages,
                cur_color == 1U,
                (int32_t)cur_page);
            if (atlasTex != nil) {
              nb_metal_use(enc, pipes, &clipUniform, cur_color == 2U ? pipes.glyphFillPSO : pipes.glyphPSO);
              [enc setVertexBuffer:slot.glyphBuffer
                            offset:((NSUInteger)g_idx * sizeof(NbGlyphInstance))
                           atIndex:0];
              [enc setFragmentTexture:atlasTex atIndex:0];
              [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip
                      vertexStart:0
                      vertexCount:4
                    instanceCount:(NSUInteger)(run_end - g_idx)];
            }
            g_idx = run_end;
          }
        }
      }
    }

    if (abort_result != NB_SUBMIT_ACCEPTED) {
      break;
    }
    if (holes && !unchanged) nb_metal_correct_holes(enc, holes, region);
    [enc endEncoding];
    if (alpha) {
      rp.colorAttachments[0].texture = colorTexture;
      rp.colorAttachments[0].loadAction = MTLLoadActionDontCare;
      id<MTLRenderCommandEncoder> resolve = [cb renderCommandEncoderWithDescriptor:rp];
      if (!resolve) { abort_result = NB_SUBMIT_RETRY; break; }
      [resolve setRenderPipelineState:alpha];
      NbMaterial material = present_tracker.material;
      [resolve setFragmentBytes:&material length:sizeof(material) atIndex:0];
      [resolve setFragmentTexture:scene atIndex:0];
      [resolve drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
      [resolve endEncoding];
    } else if (candidate.backing) {
      id<MTLBlitCommandEncoder> copy = [cb blitCommandEncoder];
      if (!copy) {
        abort_result = NB_SUBMIT_RETRY;
        break;
      }
      [copy copyFromTexture:candidate.backing toTexture:colorTexture];
      [copy endEncoding];
    }

    NSArray<NbAtlasPage *> *pinnedArray = [pinnedPages allObjects];
    NSDictionary<NSString *, NSNumber *> *stagedTokensCopy = [stagedTokens copy];
    NSArray<NbPinnedSurfaceSlot *> *pinnedSurfacesCopy = [pinnedSurfaces copy];
    NbCommandTiming *cmdTiming = [[NbCommandTiming alloc] init];
    NbGpuSubmitGate *gpuGate = app.gpuGate;
    [cb addCompletedHandler:^(id<MTLCommandBuffer> completedCB) {
      uint64_t completeEndNs = nb_host_now_ns();
      uint64_t startNs = cmdTiming.commitStartNs;
      uint64_t commitNs = (startNs > 0ULL && completeEndNs >= startNs)
                              ? (completeEndNs - startNs)
                              : 0ULL;
      uint64_t gpuNs = 0ULL;
      BOOL isOk = (completedCB.status == MTLCommandBufferStatusCompleted);
      if (isOk) {
        CFTimeInterval gs = completedCB.GPUStartTime;
        CFTimeInterval ge = completedCB.GPUEndTime;
        if (ge > gs && isfinite(gs) && isfinite(ge)) {
          gpuNs = (uint64_t)((ge - gs) * 1.0e9);
        }
      }
      cmdTiming.gpuNs = gpuNs;
      cmdTiming.commitCompleteNs = commitNs;
      cmdTiming.ok = isOk;
      candidate.ready = isOk;
      if (!isOk) {
        for (NbMetalBlur *item in blursShown) item.failed = YES;
      }
      dispatch_semaphore_signal(cmdTiming->_doneSem);

      os_unfair_lock_lock(&domain->_lock);
      if (isOk) {
        domain.gpuSampleCount += 1ULL;
        domain.gpuLastNs = gpuNs;
        domain.gpuTotalNs += gpuNs;
        domain.commitLastNs = commitNs;
        domain.commitTotalNs += commitNs;
      } else if (stagedTokensCopy.count > 0) {
        for (NSString *key in stagedTokensCopy) {
          NSValue *curVal = domain.glyphCache[key];
          if (curVal != nil) {
            NbCachedGlyph cg;
            [curVal getValue:&cg];
            if (cg.alloc_token == stagedTokensCopy[key].unsignedLongLongValue) {
              [domain.glyphCache removeObjectForKey:key];
            }
          }
        }
      }
      nb_atlas_unpin_pages_locked(domain, pinnedArray);
      slot.inUse = NO;
      os_unfair_lock_unlock(&domain->_lock);
      for (NbPinnedSurfaceSlot *ps in pinnedSurfacesCopy) {
        os_unfair_lock_lock(&ps.surface->_lock);
        if (ps.slotIndex >= 0 && ps.slotIndex < 3 && ps.backing->inFlight[ps.slotIndex] > 0) {
          ps.backing->inFlight[ps.slotIndex] -= 1;
        }
        os_unfair_lock_unlock(&ps.surface->_lock);
      }
      nb_apple_gpu_submit_end(gpuGate);
    }];

    // Command buffers run in the order they are committed, so the next packet can read these.
    domain.inkCache = inkCache;
    blurs.shown = blursShown;
    blurs.drawn += blursDrawn;
    if (damage) {
      damage.previous = candidate;
      if (unchanged) damage.unchanged++;
      else if (partial) damage.partial++;
      else damage.full++;
      damage.paintedPixels += (uint64_t)region.size.width * (uint64_t)region.size.height;
      damage.totalPixels += (uint64_t)width_px * (uint64_t)height_px;
    }
    submittedCB = cb;
    submittedTiming = cmdTiming;
    submitted = YES;
  } while (0);

  if (!submitted) {
    if (stagedTokens.count > 0) {
      for (NSString *key in stagedTokens) {
        NSValue *curVal = domain.glyphCache[key];
        if (curVal != nil) {
          NbCachedGlyph cg;
          [curVal getValue:&cg];
          if (cg.alloc_token == stagedTokens[key].unsignedLongLongValue) {
            [domain.glyphCache removeObjectForKey:key];
          }
        }
      }
    }
    if (evictedGlyphs.count > 0) {
      [domain.glyphCache addEntriesFromDictionary:evictedGlyphs];
    }
    nb_atlas_unpin_pages_locked(domain, [pinnedPages allObjects]);
    if (hasAtlasSnapshot) {
      while (domain.monoPages.count > savedMonoCount) {
        [domain.monoPages removeLastObject];
      }
      while (domain.colorPages.count > savedColorCount) {
        [domain.colorPages removeLastObject];
      }
      for (NSUInteger pi = 0; pi < savedMonoCount; pi++) {
        NbAtlasPage *p = domain.monoPages[pi];
        p.cursorX = savedMonoStates[pi].cursorX;
        p.cursorY = savedMonoStates[pi].cursorY;
        p.shelfH = savedMonoStates[pi].shelfH;
        p.lastUsedSeq = savedMonoStates[pi].lastUsedSeq;
      }
      for (NSUInteger pi = 0; pi < savedColorCount; pi++) {
        NbAtlasPage *p = domain.colorPages[pi];
        p.cursorX = savedColorStates[pi].cursorX;
        p.cursorY = savedColorStates[pi].cursorY;
        p.shelfH = savedColorStates[pi].shelfH;
        p.lastUsedSeq = savedColorStates[pi].lastUsedSeq;
      }
      domain.useSeq = savedUseSeq;
      domain.atlasEvictions = savedEvictions;
    }
    slot.inUse = NO;
  }
  os_unfair_lock_unlock(&domain->_lock);

  if (!submitted && pinnedSurfaces.count > 0) {
    for (NbPinnedSurfaceSlot *ps in pinnedSurfaces) {
      os_unfair_lock_lock(&ps.surface->_lock);
      if (ps.slotIndex >= 0 && ps.slotIndex < 3 && ps.backing->inFlight[ps.slotIndex] > 0) {
        ps.backing->inFlight[ps.slotIndex] -= 1;
      }
      os_unfair_lock_unlock(&ps.surface->_lock);
    }
  }

  // Register presentation handler and commit AFTER releasing domain->_lock to prevent
  // AB-BA lock-order inversion with QuartzCore's CAMetalDrawable callback lock.
  if (submitted && submittedCB != nil) {
    if (drawable != nil) {
#if TARGET_OS_SIMULATOR
      // The iOS simulator SDK has no MTLDrawable presented-time APIs; present timing stays empty there.
      (void)present_tracker;
#else
      NbPresentTracker *trackerRef = present_tracker;
      [drawable addPresentedHandler:^(id<MTLDrawable> presentedDrawable) {
        CFTimeInterval pt = presentedDrawable.presentedTime;
        if (trackerRef != nil) {
          [trackerRef recordPresentedTime:pt];
        }
        if (pt > 0.0 && isfinite(pt)) {
#if TARGET_OS_OSX
          nb_update_presented();
#endif
          uint64_t pns = (uint64_t)(pt * 1.0e9);
          os_unfair_lock_lock(&domain->_lock);
          if (domain.firstPresentNs == 0ULL) {
            domain.firstPresentNs = pns;
          }
          domain.presentCount += 1ULL;
          os_unfair_lock_unlock(&domain->_lock);
        }
      }];
#endif
      if (!present_with_transaction) {
        [submittedCB presentDrawable:drawable];
      }
    }
    [submittedCB enqueue];
    if (offscreen_target != nil) {
      offscreen_target.lastCB = submittedCB;
      offscreen_target.lastTiming = submittedTiming;
      offscreen_target.lastRenderFailed = NO;
    }
    // Timestamp immediately before commit so completion handler measures exact commit-to-complete.
    submittedTiming.commitStartNs = nb_host_now_ns();
    [submittedCB commit];
    *out_committed = YES;
    if (drawable != nil && present_with_transaction) {
      [submittedCB waitUntilScheduled];
      [drawable present];
    }
  }

  free(savedMonoStates);
  free(savedColorStates);
  free(pendingBlits);
  free(glyphs);
  free(cmdSpans);
  return submitted ? NB_SUBMIT_ACCEPTED : abort_result;
}

int32_t nb_metal_submit_ext_to_texture(
    NbAppContext *app,
    NbResourceDomain *domain,
    id<MTLTexture> colorTexture,
    id<CAMetalDrawable> drawable,
    int32_t width_px,
    int32_t height_px,
    float expected_scale,
    BOOL present_with_transaction,
    const uint8_t *base_bytes,
    int32_t base_len,
    const uint8_t *sidecar_bytes,
    int32_t sidecar_len,
    NbOffscreenTarget *offscreen_target,
    NbPresentTracker *present_tracker) {
  NbGpuSubmitGate *gate = app.gpuGate;
  if (!nb_apple_gpu_submit_begin(gate)) {
    return NB_SUBMIT_RETRY;
  }
  BOOL committed = NO;
  int32_t res = nb_metal_submit_ext_to_texture_gated(
      app, domain, colorTexture, drawable, width_px, height_px, expected_scale,
      present_with_transaction, base_bytes, base_len, sidecar_bytes, sidecar_len,
      offscreen_target, present_tracker, &committed);
  if (!committed) {
    nb_apple_gpu_submit_end(gate);
  }
  return res;
}

int32_t nb_host_offscreen_submit_ext(
    int64_t target_handle,
    const uint8_t *base_bytes,
    int32_t base_len,
    const uint8_t *sidecar_bytes,
    int32_t sidecar_len) {
  if (target_handle == 0) {
    return NB_SUBMIT_RETRY;
  }
  @autoreleasepool {
    NbOffscreenTarget *target =
        (__bridge NbOffscreenTarget *)(void *)(uintptr_t)target_handle;
    return nb_metal_submit_ext_to_texture(
        target.app,
        target.domain,
        target.colorTexture,
        nil,
        target.widthPx,
        target.heightPx,
        0.0f,
        NO,
        base_bytes,
        base_len,
        sidecar_bytes,
        sidecar_len,
        target,
        nil);
  }
}

int32_t nb_host_offscreen_submit(
    int64_t target_handle, const uint8_t *packet_bytes, int32_t packet_len) {
  return nb_host_offscreen_submit_ext(target_handle, packet_bytes, packet_len, NULL, 0);
}

int32_t nb_host_offscreen_wait_timing(int64_t target_handle, uint64_t *out2) {
  if (target_handle == 0 || out2 == NULL) {
    return 0;
  }
  @autoreleasepool {
    NbOffscreenTarget *target =
        (__bridge NbOffscreenTarget *)(void *)(uintptr_t)target_handle;
    if (target == nil || target.domain == nil) {
      return 0;
    }
    NbResourceDomain *domain = target.domain;
    os_unfair_lock_lock(&domain->_lock);
    id<MTLCommandBuffer> cb = target.lastCB;
    NbCommandTiming *timing = target.lastTiming;
    os_unfair_lock_unlock(&domain->_lock);
    if (cb == nil || timing == nil) {
      return 0;
    }
    [cb waitUntilCompleted];
    dispatch_semaphore_wait(timing->_doneSem, DISPATCH_TIME_FOREVER);
    BOOL ok = timing.ok;
    uint64_t gpuNs = timing.gpuNs;
    uint64_t wallNs = timing.commitCompleteNs;
    os_unfair_lock_lock(&domain->_lock);
    if (target.lastCB == cb) {
      target.lastCB = nil;
      target.lastTiming = nil;
      if (!ok) {
        target.lastRenderFailed = YES;
      }
    }
    os_unfair_lock_unlock(&domain->_lock);
    if (!ok) {
      return 0;
    }
    out2[0] = gpuNs;
    out2[1] = wallNs;
    return 1;
  }
}

static BOOL nb_sync_offscreen_readback(NbOffscreenTarget *target) {
  if (target == nil || target.app == nil || target.domain == nil ||
      target.colorTexture == nil || target.readbackBuffer == nil) {
    return NO;
  }
  NbAppContext *app = target.app;
  NbResourceDomain *domain = target.domain;
  os_unfair_lock_lock(&domain->_lock);
  if (target.lastRenderFailed) {
    os_unfair_lock_unlock(&domain->_lock);
    return NO;
  }
  id<MTLCommandBuffer> prev_cb = target.lastCB;
  os_unfair_lock_unlock(&domain->_lock);

  if (prev_cb != nil) {
    [prev_cb waitUntilCompleted];
    BOOL render_ok = (prev_cb.status == MTLCommandBufferStatusCompleted);
    os_unfair_lock_lock(&domain->_lock);
    if (target.lastCB == prev_cb) {
      target.lastCB = nil;
      if (!render_ok) {
        target.lastRenderFailed = YES;
      }
    }
    os_unfair_lock_unlock(&domain->_lock);
    if (!render_ok) {
      return NO;
    }
  }
  NbGpuSubmitGate *gate = app.gpuGate;
  if (!nb_apple_gpu_submit_begin(gate)) {
    return NO;
  }
  id<MTLCommandBuffer> rb_cb = [app.commandQueue commandBuffer];
  if (rb_cb == nil) {
    nb_apple_gpu_submit_end(gate);
    return NO;
  }
  id<MTLBlitCommandEncoder> blit = [rb_cb blitCommandEncoder];
  if (blit == nil) {
    nb_apple_gpu_submit_end(gate);
    return NO;
  }
  NSUInteger row_bytes = (NSUInteger)target.widthPx * 4U;
  [blit copyFromTexture:target.colorTexture
                 sourceSlice:0
                 sourceLevel:0
                sourceOrigin:MTLOriginMake(0, 0, 0)
                  sourceSize:MTLSizeMake((NSUInteger)target.widthPx, (NSUInteger)target.heightPx, 1)
                    toBuffer:target.readbackBuffer
           destinationOffset:0
      destinationBytesPerRow:row_bytes
    destinationBytesPerImage:(row_bytes * (NSUInteger)target.heightPx)];
  [blit endEncoding];
  [rb_cb addCompletedHandler:^(__unused id<MTLCommandBuffer> completedCB) {
    nb_apple_gpu_submit_end(gate);
  }];
  [rb_cb commit];
  [rb_cb waitUntilCompleted];
  return (rb_cb.status == MTLCommandBufferStatusCompleted);
}

uint32_t nb_host_offscreen_read_pixel(int64_t target_handle, int32_t x_px, int32_t y_px) {
  if (target_handle == 0) {
    return 0;
  }
  @autoreleasepool {
    NbOffscreenTarget *target =
        (__bridge NbOffscreenTarget *)(void *)(uintptr_t)target_handle;
    if (x_px < 0 || y_px < 0 || x_px >= target.widthPx || y_px >= target.heightPx) {
      return 0;
    }
    if (!nb_sync_offscreen_readback(target)) {
      return 0;
    }
    const uint8_t *px = (const uint8_t *)target.readbackBuffer.contents;
    size_t off = ((size_t)y_px * (size_t)target.widthPx + (size_t)x_px) * 4U;
    uint32_t b = px[off + 0];
    uint32_t g = px[off + 1];
    uint32_t r = px[off + 2];
    uint32_t a = px[off + 3];
    return r | (g << 8) | (b << 16) | (a << 24);
  }
}

int32_t nb_host_offscreen_read_rgba(
    int64_t target_handle, uint8_t *out_rgba, int32_t out_cap) {
  if (target_handle == 0 || out_rgba == NULL || out_cap <= 0) {
    return 0;
  }
  @autoreleasepool {
    NbOffscreenTarget *target =
        (__bridge NbOffscreenTarget *)(void *)(uintptr_t)target_handle;
    if (target.widthPx <= 0 || target.heightPx <= 0) {
      return 0;
    }
    uint64_t total = (uint64_t)target.widthPx * (uint64_t)target.heightPx * 4ULL;
    if (total > (uint64_t)(uint32_t)out_cap || total > (uint64_t)INT32_MAX) {
      return 0;
    }
    if (!nb_sync_offscreen_readback(target)) {
      return 0;
    }
    const uint8_t *src = (const uint8_t *)target.readbackBuffer.contents;
    if (src == NULL) {
      return 0;
    }
    size_t count = (size_t)target.widthPx * (size_t)target.heightPx;
    for (size_t i = 0; i < count; i++) {
      size_t off = i * 4U;
      out_rgba[off + 0] = src[off + 2];
      out_rgba[off + 1] = src[off + 1];
      out_rgba[off + 2] = src[off + 0];
      out_rgba[off + 3] = src[off + 3];
    }
    return (int32_t)total;
  }
}

int32_t nb_host_offscreen_save_png(
    int64_t target_handle, const uint8_t *path_utf8, int32_t path_len) {
  if (target_handle == 0 || path_utf8 == NULL || path_len <= 0) {
    return 0;
  }
  @autoreleasepool {
    NbOffscreenTarget *target =
        (__bridge NbOffscreenTarget *)(void *)(uintptr_t)target_handle;
    if (!nb_sync_offscreen_readback(target)) {
      return 0;
    }
    NSString *path = [[NSString alloc] initWithBytes:path_utf8
                                              length:(NSUInteger)path_len
                                            encoding:NSUTF8StringEncoding];
    if (path == nil) {
      return 0;
    }
    size_t w = (size_t)target.widthPx;
    size_t h = (size_t)target.heightPx;
    size_t row_bytes = w * 4U;
    NSMutableData *rgba = [NSMutableData dataWithLength:row_bytes * h];
    if (rgba == nil) {
      return 0;
    }
    const uint8_t *src = (const uint8_t *)target.readbackBuffer.contents;
    uint8_t *dst = (uint8_t *)rgba.mutableBytes;
    size_t total = w * h;
    for (size_t i = 0; i < total; i++) {
      uint8_t b = src[i * 4 + 0];
      uint8_t g = src[i * 4 + 1];
      uint8_t r = src[i * 4 + 2];
      uint8_t a = src[i * 4 + 3];
      if (a == 0) {
        dst[i * 4 + 0] = 0;
        dst[i * 4 + 1] = 0;
        dst[i * 4 + 2] = 0;
        dst[i * 4 + 3] = 0;
      } else if (a == 255) {
        dst[i * 4 + 0] = r;
        dst[i * 4 + 1] = g;
        dst[i * 4 + 2] = b;
        dst[i * 4 + 3] = 255;
      } else {
        double af = (double)a / 255.0;
        dst[i * 4 + 0] = nb_linear_to_srgb_u8(nb_srgb_u8_to_linear(r) / af);
        dst[i * 4 + 1] = nb_linear_to_srgb_u8(nb_srgb_u8_to_linear(g) / af);
        dst[i * 4 + 2] = nb_linear_to_srgb_u8(nb_srgb_u8_to_linear(b) / af);
        dst[i * 4 + 3] = a;
      }
    }
    // Straight-alpha sRGB RGBA8 encoded via ImageIO (shared by macOS and iOS).
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)rgba);
    if (provider == NULL) {
      return 0;
    }
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image = NULL;
    if (cs != NULL) {
      image = CGImageCreate(
          w, h, 8, 32, row_bytes, cs,
          (CGBitmapInfo)kCGImageAlphaLast | kCGBitmapByteOrderDefault,
          provider, NULL, false, kCGRenderingIntentDefault);
      CGColorSpaceRelease(cs);
    }
    CGDataProviderRelease(provider);
    if (image == NULL) {
      return 0;
    }
    NSURL *url = [NSURL fileURLWithPath:path];
    CGImageDestinationRef dest = (url != nil)
        ? CGImageDestinationCreateWithURL((__bridge CFURLRef)url, CFSTR("public.png"), 1, NULL)
        : NULL;
    if (dest == NULL) {
      CGImageRelease(image);
      return 0;
    }
    CGImageDestinationAddImage(dest, image, NULL);
    BOOL ok = CGImageDestinationFinalize(dest);
    CFRelease(dest);
    CGImageRelease(image);
    return ok ? 1 : 0;
  }
}

// ============================================================================
// Phase 3 P3.4: Controlled host offscreen surface 3-slot Metal ring
// ============================================================================

void (*g_nb_test_surface_resize_alloc_hook)(uint64_t backing_gen) = NULL;
BOOL g_nb_test_force_post_pin_retry = NO;

static NbSurfaceBacking *nb_surface_alloc_backing(
    id<MTLDevice> device,
    uint64_t backing_gen,
    int32_t width_px,
    int32_t height_px,
    uint32_t storage_mode) {
  if (device == nil || width_px <= 0 || height_px <= 0 ||
      width_px > 16384 || height_px > 16384 ||
      (storage_mode != NB_SURFACE_STORAGE_SHARED &&
       storage_mode != NB_SURFACE_STORAGE_PRIVATE && storage_mode != 16)) {
    return nil;
  }
  MTLTextureDescriptor *tdesc = [MTLTextureDescriptor
      texture2DDescriptorWithPixelFormat:(storage_mode == 16 ? MTLPixelFormatRGBA16Float : MTLPixelFormatBGRA8Unorm_sRGB)
                                   width:(NSUInteger)width_px
                                  height:(NSUInteger)height_px
                               mipmapped:NO];
  if (storage_mode == NB_SURFACE_STORAGE_PRIVATE) {
    tdesc.storageMode = MTLStorageModePrivate;
    tdesc.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
  } else {
    tdesc.storageMode = MTLStorageModeShared;
    tdesc.usage = MTLTextureUsageShaderRead;
  }
  NSMutableArray<id<MTLTexture>> *slots = [NSMutableArray arrayWithCapacity:3];
  for (int i = 0; i < (storage_mode == 16 ? 1 : 3); i++) {
    id<MTLTexture> tex = [device newTextureWithDescriptor:tdesc];
    if (tex == nil) {
      return nil;
    }
    [slots addObject:tex];
  }
  NbSurfaceBacking *b = [[NbSurfaceBacking alloc] init];
  b.backingGen = backing_gen;
  b.widthPx = width_px;
  b.heightPx = height_px;
  b.storageMode = storage_mode;
  b.slots = [slots copy];
  b.publishedSlot = -1;
  b.producerLeasedSlot = -1;
  b.leaseToken = 0ULL;
  b->inFlight[0] = 0;
  b->inFlight[1] = 0;
  b->inFlight[2] = 0;
  return b;
}

static NbOffscreenSurface *nb_lookup_surface(
    NbAppContext *app, uint32_t surface_id, uint32_t surface_gen) {
  if (app == nil || surface_id == 0U || surface_gen == 0U) {
    return nil;
  }
  os_unfair_lock_lock(&app->_lock);
  NbOffscreenSurface *cand = app.surfaces[@(surface_id)];
  NbOffscreenSurface *out = (cand != nil && cand.surfaceGen == surface_gen) ? cand : nil;
  os_unfair_lock_unlock(&app->_lock);
  return out;
}

static int32_t nb_backing_pick_free_slot_locked(NbSurfaceBacking *b) {
  if (b == nil || b.storageMode == 16 || b.producerLeasedSlot >= 0) {
    return -1;
  }
  for (int32_t i = 0; i < 3; i++) {
    if (i != b.publishedSlot && i != b.producerLeasedSlot && b->inFlight[i] == 0) {
      return i;
    }
  }
  return -1;
}

int32_t nb_host_surface_create(
    int64_t app_handle,
    int32_t width_px,
    int32_t height_px,
    uint32_t storage_mode,
    uint32_t *out_ref2) {
  if (app_handle == 0 || out_ref2 == NULL || width_px <= 0 || height_px <= 0 ||
      (storage_mode != NB_SURFACE_STORAGE_SHARED &&
       storage_mode != NB_SURFACE_STORAGE_PRIVATE && storage_mode != 16)) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    if (app == nil || app.device == nil || app.commandQueue == nil) {
      return 0;
    }
    NbSurfaceBacking *backing =
        nb_surface_alloc_backing(app.device, 1ULL, width_px, height_px, storage_mode);
    if (backing == nil) {
      return 0;
    }
    NbOffscreenSurface *surf = [[NbOffscreenSurface alloc] init];
    surf.app = app;
    surf.alive = YES;
    surf.revision = 1ULL;
    surf.nextBackingGen = 2ULL;
    surf.backing = backing;

    os_unfair_lock_lock(&app->_lock);
    if (app.nextSurfaceId == 0U) {
      os_unfair_lock_unlock(&app->_lock);
      return 0;
    }
    uint32_t sid = app.nextSurfaceId;
    uint32_t sgen = app.nextSurfaceGen;
    // Monotonic non-wrapping surfaceId (UINT32_MAX -> 0U exhausted sentinel) prevents
    // (surfaceId, surfaceGen) ABA collision with any previously destroyed handle.
    app.nextSurfaceId = (sid == UINT32_MAX) ? 0U : (sid + 1U);
    app.nextSurfaceGen = (sgen == UINT32_MAX) ? 1U : (sgen + 1U);
    if (app.surfaces[@(sid)] != nil) {
      os_unfair_lock_unlock(&app->_lock);
      return 0;
    }
    surf.surfaceId = sid;
    surf.surfaceGen = sgen;
    app.surfaces[@(sid)] = surf;
    os_unfair_lock_unlock(&app->_lock);

    out_ref2[0] = sid;
    out_ref2[1] = sgen;
    return 1;
  }
}

uint64_t nb_host_linear(int64_t handle, int32_t w, int32_t h, const uint16_t *pixels, int32_t n) {
  uint32_t key[2];
  if (!pixels || w <= 0 || w > 16384 || h <= 0 || h > 16384 || n != w*h*4 ||
      !nb_host_surface_create(handle, w, h, 16, key)) return 0;
  NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)handle;
  NbOffscreenSurface *s = nb_lookup_surface(app, key[0], key[1]);
  [s.backing.slots[0] replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0
                            withBytes:pixels bytesPerRow:(NSUInteger)w * 8];
  s.backing.publishedSlot = 0;
  return ((uint64_t)key[1] << 32) | key[0];
}

void nb_host_surface_destroy(int64_t app_handle, uint32_t surface_id, uint32_t surface_gen) {
  if (app_handle == 0 || surface_id == 0U || surface_gen == 0U) {
    return;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    if (app == nil) {
      return;
    }
    NbOffscreenSurface *removed = nil;
    os_unfair_lock_lock(&app->_lock);
    NbOffscreenSurface *cand = app.surfaces[@(surface_id)];
    if (cand != nil && cand.surfaceGen == surface_gen) {
      removed = cand;
      [app.surfaces removeObjectForKey:@(surface_id)];
    }
    os_unfair_lock_unlock(&app->_lock);
    if (removed == nil) {
      return;
    }
    os_unfair_lock_lock(&removed->_lock);
    removed.alive = NO;
    removed.revision = 0ULL;
    removed.backing = nil;
    os_unfair_lock_unlock(&removed->_lock);
    nb_apple_notify_surface_changed(app);
  }
}

int32_t nb_host_surface_is_alive(int64_t app_handle, uint32_t surface_id, uint32_t surface_gen) {
  if (app_handle == 0) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    NbOffscreenSurface *surf = nb_lookup_surface(app, surface_id, surface_gen);
    if (surf == nil) {
      return 0;
    }
    os_unfair_lock_lock(&surf->_lock);
    BOOL alive = surf.alive;
    os_unfair_lock_unlock(&surf->_lock);
    return alive ? 1 : 0;
  }
}

int32_t nb_host_surface_size_px(
    int64_t app_handle, uint32_t surface_id, uint32_t surface_gen, int32_t *out_wh2) {
  if (app_handle == 0 || out_wh2 == NULL) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    NbOffscreenSurface *surf = nb_lookup_surface(app, surface_id, surface_gen);
    if (surf == nil) {
      return 0;
    }
    os_unfair_lock_lock(&surf->_lock);
    BOOL ok = (surf.alive && surf.backing != nil);
    int32_t w = ok ? surf.backing.widthPx : 0;
    int32_t h = ok ? surf.backing.heightPx : 0;
    os_unfair_lock_unlock(&surf->_lock);
    if (!ok) {
      return 0;
    }
    out_wh2[0] = w;
    out_wh2[1] = h;
    return 1;
  }
}

uint64_t nb_host_surface_revision(int64_t app_handle, uint32_t surface_id, uint32_t surface_gen) {
  if (app_handle == 0) {
    return 0ULL;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    NbOffscreenSurface *surf = nb_lookup_surface(app, surface_id, surface_gen);
    if (surf == nil) {
      return 0ULL;
    }
    os_unfair_lock_lock(&surf->_lock);
    uint64_t rev = surf.alive ? surf.revision : 0ULL;
    os_unfair_lock_unlock(&surf->_lock);
    return rev;
  }
}

int32_t nb_host_surface_resize(
    int64_t app_handle,
    uint32_t surface_id,
    uint32_t surface_gen,
    int32_t new_width_px,
    int32_t new_height_px) {
  if (app_handle == 0 || new_width_px <= 0 || new_height_px <= 0) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    NbOffscreenSurface *surf = nb_lookup_surface(app, surface_id, surface_gen);
    if (surf == nil || app.device == nil) {
      return 0;
    }
    os_unfair_lock_lock(&surf->_lock);
    if (!surf.alive || surf.backing == nil || surf.backing.storageMode == 16) {
      os_unfair_lock_unlock(&surf->_lock);
      return 0;
    }
    uint32_t smode = surf.backing.storageMode;
    uint64_t next_bgen = surf.nextBackingGen;
    surf.nextBackingGen += 1ULL;
    os_unfair_lock_unlock(&surf->_lock);

    NbSurfaceBacking *fresh =
        nb_surface_alloc_backing(app.device, next_bgen, new_width_px, new_height_px, smode);
    if (fresh == nil) {
      return 0;
    }
    if (g_nb_test_surface_resize_alloc_hook != NULL) {
      g_nb_test_surface_resize_alloc_hook(next_bgen);
    }

    os_unfair_lock_lock(&surf->_lock);
    if (!surf.alive || surf.backing == nil || next_bgen <= surf.backing.backingGen) {
      os_unfair_lock_unlock(&surf->_lock);
      return 0;
    }
    surf.backing = fresh;
    surf.revision += 1ULL;
    if (surf.revision == 0ULL) {
      surf.revision = 1ULL;
    }
    os_unfair_lock_unlock(&surf->_lock);
    nb_apple_notify_surface_changed(app);
    return 1;
  }
}

// Writes a free slot of a shared surface with `write(slot, shown)` and publishes it; `shown` is
// the slot on screen, nil before the first. `fits(width, height)` is asked before anything moves.
static int32_t nb_surface_write_shared(
    int64_t app_handle,
    uint32_t surface_id,
    uint32_t surface_gen,
    BOOL (^fits)(int32_t width_px, int32_t height_px),
    BOOL (^write)(id<MTLTexture> slot, id<MTLTexture> shown)) {
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    NbOffscreenSurface *surf = nb_lookup_surface(app, surface_id, surface_gen);
    if (surf == nil) {
      return 0;
    }

    NbSurfaceBacking *leasedBacking = nil;
    id<MTLTexture> leasedTex = nil;
    id<MTLTexture> shownTex = nil;
    int32_t leasedSlot = -1;
    uint64_t leaseTok = 0ULL;
    uint64_t leasedGen = 0ULL;

    os_unfair_lock_lock(&surf->_lock);
    NbSurfaceBacking *b = surf.backing;
    if (surf.alive && b != nil && b.storageMode == NB_SURFACE_STORAGE_SHARED &&
        fits(b.widthPx, b.heightPx)) {
      int32_t s = nb_backing_pick_free_slot_locked(b);
      if (s >= 0) {
        b.producerLeasedSlot = s;
        b.leaseToken += 1ULL;
        leaseTok = b.leaseToken;
        leasedBacking = b;
        leasedGen = b.backingGen;
        leasedSlot = s;
        leasedTex = b.slots[(NSUInteger)s];
        shownTex = b.publishedSlot >= 0 ? b.slots[(NSUInteger)b.publishedSlot] : nil;
      }
    }
    os_unfair_lock_unlock(&surf->_lock);

    if (leasedBacking == nil || leasedTex == nil || leasedSlot < 0) {
      return 0;
    }

    // Perform CPU texture upload OUTSIDE lock while holding a strong ref to immutable backing generation.
    // The lease keeps any other producer from publishing over `shownTex` meanwhile.
    BOOL written = write(leasedTex, shownTex);

    BOOL published = NO;
    os_unfair_lock_lock(&surf->_lock);
    if (leasedBacking.leaseToken == leaseTok && leasedBacking.producerLeasedSlot == leasedSlot) {
      leasedBacking.producerLeasedSlot = -1;
    }
    if (written && surf.alive && surf.backing == leasedBacking &&
        leasedBacking.backingGen == leasedGen) {
      leasedBacking.publishedSlot = leasedSlot;
      surf.revision += 1ULL;
      if (surf.revision == 0ULL) {
        surf.revision = 1ULL;
      }
      published = YES;
    }
    os_unfair_lock_unlock(&surf->_lock);

    if (published) {
      nb_apple_notify_surface_changed(app);
      return 1;
    }
    return 0;
  }
}

int32_t nb_host_surface_upload_bgra8(
    int64_t app_handle,
    uint32_t surface_id,
    uint32_t surface_gen,
    const uint8_t *bgra_bytes,
    int32_t byte_len,
    int32_t src_w_px,
    int32_t src_h_px,
    int32_t src_bytes_per_row) {
  NbPixelRect rect = {0, 0, src_w_px, src_h_px};
  if (app_handle == 0 || bgra_bytes == NULL ||
      !nb_pixel_rows_fit(rect, src_w_px, src_h_px, byte_len, 0, src_bytes_per_row)) {
    return 0;
  }
  return nb_surface_write_shared(
      app_handle, surface_id, surface_gen,
      ^BOOL(int32_t width_px, int32_t height_px) {
        return width_px == src_w_px && height_px == src_h_px;
      },
      ^BOOL(id<MTLTexture> slot, __unused id<MTLTexture> shown) {
        [slot replaceRegion:MTLRegionMake2D(0, 0, (NSUInteger)src_w_px, (NSUInteger)src_h_px)
                mipmapLevel:0
                  withBytes:bgra_bytes
                bytesPerRow:(NSUInteger)src_bytes_per_row];
        return YES;
      });
}

int32_t nb_host_surface_upload_pixels(
    int64_t app_handle,
    uint32_t surface_id,
    uint32_t surface_gen,
    const uint8_t *bytes,
    int32_t byte_len,
    int32_t offset,
    int32_t stride,
    int32_t x,
    int32_t y,
    int32_t w,
    int32_t h) {
  NbPixelRect rect = {x, y, w, h};
  if (app_handle == 0 || bytes == NULL) {
    return 0;
  }
  return nb_surface_write_shared(
      app_handle, surface_id, surface_gen,
      ^BOOL(int32_t width_px, int32_t height_px) {
        return nb_pixel_rows_fit(rect, width_px, height_px, byte_len, offset, stride) != 0;
      },
      ^BOOL(id<MTLTexture> slot, id<MTLTexture> shown) {
        const NSUInteger row = slot.width * 4U;
        uint8_t *picture = calloc(slot.height, row);
        if (picture == NULL) {
          return NO;
        }
        const MTLRegion all = MTLRegionMake2D(0, 0, slot.width, slot.height);
        const BOOL covers = (NSUInteger)w == slot.width && (NSUInteger)h == slot.height;
        if (shown != nil && !covers) {
          [shown getBytes:picture bytesPerRow:row fromRegion:all mipmapLevel:0];
        }
        for (int32_t i = 0; i < h; i++) {
          nb_unpremultiply_row(picture + (NSUInteger)(y + i) * row + (NSUInteger)x * 4U,
                               bytes + offset + (int64_t)i * stride, w);
        }
        [slot replaceRegion:all mipmapLevel:0 withBytes:picture bytesPerRow:row];
        free(picture);
        return YES;
      });
}

int32_t nb_host_surface_gpu_fill_rgba(
    int64_t app_handle, uint32_t surface_id, uint32_t surface_gen, uint32_t rgba8) {
  return nb_apple_write_gpu(app_handle, surface_id, surface_gen, NB_SURFACE_STORAGE_PRIVATE,
      ^BOOL(id<MTLCommandBuffer> cb, id<MTLTexture> leasedTex) {
      MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
      rp.colorAttachments[0].texture = leasedTex;
      rp.colorAttachments[0].loadAction = MTLLoadActionClear;
      rp.colorAttachments[0].storeAction = MTLStoreActionStore;
      double a = (double)((rgba8 >> 24) & 0xFFU) / 255.0;
      double r = nb_srgb_u8_to_linear((uint8_t)(rgba8 & 0xFFU)) * a;
      double g = nb_srgb_u8_to_linear((uint8_t)((rgba8 >> 8) & 0xFFU)) * a;
      double bl = nb_srgb_u8_to_linear((uint8_t)((rgba8 >> 16) & 0xFFU)) * a;
      rp.colorAttachments[0].clearColor = MTLClearColorMake(r, g, bl, a);
      id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
      if (enc != nil) {
        [enc endEncoding];
        return YES;
      }
      return NO;
    });
}

int32_t nb_apple_write_gpu(int64_t app_handle, uint32_t surface_id, uint32_t surface_gen,
                           uint32_t storage, BOOL (^encode)(id<MTLCommandBuffer>, id<MTLTexture>)) {
  if (app_handle == 0) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    NbOffscreenSurface *surf = nb_lookup_surface(app, surface_id, surface_gen);
    if (surf == nil || app.commandQueue == nil) {
      return 0;
    }
    // Reserve the GPU gate BEFORE leasing a producer slot so a blocked submit leaks no lease.
    NbGpuSubmitGate *gate = app.gpuGate;
    if (!nb_apple_gpu_submit_begin(gate)) {
      return 0;
    }

    NbSurfaceBacking *leasedBacking = nil;
    id<MTLTexture> leasedTex = nil;
    int32_t leasedSlot = -1;
    uint64_t leaseTok = 0ULL;
    uint64_t leasedGen = 0ULL;

    os_unfair_lock_lock(&surf->_lock);
    NbSurfaceBacking *b = surf.backing;
    if (surf.alive && b != nil && b.storageMode == storage) {
      int32_t s = nb_backing_pick_free_slot_locked(b);
      if (s >= 0) {
        b.producerLeasedSlot = s;
        b.leaseToken += 1ULL;
        leaseTok = b.leaseToken;
        leasedBacking = b;
        leasedGen = b.backingGen;
        leasedSlot = s;
        leasedTex = b.slots[(NSUInteger)s];
      }
    }
    os_unfair_lock_unlock(&surf->_lock);

    if (leasedBacking == nil || leasedTex == nil || leasedSlot < 0) {
      nb_apple_gpu_submit_end(gate);
      return 0;
    }

    BOOL encoded_ok = NO;
    id<MTLCommandBuffer> cb = [app.commandQueue commandBuffer];
    if (cb != nil) {
      if (encode(cb, leasedTex)) {
        os_unfair_lock_lock(&surf->_lock);
        leasedBacking->inFlight[leasedSlot] += 1;
        os_unfair_lock_unlock(&surf->_lock);
        [cb addCompletedHandler:^(__unused id<MTLCommandBuffer> completedCB) {
          os_unfair_lock_lock(&surf->_lock);
          if (leasedBacking->inFlight[leasedSlot] > 0) {
            leasedBacking->inFlight[leasedSlot] -= 1;
          }
          os_unfair_lock_unlock(&surf->_lock);
          nb_apple_gpu_submit_end(gate);
        }];
        // Commit on app.commandQueue strictly BEFORE publishing so subsequent consumer CBs serialize after it.
        [cb commit];
        encoded_ok = YES;
      }
    }
    if (!encoded_ok) {
      nb_apple_gpu_submit_end(gate);
    }

    BOOL published = NO;
    os_unfair_lock_lock(&surf->_lock);
    if (leasedBacking.leaseToken == leaseTok && leasedBacking.producerLeasedSlot == leasedSlot) {
      leasedBacking.producerLeasedSlot = -1;
    }
    if (encoded_ok && surf.alive && surf.backing == leasedBacking &&
        leasedBacking.backingGen == leasedGen) {
      leasedBacking.publishedSlot = leasedSlot;
      surf.revision += 1ULL;
      if (surf.revision == 0ULL) {
        surf.revision = 1ULL;
      }
      published = YES;
    }
    os_unfair_lock_unlock(&surf->_lock);

    if (published) {
      nb_apple_notify_surface_changed(app);
      return 1;
    }
    return 0;
  }
}

int32_t nb_host_surface_debug_state(
    int64_t app_handle, uint32_t surface_id, uint32_t surface_gen, int32_t *out_stats6) {
  if (app_handle == 0 || out_stats6 == NULL) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    NbOffscreenSurface *surf = nb_lookup_surface(app, surface_id, surface_gen);
    if (surf == nil) {
      return 0;
    }
    os_unfair_lock_lock(&surf->_lock);
    NbSurfaceBacking *b = surf.backing;
    if (!surf.alive || b == nil) {
      os_unfair_lock_unlock(&surf->_lock);
      return 0;
    }
    out_stats6[0] = b.publishedSlot;
    out_stats6[1] = b.producerLeasedSlot;
    out_stats6[2] = b->inFlight[0];
    out_stats6[3] = b->inFlight[1];
    out_stats6[4] = b->inFlight[2];
    out_stats6[5] = (int32_t)(b.backingGen & 0x7FFFFFFFULL);
    os_unfair_lock_unlock(&surf->_lock);
    return 1;
  }
}
