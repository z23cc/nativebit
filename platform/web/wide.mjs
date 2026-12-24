// Opt in before the canvas acquires its first context.
function context(canvas) {
  for (const colorType of ["float16", "unorm8"]) {
    try {
      const target = canvas.getContext("2d", { colorSpace: "display-p3", colorType });
      if (target) return target;
    } catch { /* A browser can reject an unknown format. */ }
  }
  return canvas.getContext("2d");
}

function sample(h) {
  const e = h >> 10 & 31, m = h & 1023;
  return (h >> 15 ? -1 : 1) * (e ? (1024 + m) * 2 ** (e - 25) : m / 16777216);
}

const encode = x => 255 * (x <= .0031308 ? 12.92*x : 1.055*x**(1/2.4) - .055);
const p3 = ctx => ctx.getContextAttributes?.().colorSpace === "display-p3";

function render(ctx, data, ev, kind) {
  const gain = 2**ev;
  function map(v) {
    if (!kind) return v*gain;
    const x = Math.max(0,v*gain);
    return kind === 1 ? x/(1+x) : Math.min(1, x*(2.51*x+.03)/(x*(2.43*x+.59)+.14));
  }
  const { width, height } = ctx.canvas;
  const space = p3(ctx);
  const out = ctx.createImageData(width, height, { colorSpace: space ? "display-p3" : "srgb" });
  const pixels = out.data;
  for (let i = 0; i < pixels.length; i += 4) {
    const a = sample(data[i+3]);
    if (!a) continue;
    const r = map(sample(data[i])/a), g = map(sample(data[i+1])/a), b = map(sample(data[i+2])/a);
    const y = Math.max(1, .2126*r + .7152*g + .0722*b);
    pixels[i] = encode((space ? .822462*r + .177538*g : r)/y);
    pixels[i+1] = encode((space ? .033194*r + .966806*g : g)/y);
    pixels[i+2] = encode((space ? .017083*r + .072397*g + .91052*b : b)/y);
    pixels[i+3] = 255*a;
  }
  ctx.putImageData(out, 0, 0);
}

function shader(canvas) {
  const gl = canvas.getContext("webgl2", { alpha: true, antialias: false });
  if (!gl) return;
  const p = gl.createProgram();
  function add(type, source) {
    const f = gl.createShader(type);
    gl.shaderSource(f, "#version 300 es\n" + source);
    gl.compileShader(f);
    gl.attachShader(p, f);
    gl.deleteShader(f);
  }
  add(gl.VERTEX_SHADER, `void main(){
    gl_Position=vec4(gl_VertexID==1?3.:-1.,gl_VertexID==2?3.:-1.,0.,1.);
  }`);
  add(gl.FRAGMENT_SHADER, `precision highp float;
    uniform highp sampler2D pixels;
    uniform vec4 v;
    out vec4 result;
    void main() {
      vec4 c=texelFetch(pixels,ivec2(gl_FragCoord.x,gl_FragCoord.y),0);
      vec3 x=c.rgb*(v.x/max(c.a,1e-8));
      if (v.y>0.) {
        x=max(x,vec3(0.));
        x=v.y==1.?x/(1.+x):min(vec3(1.),x*(2.51*x+.03)/(x*(2.43*x+.59)+.14));
      }
      x/=max(1.,dot(x,vec3(.2126,.7152,.0722)));
      if(v.z>0.) x=mat3(.822462,.033194,.017083,.177538,.966806,.072397,0.,0.,.91052)*x;
      x=clamp(x,0.,1.);
      result=vec4(mix(1.055*pow(x,vec3(1./2.4))-.055,x*12.92,lessThanEqual(x,vec3(.0031308))),c.a);
    }`);
  gl.linkProgram(p);
  if (!gl.getProgramParameter(p, gl.LINK_STATUS)) return;
  gl.useProgram(p);
  const v = gl.getUniformLocation(p,"v");
  return (ctx, source, ev, kind) => {
    const {width:w,height:h} = ctx.canvas, t = gl.TEXTURE_2D;
    if (gl.isContextLost()) return false;
    if (canvas.width !== w || canvas.height !== h) { canvas.width=w; canvas.height=h; }
    gl.viewport(0,0,w,h);
    if (!source.texture) {
      const tex=gl.createTexture();
      gl.bindTexture(t,tex);
      gl.texParameteri(t,gl.TEXTURE_MIN_FILTER,gl.NEAREST);
      gl.texImage2D(t,0,gl.RGBA16F,w,h,0,gl.RGBA,gl.HALF_FLOAT,source.data);
      if (gl.getError()) { gl.deleteTexture(tex); return false; }
      source.texture=tex;
      source.release=()=>{ gl.deleteTexture(tex); source.texture=source.release=null; };
    }
    gl.bindTexture(t,source.texture);
    gl.uniform4f(v,2**ev,kind,+p3(ctx),h);
    gl.drawArrays(gl.TRIANGLES,0,3);
    // WebKit can treat a P3 drawing buffer as sRGB in drawImage. Tag the straight bytes explicitly.
    const out = ctx.createImageData(w,h,{colorSpace:p3(ctx)?"display-p3":"srgb"});
    gl.readPixels(0,0,w,h,gl.RGBA,gl.UNSIGNED_BYTE,new Uint8Array(out.data.buffer));
    if (gl.getError() || gl.isContextLost()) return false;
    ctx.putImageData(out,0,0);
    return true;
  };
}

function imports(output, main, make, install) {
  let gpu;
  const gamut = globalThis.matchMedia?.("(color-gamut: p3)");
  const hdr = globalThis.matchMedia?.("(dynamic-range: high)");
  let enabled = false;
  return {
    wide_probe(mode, i) {
      enabled = !!mode && p3(output) && p3(main);
      if (i === 0) return +enabled;
      if (i === 1 && gamut) return +gamut.matches;
      if (i === 5 && hdr) return +hdr.matches;
      return -1;
    },
    wide_upload(w, h, packed) {
      if (!(w > 0 && h > 0 && w*h <= 16777216 && packed.length === w*h*4)) return 0n;
      try {
        const data = new Uint16Array(packed.length);
        for (let i = 0; i < data.length; i++) data[i] = packed.charCodeAt(i);
        const canvas = make(w, h);
        let ctx, last, previous;
        const source = { canvas, data, get wide() { return enabled; }, draw([ev,kind]=[0,0]) {
          const key = ev + 64*kind;
          if (last !== key || previous !== enabled) {
            if (previous !== enabled) {
              ctx = enabled ? context(make(w,h)) : canvas.getContext("2d");
              previous = enabled;
            }
            try { gpu ??= shader(make(1,1)) || false; }
            catch { gpu=false; }
            if (!gpu || !gpu(ctx,source,ev,kind)) render(ctx,data,ev,kind);
            last=key;
          }
          return ctx.canvas;
        }};
        return install(source);
      } catch { return 0n; }
    },
  };
}

export const wide = { context, imports };
