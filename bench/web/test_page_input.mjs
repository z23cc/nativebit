import { readFile } from "node:fs/promises";
import { strict as assert } from "node:assert";
import { engines } from "./engines.mjs";

for (const engine of engines) {
  const browser = await engine.launch({headless:true});
  try {
    const page = await browser.newPage();
    await page.route("https://forms.invalid/**", async route => {
      const path = new URL(route.request().url()).pathname;
      if (path === "/") return route.fulfill({ contentType:"text/html", body:
        '<style>body{margin:0}#mirror{position:absolute;inset:0;opacity:0;pointer-events:none}</style><canvas></canvas><div id="mirror"></div>' });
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
      const snapshot = () => {
        const bytes = new Uint8Array(32+72*5);
        const view = new DataView(bytes.buffer);
        const u = (at,x)=>view.setUint32(at,x,true);
        bytes.set([78,66,65,88,7,0,32,0]);
        u(12,-1);u(16,5);u(20,bytes.length);u(24,bytes.length);u(28,1);
        for(let i=1;i<=5;i++){
          const at = 32+72*(i-1);
          u(at,i);u(at+8,-1);u(at+12,i===4?25:3);
          for(const [n,x] of [10,i*30,120,25].entries()) view.setFloat32(at+16+4*n,x,true);
          u(at+56,i===4?5:i===2?0x40009:9);
          u(at+60,-1);
        }
        bridge.publish_ax_snapshot(packBytesU16(bytes),bytes.length);
      };
      api.page_field?.(1,0,"login","username","text");
      api.page_field?.(2,0,"pass","current-password","text");
      api.page_field?.(3,0,"otp","one-time-code","numeric");
      api.page_link?.(4,0,"/item");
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
        n1:login.autocomplete==="username" && login.name==="login" && pass.type==="password" &&
          pass.autocomplete==="current-password" && !!login.form && login.form===pass.form,
        n14:otp.inputMode==="numeric" && otp.autocomplete==="one-time-code",
        n2:a.href==="https://forms.invalid/item" && document.elementFromPoint(20,130)===a,
        g1:(await paste())?.[1]==="sample",
      };
    });
    assert.deepEqual(probes,{n1:true,n14:true,n2:true,g1:true});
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
    console.log("PAGE_INPUT_PASS",engine.name());
  } finally {await browser.close();}
}
