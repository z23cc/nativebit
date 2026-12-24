import { execFileSync } from "node:child_process";
import { readFile } from "node:fs/promises";
import { strict as assert } from "node:assert";
import { engines } from "./engines.mjs";

const root = new URL("../../", import.meta.url);
execFileSync("moon", ["build","--target","wasm-gc","--release","--strip","tests/typing_web"],{cwd:root,stdio:"inherit"});
const wasm = await readFile(new URL("_build/wasm-gc/release/build/z23cc/nativebit_tests/typing_web/typing_web.wasm",root));

for (const engine of engines) {
  const browser = await engine.launch({headless:true});
  try {
    const page = await browser.newPage();
    await page.route("https://forms.invalid/**", async route => {
      const path = new URL(route.request().url()).pathname;
      if (path === "/") return route.fulfill({ contentType:"text/html", body:
        '<style>body{margin:0}#mirror{position:absolute;inset:0;opacity:0;pointer-events:none}</style><canvas></canvas><div id="mirror"></div>' });
      if (path === "/test.wasm") return route.fulfill({contentType:"application/wasm",body:wasm});
      const file = new URL("../../platform/web" + path, import.meta.url);
      await route.fulfill({contentType:"text/javascript",body:await readFile(file)});
    });
    await page.goto("https://forms.invalid/");
    const probes = await page.evaluate(async () => {
      const {createInput} = await import("/js/nb_input_ime.mjs");
      const {createMirror} = await import("/js/nb_aria_mirror.mjs");
      const {packBytesU16} = await import("/js/nb_wire.mjs");
      const {connectPage} = await import("/page_input.mjs");
      const canvas = document.querySelector("canvas"), mirror = document.querySelector("#mirror");
      const events = [];
      const input = createInput(canvas,(...args)=>events.push(args),{mirror});
      const bridge = createMirror(mirror,input);
      const clipboard = {readText:async()=>"sample"};
      Object.defineProperty(navigator,"clipboard",{value:clipboard});
      const hooks = connectPage({canvas,mirror,input,mirrorHost:bridge,wake(){}});
      const api = hooks.imports;
      const snapshot = (early=false) => {
        const bytes = new Uint8Array(32+72*5);
        const view = new DataView(bytes.buffer);
        const u = (at,x)=>view.setUint32(at,x,true);
        bytes.set([78,66,65,88,7,0,32,0]);
        u(12,-1);u(16,5);u(20,bytes.length);u(24,bytes.length);u(28,1);
        for(let i=1;i<=5;i++){
          const at = 32+72*(i-1);
          u(at,early && i!==5 ? i+10:i);u(at+8,-1);u(at+12,i===4?25:3);
          for(const [n,x] of [10,i*30,120,25].entries()) view.setFloat32(at+16+4*n,x,true);
          u(at+56,i===4?5:i===2?0x40009:9);
          u(at+60,-1);
        }
        bridge.publish_ax_snapshot(packBytesU16(bytes),bytes.length);
      };
      snapshot(true);
      input.imports.sync_ime_model(1,10,0,"text",2,0,5,0);
      input.focus();
      const active = document.activeElement, context = input.editContext;
      api.page_field?.(1,0,"login","username","text");
      api.page_field?.(2,0,"pass","current-password","text");
      api.page_field?.(3,0,"otp","one-time-code","numeric");
      api.page_link(4,0,"/item");
      api.page_hover(4,0,1);
      snapshot();
      const element = i=>mirror.querySelector('[data-nb-id="0:'+i+'"]');
      const a = element(4), login = element(1), pass = element(2), otp = element(3);
      const paste = async () => {
        let answer;
        api.page_paste?.(1,(_,code,s)=>answer=[code,s]);
        await new Promise(resolve=>setTimeout(resolve,0));
        hooks.beforeStep?.();
        return answer;
      };
      window.fixture = {input,bridge,api,hooks,events,login,pass,otp,a,clipboard,paste,element,snapshot};
      return {
        kept:active.dataset.nbId==="0:5" && active===document.activeElement && context===input.editContext,
        n1:login.autocomplete==="username" && login.name==="login" && pass.type==="password" &&
          pass.autocomplete==="current-password" && !!login.form && login.form===pass.form,
        n14:otp.inputMode==="numeric" && otp.autocomplete==="one-time-code",
        n2:a.href==="https://forms.invalid/item" && document.elementFromPoint(20,130)===a,
        g1:(await paste())?.[1]==="sample",
      };
    });
    assert.deepEqual(probes,{kept:true,n1:true,n14:true,n2:true,g1:true});
    await page.evaluate(() => {
      const button = document.createElement("button");
      button.textContent = "Paste";
      document.body.append(button);
      button.onclick = () => {
        window.fixture.clipboard.readText = async () => "from click";
        window.fixture.clicked = window.fixture.paste();
      };
    });
    await page.getByRole("button").click();
    assert.deepEqual(await page.evaluate(()=>window.fixture.clicked),[0,"from click"]);
    const states = await page.evaluate(async () => {
      const {input,bridge,api,events,login,pass,otp,a,clipboard,paste,element,snapshot} = window.fixture;
      const sync = (i,active=true) => input.imports.sync_ime_model(+active,i,0,"",0,0,i,0);
      const withContext = !!input.editContext;
      const fill = (el,value) => {
        if (!el.dispatchEvent(new InputEvent("beforeinput",{inputType:"insertReplacementText",cancelable:true,bubbles:true}))) return;
        el.value = value;
        el.dispatchEvent(new InputEvent("input",{inputType:"insertReplacementText",bubbles:true}));
      };
      sync(1);
      fill(login,"alice");
      fill(pass,"fixture-only");
      const stray = pass.value;
      sync(2,false);
      fill(pass,"second");
      const held = pass.value;
      sync(5);
      const restored = !withContext || !!input.editContext && element(5).editContext === input.editContext;
      const edits = events.splice(0).filter(e=>e[0]==="nb_wb_push_ax_action" && e[1]===3)
        .map(e=>[e[3],e[5]]);
      api.page_field(3,0,"otp","one-time-code","text");
      snapshot();
      const masked = !(document.body.textContent.includes("second") || document.body.innerHTML.includes("fixture-only"));
      const plain = new MouseEvent("click",{cancelable:true,bubbles:true});
      a.dispatchEvent(plain);
      const open = events.splice(0).some(e=>e[0]==="nb_wb_push_ax_action" && e[1]===1 && e[3]===4);
      // Cancel native navigation at the target after the app's own listener ran.
      const native = ["ctrlKey","metaKey","shiftKey"].every(mod => {
        let unclaimed;
        a.addEventListener("click", e=>{unclaimed=!e.defaultPrevented;e.preventDefault();},{once:true});
        a.dispatchEvent(new MouseEvent("click",{cancelable:true,bubbles:true,[mod]:true}));
        return unclaimed && !events.splice(0).length;
      });
      const allowed = ["https://example.org","http://example.org","mailto:a@example.org","tel:123","#top"]
        .every(url=>api.page_link(4,0,url)===1 && a.hasAttribute("href"));
      const blocked = ["javascript:void(0)","data:,a","file:///a","j\navascript:void(0)","blob:https://forms.invalid/x"]
        .every(url=>!api.page_link(4,0,url) && !a.hasAttribute("href"));
      clipboard.readText=async()=>"";
      const empty = await paste();
      clipboard.readText=async()=>{throw new DOMException("","NotAllowedError");};
      const denied = await paste();
      delete clipboard.readText;
      const missing = await paste();
      return {edits,stray,held,masked,restored,mode:otp.inputMode,open,plain:plain.defaultPrevented,
        native,allowed,blocked,empty,denied,missing};
    });
    assert.deepEqual(states,{edits:[[1,"alice"],[2,"fixture-only"],[2,"second"]],stray:"",held:"",masked:true,
      restored:true,mode:"text",open:true,plain:true,native:true,allowed:true,blocked:true,
      empty:[1,""],denied:[2,""],missing:[3,""]});
    await checkPairs(page);
    await checkDriver(page);
    console.log("PAGE_INPUT_PASS",engine.name());
  } finally {await browser.close();}
}

async function checkDriver(page) {
  await page.goto("https://forms.invalid/");
  const errors=[];
  page.on("pageerror",e=>errors.push(e.message));
  await page.evaluate(async()=>{
    const {startApp,pastePng} = await import("/js/nb_web_host.mjs");
    const {connectPage} = await import("/page_input.mjs");
    const {connectFonts} = await import("/fonts.mjs");
    const {connectSpelling} = await import("/spelling.mjs");
    const canvas = document.querySelector("canvas");
    canvas.style.cssText = "width:480px;height:640px;";
    Object.defineProperty(navigator,"clipboard",{value:{readText:async()=>"fake paste"}});
    let wake;
    const app = await startApp(canvas,document.querySelector("#mirror"),"/test.wasm",{
      pastePng, initArgs:[0,1],
      setup:ctx=>{ wake = ctx.wake; return connectPage(ctx,{setup:c=>connectSpelling(c,{setup:connectFonts})}); },
    });
    const send = (type,id,x,y)=>{
      if (type==="down") document.elementFromPoint(x,y).dispatchEvent(new PointerEvent("pointerover",{
        pointerType:"touch",pointerId:id,isPrimary:id===1,clientX:x,clientY:y,bubbles:true,
      }));
      const target=type==="down" ? document.elementFromPoint(x,y) : canvas;
      if (target!==canvas) throw Error("link took the touch");
      target.dispatchEvent(new PointerEvent("pointer"+type,{
      pointerType:"touch",pointerId:id,isPrimary:id===1,clientX:x,clientY:y,bubbles:true,cancelable:true,
    }));
    };
    window.mobile = {app,send,wake};
  });
  const settle = ()=>page.waitForFunction(()=>new Promise(done=>requestAnimationFrame(()=>
    requestAnimationFrame(()=>done(!mobile.app.pendingFrame)))));
  await settle();
  const read = async()=>page.evaluate(()=>mobile.app.exports.page_status().split(",").slice(0,4).map(Number));
  const move = async (...events)=>{
    await page.evaluate(events=>events.forEach(e=>mobile.send(...e)),events);
    await settle();
    return read();
  };
  const help = page.locator("a[href]").first();
  const box = await help.boundingBox({timeout:3000});
  const x=Math.floor(box.x+box.width/2), y=Math.floor(box.y+box.height/2);
  const under = (dy=0)=>page.evaluate(([x,y])=>!!document.elementFromPoint(x,y)?.closest("a"),[x,y+dy]);
  assert.equal(await under(),false,"no pointer before hover");
  await page.mouse.move(x,y);
  await settle();
  assert.equal((await read())[0],1);
  assert.equal(await under(),true);
  await page.mouse.move(320,320);
  await settle();
  assert.equal(await under(),false);
  await page.mouse.move(x,y);
  await settle();
  await page.evaluate(()=>{mobile.app.exports.toggle_menu();mobile.wake();});
  await settle();
  assert.equal(await under(),false,"menu covers link");
  await page.mouse.click(x,y);
  await settle();
  assert.equal(await page.evaluate(()=>mobile.app.exports.picked()),"menu");
  await page.evaluate(()=>mobile.app.exports.pick(0));
  await settle();
  await page.mouse.move(x,y);
  await settle();
  await page.locator('input[name=login]').evaluate(el=>{
    el.value="Alice";
    el.dispatchEvent(new InputEvent("input",{bubbles:true,inputType:"insertReplacementText"}));
  },null,{timeout:3000});
  await settle();
  assert.equal(await page.evaluate(()=>mobile.app.exports.page_status().split(",")[4]),"Alice");
  await help.evaluate(a=>{
    window.opened = [];
    for(const type of ["click","auxclick"]) a.addEventListener(type,e=>{
      if (e.button || e.ctrlKey || e.metaKey) {
        if (!e.defaultPrevented) opened.push(e.type);
        e.preventDefault(); // Observe browser ownership without navigating.
      }
    });
  });
  await page.mouse.click(x,y,{button:"middle"});
  const mod = process.platform === "darwin" ? "Meta" : "Control";
  await page.keyboard.down(mod);
  await page.mouse.click(x,y);
  await page.keyboard.up(mod);
  await settle();
  assert.deepEqual(await page.evaluate(()=>[opened,mobile.app.exports.picked()]),[["auxclick","click"],""]);
  await page.mouse.click(x,y);
  await settle();
  assert.equal(await page.evaluate(()=>mobile.app.exports.picked()),"routed");
  const paste = await page.locator('[aria-label="Paste"]').first().boundingBox({timeout:3000});
  await page.mouse.click(paste.x+paste.width/2,paste.y+paste.height/2);
  await page.waitForFunction(()=>mobile.app.exports.picked()==="fake paste",null,{timeout:3000});
  await page.mouse.move(x,y);
  await settle();
  const [,scrolled] = await move(["down",1,x,y],["move",1,x,y-9],["up",1,x,y-9]);
  assert.ok(scrolled>0);
  const clipped = await help.boundingBox();
  assert.ok(clipped.y < box.y && clipped.y+clipped.height>box.y);
  await page.mouse.move(320,320);
  await page.mouse.move(x,box.y+2);
  await settle();
  assert.equal(await under(box.y+2-y),true,"visible half");
  await page.mouse.move(x,box.y-2);
  await settle();
  assert.equal(await under(box.y-2-y),false,"clipped half");
  const slider=await page.locator('[aria-label="Gain"]').first().boundingBox({timeout:3000});
  const sx=Math.floor(slider.x+slider.width/2),sy=Math.floor(slider.y+slider.height/2);
  const value=()=>page.evaluate(()=>mobile.app.exports.gain());
  const [,offset]=await move(["down",1,sx,sy],["move",1,sx+40,sy],["move",1,sx+40,sy-80],["up",1,sx+40,sy-80]);
  const v=await value();
  assert.ok(v>0.5 && offset===scrolled,JSON.stringify({v,offset,scrolled}));
  const [,down]=await move(["down",1,sx,sy],["move",1,sx,sy-20],["move",1,sx+90,sy-25],["up",1,sx+90,sy-25]);
  assert.ok(await value()===v && down>offset,JSON.stringify({v,down,offset}));
  const [, ,zoom,angle]=await move(["down",1,80,140],["down",2,100,140],["move",2,80,180],["up",1,80,140],["up",2,80,180]);
  assert.deepEqual([zoom,angle],[2,-90]);
  assert.deepEqual(errors,[]);
}

// Check the wire phases as well as the values observed by the real Web driver.
async function checkPairs(page) {
  const trials=await page.evaluate(()=>{
    const {events,input}=fixture;
    const canvas=document.querySelector("canvas");
    input.imports.sync_ime_model(0,0,0,"",0,0,0,0);
    events.length=0;
    const at=(type,id,x,y)=>canvas.dispatchEvent(new PointerEvent(type,{
      pointerType:type==="lostpointercapture"?"":"touch",pointerId:id,isPrimary:id===1,
      clientX:x,clientY:y,cancelable:true,bubbles:true,
    }));
    const results=[];
    for (const end of ["pointerup","pointercancel","lostpointercapture"]) {
      for (const first of [1,2]) {
        at("pointerdown",1,30,40);
        at("pointermove",1,30,20);
        at("pointerdown",2,40,20);
        at("pointermove",2,30,40);
        at("pointerdown",3,60,40);
        at("pointerup",3,60,40);
        at(end,first,30,40);
        const trace=events.splice(0).filter(e=>e[0]==="nb_wb_push_scroll");
        at("pointermove",3-first,110,60);
        at("pointerup",3-first,110,60);
        const rest=events.splice(0);
        at("pointerdown",1,10,10);
        at("pointerup",1,10,10);
        const tap=events.splice(0).filter(e=>e[0]==="nb_wb_push_pointer").map(e=>e[3]);
        results.push({end,first,trace,rest,tap});
      }
    }
    return results;
  });
  for (const {end,first,trace,rest,tap} of trials) {
    const finish=end==="pointerup"?4:5;
    assert.deepEqual(trace.map(e=>[e[8],e[6]]),[
      [0,2],[0,3],[0,5],[32768,2],[8192,2],[32768,3],[8192,3],[32768,finish],[8192,finish],
    ],end+" "+first);
    assert.deepEqual(trace[5].slice(1,5),[30,30,0,2]);
    assert.deepEqual(trace[6].slice(1,5),[30,30,0,-90]);
    assert.deepEqual(rest,[]);
    assert.deepEqual(tap,[0,2,1]);
  }
}
