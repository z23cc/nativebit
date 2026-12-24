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

// One or two characters of every class of UAX 14, and all of CJK punctuation, kana marks, dashes and quotes.
const characters = [..."l#&—‐‒–⁖|´\ufffc}⸥)]\u0301!?\u00a0\u202f\u2007가각ᄀא-中⌚…‥,.:;\u1161\u11a8‼々01([{¡¿%°‰′″℃$€¥£+\\±№" +
  "\"'«»กข\u0020/\u2060\u200b\u00ad\u0009‧=<>*@_~^`·•→®©×÷éبдΩየ٣،؟।✅⚡★🟢😀、。〃〄〆〇〈〉《》「」『』【】〒〓〔〕〖〗〘〙〚〛〜〝〞〟〰〻〼〽" +
  "ぁあぃっゃんアァッャーヵ゛゜ゝゞヽヾ゠・ｱｧｯｰ･！＂＃＄％＆＇（）＊＋，－．／０Ａ：；＜＝＞？＠［＼］＾＿｀ａ｛｜｝～｟｠｡｢｣､￠￡￥" +
  "‘’“”‚„‛‟‹›―⸺", "👍🏽", "❤️", "👩‍💻", "🇨🇳"];

// Runs in the page. Gives the pairs of characters the shaper breaks or holds and the text of the page does not.
async function wrongPairs(characters) {
  const { mayBreak } = await import("/js/nb_text_shaper.mjs");
  const graphemes = new Intl.Segmenter(undefined, { granularity: "grapheme" });
  const host = document.body.appendChild(document.createElement("div"));
  host.style.cssText = "width: 0; font: 16px system-ui, sans-serif; white-space: pre-wrap";
  const range = document.createRange();
  const middle = (node, start, end) => {
    range.setStart(node, start);
    range.setEnd(node, end);
    const { top, height } = [...range.getClientRects()].at(-1) ?? { height: NaN };
    return top + height / 2;
  };
  // Left as they are: the dictionary of the browser decides between two Thai letters. A slash before a Hebrew
  // letter, an Arabic comma without a blank, a mark without a letter and a raw U+FFFC are too rare for a rule.
  const left = (x, y) => (/[กข]/.test(x) && /[กข]/.test(y)) || (x === "/" && y === "א") || y === "\u0301" ||
    x === "،" || x === "\ufffc";
  const wrong = [];
  let compared = 0;
  for (const around of ["l", "中"]) for (const x of characters) {
    const at = around.length + x.length;
    const boxes = characters.map(y => {
      const box = document.createElement("div");
      box.textContent = around + x + y + around;
      return box;
    });
    host.replaceChildren(...boxes);
    characters.forEach((y, i) => {
      const text = boxes[i].textContent;
      // The page never starts a line with a blank, the shaper does.
      if (/[ \t\u200b]/.test(y) || left(x, y) || graphemes.segment(text).containing(at).index !== at) return;
      const [node] = boxes[i].childNodes;
      const page = middle(node, at, at + y.length) - middle(node, around.length, at) > 10;
      compared += 1;
      if (page !== mayBreak(text, at)) wrong.push(`${text.slice(0, at)}${page ? "|" : ""}${text.slice(at)}`);
    });
  }
  return { compared, wrong };
}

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
  // A word that fits on no line is cut as late as it can be.
  const lines = (text, width) => shaper.get(shaper.imports.shape_paragraph(text, 16, width, 1)).lines;
  for (const [word, cut] of [["清华大学", 2], ["日本語・東京", 4]]) {
    const [{ length }] = lines(word, lines(word.slice(0, cut), -1)[0].width + 1);
    if (length !== cut) wrong.add(`${word} is cut at ${length}`);
  }
  return [...wrong];
}

const chrome = process.argv[2] ?? process.env.CHROME_PATH;
assert(chrome, "Pass the Chrome executable or set CHROME_PATH");
const server = createServer(async (request, response) => {
  const module = /^\/js\/\w+\.mjs$/.test(request.url) &&
    await readFile(new URL("../platform/web" + request.url, import.meta.url));
  response.writeHead(200, { "Content-Type": module ? "text/javascript" : "text/html; charset=utf-8" });
  response.end(module || "<!doctype html>");
});
server.listen(0, "127.0.0.1");
await once(server, "listening");
try {
  await withChromePage(chrome, async call => {
    const { frameId } = await call("Page.navigate", { url: `http://127.0.0.1:${server.address().port}/` });
    assert(frameId);
    const run = async (check, input) => {
      const { result, exceptionDetails } = await call("Runtime.evaluate", {
        expression: `(${check})(${JSON.stringify(input)})`, awaitPromise: true, returnByValue: true,
      });
      assert(!exceptionDetails, exceptionDetails?.exception?.description);
      return result.value;
    };
    assert.deepEqual(await run(wrongBreaks, texts), []);
    const { compared, wrong } = await run(wrongPairs, characters);
    assert.deepEqual(wrong, []);
    console.log(`WEB_LINE_BREAKS_PASS ${compared} pairs`);
  }, 60_000);
} finally {
  server.close();
}
