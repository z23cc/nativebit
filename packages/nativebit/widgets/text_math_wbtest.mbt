///|
test "formulas split at arbitrary marks grow into the same rows as a single read" {
  let math = TextMath::new(
    @markdown.MathSyntax::tex(),
    accepts=f => !f.tex.contains("\\no"),
    show=(_, _, parent, _, _, _) => parent,
  )
  let seed = Ref(713U)
  let pick = n => {
    seed.val = seed.val * 1664525U + 1013904223U
    (seed.val >> 8).reinterpret_as_int() % n
  }
  let pieces = [
    "$$x$$", "\\[a+b\\]", "$$\\no$$", "a $$z$$ b", "word", " $y$ ", "\n\n", "\n",
    "> ", "- ", "> - $$q$$", "~~~\n$$k$$\n~~~", "`$m$`", "$$", "\\[", "\\]", "x\n- y\n= z",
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
