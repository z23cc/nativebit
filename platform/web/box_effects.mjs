// Optional startApp hook. Two transparent layers per renderer, reused across sibling groups.
export function boxEffects(makeCanvas, shaper, bounds, kernel, blurRows) {
  let transform, target, room, used, ink;
  // WebKit can defer sampling a canvas until the other shadows have been painted.
  const slots = [], layers = [];
  function scratch(w,h,source=false) {
    const old = slots[used];
    if (old && source) { old.shape = null; old.globalCompositeOperation = "source-over"; }
    return slots[used++] = old?.canvas.width === w && old.canvas.height === h ? old : makeCanvas(w,h).getContext("2d");
  }
  return {
    epoch: 0,
    compile(id,source,wake) {
      if (!target) {
        target=makeCanvas(1,1);
        target.addEventListener("webglcontextlost",event=>event.preventDefault());
        target.addEventListener("webglcontextrestored",()=>{transform=null;});
      }
      if (!target.pictureWake) {
        target.pictureWake=wake;
        for (const name of ["webglcontextlost","webglcontextrestored"])
          target.addEventListener(name,()=>{this.epoch+=2;wake();});
      }
      transform??=pictureFilter(target,kernel);
      transform.compile(id,source);
    },
    forget(id) {transform?.forget?.(id);},
    readPicture(c,i,at,u,f,len) {
      const owner=u(at+12)+"/"+u(at+16);
      const id=u(at+8),flags=u(at+20),progress=f(at+24),n=u(at+28);
      const prev=flags>>8&15, from=flags>>12&15, dst=flags>>>16;
      const valid=k=>!k || k>=6 && k<12 && k!==dst && Math.floor(k/3)===Math.floor(dst/3);
      const fail=()=>{throw new RangeError("invalid picture record");};
      if (!id || !(u(at+12)|u(at+16)) || !(flags&255) || (flags&255)>31 ||
          !valid(prev) || !valid(from) || !(dst===2 || dst>=6 && dst<12) ||
          !(progress>=0 && progress<=1) || n<4 || n>64 || n%4) fail();
      const data=new Float32Array(72);
      for(let j=0;j<n;j+=6) {
        at+=32;
        if(at+32>len || u(at)!==i || u(at+4)!==8) fail();
        for(let k=0;k<6;k++) {
          const v=f(at+8+4*k);
          if(!(Math.abs(v)<=1e6) || (j+k>=n && v!==0)) fail();
          data[j+k]=v;
        }
      }
      if(at+32<len && u(at+32)===i && u(at+36)!==5) fail();
      c.picture={owner,id,flags,progress,data,prev,from,dst};
      return at;
    },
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
      layers.length = 0;
      target = transform = null;
    },
    picture(surface, { f, p }, ops) {
      try {
        if (!target) {
          target = makeCanvas(1, 1);
          target.addEventListener("webglcontextlost", event => event.preventDefault());
          target.addEventListener("webglcontextrestored", () => { transform = null; });
        }
        transform ??= pictureFilter(target,kernel);
        return transform && transform(surface, f, p, ops) || surface.canvas;
      } catch {
        return surface.canvas;
      }
    },
    begin(width, height, depth) {
      const layer=layers[depth]??=makeCanvas(width,height);
      if (layer.width !== width || layer.height !== height) {
        layer.width = width;
        layer.height = height;
      }
      const ctx = layer.getContext("2d");
      if (!ctx || ctx.isContextLost?.()) return null;
      if (ctx.reset) ctx.reset();
      else layer.width = width;
      return ctx;
    },
    end(output, ctx, [x, y, w, h, left, top, right, bottom, opacity], {ops,blend,mask:points,odd,plane,picture}) {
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
      if (points) {
        const path=new Path2D();
        for (const [move,u,v] of points) {
          const p=plane, d=p && p[6]*u+p[7]*v+p[8];
          path[move?"moveTo":"lineTo"](p?(p[0]*u+p[1]*v+p[2])/d:x+u*w,p?(p[3]*u+p[4]*v+p[5])/d:y+v*h);
        }
        output.clip(path,odd?"evenodd":"nonzero");
      }
      output.globalAlpha = opacity;
      if (blend) output.globalCompositeOperation="source-over multiply screen overlay darken lighten color-dodge color-burn hard-light soft-light difference exclusion hue saturation color luminosity".split(" ")[blend];
      const layer=ctx.canvas;
      // WebKit's native soft-light differs from W3C by 8/255 on #4080c0 under #c06040.
      const backdrop=blend===9 ? output.canvas : null;
      const filtered=plane||backdrop||picture||ops?.some(op=>op[0]) ? this.picture({canvas:layer,backdrop,plane,picture,behind:output.canvas,box:[x,y,w,h]},{},ops) : layer;
      if (backdrop && filtered!==layer) output.globalCompositeOperation="source-over";
      output.drawImage(filtered,0,0);
      output.restore();
    },
  };
}

// Cache the last filtered revision. Only renderer-owned surfaces have reliable revision numbers.
function pictureFilter(target,kernel) {
  const gl = target.getContext("webgl2", { preserveDrawingBuffer: true, antialias: false });
  if (!gl) return false;
  const program = gl.createProgram();
  function attach(kind, source,owner=program) {
    const shader = gl.createShader(kind);
    gl.shaderSource(shader, "#version 300 es\n" + source);
    gl.compileShader(shader);
    gl.attachShader(owner, shader);
    gl.deleteShader(shader);
  }
  attach(gl.VERTEX_SHADER, `
    void main() {
      gl_Position = vec4(gl_VertexID == 1 ? 3. : -1., gl_VertexID == 2 ? 3. : -1., 0., 1.);
    }`);
  attach(gl.FRAGMENT_SHADER, `
    precision highp float;
    uniform highp sampler2D picture, other;
    uniform vec4 fx[29];
    out vec4 result;
    #define FXPARAM
    #define FXARG
    #define FXTEX
    #define FXPATH(q) 1.0
    #define FXREAD(q) texelFetch(picture,ivec2(q),0)
    #define FXOTHER(q) texelFetch(other,ivec2(q),0)
    // Generated from platform/common/nb_filters.h by test_web_js_unit.mjs --shader.
    float fxChannel(float b,float s,int k) {  float h=2.0*b*s, l=b+s-b*s, r=2.0*l-1.0;  float value=k==10?abs(b-s):b+s-h;  if (k==1) value=b*s;  if (k==2) value=l;  if (k==3) value=b<=0.5?h:r;  if (k==4) value=min(b,s);  if (k==5) value=max(b,s);  if (k==6) value=b<=0.0?0.0:s>=1.0?1.0:min(1.0,b/(1.0-s));  if (k==7) value=b>=1.0?1.0:s<=0.0?0.0:1.0-min(1.0,(1.0-b)/s);  if (k==8) value=s<=0.5?h:r;  if (k==9) value=b+(2.0*s-1.0)*(s<=0.5?b*(1.0-b):(b<=0.25?((16.0*b-12.0)*b+4.0)*b:sqrt(b))-b);  return value;  }  float fxSat(vec3 x) {return max(x.r,max(x.g,x.b))-min(x.r,min(x.g,x.b));}  vec3 fxBlend(vec3 b,vec3 s,int k) {  vec3 c=k==12||k==14?s:b, weights=vec3(0.3,0.59,0.11);  if (k<=13) c*=fxSat(k==12?b:s)/max(0.000001,fxSat(c));  float y=dot(weights,k==15?s:b);  c+=y-dot(weights,c);  float lo=min(c.r,min(c.g,c.b)), hi=max(c.r,max(c.g,c.b));  if (lo<0.0) c=y+(c-y)*y/(y-lo);  if (hi>1.0) c=y+(c-y)*(1.0-y)/(hi-y);  if (k<12) c=vec3(fxChannel(b.r,s.r,k),fxChannel(b.g,s.g,k),fxChannel(b.b,s.b,k));  return c;  }  vec4 fxColors(vec4 c FXPARAM) {  vec3 x=c.rgb/max(c.a,0.000001);  for (int i=int(fx[16].x);i<int(fx[16].y);++i) {  int k=int(fx[i].x); float t=fx[i].y,y=dot(x,vec3(0.213,0.715,0.072));  if (k==1) c.a*=t;  if (k==2) x*=t;  if (k==3) x=(x-0.5)*t+0.5;  if (k==4) x=y+(x-y)*t;  if (k==5) x=x*(1.0-t)+dot(x,vec3(0.2126,0.7152,0.0722))*t;  if (k==6) x=y+cos(t*0.01745329252)*(x-y)+sin(t*0.01745329252)*vec3(x.b-y,dot(x,vec3(0.143,0.140,-0.283)),y-x.r);  if (k==7) x=x*(1.0-t)+(1.0-x)*t;  if (k==8) x=x*(1.0-t)+t*vec3(dot(x,vec3(0.393,0.769,0.189)),dot(x,vec3(0.349,0.686,0.168)),dot(x,vec3(0.272,0.534,0.131)));  x=clamp(x,0.0,1.0);  }  return vec4(x*c.a,c.a);  }  vec4 fxPass(vec2 pos,float coverage FXPARAM FXTEX) {  int stage=int(fx[16].w),modeId=int(fx[16].z);  float stride=fx[18].x;  vec2 p=floor(pos);  vec4 c=vec4(0.0,0.0,0.0,0.0);  if (stage<=1) {  if (stage==0 && fx[28].w!=0.0) {  vec2 q=pos;  if (fx[28].w<0.0) q.y=fx[18].w-q.y;  vec3 a=fx[26].xyz-q.x*fx[28].xyz,b=fx[27].xyz-q.y*fx[28].xyz;  vec3 h=cross(a,b);  if (abs(h.z)>0.0000001) {  vec2 uv=h.xy/h.z;  if (min(uv.x,uv.y)>=0.0 && max(uv.x,uv.y)<1.0) {  q=fx[17].xy+uv*fx[17].zw;  if (fx[28].w<0.0) q.y=fx[18].w-q.y;  if (stride<0.0) coverage*=FXPATH(floor(q));  q-=0.5;  for (int j=0;j<4;++j) {  vec2 at=floor(q)+vec2(float(j&1),float(j>>1)),wt=1.0-abs(q-at);  if (min(at.x,at.y)>=0.0 && at.x<fx[18].z && at.y<fx[18].w) c+=FXREAD(at)*wt.x*wt.y;  }  }  }  } else c=FXREAD(p);  c=fxColors(c FXARG);  if (stage==0 && coverage>=0.0) c*=coverage;  if (modeId>0) {  vec4 b=FXOTHER(p);  if (b.a>0.0 && c.a>0.0) c.rgb=c.rgb*(1.0-b.a)+fxBlend(b.rgb/b.a,c.rgb/c.a,modeId)*(b.a*c.a);  if (coverage>=0.0) c+=b*(1.0-c.a);  }  } else if (stage==2) {  for (int y=0;y<int(stride);++y) for (int x=0;x<int(stride);++x) {  vec2 uv=p*stride+vec2(float(x),float(y));  if (uv.x<fx[18].z && uv.y<fx[18].w) c+=FXREAD(uv);  }  c/=stride*stride;  } else if (stage<5) {  int r=int(fx[18].y);  for (int x=-r;x<=r;++x) {  vec2 uv=p+(stage==3?vec2(float(x),0.0):vec2(0.0,float(x)));  int i=abs(x);  if (min(uv.x,uv.y)>=0.0 && uv.x*stride<fx[18].z && uv.y*stride<fx[18].w) c+=FXREAD(uv)*fx[19+(i>>2)][i&3];  }  } else {  int i=int(fx[16].y);  vec2 q=(pos-fx[i].zw)/stride-0.5;  for(int j=0;j<4;++j) {  vec2 uv=floor(q)+vec2(float(j&1),float(j>>1)),f=1.0-abs(q-uv);  if (min(uv.x,uv.y)>=0.0 && uv.x*stride<fx[18].z && uv.y*stride<fx[18].w) c+=FXREAD(uv)*f.x*f.y;  }  if (fx[i].x==10.0) {  vec4 top=FXOTHER(p), tint=fx[i+8];  c=top+vec4(tint.rgb,1.0)*(tint.a*c.a*(1.0-top.a));  }  }  return c;  } \
    void main() {result=fxPass(gl_FragCoord.xy,-1.0);}`);
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return false;
  gl.useProgram(program);
  const data=gl.getUniformLocation(program,"fx[0]"), slots=[];
  gl.uniform1i(gl.getUniformLocation(program,"other"),1);
  gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL,true);
  gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL,true);
  let key;
  const programs=new Map();
  function render({canvas,rev,owned,backdrop,plane,box,picture,behind},fields,words,ops=[]) {
    if (gl.isContextLost()) return null;
    const next=owned && [rev,...words,...ops.flat()].join();
    if (next && key===next) return target;
    key=null;
    const {width:w,height:h}=canvas;
    if (target.width!==w) target.width=w;
    if (target.height!==h) target.height=h;
    if (gl.drawingBufferWidth!==w || gl.drawingBufferHeight!==h) return null;
    gl.viewport(0,0,w,h);
    const [left,top,width,height]=box??[0,0,w,h];
    let pad=0;
    for(const [op,v,x,y] of ops) if(op>=9) pad+=Math.ceil(3*v+Math.max(Math.abs(x),Math.abs(y)))+16;
    function slot(index) {
      let t=slots[index];
      if (!t) {
        t=slots[index]={image:gl.createTexture(),fbo:gl.createFramebuffer()};
        gl.bindTexture(gl.TEXTURE_2D,t.image);
        gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MIN_FILTER,gl.NEAREST);
        gl.bindFramebuffer(gl.FRAMEBUFFER,t.fbo);
        gl.framebufferTexture2D(gl.FRAMEBUFFER,gl.COLOR_ATTACHMENT0,gl.TEXTURE_2D,t.image,0);
      }
      if (index && (t.w!==w||t.h!==h)) {
        gl.bindTexture(gl.TEXTURE_2D,t.image);
        gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA,w,h,0,gl.RGBA,gl.UNSIGNED_BYTE,null);
        t.w=w;t.h=h;
      }
      return t;
    }
    let src=slot(0), saved;
    gl.bindTexture(gl.TEXTURE_2D,src.image);
    gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA,gl.RGBA,gl.UNSIGNED_BYTE,canvas);
    if (picture) {
      const {owner,id,flags,progress,data,dst}=picture;
      const valid=k=>k && slots[k]?.owner===owner && slots[k].w===w && slots[k].h===h ? k : 0;
      const prev=valid(picture.prev),from=valid(picture.from);
      const shader=programs.get(id);
      if(!shader) return null;
      gl.useProgram(shader);
      data.set([...box,w,h,progress,+!!prev],64);
      gl.uniform4fv(gl.getUniformLocation(shader,"i[0]"),data);
      const out=slot(dst);
      out.owner=owner;
      if(flags&2) {
        gl.bindTexture(gl.TEXTURE_2D,slot(5).image);
        gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA,gl.RGBA,gl.UNSIGNED_BYTE,behind);
      }
      gl.bindFramebuffer(gl.FRAMEBUFFER,out.fbo);
      gl.disable(gl.SCISSOR_TEST);gl.clear(gl.COLOR_BUFFER_BIT);gl.enable(gl.SCISSOR_TEST);
      gl.scissor(left,h-top-height,width,height);
      for(const k of [0,1,2,3]) {
        gl.activeTexture(gl.TEXTURE0+k);
        gl.bindTexture(gl.TEXTURE_2D,slot([0,flags&2?5:0,prev,from][k]).image);
      }
      gl.drawArrays(gl.TRIANGLES,0,3);
      gl.activeTexture(gl.TEXTURE0);
      gl.useProgram(program);
      src=out;
    }
    const fx=new Float32Array(116);
    if (plane) {
      fx.set(box,68);
      for(let i=0;i<3;++i) fx.set(plane.slice(i*3,i*3+3),104+4*i);
      fx[115]=-1;
    }
    fx.set([w,h],74);
    function pass(stage,begin,end) {
      let dst=null;
      if(stage) for(let n=0;;n++) {dst=slot(n);if(dst!==src&&dst!==saved)break;}
      gl.bindFramebuffer(gl.FRAMEBUFFER,dst?.fbo??null);
      gl.activeTexture(gl.TEXTURE1);
      gl.bindTexture(gl.TEXTURE_2D,(saved??src).image);
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D,src.image);
      fx.set([begin,end,!stage&&backdrop?9:0,stage],64);
      const d=stage>=2&&stage<=4 ? fx[72] : 1;
      gl.disable(gl.SCISSOR_TEST);
      gl.clear(gl.COLOR_BUFFER_BIT);
      gl.enable(gl.SCISSOR_TEST);
      const x=Math.floor((left-pad)/d), y=Math.floor((h-top-height-pad)/d);
      if(stage || !plane) gl.scissor(x,y,Math.ceil((left+width+pad)/d)-x,Math.ceil((h-top+pad)/d)-y);
      else gl.scissor(0,0,w,h);
      gl.uniform4fv(data,fx);
      gl.drawArrays(gl.TRIANGLES,0,3);
      src=dst;
    }
    if (fields?.[4]) {
      fx.set([2,fields[5],0,0,3,fields[6],0,0,5,fields[7]]);
      pass(ops.length?1:0,0,3);
    }
    let begin=0;
    for(let i=0;i<ops.length;i++) {
      const [op,v,x,y,c]=ops[i];
      fx.set([op,v,x,-y],4*i);
      if (op<9) continue;
      if (begin<i) pass(1,begin,i);
      saved=src;
      let step=1;
      while(step<16&&v>4*step) step*=2;
      const weights=v?kernel(v,step):[1];
      fx.set([step,weights.length-1],72);
      fx.set(weights,76);
      fx.set([0,8,16,24].map(b=>(c>>>b&255)/255),32+4*i);
      for(let j=2;j<=5;j++) pass(j,i,i);
      begin=i+1;
      saved=null;
    }
    if (backdrop) {
      saved=slot(src===slots[0]?1:0);
      gl.bindTexture(gl.TEXTURE_2D,saved.image);
      gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA,gl.RGBA,gl.UNSIGNED_BYTE,backdrop);
    }
    if (picture || plane || ops.length) pass(0,begin,ops.length);
    if (gl.getError() !== gl.NO_ERROR || gl.isContextLost()) return null;
    if (owned) key = next;
    return target;
  }
  render.forget=id=>{gl.deleteProgram(programs.get(id)??null);programs.delete(id);};
  render.compile=(id,source)=>{
    const shader=gl.createProgram();
    attach(gl.VERTEX_SHADER,"void main(){gl_Position=vec4(gl_VertexID==1?3:-1,gl_VertexID==2?3:-1,0,1);}",shader);
    attach(gl.FRAGMENT_SHADER,`
precision highp float;
precision highp int;
precision highp sampler2D;
#define float2 vec2
#define float4 vec4
#define atan2(y,x) atan(y,x)
#define SHADE_INPUTS
#define PICTURE_INPUTS sampler2D image,
#define IMAGE_ARG(t) t,
#define READ_IMAGE(p) texelFetch(image,ivec2(p.x,i[17].y-1.0-p.y),0)
uniform vec4 i[18];
uniform sampler2D tex0,tex1,tex2,tex3;
out vec4 color;
${source}
void main(){
  vec2 uv=(vec2(gl_FragCoord.x,i[17].y-gl_FragCoord.y)-i[16].xy)/i[16].zw;
  vec4 c=clamp(shade(uv.x,uv.y),0.0,1.0);
  color=vec4(c.rgb*c.a,c.a);
}`,shader);
    gl.linkProgram(shader);
    if (!gl.getProgramParameter(shader,gl.LINK_STATUS)) {
      const error=gl.getAttachedShaders(shader).map(s=>gl.getShaderInfoLog(s)).join()+gl.getProgramInfoLog(shader);
      gl.deleteProgram(shader);
      throw Error(error);
    }
    gl.useProgram(shader);
    for (let j=0;j<4;j++) gl.uniform1i(gl.getUniformLocation(shader,"tex"+j),j);
    programs.set(id,shader);
    gl.useProgram(program);
  };
  return render;
}
