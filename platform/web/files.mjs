import {storeKey} from "./store.mjs";

export function connectFiles({canvas, wake}, app) {
  const view = canvas.ownerDocument.defaultView;
  const {storage, locks} = view.navigator;
  const jobs = new Map(), replies = [];
  let serial = 0, tail = Promise.resolve();
  function parts(path) {
    const names = path.split("/");
    if (/[\\:\0]/.test(path) || names.some(s => !s || s === "." || s === "..")) throw -1;
    return names;
  }
  function failure(e) {
    const status = {NotFoundError:-2,NotAllowedError:-4,TypeMismatchError:-5,InvalidModificationError:-6,
                    QuotaExceededError:-7,NotSupportedError:-10};
    return [typeof e === "number" ? e : status[e.name] ?? -11,""];
  }
  function deliver(j, reply) {
    if (j.closed) return;
    replies.push(() => !j.closed && j.emit(j.id,...reply));
    wake();
  }
  async function watch(j, dir) {
    // One outstanding pull, one batch in reserve. Never hold the IO queue while waiting.
    let pending, waiting = false;
    function flush() {
      if (pending && waiting) {
        const reply = pending;
        pending = null;
        waiting = false;
        deliver(j,reply);
      }
    }
    j.next = () => { waiting = true; flush(); };
    function notify(paths) {
      const joined = paths.join("\0");
      pending = [1,pending || joined.length > 32768 ? "" : joined];
      flush();
    }
    const fail = e => { j.stop?.(); pending = failure(e); flush(); };
    if (view.FileSystemObserver) {
      const observer = new view.FileSystemObserver(records => {
        const paths = [];
        for (const r of records) {
          if (r.type === "errored") return fail(-11);
          if (r.type === "unknown" || !r.relativePathComponents?.length || paths.length >= 512) return notify([]);
          if (r.relativePathMovedFrom?.length) paths.push(j.path + "/" + r.relativePathMovedFrom.join("/"));
          paths.push(j.path + "/" + r.relativePathComponents.join("/"));
        }
        notify(paths);
      });
      j.stop = () => observer.disconnect();
      try {
        await observer.observe(dir,{recursive:true});
        if (j.closed) j.stop();
        return [1,""];
      } catch (e) {
        j.stop();
        if (e.name !== "NotSupportedError") throw e;
      }
    }
    let previous, timer;
    j.stop = () => view.clearTimeout(timer);
    async function scan() {
      const next = new Map();
      let room = 1 << 20;
      async function walk(folder,path) {
        for await (const item of folder.values()) {
          if (j.closed) return;
          const key = path + "/" + item.name;
          if (next.size >= 4096 || (room -= key.length) < 0) throw -7;
          if (item.kind === "directory") {
            next.set(key,"d");
            await walk(item,key);
          } else {
            const f = await item.getFile();
            next.set(key,f.size + ":" + f.lastModified);
          }
        }
      }
      try {
        await walk(dir,j.path);
        if (previous) {
          const paths = [];
          for (const [key,value] of next) if (previous.get(key) !== value) paths.push(key);
          for (const key of previous.keys()) if (!next.has(key)) paths.push(key);
          if (paths.length) notify(paths);
        } else if (previous === null) notify([]);
        previous = next;
      } catch (e) {
        if (e !== -7 && e.name !== "NotFoundError") throw e;
        if (e.name === "NotFoundError") await dir.values().next(); // the root itself may be gone
        if (previous !== undefined) notify([]);
        previous = null;
      }
      if (!j.closed) timer = view.setTimeout(() => scan().catch(fail),previous ? 500 : 2000);
    }
    await scan();
    return [1,""];
  }
  async function rename(j,src,handle,dest,name) {
    if (j.closed) throw -9;
    if (j.path === j.other) return;
    if (j.other.startsWith(j.path + "/")) throw -1;
    if (handle.move) {
      try { return await handle.move(dest,name); }
      catch (e) { if (e.name !== "NotSupportedError") throw e; }
    }
    // Never overwrite a target or start deleting originals before every stream has committed.
    const created = [], originals = [];
    async function copy(from,item,to,key) {
      if (j.closed) throw -9;
      if (created.length >= 4096) throw -7;
      try { await to.getFileHandle(key); throw -3; }
      catch (e) {
        if (e.name === "TypeMismatchError") throw -3;
        if (e.name !== "NotFoundError") throw e;
      }
      const folder = item.kind === "directory";
      const out = folder ? await to.getDirectoryHandle(key,{create:true}) : await to.getFileHandle(key,{create:true});
      created.push([to,key,out]);
      let file;
      if (folder) {
        for await (const child of item.values()) await copy(item,child,out,child.name);
      } else {
        file = await item.getFile();
        const writer = await out.createWritable();
        try { await writer.write(file); await writer.close(); }
        catch (e) { await writer.abort().catch(()=>{}); throw e; }
      }
      originals.push([from,item.name,item,file]);
    }
    async function remove(dir,key,item,file) {
      const current = item.kind === "directory" ? await dir.getDirectoryHandle(key) : await dir.getFileHandle(key);
      if (!await current.isSameEntry(item)) throw -8;
      if (file) {
        const actual = await current.getFile();
        if (actual.size !== file.size || actual.lastModified !== file.lastModified) throw -8;
      }
      await dir.removeEntry(key);
    }
    try {
      await copy(src,handle,dest,name);
      if (j.closed) throw -9;
    } catch (e) {
      for (const record of created.reverse()) await remove(...record).catch(()=>{});
      throw e;
    }
    for (const record of originals) await remove(...record);
  }
  async function run(j) {
    if (j.closed) return;
    const {op, path, other, limit, count, offset} = j;
    if (op === "link" || !storage?.getDirectory) throw -10;
    if (!app || !/^[A-Za-z0-9_.-]+$/.test(app)) throw -1;
    const names = parts(path), dst = other && parts(other);
    const root = await (await storage.getDirectory()).getDirectoryHandle(storeKey(app), {create:true});
    const directory = async names => {
      let d = root;
      for (const name of names) d = await d.getDirectoryHandle(name);
      return d;
    };
    if (op === "watch") {
      const folder = await directory(names);
      if (!j.closed) return watch(j,folder);
      return;
    }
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
        const dest = dst.pop();
        await rename(j,dir,handle,await directory(dst),dest);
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
    if (j) { j.closed = true; jobs.delete(id); j.iter?.return?.(); j.stop?.(); }
  }
  return {
    imports: {
      files_create(op,path,other,s,n,limit,count,offset,emit) {
        const data = Uint8Array.from({length:n},(_,i)=>s.charCodeAt(i>>1) >> ((i&1)*8));
        jobs.set(++serial,{id:serial,op,path,other,data,limit,count,offset:Number(offset),emit});
        return serial;
      },
      files_pull(id) {
        const j = jobs.get(id);
        tail = tail.then(async () => {
          if (!j || j.closed) return;
          if (j.next) return j.next();
          try {
            const mutate = ["mkdir","remove","rename","write","append","copy"].includes(j.op);
            const reply = mutate && locks ? await locks.request(storeKey(app),() => run(j)) : await run(j);
            if (reply) deliver(j,reply);
          } catch (e) { deliver(j,failure(e)); }
        });
      },
      files_cancel:cancel,
    },
    beforeStep() { for (const f of replies.splice(0)) f(); },
    dispose() { for (const id of jobs.keys()) cancel(id); replies.length = 0; },
  };
}
