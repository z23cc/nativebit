import { strict as assert } from "node:assert";
import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { engines } from "./engines.mjs";

const source = await readFile(new URL("../../platform/web/history.mjs", import.meta.url));
const server = createServer((req, res) => {
  if (req.url === "/history.mjs") {
    res.setHeader("Content-Type", "text/javascript");
    return res.end(source);
  }
  res.setHeader("Content-Type", "text/html");
  res.end('<title>Site</title><meta name="description" content="Original"><canvas></canvas>');
});
await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
const url = "http://127.0.0.1:" + server.address().port;
try {
  for (const engine of engines) {
    const browser = await engine.launch({ headless: true });
    try {
      const page = await browser.newPage();
      await page.goto(url);
      const actual = await page.evaluate(async () => {
        const {connectHistory} = await import("/history.mjs");
        const hooks = connectHistory({ canvas: document.querySelector("canvas") });
        const {page_head: mount, page_drop: drop} = hooks.imports;
        const state = () => [document.title,document.querySelector("meta[name=description]").content,
          document.querySelector("link[rel=canonical]")?.href ?? "",document.documentElement.lang];
        const first = mount("Inbox", "/inbox", "Mail", "", "", "en");
        const second = mount("<b>x</b>", "/read", "<script>oops</script>", "a,b", "noindex", "de");
        const result = [state(), document.querySelectorAll("script,b").length];
        for (const bad of ["//elsewhere.invalid", "javascript:alert(1)", "blob:"+location.origin+"/id"])
          result.push(mount("Bad", bad, "", "", "", ""));
        drop(second);
        result.push(state());
        const third = mount("Third", "", "", "", "", "");
        drop(first);
        result.push(state());
        hooks.dispose();
        drop(third);
        result.push(state());
        return result;
      });
      assert.deepEqual(actual, [
        ["<b>x</b>", "<script>oops</script>", url+"/read", "de"],0,0,0,0,
        ["Inbox", "Mail", url+"/inbox", "en"], ["Third","Original","",""], ["Site","Original","",""],
      ]);
      console.log("PAGE_HEAD_PASS",engine.name());
    } finally { await browser.close(); }
  }
} finally { server.close(); }
