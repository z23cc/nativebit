import {packBytesU16,unpackU16Bytes} from "./js/nb_wire.mjs";

export function connectClipboard({canvas,wake}) {
  const view = canvas.ownerDocument.defaultView;
  const api = view.navigator.clipboard;
  let closed = false, notify, generation = 0;
  const changed = () => { if (notify) { notify(); wake(); } };
  const finish = (id,done,n,data="") => { if (!closed && id===generation) { done(n,data); wake(); } };
  const error = e => ["NotSupportedError","DataError"].includes(e.name) ? -5 : -2;
  function nb_clip_watch(on, cb) {
    if (!api || !("onclipboardchange" in api)) return 0;
    notify = on ? cb : null;
    api[on ? "addEventListener" : "removeEventListener"]("clipboardchange",changed);
    return 1;
  }
  return {
    imports: {
      nb_clip_watch,
      nb_clip_cancel() { generation++; },
      async nb_clip_write(name,text,html,data,n,done) {
        const id = generation;
        let code = 1;
        try {
          if (!api?.write || !view.ClipboardItem) return finish(id,done,-5);
          const parts = {"text/plain":new Blob([text],{type:"text/plain"}),
                         ["web "+name]:new Blob([unpackU16Bytes(data,n)],{type:name})};
          if (html) parts["text/html"] = new Blob([html],{type:"text/html"});
          await api.write([new view.ClipboardItem(parts)]);
        } catch(e) { code=error(e); }
        finish(id,done,code);
      },
      async nb_clip_read(name,done) {
        const id = generation;
        if (!api?.read || !view.ClipboardItem) return finish(id,done,-5);
        const type="web "+name;
        let n=-1,b="";
        try {
          const item=(await api.read()).find(i=>i.types.includes(type));
          if (item) {
            const blob=await item.getType(type);
            if (blob.size>16777216) n=-4;
            else { b=packBytesU16(new Uint8Array(await blob.arrayBuffer())); n=blob.size; }
          }
        } catch(e) { n=error(e); }
        finish(id,done,n,b);
      },
    },
    dispose() { closed=true; nb_clip_watch(0); },
  };
}
