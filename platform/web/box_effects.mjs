// Optional startApp hook. One transparent layer per renderer, reused across sibling groups.
export function boxEffects(makeCanvas) {
  let layer, transform, target;
  return {
    dispose() {
      target?.getContext("webgl2")?.getExtension("WEBGL_lose_context")?.loseContext();
      target = layer = transform = null;
    },
    picture(surface, { f, p }) {
      try {
        if (!target) {
          target = makeCanvas(1, 1);
          target.addEventListener("webglcontextlost", event => event.preventDefault());
          target.addEventListener("webglcontextrestored", () => { transform = null; });
        }
        transform ??= pictureFilter(target);
        return transform && transform(surface, f, p) || surface.canvas;
      } catch {
        return surface.canvas;
      }
    },
    begin(width, height) {
      if (!layer) layer = makeCanvas(width, height);
      else if (layer.width !== width || layer.height !== height) {
        layer.width = width;
        layer.height = height;
      }
      const ctx = layer.getContext("2d");
      if (!ctx || ctx.isContextLost?.()) return null;
      if (ctx.reset) ctx.reset();
      else layer.width = width;
      return ctx;
    },
    end(output, ctx, [x, y, w, h, left, top, right, bottom, opacity]) {
      ctx.globalCompositeOperation = "destination-in";
      function mask(ax, ay, bx, by, size, start, end) {
        if (!start && !end) return;
        const gradient = ctx.createLinearGradient(ax, ay, bx, by);
        if (start) gradient.addColorStop(0, "transparent");
        gradient.addColorStop(start / size, "black");
        gradient.addColorStop(1 - end / size, "black");
        if (end) gradient.addColorStop(1, "transparent");
        ctx.fillStyle = gradient;
        ctx.fillRect(x, y, w, h);
      }
      mask(x, y, x + w, y, w, left, right);
      mask(x, y, x, y + h, h, top, bottom);
      if (ctx.isContextLost?.()) throw new DOMException("Lost group", "InvalidStateError");
      output.save();
      output.globalAlpha = opacity;
      output.drawImage(layer, 0, 0);
      output.restore();
    },
  };
}

// Cache the last filtered revision. Only renderer-owned surfaces have reliable revision numbers.
function pictureFilter(target) {
  const gl = target.getContext("webgl2", { preserveDrawingBuffer: true, antialias: false });
  if (!gl) return false;
  const program = gl.createProgram();
  function attach(kind, source) {
    const shader = gl.createShader(kind);
    gl.shaderSource(shader, "#version 300 es\n" + source);
    gl.compileShader(shader);
    gl.attachShader(program, shader);
    gl.deleteShader(shader);
  }
  attach(gl.VERTEX_SHADER, `
    void main() {
      gl_Position = vec4(gl_VertexID == 1 ? 3. : -1., gl_VertexID == 2 ? 3. : -1., 0., 1.);
    }`);
  attach(gl.FRAGMENT_SHADER, `
    precision highp float;
    uniform sampler2D picture;
    uniform vec3 adjust;
    out vec4 result;
    void main() {
      vec4 c = texelFetch(picture, ivec2(gl_FragCoord.xy), 0);
      vec3 rgb = mix(c.rgb, vec3(dot(c.rgb, vec3(0.2126, 0.7152, 0.0722))), adjust.z);
      rgb = (rgb * adjust.x - 0.5) * adjust.y + 0.5;
      result = vec4(clamp(rgb, 0., 1.) * c.a, c.a);
    }`);
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return false;
  gl.useProgram(program);
  const adjust = gl.getUniformLocation(program, "adjust");
  gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
  gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
  let key;
  return (surface, fields, words) => {
    const { canvas, rev, owned } = surface;
    if (gl.isContextLost()) return null;
    const next = [rev, words[0], words[1], ...fields.slice(5,8)].join();
    if (owned && key === next) return target;
    key = null;
    if (target.width !== canvas.width) target.width = canvas.width;
    if (target.height !== canvas.height) target.height = canvas.height;
    if (gl.drawingBufferWidth !== canvas.width || gl.drawingBufferHeight !== canvas.height) return null;
    gl.viewport(0, 0, canvas.width, canvas.height);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, canvas);
    gl.uniform3f(adjust, fields[5], fields[6], fields[7]);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
    if (gl.getError() !== gl.NO_ERROR || gl.isContextLost()) return null;
    if (owned) key = next;
    return target;
  };
}
