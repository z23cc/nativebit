///|
fn html_of(document : Document) -> String {
  write_html(document.to_slice())
}

///|
fn html_drawn(html : String) -> String {
  Editor::new(read_html(html).document).draw()
}

///|
fn check_html(document : Document) -> Unit raise {
  let html = html_of(document)
  let back = read_html(html, custom=_ => true)
  assert_true(!back.cut)
  if seen(back.document) != seen(document) {
    let draw = (document : Document) => Editor::new(document).draw()
    fail("\n\{html}\nis\n\{draw(back.document)}\nand not\n\{draw(document)}")
  }
}

///|
test "HTML out" {
  let cases = [
    ("a", "a"),
    ("a⏎b", "<p>a</p><p>b</p>"),
    ("a⏎", "<p>a</p><p><br></p>"),
    ("# a", "<h1>a</h1>"),
    ("- a⏎b⏎⇥c", "<ul><li>a</li><li>b<ul><li>c</li></ul></li></ul>"),
    ("3. a⏎b", "<ol start=\"3\"><li>a</li><li>b</li></ol>"),
    (
      "[x] a⏎b", "<ul><li><input type=\"checkbox\" checked disabled>a</li><li><input type=\"checkbox\" disabled>b</li></ul>",
    ),
    ("> a⏎b", "<blockquote><p>a</p><p>b</p></blockquote>"),
    ("a  b", "<span style=\"white-space: pre-wrap\">a  b</span>"),
    ("a<b>&", "a&lt;b&gt;&amp;"),
    ("a↵b", "a<br>b"),
  ]
  for case in cases {
    let (keys, html) = case
    assert_eq((keys, html_of(played(keys).document())), (keys, html))
  }
  let ink : Style = {
    ..plain_style,
    bold: true,
    color: Some(Tone(Red)),
    link: Link::new("https://a.b/?c&d", title="\"t\""),
  }
  assert_eq(
    write_html(Slice::text(Inlines::new("a", style=ink))),
    "<a href=\"https://a.b/?c&amp;d\" title=\"&quot;t&quot;\"><span style=\"color: #dc2626\" data-ink=\"red\"><strong>a</strong></span></a>",
  )
}

///|
test "a document comes back from its HTML" {
  let dice = Dice(91UL)
  for _ in 0..<6000 {
    check_html(dice.document(1 + dice.below(8)))
  }
  let relative = { ..plain_style, link: Link::new("../a?b"), }
  let odd : Array[Body] = [
    Paragraph(Inlines::new("a\n")),
    Paragraph(Inlines::new("\n")),
    Paragraph(Inlines::new(" a \n\n b ")),
    Paragraph(Inlines::new("a", style=relative)),
    Paragraph(Inlines::new("\u{A0}a\u{A0}")),
    Code("a \"b\" <c>", "\n\na\n\n"),
    Code("c++", "</code></pre>"),
    Custom({ kind: "k\"", data: "{\"a\": \"<&>\"}\n\n", text: "a\n\tb", }),
  ]
  for body in odd {
    check_html(Document::new([Block::new(body)]))
  }
}

///|
test "HTML of other apps" {
  let cases = [
    // Browsers and Google Docs.
    (
      "<html>\n<body>\n<!--StartFragment--><b style=\"font-weight:normal;\" id=\"docs-internal\"><p dir=\"ltr\"><span style=\"font-weight:700;white-space:pre-wrap;color:#000000\">a  b</span></p><br><ul><li dir=\"ltr\"><p>c</p></li><ul><li>d</li></ul></ul></b><br class=\"Apple-interchange-newline\"><!--EndFragment-->\n</body>\n</html>",
      "{b:a  b}\n\n- c\n  - d",
    ),
    (
      "<meta charset='utf-8'><span style=\"color: rgb(31, 35, 40); font-size: 16px; display: inline !important;\">see </span><a href=\"https://a.b/\" style=\"color: rgb(9, 105, 218); text-decoration: underline;\">this</a>",
      "see {l=https://a.b/:this}",
    ),
    ("<p>a\n  b <b> c</b> </p>  <p> d</p>", "a b {b:c}\nd"),
    ("<p>one<p>two<ul><li>a<li>b</ul>c", "one\ntwo\n- a\n- b\nc"),
    ("<div>a<div>b</div>c</div>", "a\nb\nc"),
    ("<h2>a <i>b</i></h2><hr><p>c</p>", "## a {i:b}\n---\nc"),
    ("<ol start=4><li>a<p>b</p></li><li>c</li></ol>", "4. a\n  b\n5. c"),
    (
      "<ul><li><input type=\"checkbox\" checked> a</li><li><p><input type=checkbox>b</p></li><li>c</li></ul>",
      "[x] a\n[ ] b\n- c",
    ),
    (
      "<table><thead><tr><th>a</th><th>b</th></tr></thead><tbody><tr><td><p>c</p><p>d</p></td><td></td><td>e<br>f</td></tr></tbody></table>g",
      "a\tb\nc d\t\te f\ng",
    ),
    (
      "<table><tr><td>a<table><tr><td>b<td>c</table>d<td>e</table>", "a b c d\te",
    ),
    (
      "<div class=\"highlight\"><pre lang=\"js\"><code class=\"hljs language-js\"><span>let</span> a\n  b\n</code></pre></div>",
      "`js` let a↵  b",
    ),
    (
      "a&nbsp;&#x1F44D;&#128077;&lt;&amp;lt;&bogus;&#xD800;&", "a\u{A0}👍👍<&lt;&bogus;\u{FFFD}&",
    ),
    ("1 < 2 <3 a<", "1 < 2 <3 a<"),
    (
      "<img src=\"https://a.b/c.png\" alt=\"c\" width=\"40px\">", "‹(https://a.b/c.png)›",
    ),
    ("<img src=\"data:image/png;base64,AAAA\" alt=\"c\">", "c"),
    ("<P>a<BR>b</P>", "a↵b"),
    ("<x-long>a</x-long><o:p>b</o:p>", "ab"),
    ("", ""),
  ]
  for case in cases {
    let (html, drawn) = case
    let got = html_drawn(html).replace_all(old="|", new="")
    assert_eq((html, got), (html, drawn))
  }
}

///|
test "colors of a page" {
  let style = (html : String) => {
    guard read_html(html).document.blocks[0].body is Paragraph(text) else {
      fail("no text")
    }
    text.runs[0].style
  }
  let red = Some(Ink::Rgb({ r: b'\xFF', g: b'\x00', b: b'\x00', }))
  for
    text in [
      "red", "#f00", "#FF0000", "#ff0000ff", "rgb(255,0,0)", "rgb(255 0 0 / 50%)",
      "RGBA(255, 0, 0, 0.5)",
    ] {
    assert_eq(style("<span style=\"color: \{text}\">a</span>").color, red)
    assert_eq(style("<mark style='background-color:\{text}'>a").highlight, red)
  }
  assert_eq(style("<font color=red>a</font>").color, red)
  assert_eq(style("<mark>a</mark>").highlight, Some(Tone(Yellow)))
  assert_eq(
    style("<span data-ink=pink style='color:#f00'>a").color,
    Some(Tone(Pink)),
  )
  for
    text in [
      "rgba(255,0,0,0)", "#333", "rgb(20,20,20)", "inherit", "url(x)", "#ff", "rgb(1",
      "rgb()", "#ggg", "",
    ] {
    assert_eq(style("<span style='color:\{text}'>a</span>").color, None)
  }
}

///|
test "nothing of a page that runs or leads elsewhere comes in" {
  let cases = [
    ("a<script>b<p>c</script>d", "ad"),
    ("a<SCRIPT>if (a</b) '</scriptx>'</SCRIPT >d", "ad"),
    ("a<style>p{}</style><title>t</title><iframe src=x>i</iframe>b", "ab"),
    ("a<template><p>b<template>c</template>d</template>e", "ae"),
    ("a<svg><a href='https://a.b'><text>b</text></a></svg>c", "ac"),
    ("a<p style='display:none'>b<p>c</p></p>d", "ad"),
    ("a<script>b", "a"),
    ("a<!-- <p>b --> c", "a c"),
    ("a<!--b", "a"),
    ("a<p title=\"b", "a"),
    ("<a href=\"javascript:x\">a</a>", "a"),
    ("<a href=\" java&#10;script:x\">a</a>", "a"),
    ("<a href=\"JaVaScRiPt:x\">a</a><a href='data:text/html,b'>b</a>", "ab"),
    ("<a href=\"file:///etc/passwd\">a</a><a href=\"/b\">b</a>", "ab"),
    ("<a data-relative href=\"javascript:x\">a</a>", "a"),
    ("<img onerror=\"x\" src=\"javascript:x\">a", "a"),
    (
      "<div data-custom=\"chart\" data-custom-data=\"x\">a chart</div>", "a chart",
    ),
  ]
  for case in cases {
    let (html, drawn) = case
    assert_eq(
      (html, html_drawn(html).replace_all(old="|", new="")),
      (html, drawn),
    )
  }
}

///|
test "HTML of any size and depth is read once" {
  let many = 200000
  let hostile = [
    "<div>".repeat(many),
    "<ul><li>".repeat(many),
    "<b>".repeat(many),
    "<table><tr><td>".repeat(many),
    "<blockquote>a".repeat(many),
    "</p>".repeat(many),
    "<".repeat(many),
    "<a".repeat(many),
    "<!--".repeat(many),
    "<svg>".repeat(many),
    "<script><".repeat(many),
    "&".repeat(many),
    "<p ".repeat(many),
    "<p a='".repeat(many),
    "&#".repeat(many),
    "<pre>\n<li>".repeat(many),
    "<i>a</b>".repeat(many),
    "\n".repeat(many),
    "<br>".repeat(many),
    "<x style='a:b;".repeat(many),
    "<\{"x".repeat(many)} data-mention=a>" + "<".repeat(many * 2),
  ]
  for html in hostile {
    let read = read_html(html).document
    assert_true(read.blocks.length() <= max_blocks)
    check_blocks(Blocks(read))
  }
  assert_true(read_html("<p>a".repeat(20001)).cut)
  assert_true(read_html("<p>a<p>b", max_blocks=1).cut)
  assert_true(!read_html("<p>a<p>b", max_blocks=2).cut)
  assert_eq(html_drawn("👍👍"), "|👍👍")
  let half = read_html("a👍", max_units=2)
  assert_true(half.cut)
  assert_eq(html_of(half.document), "a")
}

///|
test "any text is HTML" {
  let dice = Dice(92UL)
  let parts = [
    "<", ">", "</", "/>", "<p>", "</p>", "<ul>", "</ul>", "<ol start=2>", "</ol>",
    "<li>", "</li>", "<b>", "</b>", "<a href='https://a.b'>", "</a>", "<pre>", "</pre>",
    "<code class=language-a>", "</code>", "<table>", "</table>", "<tr>", "</tr>",
    "<td>", "</td>", "<blockquote>", "</blockquote>", "<h1>", "</h1>", "<br>", "<hr>",
    "<img src=https://a.b/c>", "<input type=checkbox checked>", "<!--", "-->", "<script>",
    "</script>", "<svg>", "</svg>", "\"", "'", "=", "&", "&amp;", "&#x", ";", " ",
    "\n", "\r\n", "\t", "a", "👍", "\u{0}", "中", "\u{FFFC}", "<span style='white-space:pre'>",
    "</span>", "<span data-mention=a data-label=b>", "<div data-custom=a>", "</div>",
    "<span style=\"", "color:red", "<s", "<dd>", "<p style='display:none'>",
  ]
  for i in 0..<20000 {
    let html = StringBuilder()
    for _ in 0..<dice.below(24) {
      html.write_string(dice.pick(parts))
    }
    let read = read_html(html.to_string(), custom=_ => i % 2 == 0).document
    check_blocks(Blocks(read))
    check_html(read)
  }
}
