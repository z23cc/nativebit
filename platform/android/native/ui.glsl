#version 450
layout(push_constant, std430) uniform Draw {
    vec4 rect;
    vec4 radii;
    uint fill;
    uint border;
    float stroke;
    float blur;
    uint shadow;
    float dy;
    float dx;
    uint reserved;
    vec2 viewport;
    uint turns;
    uint kind;
    uint mask;
    uint color;
    float opacity;
} pc;

#ifdef NB_VERTEX
void main() {
    vec2 lo = pc.rect.xy;
    vec2 hi = lo + pc.rect.zw;
    if (pc.kind == 0u) {
        float pad = 1.0 + ceil(max(0.0, pc.blur) * 3.0);
        lo += min(vec2(0),vec2(pc.dx,pc.dy)) - pad;
        hi += max(vec2(0),vec2(pc.dx,pc.dy)) + pad;
    }
    vec2 position = vec2((gl_VertexIndex & 1) == 0 ? lo.x : hi.x,
                         (gl_VertexIndex & 2) == 0 ? lo.y : hi.y);
    vec2 p = position * 2.0 / pc.viewport - 1.0;
    if (pc.turns == 1u) p = vec2(-p.y,p.x);
    if (pc.turns == 2u) p = -p;
    if (pc.turns == 3u) p = vec2(p.y,-p.x);
    gl_Position = vec4(p,0,1);
}
#else
layout(location=0) out vec4 outColor;
layout(std430,set=0,binding=0) readonly buffer Atlas { uint pixels[]; };

// Invert the swapchain preTransform at the pixel center. Interpolating UI
// coordinates across triangles changes edge coverage when the axes swap.
vec2 logicalCenter(vec2 p) {
    if (pc.turns == 1u) return vec2(p.y, pc.viewport.y - p.x);
    if (pc.turns == 2u) return pc.viewport - p;
    if (pc.turns == 3u) return vec2(pc.viewport.x - p.y, p.x);
    return p;
}

vec3 linearize(vec3 c) {
    return mix(c / 12.92,pow((c + 0.055) / 1.055,vec3(2.4)),greaterThan(c,vec3(0.04045)));
}
vec4 tint(uint packed, float coverage) {
    vec4 c = unpackUnorm4x8(packed);
    return vec4(linearize(c.rgb),1) * (c.a * coverage);
}
float edge(vec2 p, vec2 halfSize) {
    vec2 pair = p.x > 0 ? pc.radii.yz : pc.radii.xw;
    float r = clamp(p.y > 0 ? pair.y : pair.x,0,min(halfSize.x,halfSize.y));
    vec2 d = abs(p) - halfSize + r;
    return min(max(d.x,d.y),0) + length(max(d,vec2(0))) - r;
}
void main() {
    vec2 position = logicalCenter(gl_FragCoord.xy);
    if (pc.kind != 0u) {
        uvec2 size = uvec2(pc.rect.zw);
        uvec2 xy = uvec2(clamp(floor(position-pc.rect.xy),vec2(0),pc.rect.zw-1));
        uint i = xy.y * size.x + xy.x;
        uint word = pixels[pc.mask + i/4u];
        float mask = float((word >> ((i%4u)*8u)) & 255u)/255.0;
        vec4 ink = tint(pc.fill,mask);
        if (pc.kind == 2u) {
            vec4 c = unpackUnorm4x8(pixels[pc.color+i]).bgra;
            if (c.a > 0) ink += vec4(linearize(clamp(c.rgb/c.a,0,1))*c.a,c.a);
        }
        outColor = ink * pc.opacity;
        return;
    }
    vec2 halfSize = pc.rect.zw * 0.5;
    vec2 p = position - (pc.rect.xy + halfSize);
    float sd = edge(p,halfSize);
    float body = clamp(0.5-sd,0,1);
    float inner = clamp(0.5-sd-max(pc.stroke,0),0,1);
    outColor = tint(pc.fill,inner) + tint(pc.border,body-inner);
    if ((pc.shadow >> 24) != 0u && body < 1) {
        float d = edge(p - vec2(pc.dx,pc.dy),halfSize);
        float band = max(0.5,pc.blur*2.0);
        outColor += tint(pc.shadow,(1-body)*(1-smoothstep(-band,band,d)));
    }
}
#endif
