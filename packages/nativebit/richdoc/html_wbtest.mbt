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
  let back = read_html(html, allow=_ => true)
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
    (
      "a⏎b", "<p data-nativebit=\"whole\">a</p><p data-nativebit=\"whole\">b</p>",
    ),
    (
      "a⏎", "<p data-nativebit=\"whole\">a</p><p data-nativebit=\"whole\"><br></p>",
    ),
    ("# a", "<h1>a</h1>"),
    (
      "- a⏎b⏎⇥c", "<ul><li>a</li><li>b<ul><li data-nativebit=\"whole\">c</li></ul></li></ul>",
    ),
    (
      "3. a⏎b", "<ol start=\"3\"><li>a</li><li data-nativebit=\"whole\">b</li></ol>",
    ),
    (
      "[x] a⏎b", "<ul><li><input type=\"checkbox\" checked disabled>a</li><li data-nativebit=\"whole\"><input type=\"checkbox\" disabled>b</li></ul>",
    ),
    (
      "> a⏎b", "<blockquote><p>a</p><p data-nativebit=\"whole\">b</p></blockquote>",
    ),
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
    Picture(Picture::new("images/a.png", alt="a")),
    Paragraph(Inlines::atom(Picture(Picture::new("/a.png")))),
    Paragraph(
      Inlines::concat([
        Inlines::new("a", style=relative),
        Inlines::new("b", style={ ..relative, bold: true, }),
      ]),
    ),
  ]
  for body in odd {
    check_html(Document::new([Block::new(body)]))
  }
  let deep = Array::makei(max_levels, i => {
    if i % 3 == 0 {
      Level::Quote(100UL + i.to_uint64())
    } else {
      Item(100UL + i.to_uint64(), Ordered(2))
    }
  })
  let text = Inlines::new("a", style={ ..relative, bold: true, code: true, })
  let blocks = [Block::new(Paragraph(text), levels=deep), Block::new(Divider)]
  check_html(Document::new(blocks))
}

///|
test "what is copied is the same through HTML" {
  let dice = Dice(93UL)
  for _ in 0..<6000 {
    let from = Editor::new(dice.document(1 + dice.below(5)))
    random_select(dice, from)
    let slice = from.copy()
    let to = dice.document(1 + dice.below(3))
    let (one, two) = (Editor::new(to), Editor::new(to))
    random_select(dice, one)
    two.state = one.state
    let html = write_html(slice)
    let did = one.now(Paste(slice))
    let read = read_html(html, allow=_ => true)
    let did_too = !slice.is_empty() && two.now(Paste(read.to_slice()))
    if did != did_too || seen(one.document()) != seen(two.document()) {
      fail("\n\{html}\nis\n\{two.draw()}\nand not\n\{one.draw()}")
    }
  }
  // Lines from elsewhere go on in the line of the caret.
  for
    read in [
      read_html("<p>a</p><p>b</p>"),
      read_text("a\nb"),
      read_markdown("a\n\nb"),
    ] {
    let editor = played("xy←")
    assert_true(editor.now(Paste(read.to_slice())))
    assert_eq(editor.draw(), "xa\nb|y")
  }
}

///|
test "a document that is cut and pasted, here or elsewhere, is the same" {
  let dice = Dice(97UL)
  let check = (document : Document) => {
    let from = Editor::new(document)
    ignore(from.now(SelectAll))
    guard !from.copy().is_empty() else { return }
    let html = write_html(from.copy())
    let read = read_html(html, allow=_ => true).to_slice()
    let elsewhere = Editor::new(Document::new([]))
    ignore(elsewhere.now(Paste(read)))
    ignore(from.now(Delete))
    let left = from.draw()
    ignore(from.now(Paste(read)))
    for to in [elsewhere, from] {
      if seen(to.document()) != seen(document) {
        fail("\n\{html}\ninto\n\{left}\nis\n\{to.draw()}")
      }
    }
  }
  for _ in 0..<1000 {
    check(dice.document(1))
    check(dice.document(2 + dice.below(4)))
  }
}

///|
test "the text after an open end goes on in it" {
  // What is cut comes back as it was, here and through a clipboard.
  for
    keys in [
      "One⏎Two", "# One⏎Two", "One⏎# Two", "- One⏎Two", "> One⏎Two", "One⏎``` Two",
    ] {
    for from in 0..<=3 {
      for to in 0..<=3 {
        let editor = played(keys)
        editor.pick((0, from), (1, to))
        let cut = editor.copy()
        let was = editor.draw()
        let ways = [cut, read_html(write_html(cut)).to_slice()]
        if keys == "One⏎Two" {
          ways.push(read_text(write_text(cut)).to_slice())
        }
        for slice in ways {
          let editor = played(keys)
          editor.pick((0, from), (1, to))
          assert_true(editor.now(Delete))
          assert_true(editor.now(Paste(slice)))
          assert_eq(
            (was, editor.draw().replace_all(old="|", new="")),
            (
              was,
              was.replace_all(old="‹", new="").replace_all(old="›", new=""),
            ),
          )
        }
      }
    }
  }
  let paste = (keys : String, read : Imported) => {
    let editor = played(keys)
    assert_true(editor.now(Paste(read.to_slice())))
    editor.draw().replace_all(old="\n", new="⏎")
  }
  for
    case in [
      (read_text("a\nb"), "a⏎b|xy", "xa⏎b|y"),
      (read_text("a\nb\n"), "a⏎b⏎|xy", "xa⏎b⏎|y"),
      (read_html("<p>a</p><h1>b</h1>"), "a⏎# b|xy", "xa⏎# b|y"),
      (read_html("<p>a</p><hr>"), "a⏎---⏎|xy", "xa⏎---⏎|y"),
      (
        read_html("<p>a</p><pre>b\nc</pre>"),
        "a⏎`` b↵c|⏎xy",
        "xa⏎`` b↵c|⏎y",
      ),
      (
        read_html("<p>a</p><table><tr><td>b<td>c</table>"),
        "a⏎(b:c)⏎|xy",
        "xa⏎(b:c)⏎|y",
      ),
      (
        read_html("<table><tr><td>b<td>c</table><p>a</p>"),
        "(b:c)⏎a|xy",
        "x⏎(b:c)⏎a|y",
      ),
    ] {
    let (read, before, within) = case
    assert_eq(paste("xy←←", read), before)
    assert_eq(paste("xy←", read), within)
  }
}

///|
test "only a block that was copied here says that its end is open" {
  for
    case in [
      ("<h2>a</h2><pre data-nativebit=\"open\">b</pre>", false),
      ("<h2>a</h2><pre data-open=\"\">b</pre>", true),
      ("<h2>a</h2><div data-nativebit=\"open\"></div><pre>b</pre>", true),
      ("<h2>a</h2><p data-nativebit=\"open\"></p><pre>b</pre>", true),
      ("<div data-nativebit=\"open\"><h2>a</h2><pre>b</pre></div>", true),
      ("<h2>a</h2><ul><li data-nativebit=\"whole\">b</li></ul>", true),
      ("<h2>a</h2><ul><li data-nativebit=\"whole\">b<li>c</ul>", false),
      ("<h2>a</h2><p data-nativebit=\"\">b</p>", false),
    ] {
    assert_eq((case.0, read_html(case.0).to_slice().closed), case)
  }
}

///|
test "a whole block goes into a text as its text" {
  for
    case in [
      ("# ab", "xaby"),
      ("- ab", "xaby"),
      ("> ab", "xaby"),
      ("``` ab", "xaby"),
      ("---", "x\n---\ny"),
    ] {
    let (keys, drawn) = case
    let from = played(keys)
    ignore(from.now(SelectAll))
    if keys == "---" {
      from.pick((0, 0), (0, 1))
    }
    let editor = played("xy←")
    assert_true(editor.now(Paste(from.copy())))
    assert_eq((keys, editor.draw().replace_all(old="|", new="")), (keys, drawn))
  }
  // Lines of code stay code.
  let code = read_html("<pre>a\nb</pre>").to_slice()
  let editor = played("xy←")
  assert_true(editor.now(Paste(code)))
  assert_eq(editor.draw(), "x\n`` a↵b|\ny")
  // What has no text of its own keeps its quote, so a cut comes back behind a text.
  let html = "<p>x</p><blockquote><hr></blockquote><hr>"
  let editor = Editor::new(read_html(html).document)
  editor.pick((1, 0), (2, 0))
  let cut = editor.copy()
  assert_true(editor.now(Delete))
  assert_eq(editor.draw(), "x|\n---")
  assert_true(editor.now(Paste(cut)))
  assert_eq(editor.draw(), "x\n> ---\n‹---›")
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
      "‹(a:b:/c\nd::e\nf)›\ng",
    ),
    (
      "<table><tr><td>a<table><tr><td>b<td>c<tr><td>x</table>d<td>e</table>", "‹(a\nb c\nx\nd:e)›",
    ),
    (
      "<div class=\"highlight\"><pre lang=\"js\"><code class=\"hljs language-js\"><span>let</span> a\n  b\n</code></pre></div>",
      "`js` let a↵  b",
    ),
    (
      "a&nbsp;&#x1F44D;&#128077;&lt;&amp;lt;&bogus;&#xD800;&", "a\u{A0}👍👍<&lt;&bogus;\u{FFFD}&",
    ),
    // A space that a browser marks is one, also at the ends of what is copied.
    ("<b>one</b><span>&nbsp;</span>", "{b:one} "),
    ("<span class=\"Apple-converted-space\">&nbsp;</span>two", " two"),
    ("a <span>&nbsp;</span> b", "a   b"),
    (
      "<span style=\"white-space:pre\">a<span>&nbsp;</span><span>&nbsp;</span>b</span>",
      "a  b",
    ),
    (
      "<ul><li><input type=\"checkbox\"><span>&nbsp;</span>three</li></ul>", "[ ] three",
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
    ("a<span hidden>b</span>c", "ac"),
    ("a<span style='visibility:hidden'>b</span>c", "ac"),
    ("a<span style='display:none !important; display:inline'>b</span>c", "ac"),
    ("a<img hidden src='https://a.b/c.png'>b", "ab"),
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
    ("<img data-relative src=\"javascript:x\">a", "a"),
    ("a<img src=\"https://a.b/c\" style=\"display: none\">b", "ab"),
    ("a<img src=\"/c\">b", "ab"),
    (
      "<div data-custom=\"chart\" data-custom-data=\"x\">a chart</div>", "a chart",
    ),
    (
      "a <b><span data-mention=\"user\" data-id=\"1\" data-label=\"@ann\">@bob</span></b>",
      "a {b:@ann}",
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
test "a picture is the same in every format" {
  for
    url in [
      "https://a.b/c.png", "c.png", "/c.png", "", "urn:a:b", "mailto:a@b.c", "data:image/png;base64,AA",
      "javascript:x",
    ] {
    for size in [0, 1, 100000, 100001, 2147483647] {
      let picture = Picture::new(url, alt="a", width=size)
      let document = Document::new([Block::new(Picture(picture))])
      assert_eq(picture.width is Some(_), size is (1..<=100000))
      assert_eq(
        picture.url,
        if url.contains(":") && !url.contains("//") {
          ""
        } else {
          url
        },
      )
      assert_eq(read_json(write_json(document)), document)
      assert_eq(read_html(html_of(document)).document, document)
      let markdown = Body::Picture({ ..picture, width: None, })
      if !picture.url.is_empty() {
        assert_eq(
          read_markdown(markdown_of(document)).document.blocks[0].body,
          markdown,
        )
      }
    }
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
  // Elements that are too deep leave what is in them, and their ends close nothing.
  let deep = "<div>".repeat(max_open - 3) +
    "<ul><li><div><div><b>x</b></div></div>y</li></ul>"
  assert_eq(html_drawn(deep), "- |x\n  y")
}

///|
test "a block has as many styles as a frame can lay out" {
  for part in ["<b>a</b>b", "a<img src=https://a.b/c>"] {
    assert_true(!read_html(part.repeat(max_runs / 2)).cut)
    let read = read_html("<p>\{part.repeat(max_runs)}<p>c")
    assert_true(read.cut)
    let runs = (block : Block) => {
      block.body.inlines().map_or(0, text => text.runs.length())
    }
    assert_eq(read.document.blocks.map(runs), [max_runs])
  }
}

///|
test "a long address stands in a document only as often as there is room" {
  let url = "https://a.b/" + "x".repeat(900000)
  let runs = "a<b>a</b>".repeat(100000)
  let label = "[a] **[a]** ".repeat(80000)
  for
    read in [
      read_html("<a href='\{url}'>\{runs}</a>"),
      read_html("<a href='\{url}'>\{"a ".repeat(500000)}</a>"),
      read_html("<a href='\{url}'>\{"<p>a".repeat(15000)}</a>"),
      read_markdown("[a]: \{url}\n\n\{label}"),
      read_markdown("[a]: \{url}\n\n\{"![a] ".repeat(100000)}"),
      read_markdown("[a]: \{url}\n\n\{"[a]\n\n".repeat(100000)}"),
      read_markdown("[**a** \{"a **a** ".repeat(50000)}](\{url})"),
      read_markdown(
        "a|".repeat(128) +
        "\n" +
        "-|".repeat(128) +
        "\n" +
        "a|\n".repeat(300000),
      ),
    ] {
    let most = 20000000
    assert_true(write_json(read.document).length() < most)
    assert_true(html_of(read.document).length() < most)
    assert_true(markdown_of(read.document).length() < most)
  }
}

///|
test "any text is HTML" {
  let dice = Dice(92UL)
  let parts = [
    "<", ">", "</", "/>", "<p>", "</p>", "<ul>", "</ul>", "<ol start=2>", "</ol>",
    "<li>", "</li>", "<b>", "</b>", "<a href='https://a.b'>", "</a>", "<pre>", "</pre>",
    "<code class=language-a>", "</code>", "<table>", "</table>", "<tr>", "</tr>",
    "<td>", "</td>", "<td rowspan=2>", "<th colspan=2>", "<col width=9>", "<blockquote>",
    "</blockquote>", "<h1>", "</h1>", "<br>", "<hr>", "<img src=https://a.b/c>",
    "<input type=checkbox checked>", "<!--", "-->", "<script>", "</script>", "<svg>",
    "</svg>", "\"", "'", "=", "&", "&amp;", "&#x", ";", " ", "\n", "\r\n", "\t",
    "a", "👍", "\u{0}", "中", "\u{FFFC}", "<span style='white-space:pre'>", "</span>",
    "<span data-mention=a data-label=b>", "<div data-custom=a>", "</div>", "<span style=\"",
    "color:red", "<s", "<dd>", "<p style='display:none'>",
  ]
  for i in 0..<20000 {
    let html = StringBuilder()
    for _ in 0..<dice.below(24) {
      html.write_string(dice.pick(parts))
    }
    let read = read_html(html.to_string(), allow=_ => i % 2 == 0).document
    check_blocks(Blocks(read))
    check_html(read)
  }
}
