export function connectHardware({canvas, wake}) {
  const nav = canvas.ownerDocument.defaultView.navigator, links = new Map();
  let serial = 0;
  const off = b => (b[0] >> 4) === 8 || ((b[0] >> 4) === 9 && !b[2]);
  function midi(s, sysex) {
    nav.requestMIDIAccess({sysex}).then(a => {
      if (s.dead) return;
      const list = () => {
        const ports = [...a.inputs.values(), ...a.outputs.values()];
        s.push(1,new TextEncoder().encode(ports.map(p =>
          (p.type === "input" ? "I" : "O")+p.id+"\t"+(p.name||"").replaceAll("\n"," ")).join("\n")));
        if (s.port?.state === "disconnected") s.push(-1);
      };
      a.addEventListener("statechange", list); list();
      s.send = (op,b,t) => {
        if (!op) return s.port.send(b,performance.now()+t);
        const p = s.port = (op===1?a.inputs:a.outputs).get(new TextDecoder().decode(b));
        p.open().then(() => {
          if (s.dead) return p.close();
          s.push(2);
          if (op===1) p.onmidimessage = e => s.push(3,e.data,e.timeStamp);
        }).catch(()=>s.push(-1));
      };
      s.stop = mask => {
        a.removeEventListener("statechange",list);
        const p=s.port; if (!p) return;
        try {
          if (p.clear) p.clear(); else p.onmidimessage=null;
          for (let c=0;c<16;c++) if (mask & (1<<c)) p.send([176+c,123,0]);
        } finally { p.close().catch(()=>{}); }
      };
    }).catch(()=>s.push(-2));
  }
  function hw_close(h,mask) {
    const s=links.get(h);
    if (s) { s.dead=true; links.delete(h); try { s.stop?.(mask); } catch {} }
  }
  return {dispose(){for (const h of links.keys()) hw_close(h,65535);}, imports:{
    hw_close,
    hw_start(k,id,f) {
      if (k>2 || !nav.requestMIDIAccess) return 0;
      const q=[], s={q,lost:0,push(code,b=[],at=0) {
        if (s.dead) return;
        if (q.length===256) {
          const i=q.findIndex(x=>x.code===3 && !off(x.b));
          s.lost++;
          if (i<0 && code===3 && !off(b)) return;
          q.splice(Math.max(i,0),1);
        }
        if (q.push({code,b,at})===1) wake();
      }};
      midi(s,k===2);
      links.set(++serial,s); return serial;
    },
    hw_send(h,op,str,n,t) {
      const b=Uint8Array.from({length:n},(_,i)=>str.charCodeAt(i>>1) >> (8*(i&1)));
      try { links.get(h).send(op,b,t); return 1; } catch { return 0; }
    },
    hw_meta:h=>links.get(h).value,
    hw_read(h) {
      const s=links.get(h); if (!s) return "";
      if (s.lost) { s.value=s.lost; s.lost=0; return String.fromCharCode(20); }
      const e=s.q.shift(); if (!e) return "";
      s.value=performance.now()-e.at;
      let out=String.fromCharCode(e.code+16);
      for(let i=0;i<e.b.length;i+=8192) out+=String.fromCharCode(...e.b.slice(i,i+8192));
      return out;
    }
  }};
}
