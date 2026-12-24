///|
fn room_if(shown : Bool) -> TextBox? {
  if shown {
    Some({ width: 20.0, ascent: 10.0, descent: 4.0, })
  } else {
    None
  }
}

///|
test "formulas split at arbitrary marks grow into the same rows as a single read" {
  let math = TextMath::new(
    @markdown.MathSyntax::tex(),
    measure=(f, _) => room_if(!f.tex.contains("\\no")),
    show=(_, _, parent, _, _, _, _) => parent,
  )
  let seed = Ref(713U)
  let pick = n => {
    seed.val = seed.val * 1664525U + 1013904223U
    (seed.val >> 8).reinterpret_as_int() % n
  }
  let pieces = [
    "$$x$$", "\\[a+b\\]", "$$\\no$$", "a $$z$$ b", "word", " $y$ ", "\\(p\\),", "$\\no$",
    "[$q$](u)", "# ", "|$a$|b|\n|-|-|\n|c|$d$|\n", "\n\n", "\n", "> ", "- ", "> - $$q$$",
    "~~~\n$$k$$\n~~~", "`$m$`", "$$", "\\[", "\\]", "x\n- y\n= z",
  ]
  for i in 0..<1000 {
    let sc = @signal.Scope::root(@signal.Graph::new())
    let text = if i == 0 {
      "$$x$$\n\n\\[y\\]\n\n$$\\no$$"
    } else {
      Array::makei(3 + pick(12), _ => pieces[pick(pieces.length())]).join("")
    }
    let rows = TextRows::new(sc, _ => None, math=Some(math))
    for end = 1
        end < text.length()
        end = end + (if i == 0 { 1 } else { 1 + pick(11) }) {
      rows.update(Growing(text[:end].to_owned()))
    }
    for source in [TextSource::Growing(text), Markdown(text)] {
      rows.update(source)
      let fresh = TextRows::new(sc, _ => None, math=Some(math))
      fresh.update(source)
      assert_eq(rows.starts, fresh.starts, msg=text)
      assert_eq(rows.blocks, fresh.blocks, msg=text)
      for j, row in rows.rows {
        assert_true(row.is_same(fresh.rows[j]), msg=text)
      }
      if i == 0 {
        assert_eq(
          rows.rows.filter(row => row.body is Formula(_, ..)).length(),
          2,
        )
      }
    }
    sc.dispose()
  }
}

///|
test "a text that grows asks once for each of its formulas" {
  let calls = Ref(0)
  let math = TextMath::new(
    @markdown.MathSyntax::tex(),
    measure=(_, size) => {
      calls.val += 1
      room_if(size == text_size)
    },
    show=(_, _, parent, _, _, _, _) => parent,
  )
  let sc = @signal.Scope::root(@signal.Graph::new())
  let rows = TextRows::new(sc, _ => None, math=Some(math))
  let text = StringBuilder()
  for i in 0..<50 {
    text.write_string("$$x_{\{i}}$$\n")
    rows.update(Growing(text.to_string()))
  }
  assert_eq(calls.val, 50)
  rows.update(Markdown(text.to_string() + "."))
  rows.update(Markdown("$$x_{7}$$"))
  assert_eq(calls.val, 50)
  sc.dispose()
}

///|
test "blanks go beside a formula, and stay beside a picture and in code" {
  let math = TextMath::new(
    @markdown.MathSyntax::tex(),
    measure=(_, _) => room_if(true),
    show=(_, _, parent, _, _, _, _) => parent,
  )
  let source = @signal.ImageSource::bytes(b"a")
  for
    (text, words) in [
      ("x $$a$$ y", ["x", "y"]),
      ("x ![](u) y", ["x ", " y"]),
      ("x $$a$$ y ![](u) z", ["x", "y ", " z"]),
      ("`a  ` $$b$$`  c`", ["a  ", "  c"]),
      ("x\u{a0}$$a$$\u{a0}y", ["x\u{a0}", "\u{a0}y"]),
    ] {
    let sc = @signal.Scope::root(@signal.Graph::new())
    let rows = TextRows::new(sc, _ => Some(source), math=Some(math))
    rows.update(Markdown(text))
    let shown = rows.rows.filter_map(row => {
      if row.body is Words(_, ..) {
        Some(row.body.item_text(0))
      } else {
        None
      }
    })
    assert_eq(shown, words, msg=text)
    sc.dispose()
  }
}

///|
test "a new width asks once for the text to be read again" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  defer sc.dispose()
  let math = TextMath::new(
    @markdown.MathSyntax::tex(),
    measure=(f, _) => {
      let width : Float = if f.tex == "x" { 20.0 } else { 300.0 }
      Some({ width, ascent: 12.0, descent: 4.0, })
    },
    show=(_, _, parent, _, _, _, _) => parent,
  )
  let text = "$x$ and $wide$."
  for source in [TextSource::Growing(text), Markdown(text)] {
    let rows = TextRows::new(sc, _ => None, math=Some(math))
    rows.update(source)
    for width in [(480.0 : Float), 60.0, 480.0, 60.0] {
      if rows.set_width(width) {
        rows.update(source)
      }
      assert_false(rows.set_width(width))
      assert_eq(
        rows.rows[0].body.item_text(0),
        "\u{fffc} and " + (if width == 60.0 { "$wide$." } else { "\u{fffc}." }),
      )
    }
  }
}

///|
test "a table column makes room for a formula wider than the view" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  defer sc.dispose()
  let math = TextMath::new(
    @markdown.MathSyntax::tex(),
    measure=(_, _) => Some({ width: 320, ascent: 12, descent: 4, }),
    show=(_, _, parent, _, _, _, _) => parent,
  )
  let rows = TextRows::new(sc, _ => None, math=Some(math))
  rows.set_width(100) |> ignore
  rows.update(Markdown("a|b\n-|-\nc|$wide$"))
  guard rows.rows[0].body is Grid(t) else { fail("expected a table") }
  assert_true(rows.column_widths(t)[1].0 >= 320)
}
