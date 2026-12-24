///|
fn read(text : String) -> Array[@markdown.Block] {
  @markdown.parse(text, math=@markdown.MathSyntax::tex()).blocks
}

///|
/// The formulas of a text of one paragraph, `!` before those of their own line, and the rest of it.
fn formulas(text : String) -> String raise {
  guard read(text) is [Paragraph(inlines)] else { fail("not one paragraph") }
  inlines
  .map(inline => {
    match inline {
      Math(f) => (if f.display { "<!" } else { "<" }) + f.tex + ">"
      Text(span) => span.text
      Image(image) => image.alt
    }
  })
  .join("")
}

///|
test "dollar signs mark formulas and prices stay text" {
  let same = (text : String) => assert_eq(formulas(text), text)
  assert_eq(formulas("a $x$ b"), "a <x> b")
  assert_eq(formulas("$x$, $y$."), "<x>, <y>.")
  assert_eq(formulas("函数$f(x)$是"), "函数<f(x)>是")
  assert_eq(formulas("the $n$th"), "the <n>th")
  same("$5 and $10")
  same("$5, $6 and $7")
  same("from $ 5 to 6 $")
  same("$x $")
  same("US$5 is A$7")
  same("$x$5")
  same("$HOME and $PATH")
  same("a $ b")
  same("$")
  same("$$")
  same("$$$$")
  same("$$ $$")
  same("it ends in $")
  assert_eq(formulas("\\$x$"), "$x$")
  assert_eq(formulas("$a\\$b$"), "<a\\$b>")
  assert_eq(formulas("$$x$$"), "<!x>")
  assert_eq(formulas("so $$ x $$ holds"), "so <!x> holds")
  assert_eq(formulas("$$\\text{if $x$}$$"), "<!\\text{if $x$}>")
}

///|
test "bracket marks are read before the escapes" {
  assert_eq(formulas("a \\(x_1\\) b"), "a <x_1> b")
  assert_eq(formulas("\\[x\\]"), "<!x>")
  assert_eq(formulas("so \\[ x \\] holds"), "so <!x> holds")
  assert_eq(formulas("see \\[1\\]"), "see [1]")
  assert_eq(formulas("open \\(x"), "open (x")
  assert_eq(formulas("open \\[ x"), "open [ x")
  assert_eq(formulas("\\[a \\\\[4pt] b\\]"), "<!a \\\\[4pt] b>")
}

///|
test "TeX is out of reach of the marks around it" {
  assert_eq(formulas("$a_1 * b_2 * c$"), "<a_1 * b_2 * c>")
  assert_eq(formulas("*a $b*c$ d*"), "a <b*c> d")
  assert_eq(formulas("`$x$` and $y$"), "$x$ and <y>")
  assert_eq(formulas("$a [b](c) d$"), "<a [b](c) d>")
  guard read("[a $x$](u)") is [Paragraph([Text(a), Math(f)])] else { fail("") }
  assert_eq(a.link.map(link => link.url), Some("u"))
  assert_eq(f, @markdown.Formula::new("x", link=@markdown.Link::new("u")))
}

///|
test "the lines of a formula begin no blocks" {
  for
    body in [
      "a\n- b", "a\n= b", "a\n=\nb", "- a\n+ b", "# a", "> a", "1. a", "a\n---\nb",
      "    a\n  b", "```\na", "|a|\n|-|", "\\begin{aligned}\na &= b \\\\\n  &= c\n\\end{aligned}",
    ] {
    for marks in [("$$", "$$"), ("\\[", "\\]")] {
      let text = marks.0 + "\n" + body + "\n" + marks.1
      for around in [("", ""), ("so\n", "\nholds"), ("- ", "\n- c")] {
        let blocks = read(around.0 + text + around.1)
        let inlines = match blocks {
          [Paragraph(inlines)] => inlines
          [List({ items: [{ blocks: [Paragraph(inlines)], .. }, _], .. })] =>
            inlines
          _ => fail("\{text} gave \{blocks.length()} blocks")
        }
        assert_true(
          inlines.iter().any(i => i is Math({ display: true, .. })),
          msg=text,
        )
      }
    }
  }
  // In a quote each line has its mark.
  guard read("> $$\n> a\n> - b\n> $$\n\nc")
    is [Quote([Paragraph([Math(f)])]), Paragraph(_)] else {
    fail("quote")
  }
  assert_eq(f.tex, "a\n- b")
}

///|
test "a blank line ends what nothing closed, and its lines are blocks again" {
  assert_true(read("$$\na\n\nb\n$$") is [Paragraph(_), Paragraph(_)])
  assert_true(read("$$ a\n- b\n\nc") is [Paragraph(_), List(_), Paragraph(_)])
  assert_true(
    read("> $$\n> a\n>\n> b $$") is [Quote([Paragraph(_), Paragraph(_)])],
  )
  assert_true(read("$$ a\r\n- b\r\n\r\nc") is [_, List(_), _])
  assert_true(read("$$ a\\\r\r- b\r$$") is [Paragraph(_), List(_)])
}

///|
test "a formula keeps its lines and no more than them" {
  // The sign alone in a line is a blank line only where each line is quoted.
  assert_eq(formulas("$$\nx\n>\ny\n$$"), "<!x\n>\ny>")
  assert_true(read("> $$\n> x\n>\n> y\n> $$") is [Quote([_, _])])
  // The line that ends a formula heads no table.
  assert_true(read("$$\nx\n$$\n|---|\nabc") is [Paragraph([Math(_), ..])])
  assert_true(read("$$ x $$ | b\n---|---\n1 | 2") is [Table(_)])
  // What is copied is what was written.
  for around in [("", ""), ("- ", "  "), ("> ", "> ")] {
    let text = "$$\n  a\n\t+ b\n$$"
    let source = around.0 + text.replace_all(old="\n", new="\n" + around.1)
    let inlines = match read(source) {
      [Paragraph(inlines)]
      | [Quote([Paragraph(inlines)])]
      | [List({ items: [{ blocks: [Paragraph(inlines)], .. }], .. })] => inlines
      _ => fail(source)
    }
    guard inlines is [Math(formula)] else { fail(source) }
    assert_eq(formula.source, text)
  }
}

///|
test "a finished text that goes on after all is read like one set at once" {
  let stream = @markdown.Stream::new(math=@markdown.MathSyntax::tex())
  let start = "a\n\n$$\nx\n- y\n"
  stream.update(start, growing=false)
  assert_true(stream.blocks() is [_, Paragraph(_), List(_)])
  stream.update(start + "$$", growing=false)
  assert_true(stream.blocks() is [_, Paragraph([Math(_)])])
}

///|
test "headings and cells keep their formulas" {
  guard read("# A $x$\n\n| $a$ | $$b$$ |\n|-|-|\n| $c \\| d$ | e |")
    is [Heading(1, [Text(_), Math(x)]), Table(table)] else {
    fail("")
  }
  assert_eq(x.tex, "x")
  assert_true(
    table.header is [[Math({ tex: "a", .. })], [Math({ tex: "b", .. })]],
  )
  assert_true(table.rows is [[[Math({ tex: "c | d", .. })], _]])
}

///|
test "without a syntax the marks are text" {
  assert_eq(
    @markdown.parse("$x$ and\n$$\n- y\n$$"),
    @markdown.parse("$x$ and\n$$\n- y\n$$", math?=None),
  )
  guard @markdown.parse("$a_1$ \\(b\\)").blocks is [Paragraph([Text(span)])] else {
    fail("")
  }
  assert_eq(span.text, "$a_1$ (b)")
}

///|
test "what is written of a formula shows as it is until its end arrives" {
  let growing = (text : String) => {
    let stream = @markdown.Stream::new(math=@markdown.MathSyntax::tex())
    stream.update(text)
    stream.blocks()
  }
  for
    text in [
      "$$", "$$x_1 * y_2", "$$\n- a\n- **b", "$$x$", "\\[\n= a", "a\n$$\n|b|",
    ] {
    guard growing(text) is [Paragraph([Text(span)])] else {
      fail("\{text} is not one text")
    }
    assert_eq(
      span.text.replace_all(old="\n", new=" "),
      text.replace_all(old="\n", new=" "),
    )
  }
  // A digit may follow, and then it is a price.
  assert_true(growing("$x$") is [Paragraph([Text(_)])])
  assert_true(growing("$x$ a") is [Paragraph([Math(_), Text(_)])])
  assert_true(growing("$$x$$") is [Paragraph([Math(_)])])
}

///|
let math_pieces : Array[String] = [
  "$", "$$", "\\(", "\\)", "\\[", "\\]", "x", "1", " ", "\n", "\n\n", "- ", "> ",
  "= ", "|", "|-|", "\\", "`", "*", "_", "a^2", "\\frac{a}{b}", "\n$$\n", "\n\\[\n",
  "\n\\]\n", "# ", "中文", ",", "\r\n", "\r", "\\\r", ">\n", "    ", "[a](b)",
  "\n---\n",
]

///|
test "a text that grows by random cuts ends as the same text set at once" {
  let mut seed = 20261223U
  let random = (n : Int32) => {
    seed = seed * 1664525U + 1013904223U
    ((seed >> 8) % n.reinterpret_as_uint()).reinterpret_as_int()
  }
  let math = @markdown.MathSyntax::tex()
  for _ in 0..<4000 {
    let out = StringBuilder()
    for _ in 0..<(2 + random(14)) {
      out.write_string(math_pieces[random(math_pieces.length())])
    }
    let text = out.to_string()
    let stream = @markdown.Stream::new(math~)
    let mut end = 0
    while end < text.length() {
      end = (end + 1 + random(3)).min(text.length())
      let part = text[:end].to_owned()
      // Now and then the text seems finished, and goes on after all.
      let growing = random(4) > 0
      stream.update(part, growing~)
      let fresh = @markdown.Stream::new(math~)
      fresh.update(part, growing~)
      assert_eq(stream.blocks(), fresh.blocks(), msg="\{part.escape()}")
    }
    stream.update(text, growing=false)
    assert_eq(
      stream.blocks(),
      @markdown.parse(text, math~).blocks,
      msg="\{text.escape()}",
    )
  }
}

///|
test "marks that nothing closes take linear time" {
  let math = @markdown.MathSyntax::tex()
  // Each would be a billion steps when every mark searched to the end.
  for piece in ["$a ", "\\(a ", "\\[ a\n", "$$a$ ", "a\n$$ \\(", "$$$ "] {
    let text = piece.repeat(40000)
    assert_true(!@markdown.parse(text, math~).blocks.is_empty())
    // One mark at the end closes only the first of those before it.
    let text = piece + "\n" + "\\(x\n".repeat(40000) + "\\)"
    assert_true(!@markdown.parse(text, math~).blocks.is_empty())
  }
}
