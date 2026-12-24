export function connectSockets({wake}) {
  const live = new Map(), encoder = new TextEncoder(), decoder = new TextDecoder("utf-8",{ignoreBOM:true});
  let serial = 0;
  function open(s, limit, cap, timeout) {
    if (!globalThis.WebSocket) return 0;
    const [url, protocols] = s.split("\n");
    let ws;
    try { ws = new WebSocket(url, protocols ? protocols.split(", ") : []); }
    catch { return -1; }
    ws.binaryType = "arraybuffer";
    const id = ++serial, q = {ws, items:[], used:0};
    q.timeout = () => finish(-2);
    live.set(id,q);
    q.timer = setTimeout(q.timeout,timeout);
    function finish(k,reason="") {
      if (q.end) return;
      clearTimeout(q.timer);
      q.end = [k,encoder.encode(reason)];
      if (ws.readyState < 2) ws.close();
      wake();
    }
    ws.onopen = () => {
      if (q.end) return;
      clearTimeout(q.timer);
      q.open = [3,encoder.encode(ws.protocol)];
      wake();
    };
    ws.onmessage = ({data}) => {
      if (q.end) return;
      const text = typeof data === "string", b = text ? encoder.encode(data) : new Uint8Array(data);
      if (b.length > limit) return finish(-3);
      if (q.items.length >= 1024 || b.length > cap-q.used) return finish(-9);
      q.used += b.length;
      q.items.push([text ? 1 : 2,b]);
      wake();
    };
    ws.onclose = e=>finish(e.code || 1005,e.reason);
    return id;
  }
  function take(id) {
    const q = live.get(id);
    if (!q) return -5;
    const item = q.open || q.items[0] || q.end;
    if (!item) return 0;
    q.value = "";
    const b = item[1];
    for (let i=0;i<b.length;i+=16384) q.value += String.fromCharCode(...b.subarray(i,i+16384));
    return item[0];
  }
  function control(id,k,packed,n) {
    const q = live.get(id);
    if (!q) return -1;
    const {ws} = q;
    if (k===-1) {
      live.delete(id);
      clearTimeout(q.timer);
      ws.onmessage = ws.onopen = ws.onclose = null;
      if (ws.readyState < 2) ws.close();
    } else if (k===-2) {
      if (q.open) q.open = null;
      else q.used -= q.items.shift()[1].length;
      q.value = "";
    } else if (!k) return Math.min(ws.bufferedAmount,2147483647);
    else {
      if (ws.readyState!==1) return -1;
      const b = new Uint8Array(n);
      for (let i=0;i<n;i++) b[i]=packed.charCodeAt(i>>1) >> (8*(i&1));
      if (k>=1000) {
        ws.close(k,decoder.decode(b));
        q.timer = setTimeout(q.timeout,3000);
      }
      else ws.send(k===2 ? b : decoder.decode(b));
    }
    return 0;
  }
  return {imports:{ws_open:open,ws_take:take,ws_data:id=>live.get(id)?.value??"",ws_control:control},
    dispose(){ for (const id of live.keys()) control(id,-1); }};
}
