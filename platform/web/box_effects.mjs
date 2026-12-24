// Optional startApp hook. One transparent layer per renderer, reused across sibling groups.
export function boxEffects(makeCanvas, shaper, bounds, kernel, blurRows) {
  let layer, transform, target, room, used, ink;
  // WebKit can defer sampling a canvas until the other shadows have been painted.
  const slots = [];
  function scratch(w,h,source=false) {
    const old = slots[used];
    if (old && source) { old.shape = null; old.globalCompositeOperation = "source-over"; }
    return slots[used++] = old?.canvas.width === w && old.canvas.height === h ? old : makeCanvas(w,h).getContext("2d");
  }
  return {
    reset() { ink = false; used = 0; room = 4194304; },
    accepted(caps) { slots.length = (caps & 8192) && ink ? used || slots.length : 0; ink = false; },
    bend(frame,c,s) {
      const k=s*(1.32-0.32*s), a=1-k, grow=0.29289322/(1-1/Math.sqrt(a+Math.sqrt(1+k*k)));
      c.curve=s;
      c.path=(x,y,w,h,radii) => {
        const path=new Path2D();
        if (w<=0 || h<=0) return path;
        // Sample the boundary of nbCurve in platform/common/nb_visual.h.
        for (let i=0; i<4; ++i) {
          const r=Math.min(radii[i]*grow,w/2,h/2);
          const cx=x+(i===1||i===2 ? w-r : r), cy=y+(i>1 ? h-r : r);
          const n=Math.min(256,Math.ceil(4*Math.sqrt(r))+1);
          for (let j=0; j<=n; ++j) {
            const t=(i+2+j/n)*Math.PI/2, u=Math.cos(t), v=Math.sin(t);
            const d=r*Math.sqrt(2/(a+Math.sqrt(a*a+4*k*(u**4+v**4))));
            path.lineTo(cx+u*d,cy+v*d);
          }
        }
        path.closePath();
        return path;
      };
      if (c.tag===2) for (let i=0;i<c.words[2];++i) frame.quads[c.words[1]+i].path=c.path;
    },
    ink(c,start,end,color,s,dx,dy) {
      ink = true;
      (c.ink ??= []).push([start,end,color,s,dx,dy]);
      c.damage ??= (box,values) => {
        let d = 0;
        for (const row of c.ink) {
          d = Math.max(d, 4*row[3] + Math.max(Math.abs(row[4]),Math.abs(row[5])) + 2);
          values.push(...row);
        }
        d = Math.ceil(d);
        box.x -= d; box.y -= d; box.w += d*2; box.h += d*2;
      };
    },
    text(dest, c, draw, fill) {
      const {words, floats, scale} = c, shape = shaper.get(words[1]), box = bounds(c,shape);
      if (!box?.w || box.w*box.h > room || Math.max(box.w,box.h)>8192) return draw(dest);
      const {x,y,w,h} = box;
      room -= w*h;
      const source = scratch(w,h,true);
      source.setTransform(1,0,0,1,-x,-y);
      source.clearRect(x,y,w,h);
      draw(source);
      let alpha;
      dest.save();
      dest.globalAlpha = 1;
      for (const [start,end,color,s,dx,dy] of c.ink.toReversed()) {
        let step = 1;
        while (step<16 && s>step*4) step*=2;
        const pad = Math.ceil(3*s)+step, cols = Math.ceil((w+2*pad)/step), rows = Math.ceil((h+2*pad)/step);
        if (cols*rows > room || Math.max(cols,rows)>8192) continue;
        room -= cols*rows;
        const tile = scratch(cols,rows);
        const key = [scale,w,h,start,end,s, ...words,JSON.stringify(fill)].join();
        if (tile.shape !== shape || tile.key !== key || tile.isContextLost?.()) {
          alpha ??= source.getImageData(0,0,w,h).data;
          const plane = new Float32Array(cols*rows), line = shape.lines[words[2]];
          const cells = shaper.cellsOf(line);
          for (const cell of cells) {
            if (cell.start<start || cell.start>=end) continue;
            const at = v => Math.round(floats[4] + scale*v) - x;
            const l = Math.min(cell.from,cell.to), r = Math.max(cell.from,cell.to);
            const left = l<=0 ? 0 : Math.max(0,at(l)), right = r>=line.width ? w : Math.min(w,at(r));
            for (let j=0; j<h; j++) for (let k=left; k<right; k++)
              plane[Math.floor((j+pad)/step)*cols+Math.floor((k+pad)/step)] += alpha[4*(j*w+k)+3]/(step*step);
          }
          const weights = s && kernel(s,step);
          const mask = s ? blurRows(blurRows(plane,cols,rows,weights),rows,cols,weights) : plane;
          const pixels = tile.createImageData(cols,rows);
          for (let i=0; i<mask.length; ++i) pixels.data[4*i+3] = mask[i];
          tile.putImageData(pixels,0,0);
          tile.key = key; tile.shape = shape; tile.tint = null;
        }
        if (tile.tint !== color) {
          tile.globalCompositeOperation = "source-in";
          tile.fillStyle = `rgb(${color&255} ${color>>>8&255} ${color>>>16&255})`;
          tile.fillRect(0,0,cols,rows);
          tile.tint = color;
        }
        dest.globalAlpha = (color>>>24)/255;
        dest.drawImage(tile.canvas,x+dx-pad,y+dy-pad,cols*step,rows*step);
      }
      dest.globalAlpha = 1;
      dest.drawImage(source.canvas,x,y);
      dest.restore();
    },
    dispose() {
      target?.getContext("webgl2")?.getExtension("WEBGL_lose_context")?.loseContext();
      slots.length = 0;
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
