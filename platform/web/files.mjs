import {storeKey} from "./store.mjs";

export function connectFiles({canvas, wake}, app) {
  const storage = canvas.ownerDocument.defaultView.navigator.storage;
  const jobs = new Map(), replies = [];
  let serial = 0, tail = Promise.resolve();
  function parts(path) {
    const names = path.split("/");
    if (/[\\:\0]/.test(path) || names.some(s => !s || s === "." || s === "..")) throw -1;
    return names;
  }
  async function run(j) {
    const {op, path, other, limit, count, offset} = j;
    if (op === "watch" || !storage?.getDirectory) throw -10;
    if (!app || !/^[A-Za-z0-9_.-]+$/.test(app)) throw -1;
    const names = parts(path), dst = other && parts(other);
    const root = await (await storage.getDirectory()).getDirectoryHandle(storeKey(app), {create:true});
    const directory = async names => {
      let d = root;
      for (const name of names) d = await d.getDirectoryHandle(name);
      return d;
    };
    if (op === "folder") {
      await root.getDirectoryHandle(path, {create:true});
      return [0,path];
    }
    if (op === "list") {
      j.iter ??= (await directory(dst ? names.concat(dst) : names)).values();
      const rows = [];
      let room = limit;
      while (!j.closed) {
        const entry = j.peek ?? await j.iter.next();
        j.peek = null;
        if (entry.done) return [0,rows.join("\0")];
        if (rows.length === count) { j.peek = entry; return [1,rows.join("\0")]; }
        const {kind,name} = entry.value;
        room -= new TextEncoder().encode(name).length;
        if (room < 0) throw -7;
        rows.push(kind[0] + name);
      }
      return;
    }
    const name = names.pop(), dir = await directory(names);
    if (j.closed) return;
    if (op === "mkdir") {
      try { await dir.getDirectoryHandle(name); throw -3; }
      catch (e) { if (e.name !== "NotFoundError") throw e; }
      await dir.getDirectoryHandle(name,{create:true});
    } else if (op === "remove") await dir.removeEntry(name);
    else {
      const write = op === "write" || op === "append";
      let handle;
      try { handle = await dir.getFileHandle(name,{create:write}); }
      catch (e) {
        if (e.name !== "TypeMismatchError") throw e;
        if (op === "info") return [0,"d 0 0"];
        if (op !== "rename") throw -5;
        handle = await dir.getDirectoryHandle(name);
      }
      if (op === "rename") {
        if (!handle.move) throw -10;
        const dest = dst.pop();
        await handle.move(await directory(dst),dest);
        return [0,""];
      }
      const file = await handle.getFile();
      if (op === "info") return [0,"f " + file.size + " " + file.lastModified];
      if (!write && op !== "range" && file.size - offset > limit) throw -7;
      if (op === "read" || op === "range") {
        const bytes = new Uint8Array(await file.slice(offset,offset + limit).arrayBuffer());
        let s = "";
        for (let i=0; i<bytes.length; i+=8192) s += String.fromCharCode(...bytes.subarray(i,i+8192));
        return [0,s];
      }
      if (op === "copy") {
        const dest = dst.pop();
        handle = await (await directory(dst)).getFileHandle(dest,{create:true});
      }
      const out = await handle.createWritable({keepExistingData:op === "append"});
      try {
        if (op === "append") await out.seek(file.size);
        await out.write(op === "copy" ? file : j.data);
        if (j.closed) await out.abort(); else await out.close();
      } catch (e) { await out.abort().catch(()=>{}); throw e; }
    }
    return [0,""];
  }
  function cancel(id) {
    const j = jobs.get(id);
    if (j) { j.closed = true; jobs.delete(id); j.iter?.return?.(); }
  }
  return {
    imports: {
      files_create(op,path,other,s,n,limit,count,offset,emit) {
        const data = Uint8Array.from({length:n},(_,i)=>s.charCodeAt(i>>1) >> ((i&1)*8));
        jobs.set(++serial,{op,path,other,data,limit,count,offset:Number(offset),emit});
        return serial;
      },
      files_pull(id) {
        const j = jobs.get(id);
        tail = tail.then(async () => {
          if (!j || j.closed) return;
          let reply;
          try { reply = await run(j); }
          catch (e) {
            const status = {NotFoundError:-2,NotAllowedError:-4,TypeMismatchError:-5,InvalidModificationError:-6,
                            QuotaExceededError:-7,NotSupportedError:-10};
            reply = [typeof e === "number" ? e : status[e.name] ?? -11,""];
          }
          if (!j.closed) { replies.push(() => !j.closed && j.emit(id,...reply)); wake(); }
        });
      },
      files_cancel:cancel,
    },
    beforeStep() { for (const f of replies.splice(0)) f(); },
    dispose() { for (const id of jobs.keys()) cancel(id); replies.length = 0; },
  };
}
