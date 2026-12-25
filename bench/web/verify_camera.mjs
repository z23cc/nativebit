import { createServer } from "node:http";
import { once } from "node:events";
import { readFile } from "node:fs/promises";
import { engines } from "./engines.mjs";

const modules = new Map();
for (const name of ["camera", "video"]) modules.set("/"+name,
  await readFile(new URL("../../platform/web/"+name+".mjs", import.meta.url)));
const server = createServer((req,res) => {
  const js = modules.get(req.url);
  res.writeHead(200, { "Content-Type": js ? "text/javascript" : "text/html" }).end(js ?? "<canvas></canvas>");
});
await once(server.listen(0,"127.0.0.1"),"listening");
try {
  for (const type of engines) {
    if (type.name() !== "chromium") continue;
    const browser = await type.launch({headless:true,args:[
      "--use-fake-device-for-media-stream","--use-fake-ui-for-media-stream",
      "--auto-select-desktop-capture-source=Entire screen"
    ]});
    try {
      const page = await browser.newPage();
      await page.goto("http://127.0.0.1:"+server.address().port);
      await page.evaluate(async () => {
        const {connectVideo} = await import("/video");
        const {connectCamera} = await import("/camera");
        const canvas = document.querySelector("canvas");
        const check = ok => { if (!ok) throw Error("camera assertion"); };
        async function until(test) {
          const end = performance.now()+10000;
          while (!test()) {
            if (performance.now()>end) throw Error("camera timeout");
            await new Promise(requestAnimationFrame);
          }
        }
        let closes=0, resolve;
        const fake = Object.assign(new EventTarget(), {
          enumerateDevices: async () => [],
          getUserMedia: () => new Promise(r => resolve=r),
        });
        const context = {canvas,wake(){},renderer:{writeSurface(_,__,draw){
          draw(canvas.getContext("2d")); return 1;
        }}};
        const video=connectVideo(context);
        const stub=connectCamera(context,video,fake).imports, id=stub.camera_watch();
        check(!resolve);
        for (const [name, reason] of [["NotAllowedError",6],["NotFoundError",7],["NotReadableError",8]]) {
          const saved = fake.getUserMedia;
          fake.getUserMedia = async () => { throw new DOMException("test", name); };
          stub.camera_open(id,"",320,240,30,1);
          await until(()=>stub.camera_read(id,0)===reason);
          fake.getUserMedia = saved;
        }
        fake.enumerateDevices = async () => [{kind:"videoinput", deviceId:"a", label:"front"}];
        fake.dispatchEvent(new Event("devicechange"));
        await until(()=>stub.camera_read(id,4)===1);
        check(stub.camera_text(id,1)==="front");
        stub.camera_open(id,"",320,240,30,1);
        stub.camera_close(id);
        resolve({getTracks:()=>[{stop(){closes++}}]});
        await until(()=>closes===1);
        const camera=connectCamera(context,video), api=camera.imports;
        const c=api.camera_watch();
        await until(()=>api.camera_changed(c));
        check(!api.camera_read(c,0) && api.camera_read(c,4)>0);
        api.camera_open(c,"",320,240,30,1);
        await until(()=>api.camera_read(c,0)===3);
        canvas.width=api.camera_read(c,1);
        canvas.height=api.camera_read(c,2);
        check(canvas.width && canvas.height);
        const writer=video.imports.frames_new(canvas.width,canvas.height);
        api.camera_attach(c,writer);
        await until(()=>video.imports.frames_poll(writer));
        check(video.imports.frames_place(writer,1,1));
        check(canvas.getContext("2d").getImageData(0,0,canvas.width,canvas.height).data.some((v,i)=>i%4!==3 && v>50));
        // Screen-only hosts must never enumerate cameras or call getUserMedia.
        let display, constraints;
        const screen = connectCamera(context,video,{
          async getDisplayMedia(options) {
            constraints=options;
            display=await navigator.mediaDevices.getDisplayMedia(options);
            return display;
          }
        });
        const share=screen.imports, session=share.screen_watch();
        check(session && !constraints && !share.camera_read(session,0));
        share.screen_pick(session,320,15,0);
        await until(()=>share.camera_read(session,0)>=3);
        const state=share.camera_read(session,0);
        if (state!==3) throw Error("screen state "+state);
        check(!constraints.audio && constraints.video.cursor==="never" && constraints.video.frameRate.max===15);
        const w=share.camera_read(session,1), h=share.camera_read(session,2);
        check(w>0 && h>0 && w<=320 && h<=320);
        const target=video.imports.frames_new(w,h);
        share.camera_attach(session,target);
        await until(()=>video.imports.frames_poll(target));
        check(video.imports.frames_place(target,1,1));
        const track=display.getVideoTracks()[0];
        track.dispatchEvent(new Event("ended"));
        check(share.camera_read(session,0)===4 && track.readyState==="ended");
        check(!video.imports.frames_poll(target));
        video.imports.frames_close(target);
        screen.dispose();
        let pending;
        const denied=connectCamera(context,video,{
          getDisplayMedia:()=>new Promise((ok,no)=>pending={ok,no})
        }).imports, sid=denied.screen_watch();
        denied.screen_pick(sid,160,15,1);
        pending.no(new DOMException("denied","NotAllowedError"));
        await until(()=>denied.camera_read(sid,0)===6);
        denied.screen_pick(sid,160,15,1);
        denied.camera_stop(sid);
        pending.ok({getTracks:()=>[{stop(){closes++}}]});
        await until(()=>closes===2);
        check(denied.camera_read(sid,0)===4);
        denied.camera_close(sid);
        Object.defineProperty(document,"hidden",{value:true});
        document.dispatchEvent(new Event("visibilitychange"));
        check(api.camera_read(c,0)===5);
        camera.dispose();
        video.dispose();
      });
      console.log("CHROMIUM_SCREEN_PASS");
      console.log("CHROMIUM_FAKE_CAMERA_PASS");
    } finally { await browser.close(); }
  }
} finally { server.close(); server.closeAllConnections(); }
