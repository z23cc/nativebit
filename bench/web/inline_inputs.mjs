// Inline HTML that tries to get a live element past the white list, and ordinary HTML that must survive it.
export function hostile(base) {
  const L = base + "/leak";
  const esc = `</style><a href=${L}/click id=esc>live link</a><meta http-equiv=refresh content=0;url=${L}/refresh><link rel=stylesheet href=${L}/css><link rel=preconnect href=${base}><img src=${L}/img onerror=alert(1)><iframe src=${L}/frame></iframe><form action=${L}/form><button id=go>go</button></form><svg><script>alert(1)</script><a href=${L}/svg>x</a></svg><base href=${L}/base/>`;
  return [
    `<style><p class='${esc}'>`, `<style>p{}</style><p>before</p><STYLE><td alt='${esc}'>`, `<style>x<img src='data:image/png,${esc}'>`,
    `<pre><style><div style='${esc}'></pre>`, `<title><style></title><p class='${esc}'>`, `<svg><style><p class='${esc}'></svg>`,
    `<math><mtext><style><p class='${esc}'>`, `<noscript><style><p class='${esc}'></noscript>`, `<template><style><p class='${esc}'></template>`,
    `<svg><title><p class='</title><img src=${L}/x>'></svg>`, `<!--><p class='--><img src=${L}/x>'>`, `<!-- --!><img src=${L}/x onerror=alert(1)> -->`,
    `<textarea><p class='</textarea><img src=${L}/x>'>`, `<xmp><p class='</xmp><img src=${L}/x>'>`, `<img src="data&#58;image/png,x" alt=&quot;onerror=alert(1)>`,
    `<plaintext><p class='<img src=${L}/x>'>`, `<table><p class='</table><img src=${L}/x>'>`, `<style><p class="</style><img src=x onerror=top.X=1>">`,
    `<style></style/><img/src="data:image/png,"/onerror=alert(1)>`,
    `<img src="data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' onload='alert(1)'><script>alert(1)</script></svg>">`,
    `<p style='x:"</p><img src=${L}/a>'>`, `<<script>alert(1)//<</script>`, `<scr<script>ipt>alert(1)</scr</script>ipt>`, `<p/onclick=alert(1)>x`,
    `<p\u0000onclick=alert(1)>x`, `<IMG SRC="DATA:image/png,x"><img src="data:image/../${L}/b">`, `<img src=data:image/png,x"onerror=alert(1)>`,
    `<td background=${L}/c>`, `<table background="${L}/d"><tr><td>`,
    `<style>@import '${L}/e';@font-face{font-family:x;src:url(${L}/f)}p{font-family:x;background:url(${L}/g);list-style:url(${L}/h);cursor:url(${L}/i),auto;content:url(${L}/j);mask:url(${L}/k);filter:url(${L}/l#x);background:image-set('${L}/m' 1x)}</style><p>text`,
    `<p style="background:url(${L}/n)">t`, `<p style="background:url(&quot;${L}/o&quot;)">t`,
    `<img src="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' xmlns:xlink='http://www.w3.org/1999/xlink'%3E%3Cimage href='${L}/p'/%3E%3Cuse href='${L}/q%23x'/%3E%3C/svg%3E">`,
    `<meta http-equiv=refresh content="0;url=${L}/r">`, `<link rel=dns-prefetch href=${L}/s><link rel=preconnect href=${base}>`, `<a href=${L}/t ping=${L}/u>x</a>`,
    `<style>p{}</style><p align="x' onclick='y">z`, `<img alt="&quot; onerror=&quot;x" src="data:image/png,">`,
    `<img src="data:image/png," style="background-image:url(${L}/v)">`, `<!--><img src=x onerror=1>-->`, `<![CDATA[<img src=x>]]>`,
    `<?xml <img src=${L}/w>?>`, `<p =x onclick=1>`, `<img alt=\`x\` src=\`${L}/y\`>`,
    // Raw text and tags that end somewhere else than a careless reader thinks.
    `<style></style\u000b><p class='${esc}'>`, `<style></styles><p class='${esc}'>`, `<style></style\u0000><p class='${esc}'>`,
    `<style/><p class='${esc}'>`, `<style media='>'><p class='${esc}'>`, `<style></style x='>'><p class='${esc}'>`, `<style></style`,
    `<style><!--</style><p class='--><style>${esc}'>`, `<p class='${esc}`, `<style><p class='${esc}`, `<p class=${esc}>`,
    `<script><!--<script></script>${esc}</script>`, `<!DOCTYPE html PUBLIC "${esc}">`, `</ ${esc}>`,
  ];
}

const loose = L => ["<", ">", "\"", "'", "/", "=", " ", "\n", "\0", "&quot;", "&lt;", "<!--", "-->", "<p", "<img", "<style", "</style>", "<td", "script", "onclick", "onerror",
  "src", "style", "class", "alt", "data:image/png,x", L + "/z", "a", "`", "<script>", "]]>", "<svg", "<math", "\t", "\u2028", "\ud83c\udf0d", "K", "ſ", "İ"];
// One construct hidden in another, sometimes with the wrong end.
const pairs = [["<style>", "</style>"], ["<STYLE media='", "'>"], ["</style x=\"", "\">"], ["<p class='", "'>"], ["<td alt=\"", "\">"], ["<p class=", " >"],
  ["<img src='data:image/png,", "'>"], ["<title>", "</title>"], ["<script>", "</script>"], ["<table>", "</table>"], ["<svg>", "</svg>"],
  ["<!--", "-->"], ["<!--", "--!>"], ["<!", ">"], ["<?", ">"], ["</", ">"]];
const leaves = L => ["</style>", "</style\v>", "</style\0>", "</styl", "<style/>", "</title>", "</script>", "-->", "<!-->", "<!--->", "'", "\"", ">", "<", "=", "/", " ", "\f", "\ud83c", "\udf0d", "x",
  `<a href=${L}/a>`, `<meta http-equiv=refresh content=0;url=${L}/b>`, `<iframe src=${L}/c>`, "<b onclick=x>"];

export function fuzz(base, seed, count) {
  const L = base + "/leak", words = loose(L), ends = leaves(L);
  const rnd = n => (seed = (seed * 48271) % 2147483647) % n, pick = list => list[rnd(list.length)];
  const nest = depth => {
    if (!depth || rnd(3) === 0) return pick(ends);
    const [open, close] = pick(pairs);
    return open + nest(depth - 1) + nest(depth - 1) + (rnd(5) ? close : pick(ends));
  };
  return [...Array.from({ length: count }, () => Array.from({ length: 2 + rnd(16) }, () => pick(words)).join("")),
    ...Array.from({ length: count }, () => nest(4) + nest(4))];
}

const css = "p{color:rgb(1,2,3)}";
// The text on screen must be what a browser shows for the original.
export const plain = {
  styleComment: `<style><!-- ${css} --></style><p>x</p>`,
  styleLess: `<style>@media (width < 9000px) { ${css} }</style><p>x</p>`,
  styleRange: `<style>@media (1px <= width <= 9000px) { ${css} }</style><p>x</p>`,
  styleContent: `<style>b::before{content:"<b>"} ${css}</style><p>x</p>`,
  stylePlain: `<style>${css}</style><p>x</p>`,
  child: `<style>ul > li { color: red } /* a < b */ ${css}</style><ul><li>x</li></ul><p>x</p>`,
  shortComment: `<p>a</p><!--><p>b</p><!-- c --><p>d</p>`,
  dashComment: `<p>a</p><!---><p>b</p><!-- c --><p>d</p>`,
  bangComment: `<p>a</p><!-- c --!><p>b</p><!-- c --><p>d</p>`,
  strayApos: `<p title=Bob's>one</p><p>two, don't lose this</p><p>three</p>`,
  strayQuote: `<table><tr><td align=center">12.5</td><td align="right">99</td></tr></table>`,
  spacedValue: `<p class = "a > b" title = 'c > d'>one</p>`,
  bogus: `<!don't><p>it's here</p></ don't><?don't><p>too</p>`,
  emojiComment: `<p>a</p><!-- \ud83c\udf0d --><p>b \ud83c\udf0d</p>`,
  emojiScript: `<script>x='\ud83c\udf0d'</script><p>b</p>`,
  emojiTitle: `<title>\ud83c\udf0d</title><p>b</p>`,
  title: `<!DOCTYPE html><html><head><title>Q3 Report</title><script>var a = 1;\nif (a) track('x');</script></head><body><h1>Hi</h1></body></html>`,
  comment: `<p>a</p><!-- draft: do not send --><p>b</p><!-- <b>old price 90</b> -->`,
  gtInAttr: `<p title="a > b" class="x">text</p><img alt="1 > 0" src="data:image/png;base64,iVBORw0KGgo=">`,
  lessThan: `<p>水位 < 2.5 m，风速 <5 kn，正常</p><p>next</p>`,
  valueless: `<table><tr><td nowrap colspan=2>x</td></tr></table>`,
  entity: `<p>a &lt;b&gt; &amp; c</p>`,
};

// Runs in the page: every element and attribute that is not on the white list.
export function audit(root) {
  const tags = new Set("html head body p br hr h1 h2 h3 i b em strong code pre ol ul li blockquote style img table tr td th thead tbody tfoot div span".split(" "));
  const attrs = new Set("class style colspan rowspan width height align alt src".split(" "));
  const bad = [], policy = root.ownerDocument.head.firstElementChild;
  if (policy?.httpEquiv !== "Content-Security-Policy") bad.push("no policy");
  for (const el of [root, ...root.querySelectorAll("*")]) {
    if (el === policy) continue;
    if (!tags.has(el.localName) || el.namespaceURI !== "http://www.w3.org/1999/xhtml") bad.push(el.localName);
    for (const a of el.attributes)
      if (!attrs.has(a.name) || a.name === "src" && !(el.localName === "img" && a.value.startsWith("data:image/"))) bad.push(el.localName + "." + a.name);
  }
  return bad;
}
