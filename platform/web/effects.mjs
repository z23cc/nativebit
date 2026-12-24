// The browser side of `WebEffectPort`: programs drawn with one WebGL 2 context into the canvases
// of the app's surfaces. Pass `startApp` a `setup` that returns `connectEffects(context)`, or
// spreads its hooks into those it returns.

// The text between these two is `Effect::source`, whose `i` is the block of `Effect::block`.
const head = `#version 300 es
precision highp float;
precision highp int;
#define float4 vec4
#define atan2(y, x) atan(y, x)
#define SHADE_INPUTS
uniform vec4 i[16];
out vec4 color;
`, tail = `
void main() {
  color = clamp(shade(gl_FragCoord.x / i[0].x, (i[0].y - gl_FragCoord.y) / i[0].y), 0.0, 1.0);
}`, corners = `#version 300 es
void main() { gl_Position = vec4(gl_VertexID == 1 ? 3 : -1, gl_VertexID == 2 ? -3 : 1, 0, 1); }`;

// `effect_state` answers.
const compiling = 0, ready = 1, refused = 2;

export function connectEffects({ renderer, wake }) {
  const effects = new Map();
  let last = 0, losses = 0, canvas = null, gl = null, parallel = null, timer = 0;

  function start() {
    canvas = document.createElement("canvas");
    // Surfaces take straight alpha, and the picture is copied within the task that draws it.
    gl = canvas.getContext("webgl2", { alpha: true, premultipliedAlpha: false, antialias: false, depth: false });
    canvas.addEventListener("webglcontextlost", event => {
      event.preventDefault();
      losses++;
      if (gl) wake();
    });
    canvas.addEventListener("webglcontextrestored", () => { if (gl) wake(); });
  }

  function compile(effect) {
    parallel = gl.getExtension("KHR_parallel_shader_compile");
    const program = effect.program = gl.createProgram();
    for (const [type, text] of [[gl.VERTEX_SHADER, corners], [gl.FRAGMENT_SHADER, head + effect.source + tail]]) {
      const shader = gl.createShader(type);
      gl.shaderSource(shader, text);
      gl.compileShader(shader);
      gl.attachShader(program, shader);
      gl.deleteShader(shader);
    }
    gl.linkProgram(program);
    timer ||= setTimeout(settle, 4);
  }

  // Asking for the result waits for the compiler, so a browser that compiles aside is asked first.
  function settle() {
    timer = 0;
    for (const effect of effects.values()) {
      if (effect.picture) continue;
      const { program } = effect;
      if (gl.isContextLost()) return;
      if (effect.state !== compiling || !program) continue;
      if (parallel && !gl.getProgramParameter(program, parallel.COMPLETION_STATUS_KHR)) {
        timer ||= setTimeout(settle, 4);
        continue;
      }
      if (gl.getProgramParameter(program, gl.LINK_STATUS)) {
        effect.block = gl.getUniformLocation(program, "i");
        effect.state = ready;
      } else if (!gl.isContextLost()) {
        const [, shader] = gl.getAttachedShaders(program);
        effect.reason = (gl.getShaderInfoLog(shader) || gl.getProgramInfoLog(program) || "").slice(0, 500);
        effect.state = refused;
      }
      wake();
    }
  }

  return {
    imports: {
      // Asks the context too: the browser may have yet to say that it is lost.
      effect_device: () => (renderer.boxEffects?.epoch??0) + 2 * losses + (gl?.isContextLost() ? 1 : 0),
      effect_open(source) {
        if (source.startsWith("//nb-picture")) {
          if (!renderer.boxEffects?.compile) return 0;
          const effect={picture:true,state:ready,reason:""};
          effects.set(++last,effect);
          try {renderer.boxEffects.compile(last,source,wake);}
          catch (e) {effect.state=refused; effect.reason=String(e).slice(0,500);}
          return last;
        }
        if (!canvas) start();
        if (!gl || gl.isContextLost()) return 0;
        const effect = { source, state: compiling, reason: "", program: null, block: null };
        effects.set(++last, effect);
        compile(effect);
        return last;
      },
      effect_state: id => effects.get(id)?.state ?? refused,
      effect_reason: id => effects.get(id)?.reason ?? "",
      effect_close(id) {
        if (effects.get(id)?.picture) renderer.boxEffects.forget(id);
        else gl?.deleteProgram(effects.get(id)?.program ?? null);
        effects.delete(id);
      },
      // `packed` holds the floats of the block, two code units each.
      effect_draw(id, surface, gen, packed) {
        const effect = effects.get(id);
        if (effect?.state !== ready || effect.picture) return 0;
        const units = Uint16Array.from(packed, c => c.charCodeAt(0));
        const block = new Float32Array(units.buffer);
        return renderer.writeSurface(surface, gen, target => {
          const { width, height } = target.canvas;
          // Setting a side clears the canvas and makes a new buffer, so it only grows.
          if (canvas.width < width) canvas.width = width;
          if (canvas.height < height) canvas.height = height;
          gl.viewport(0, 0, width, height);
          gl.useProgram(effect.program);
          gl.uniform4fv(effect.block, block);
          gl.drawArrays(gl.TRIANGLES, 0, 3);
          if (gl.isContextLost()) return false;
          target.globalCompositeOperation = "copy";
          target.drawImage(canvas, 0, canvas.height - height, width, height, 0, 0, width, height);
          target.globalCompositeOperation = "source-over";
        });
      },
    },
    dispose() {
      clearTimeout(timer);
      effects.clear();
      const loss = gl?.getExtension("WEBGL_lose_context");
      gl = null;
      loss?.loseContext();
    },
  };
}
