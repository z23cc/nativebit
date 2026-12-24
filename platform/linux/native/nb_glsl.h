#pragma once

// FBO row zero is the top of the packet, including uploads, scissors and readback.
constexpr const char *vertex = R"glsl(#version 300 es
precision highp float;
uniform vec2 viewport;
layout(location=0) in vec4 box;
layout(location=1) in vec4 corners;
layout(location=2) in uvec4 style;
layout(location=3) in uvec4 shadow;
flat out vec4 rect, radii, shade;
flat out uvec3 colors;
flat out float lineWidth;
uniform bool shadowOnly;
uniform float spread;
void main() {
  rect = box;
  radii = corners;
  shade = vec4(uintBitsToFloat(shadow.zy), uintBitsToFloat(style.w), spread);
  colors = uvec3(shadowOnly ? uvec2(0) : style.xy, shadow.x);
  lineWidth = max(uintBitsToFloat(style.z), 0.0);
  if (min(rect.z, rect.w) <= 0.0) { gl_Position = vec4(0, 0, 0, 1); return; }
  vec2 lo = rect.xy - 1.0, hi = rect.xy + rect.zw + 1.0;
  float pad = ceil(max(shade.z, 0.0) * 3.0) + max(shade.w, 0.0);
  lo += min(shade.xy - pad, vec2(0));
  hi += max(shade.xy + pad, vec2(0));
  vec2 p = mix(lo, hi, vec2(gl_VertexID & 1, gl_VertexID >> 1));
  gl_Position = vec4(2.0 * p / viewport - 1.0, 0, 1);
}
)glsl";

constexpr const char *fragment = R"glsl(#version 300 es
precision highp float;
precision highp int;
flat in vec4 rect, radii, shade;
flat in uvec3 colors;
flat in float lineWidth;
uniform bool inset, borderFill;
uniform vec2 textOrigin;
uniform highp sampler2D image;
uniform int mode;
uniform float opacity;
uniform vec4 adjustment;
uniform int clipCount, fillCount, fillKind;
uniform vec4 clipBox[8], clipRadii[8], stops[8], fill;
uniform float offsets[8], fill4;
out vec4 pixel;

float sat(float f) { return clamp(f, 0.0, 1.0); }
float distanceTo(vec2 p, vec4 box, vec4 r) {
  vec2 h = box.zw * 0.5;
  p -= box.xy + h;
  vec2 pair = p.x > 0.0 ? r.yz : r.xw;
  float radius = clamp(p.y > 0.0 ? pair.y : pair.x, 0.0, min(h.x, h.y));
  vec2 q = abs(p) - h + radius;
  return min(max(q.x, q.y), 0.0) + length(max(q, vec2(0))) - radius;
}
vec4 rgba(uint v) {
  return vec4(uvec4(v, v >> 8, v >> 16, v >> 24) & 255u) / 255.0;
}
vec4 premul(vec4 c, float mask) {
  vec3 rgb = mix(pow((c.rgb + 0.055) / 1.055, vec3(2.4)), c.rgb / 12.92,
                 lessThanEqual(c.rgb, vec3(0.04045)));
  return vec4(rgb, 1) * (c.a * mask);
}
float clipMask(vec2 p) {
  float a = 1.0;
  for (int i = 0; i < clipCount; ++i)
    a *= sat(0.5 - distanceTo(p, clipBox[i], clipRadii[i]));
  return a;
}
float stripe(float x) {
  return floor(x / fill.z) * fill.y + min(mod(x, fill.z), fill.y);
}
vec4 gradient(vec2 p) {
  float t = fill.x;
  vec2 d = p - fill.yz;
  if (fillKind == 0) t += dot(p, fill.yz);
  if (fillKind == 1) t += length(d * vec2(fill.w, fill4));
  if (fillKind == 2) {
    float turn = d.y != 0.0 ? atan(d.x, -d.y) / 6.28318531
                           : (d.x > 0.0 ? 0.25 : (d.x < 0.0 ? 0.75 : 0.0));
    t = fract(t + turn);
  }
  if (fillKind == 3) {
    float a = mod(t + (p.x + p.y) * 0.70710678 - 0.5, fill.z);
    t = stripe(a + 1.0) - stripe(a);
  }
  vec4 c = stops[0];
  for (int i = 1; i < fillCount; ++i) {
    float a = offsets[i-1], b = offsets[i];
    if (t >= b) c = stops[i];
    else if (t >= a) c = mix(stops[i-1], stops[i], (t-a) / max(b-a, 1e-30));
  }
  return vec4(clamp(c.rgb / max(c.a, 1e-30), 0.0, 1.0), c.a);
}
vec4 tap(ivec2 p, ivec2 last) {
  vec4 c = texelFetch(image, clamp(p, ivec2(0), last), 0);
  return vec4(c.rgb * c.a, c.a);
}
vec4 sampleImage(vec2 uv, vec2 size) {
  if ((mode & 256) == 0) return textureLod(image, uv, 0.0);
  vec2 pos = uv * size - 0.5, f = fract(pos);
  ivec2 b = ivec2(floor(pos)), m = ivec2(size) - 1;
  return mix(mix(tap(b,m), tap(b+ivec2(1,0),m), f.x),
             mix(tap(b+ivec2(0,1),m), tap(b+1,m), f.x), f.y);
}
vec4 picture(vec2 p, vec4 bg) {
  vec2 size = vec2(textureSize(image, 0));
  vec2 uv = clamp(p / rect.zw, 0.0, 1.0);
  if (mode == 1) {
    float a = textureLod(image, (radii.xy + uv * radii.zw) / size, 0.0).r;
    return premul(bg, a * lineWidth);
  }
  if ((mode & 1) != 0) {
    if (any(lessThan(p, vec2(0))) || any(greaterThanEqual(p, size))) return premul(bg, 1.0);
    uv = p / size;
  } else if ((mode & 2) != 0) uv = fract(p / size);
  vec4 c = sampleImage(uv, size);
  if (adjustment.w > 0.0 && c.a > 0.0) {
    vec3 l = clamp(c.rgb / c.a, 0.0, 1.0);
    vec3 rgb = mix(1.055 * pow(l, vec3(1.0/2.4)) - 0.055, 12.92*l, lessThanEqual(l, vec3(0.0031308)));
    rgb = mix(rgb, vec3(dot(rgb, vec3(0.2126, 0.7152, 0.0722))), adjustment.z);
    c = premul(vec4(clamp((rgb * adjustment.x - 0.5) * adjustment.y + 0.5, 0.0, 1.0), c.a), 1.0);
  }
  bg.a = opacity > 1e-5 ? sat(bg.a / opacity) : 0.0;
  return (c + premul(bg, 1.0 - c.a)) * opacity;
}
float erfApprox(float x) {
  float t = 1.0 / (1.0 + 0.3275911 * abs(x));
  float y = ((((1.061405429*t - 1.453152027)*t + 1.421413741)*t - 0.284496736)*t + 0.254829592)*t;
  return sign(x) * (1.0 - y * exp(-x*x));
}
void main() {
  vec2 p = gl_FragCoord.xy;
  if (mode == 2) {
    vec2 uv = radii.xy + clamp((p - rect.xy)/rect.zw, 0.0, 1.0)*radii.zw;
    vec4 sampleColor = textureLod(image, uv / vec2(textureSize(image, 0)), 0.0);
    float a = sampleColor.a;
    vec4 fg = colors.y == 0u && fillCount > 0 ? gradient(p - textOrigin) : rgba(colors.x);
    if (colors.y >= 2u) {
      fg = vec4(clamp(sampleColor.bgr / max(a, 1e-6), 0.0, 1.0), 1.0);
    } else {
      float l = dot(premul(vec4(fg.rgb, 1), 1.0).rgb, vec3(0.2126, 0.7152, 0.0722));
      a = pow(a, mix(0.46, 1.0, smoothstep(0.0, 0.5, l)));
    }
    pixel = premul(fg, a * lineWidth * clipMask(p));
    return;
  }
  float d = distanceTo(p, rect, mode == 1 ? vec4(0) : radii);
  if (mode != 0) {
    pixel = picture(p - rect.xy, rgba(colors.x)) * sat(0.5 - d) * clipMask(p);
    return;
  }
  float body = sat(0.5 - d), inner = sat(0.5 - d - lineWidth);
  vec4 bg = fillCount > 0 ? gradient(p - rect.xy - rect.zw * 0.5) : rgba(colors.x);
  pixel = premul(borderFill ? rgba(colors.x) : bg, inner)
        + premul(borderFill ? bg : rgba(colors.y), body - inner);
  if ((colors.z >> 24) != 0u) {
    float delta = inset ? -shade.w - lineWidth : shade.w;
    vec4 box = vec4(rect.xy - delta, max(rect.zw + 2.0 * delta, vec2(0)));
    vec4 r = mix(vec4(0), max(radii + delta, vec4(0)), greaterThan(radii, vec4(0)));
    float edge = distanceTo(p - shade.xy, box, r);
    float cov = shade.z > 0.0 ? sat(0.5 * (1.0 - erfApprox(edge / (1.41421356 * shade.z))))
                             : 1.0 - smoothstep(-0.5, 0.5, edge);
    if (min(box.z, box.w) <= 0.0) cov = 0.0;
    pixel += premul(rgba(colors.z), inset ? (1.0 - cov) * inner : cov * (1.0 - body));
  }
  pixel *= clipMask(p);
}
)glsl";
