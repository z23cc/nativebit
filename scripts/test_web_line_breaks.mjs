// The text shaper of the web host breaks lines only where Chrome breaks the text of a page.
import assert from "node:assert/strict";
import { once } from "node:events";
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { withChromePage } from "./chrome_page.mjs";

const texts = [
  "Hello, world. This is a test (really), with commas; colons: and more!",
  "He said \"yes, of course\" and 'no'. Then?Maybe",
  "well-known half-open -5 and a -3 or ABCD-1234 x - y",
  "see https://example.com/path/to?query=1&b=2 for more",
  "price is $5,000.00 (or 10% off) and €20/month",
  "中文，标点。测试《书名》和（括号）、以及“引号”！还有？好的",
  "这是 English 混排，with 中文。Mixed(括号)text，对吧",
  "使用foo.bar()函数，然后调用baz[0]，得到100%的结果",
  "日本語のテキスト、カタカナー。小さいっゃ々「かぎ」",
  "한국어 텍스트, 문장입니다. (괄호) 끝!",
  "ภาษาไทยไม่มีช่องว่างระหว่างคำ ครับ",
  "emoji 😀😀, and 👩‍💻. done ❤️ ok",
  "a/b/c and/or he/she 1/2 3/4",
  "foo…bar… baz—qux – en–dash 10–20",
  "l, (l) l. ll中文l，中文l。l中",
  "it's John's don't “quoted” ‘single’ «guil»",
  "f(x)=y, g(x)(y) [a](b) {c}[d]",
  "C++ a+b a=b a<b a>b #tag @user a_b a&b x|y",
  "שלום, עולם. (טקסט) בעברית",
  "مرحبا، بالعالم. (نص) عربي؟ نعم",
];

// Runs in the page. Gives every break of the shaper that the text of the page does not have.
async function wrongBreaks(texts) {
  const { createShaper } = await import("/js/nb_text_shaper.mjs");
  const shaper = createShaper();
  const host = document.createElement("div");
  // A box without a width breaks wherever it may.
  host.style.cssText = "width: 0; font: 16px system-ui, sans-serif; white-space: pre-wrap";
  document.body.append(host);
  const graphemes = new Intl.Segmenter(undefined, { granularity: "grapheme" });
  const allowed = text => {
    host.textContent = text;
    const range = document.createRange();
    const starts = new Set();
    let line = -Infinity;
    for (const { index, segment } of graphemes.segment(text)) {
      if (!segment.trim()) continue;
      range.setStart(host.firstChild, index);
      range.setEnd(host.firstChild, index + segment.length);
      const { top, height } = range.getClientRects()[0];
      const middle = top + height / 2;
      if (middle - line > 10) starts.add(index);
      line = Math.max(line, middle);
    }
    return starts;
  };
  const wrong = new Set();
  for (const text of texts) {
    const page = allowed(text);
    const show = at => `${text.slice(Math.max(0, at - 6), at)}|${text.slice(at, at + 6)}`;
    for (let width = 8; width < 420; width += 3) {
      const { lines } = shaper.get(shaper.imports.shape_paragraph(text, 16, width, 1));
      let from = 0;
      for (const line of lines) {
        const at = line.start + text.slice(line.start).search(/\S|$/);
        // A word that fits on no line is cut between two characters.
        const cut = ![...page].some(place => place > from && place <= at);
        if (at < text.length && !page.has(at) && !cut) wrong.add(show(at));
        from = at;
      }
    }
  }
  return [...wrong];
}

const chrome = process.argv[2] ?? process.env.CHROME_PATH;
assert(chrome, "Pass the Chrome executable or set CHROME_PATH");
const modules = new Map(await Promise.all(["nb_text_shaper.mjs", "nb_wire.mjs"].map(async name => [
  "/js/" + name, await readFile(new URL("../platform/web/js/" + name, import.meta.url)),
])));
const server = createServer((request, response) => {
  const module = modules.get(request.url);
  response.writeHead(200, { "Content-Type": module ? "text/javascript" : "text/html; charset=utf-8" });
  response.end(module ?? "<!doctype html>");
});
server.listen(0, "127.0.0.1");
await once(server, "listening");
try {
  await withChromePage(chrome, async call => {
    const { frameId } = await call("Page.navigate", { url: `http://127.0.0.1:${server.address().port}/` });
    assert(frameId);
    const { result, exceptionDetails } = await call("Runtime.evaluate", {
      expression: `(${wrongBreaks})(${JSON.stringify(texts)})`, awaitPromise: true, returnByValue: true,
    });
    assert(!exceptionDetails, exceptionDetails?.exception?.description);
    assert.deepEqual(result.value, []);
    console.log("WEB_LINE_BREAKS_PASS");
  }, 60_000);
} finally {
  server.close();
}
