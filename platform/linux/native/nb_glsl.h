#pragma once

// FBO row zero is the top of the packet, including uploads, scissors and readback.
constexpr const char *vertex = R"glsl(#version 300 es
precision highp float;
uniform vec2 viewport;
uniform vec4 rect;
uniform vec4 shade;
void main() {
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
uniform vec4 rect, radii, shade;
uniform uvec3 colors;
uniform float lineWidth;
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
float erfApprox(float x) {
  float t = 1.0 / (1.0 + 0.3275911 * abs(x));
  float y = ((((1.061405429*t - 1.453152027)*t + 1.421413741)*t - 0.284496736)*t + 0.254829592)*t;
  return sign(x) * (1.0 - y * exp(-x*x));
}
void main() {
  vec2 p = gl_FragCoord.xy;
  float d = distanceTo(p, rect, radii);
  float body = sat(0.5 - d), inner = sat(0.5 - d - lineWidth);
  pixel = premul(rgba(colors.x), inner) + premul(rgba(colors.y), body - inner);
  if ((colors.z >> 24) != 0u) {
    float edge = distanceTo(p - shade.xy, rect, radii);
    float cov = shade.z > 0.0 ? sat(0.5 * (1.0 - erfApprox(edge / (1.41421356 * shade.z))))
                             : 1.0 - smoothstep(-0.5, 0.5, edge);
    pixel += premul(rgba(colors.z), cov * (1.0 - body));
  }
}
)glsl";
