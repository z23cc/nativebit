#pragma once

// FBO row zero is the top of the packet, including uploads, scissors and readback.
constexpr const char *prologue = R"glsl(#version 300 es
precision highp float;
precision highp int;
struct Turn { vec4 axes, inv, shifts, bounds; };
layout(std140) uniform Clips {
  uint clipCount, turns, owners; float curve;
  vec4 clipBox[8], clipRadii[8], curves[2];
  Turn turn[4];
};
uniform int mode;
uniform float opacity;
float footprint(vec2 n, uint group) {
  if (group == 0u) return 1.0;
  vec4 m = turn[group-1u].inv;
  return max(length(n.x*m.xz + n.y*m.yw), 1e-30);
}
vec2 footprint(uint group) {
  return vec2(footprint(vec2(1,0),group), footprint(vec2(0,1),group));
}
)glsl";

constexpr const char *vertex = R"glsl(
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
uniform vec4 stroke;
uniform int steps;
out vec4 place, along;
vec2 cubic(vec2 a, vec2 b, vec2 c, vec2 d, float t) {
  float u = 1.0-t;
  return u*u*u*a + 3.0*u*t*(u*b + t*c) + t*t*t*d;
}
// NbStroke and NbQuad share a 64-byte instance stride.
vec2 lineVertex() {
  vec2 a = stroke.xy + box.xy*stroke.zw, b = stroke.xy + box.zw*stroke.zw;
  vec2 c = stroke.xy + corners.xy*stroke.zw, d = stroke.xy + corners.zw*stroke.zw;
  vec4 shape = uintBitsToFloat(style);
  vec2 widths = shape.xy * min(stroke.z, stroke.w);
  float bend = max(length(a-2.0*b+c), length(b-2.0*c+d));
  float pieces = ceil(sqrt(3.0*(bend+max(widths.x,widths.y))));
  int n = bend < 0.01 ? 1 : int(clamp(pieces,1.0,float(steps)));
  int i = min(gl_VertexID >> 1, n);
  float t = float(i)/float(n), u = 1.0-t;
  vec2 v = u*u*(b-a) + 2.0*u*t*(c-b) + t*t*(d-c);
  float widening = 0.5*(widths.y-widths.x)/max(3.0*length(v),1e-3);
  if (dot(v,v) < 1e-8) v = t < 0.5 ? c-a : d-b;
  if (dot(v,v) < 1e-8) v = d-a;
  vec2 dir = length(v) > 0.0 ? normalize(v) : vec2(1,0);
  vec2 normal = vec2(-dir.y,dir.x);
  vec2 pixel = vec2(footprint(normal,turns), footprint(dir,turns));
  float slant = max(inversesqrt(1.0+widening*widening),0.5)/pixel.x;
  float radius = 0.5*mix(widths.x,widths.y,t);
  if (shape.x == shape.y) radius = max(radius,0.5);
  float rate = length(dir/stroke.zw), phase = uintBitsToFloat(shadow.x);
  if (shape.z > 0.0) {
    vec2 last = a;
    for (int k=1; k<=i; ++k) {
      vec2 pt = cubic(a,b,c,d,float(k)/float(n));
      phase += length((pt-last)/stroke.zw);
      last = pt;
    }
  }
  bool start = (shadow.z & 1u) == 0u, end = (shadow.z & 2u) == 0u, caps = shadow.z == 4u;
  float pad = 0.5*pixel.y + (caps ? radius : 0.0);
  float grow = start && i == 0 ? -pad : (end && i == n ? pad : 0.0);
  float first = distance(a,cubic(a,b,c,d,1.0/float(n)));
  float last = distance(d,cubic(a,b,c,d,1.0-1.0/float(n)));
  float x = !start ? pixel.y : (i == 0 ? -pad : first + (i == 1 ? max(grow,0.0) : 1.0));
  float y = !end ? pixel.y : (i == n ? -pad : last + (i == n-1 ? max(-grow,0.0) : 1.0));
  float across = ((gl_VertexID & 1) == 1 ? 1.0 : -1.0) * (radius + 0.5/slant);
  place = vec4(across,radius,vec2(x,y)/(caps ? 1.0 : pixel.y));
  along = vec4(phase+grow*rate,rate*pixel.y,slant,pixel.x);
  shade = vec4(shape.z,shape.z+shape.w,float(caps),0);
  colors.x = shadow.y;
  return cubic(a,b,c,d,t) + grow*dir + across*normal;
}
void emitPoint(vec2 p) {
  if (turns != 0u) {
    Turn m = turn[turns-1u];
    p = p.x*m.axes.xy + p.y*m.axes.zw + m.shifts.xy;
  }
  gl_Position = vec4(2.0 * p / viewport - 1.0, 0, 1);
}
void main() {
  if (mode == -1) { emitPoint(lineVertex()); return; }
  rect = box;
  radii = corners;
  shade = vec4(uintBitsToFloat(shadow.zy), uintBitsToFloat(style.w), spread);
  colors = uvec3(shadowOnly ? uvec2(0) : style.xy, shadow.x);
  lineWidth = max(uintBitsToFloat(style.z), 0.0);
  if (min(rect.z, rect.w) <= 0.0) { gl_Position = vec4(0, 0, 0, 1); return; }
  vec2 margin = max(footprint(turns),vec2(1));
  vec2 lo = rect.xy - margin, hi = rect.xy + rect.zw + margin;
  float pad = ceil(max(shade.z, 0.0) * 3.0) + max(shade.w, 0.0);
  lo += min(shade.xy - pad, vec2(0));
  hi += max(shade.xy + pad, vec2(0));
  vec2 p = mix(lo, hi, vec2(gl_VertexID & 1, gl_VertexID >> 1));
  emitPoint(mode==3?viewport*vec2(gl_VertexID & 1, gl_VertexID >> 1):p);
}
)glsl";

constexpr const char *fragment = R"glsl(
in vec4 place, along;
flat in vec4 rect, radii, shade;
flat in uvec3 colors;
flat in float lineWidth;
uniform bool inset, borderFill;
uniform vec2 textOrigin;
uniform highp sampler2D image;
uniform vec2 tone;
uniform vec4 adjustment, blurSource, tint;
uniform int fillCount, fillKind;
uniform vec4 stops[8], fill;
uniform float offsets[8], fill4;
out vec4 pixel;

float sat(float f) { return clamp(f, 0.0, 1.0); }
)glsl" NB_CURVE_SHADER NB_TONE(vec3) R"glsl(
uniform vec4 fx[29];
uniform highp sampler2D other, pathMask;
#define float2 vec2
#define float3 vec3
#define float4 vec4
#define FXPARAM
#define FXARG
#define FXTEX
#define FXPATH(q) texelFetch(pathMask,ivec2(q),0).a
#define FXREAD(q) fxSrgb(texelFetch(image,ivec2(q),0))
#define FXOTHER(q) fxSrgb(texelFetch(other,ivec2(q),0))
)glsl" NB_FILTER_SHADER R"glsl(
float distanceTo(vec2 p, vec4 box, vec4 r, uint group, out float scale, float bend) {
  vec2 h = box.zw * 0.5;
  p -= box.xy + h;
  vec2 pair = p.x > 0.0 ? r.yz : r.xw;
  float radius = clamp(p.y > 0.0 ? pair.y : pair.x, 0.0, min(h.x, h.y));
  vec2 q = abs(p) - h + radius;
  vec2 normal = q.x > q.y ? vec2(1,0) : vec2(0,1);
  if (min(q.x,q.y) > 0.0) normal = normalize(q);
  scale = 1.0 / footprint(mix(normal,-normal,lessThan(p,vec2(0))),group);
  if (bend>0.0) return nbCurve(abs(p.x)-h.x,abs(p.y)-h.y,radius,min(h.x,h.y),bend);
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
vec2 local(vec2 p, uint group) {
  if (group == 0u) return p;
  Turn m = turn[group-1u];
  return p.x*m.inv.xy + p.y*m.inv.zw + m.shifts.zw;
}
vec2 betweenEdges(vec2 size, uint group) {
  vec2 px = footprint(group);
  return max(size + max(1.0-size,0.0)*clamp(2.0-px,0.0,1.0),0.0)/px;
}
float boxPart(float a, vec2 size, uint group) {
  if (group == 0u) return a;
  vec2 bound = betweenEdges(size, group);
  return min(a, min(bound.x,bound.y));
}
float clipMask(vec2 p) {
  float a = 1.0;
  for (uint i=0u; i<turns; ++i) {
    vec2 at = local(p,i+1u);
    vec4 edge = turn[i].bounds;
    vec2 part = clamp(min(at-edge.xy,edge.zw-at)/footprint(i+1u)+0.5,0.0,1.0);
    part = min(part,betweenEdges(edge.zw-edge.xy,i+1u));
    a *= part.x*part.y;
  }
  for (uint i=0u; i<clipCount; ++i) {
    uint group = (owners >> (4u*i)) & 15u;
    float scale;
    float d = distanceTo(local(p,group),clipBox[i],clipRadii[i],group,scale,curves[i/4u][i%4u]);
    a *= boxPart(sat(0.5-d*scale),clipBox[i].zw,group);
  }
  return a;
}
float dash(float x) {
  return floor(x/shade.y)*shade.x + min(mod(x,shade.y),shade.x);
}
float lineMask() {
  float away = abs(place.x);
  if (shade.z > 0.5) away = length(vec2(away,max(0.0,-min(place.z,place.w))));
  float a = min(sat((place.y-away)*along.z+0.5), 2.0*place.y/along.w);
  if (shade.z < 0.5) a *= sat(min(place.z,0.5)+min(place.w,0.5));
  if (shade.x > 0.0) {
    float rate = max(along.y,1e-30), x = mod(along.x-0.5*rate,shade.y);
    a *= (dash(x+rate)-dash(x))/rate;
  }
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
  if ((mode & 8) != 0) {
    vec4 c = texelFetch(image, min(ivec2(uv * size), ivec2(size) - 1), 0);
    return (mode & 256) != 0 ? vec4(c.rgb * c.a, c.a) : c;
  }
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
  if (c.a > 0.0) c.rgb = nbTone(c.rgb/c.a,tone.x,tone.y)*c.a;
  if (adjustment.w > 0.0 && c.a > 0.0) {
    vec3 l = clamp(c.rgb / c.a, 0.0, 1.0);
    vec3 rgb = mix(1.055 * pow(l, vec3(1.0/2.4)) - 0.055, 12.92*l, lessThanEqual(l, vec3(0.0031308)));
    rgb = mix(rgb, vec3(dot(rgb, vec3(0.2126, 0.7152, 0.0722))), adjustment.z);
    c = premul(vec4(clamp((rgb * adjustment.x - 0.5) * adjustment.y + 0.5, 0.0, 1.0), c.a), 1.0);
  }
  bg.a = opacity > 1e-5 ? sat(bg.a / opacity) : 0.0;
  if (fx[16].y>0.0) {
    c=fxColors(fxSrgb(c));
    c=premul(vec4(c.rgb/max(c.a,0.000001),c.a),1.0);
  }
  return (c + premul(bg, 1.0 - c.a)) * opacity;
}
float erfApprox(float x) {
  float t = 1.0 / (1.0 + 0.3275911 * abs(x));
  float y = ((((1.061405429*t - 1.453152027)*t + 1.421413741)*t - 0.284496736)*t + 0.254829592)*t;
  return sign(x) * (1.0 - y * exp(-x*x));
}
void main() {
  float mask = clipMask(gl_FragCoord.xy);
  vec2 p = local(gl_FragCoord.xy,turns);
  if (mode == -1) {
    pixel = premul(rgba(colors.x), opacity * lineMask() * mask);
    return;
  }
  if (mode == 3) {
    vec2 d = p - rect.xy;
    vec4 fade = clamp(vec4(d,rect.zw-d)/max(radii,0.00001),0.0,1.0);
    fade=mix(vec4(1),fade,greaterThan(radii,vec4(0)));
    if (fx[18].x<0.0 && fx[28].w==0.0) mask*=texelFetch(pathMask,ivec2(gl_FragCoord.xy),0).a;
    vec4 c=fxPass(gl_FragCoord.xy,mask*lineWidth*min(fade.x,fade.z)*min(fade.y,fade.w));
    pixel=premul(vec4(c.rgb/max(c.a,0.000001),c.a),1.0);
    return;
  }
  if (mode == 2) {
    vec2 uv = radii.xy + clamp((p - rect.xy)/rect.zw, 0.0, 1.0)*radii.zw;
    vec4 sampleColor = textureLod(image, uv / vec2(textureSize(image, 0)), 0.0);
    if (colors.y == 4u) { pixel = premul(rgba(colors.x),sampleColor.r * lineWidth * mask); return; }
    float a = sampleColor.a;
    vec4 fg = colors.y == 0u && fillCount > 0 ? gradient(p - textOrigin) : rgba(colors.x);
    if (colors.y >= 2u) {
      fg = vec4(clamp(sampleColor.bgr / max(a, 1e-6), 0.0, 1.0), 1.0);
    } else {
      float l = dot(premul(vec4(fg.rgb, 1), 1.0).rgb, vec3(0.2126, 0.7152, 0.0722));
      a = pow(a, mix(0.46, 1.0, smoothstep(0.0, 0.5, l)));
    }
    pixel = premul(fg, a * lineWidth * mask);
    return;
  }
  float scale;
  float d = distanceTo(p, rect, mode == 1 ? vec4(0) : radii, turns, scale, curve);
  d *= scale;
  float body = boxPart(sat(0.5-d),rect.zw,turns);
  if (mode > 0) {
    if (mode == 1 && turns > 0u) {
      vec2 center = rect.xy + 0.5*rect.zw, span = max(0.5*rect.zw-0.5,0.0);
      p = center + clamp(p-center,-span,span);
    }
    pixel = picture(p - rect.xy, rgba(colors.x)) * body * mask;
    return;
  }
  float inner = boxPart(sat(0.5-d-lineWidth*scale),rect.zw-2.0*lineWidth,turns);
  vec4 bg = fillCount > 0 ? gradient(p - rect.xy - rect.zw * 0.5) : rgba(colors.x);
  if (mode == -2) {
    vec3 under = textureLod(image,(p-blurSource.xy)*blurSource.zw,0.0).rgb;
    bg = vec4(mix(under,tint.rgb,tint.a),opacity);
  }
  pixel = premul(borderFill ? rgba(colors.x) : bg, inner)
        + premul(borderFill ? bg : rgba(colors.y), body - inner);
  if ((colors.z >> 24) != 0u) {
    float delta = inset ? -shade.w - lineWidth : shade.w;
    vec4 box = vec4(rect.xy - delta, max(rect.zw + 2.0 * delta, vec2(0)));
    vec4 r = mix(vec4(0), max(radii + delta, vec4(0)), greaterThan(radii, vec4(0)));
    float edge = distanceTo(p - shade.xy, box, r, turns, scale, curve);
    float dist = edge*scale;
    float cov = shade.z > 0.0 ? sat(0.5 * (1.0 - erfApprox(edge / (1.41421356 * shade.z))))
                             : 1.0 - smoothstep(-0.5, 0.5, dist);
    if (turns != 0u && shade.z <= 0.0) {
      vec2 most = betweenEdges(box.zw,turns);
      cov = max(cov-smoothstep(-0.5,0.5,-min(most.x,most.y)-dist),0.0);
    }
    if (min(box.z, box.w) <= 0.0) cov = 0.0;
    pixel += premul(rgba(colors.z), inset ? (1.0 - cov) * inner : cov * (1.0 - body));
  }
  pixel *= mask;
}
)glsl";
