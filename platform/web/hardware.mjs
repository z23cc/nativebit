export function connectHardware({canvas, wake}) {
  const nav = canvas.ownerDocument.defaultView.navigator, links = new Map();
  let serial = 0;
  const off = b => (b[0] >> 4) === 8 || ((b[0] >> 4) === 9 && !b[2]);
  function devices(s,k) {
    const hid=!(k&1), api=hid?nav.hid:nav.serial;
    if (!api) return false;
    if (k>=5 && nav.userActivation && !nav.userActivation.isActive) {s.push(-2);return true;}
    let device,reader,writer,opened=false;
    const valid=(p,kind,id,n)=>p.collections.some(c=>c[kind+"Reports"]?.some(r=>
      r.reportId===id && (n==null || Math.ceil(r.items.reduce((sum,x)=>sum+x.reportSize*x.reportCount,0)/8)===n)));
    const disconnected=e=>{if ((e.device??e.target)===device) s.push(-1);};
    const input=e=>{
      if(valid(device,"input",e.reportId,e.data.byteLength)) s.push(6,[e.reportId,...new Uint8Array(e.data.buffer,e.data.byteOffset,e.data.byteLength)]);
      else s.push(-1);
    };
    async function close() {
      api.removeEventListener("disconnect",disconnected);
      if (!opened) return;
      opened=false;
      if (hid) device.removeEventListener("inputreport",input);
      try { await reader?.cancel(); } catch {}
      try { await writer?.abort(); writer?.releaseLock(); } catch {}
      await device.close().catch(()=>{});
    }
    s.stop=()=>void close();
    const scan=async()=>{
      const devices=await (k===3?api.getPorts():k===4?api.getDevices():k===5?api.requestPort().then(p=>[p]):api.requestDevice({filters:[]}));
      if (s.dead) return;
      if(k>=5 && !devices.length) return s.push(-2);
      const entries=[];
      for(const p of devices){
        const info=hid?p:p.getInfo();
        for(const c of hid?p.collections:[{}]) entries.push([p,info.vendorId??info.usbVendorId,info.productId??info.usbProductId,c.usagePage,c.usage]);
      }
      s.push(1,new TextEncoder().encode(entries.map(([_,...a],i)=>[i,...a.map(x=>x||0)].join("\t")).join("\n")));
      api.addEventListener("disconnect",disconnected);
      async function open(f,baud){
        if(hid){
          if(device.collections.some(c=>c.usagePage===7 || c.usagePage===1 && [1,2,6,7].includes(c.usage))) return s.push(-2);
          await device.open(); opened=true;
          if (s.dead) return close();
          device.addEventListener("inputreport",input);
          return s.push(2);
        }
        await device.open({baudRate:baud,dataBits:7+(f&1),stopBits:1+((f>>1)&1),parity:["none","even","odd"][(f>>2)&3],flowControl:f&16?"hardware":"none"}); opened=true;
        if (s.dead) return close();
        if(f&480) await device.setSignals({dataTerminalReady:f&96?!!(f&64):undefined,requestToSend:f&384?!!(f&256):undefined});
        if (s.dead) return close();
        writer=device.writable.getWriter(); reader=device.readable.getReader(); s.push(2);
        try {
          while(!s.dead){
            const {value,done}=await reader.read();
            if(done) break;
            for(let i=0;i<value.length;i+=65536) s.push(3,value.slice(i,i+65536));
          }
        } finally { reader.releaseLock(); s.push(-1); }
      }
      s.send=(op,b,t)=>{
        if(op>=1024){
          if(device) throw Error();
          device=entries[Number(new TextDecoder().decode(b))][0];
          open(op,t).catch(()=>s.push(-2)); return;
        }
        const id=b[0], body=b.subarray(1);
        if(hid && !valid(device,op===12?"output":"feature",id,op===14?null:body.length)) throw Error();
        const result=op===11?writer.write(b):op===12?device.sendReport(id,body):
          op===13?device.sendFeatureReport(id,body):device.receiveFeatureReport(id);
        result.then(r=>r?s.push(7,[id,...new Uint8Array(r.buffer,r.byteOffset,r.byteLength)]):s.push(8)).catch(()=>s.push(-1));
      };
    };
    scan().catch(()=>s.push(-2)); return true;
  }
  function midi(s, sysex) {
    nav.requestMIDIAccess({sysex}).then(a => {
      if (s.dead) return;
      const list = () => {
        s.push(1);
        if (s.port?.state === "disconnected") s.push(-1);
      };
      s.snapshot = () => {
        const ports = [...a.inputs.values(), ...a.outputs.values()];
        return new TextEncoder().encode(ports.map(p =>
          (p.type === "input" ? "I" : "O")+p.id+"\t"+(p.name||"").replace(/[\t\r\n]/g," ")).join("\n"));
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
      if (k<=2 && !nav.requestMIDIAccess) return 0;
      const q=[], s={q,lost:0,push(code,b=[],at=0) {
        if (s.dead) return;
        if (code===1) {const old=q.find(e=>e.code===1); if(old){old.b=b;return;}}
        if (q.length===256) {
          const i=q.findIndex(x=>x.code===6 || (x.code===3 && (k>2 || !off(x.b))));
          s.lost++;
          if (i<0 && code===3 && (k>2 || !off(b))) return;
          q.splice(Math.max(i,0),1);
        }
        if (q.push({code,b,at})===1) wake();
      }};
      if(k<=2) midi(s,k===2); else if(!devices(s,k)) return 0;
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
      if (e.code===1 && s.snapshot) e.b=s.snapshot();
      s.value=performance.now()-e.at;
      let out=String.fromCharCode(e.code+16);
      for(let i=0;i<e.b.length;i+=8192) out+=String.fromCharCode(...e.b.slice(i,i+8192));
      return out;
    }
  }};
}
