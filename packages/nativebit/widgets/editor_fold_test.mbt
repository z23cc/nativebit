///|
test "folding preserves both boundary lines and maps visible rows to source lines" {
  let text = "前言😀\n函数 示例() { // 开始\n  你好\n  🌍\n} // 结束\n尾声"
  let folds = @widgets.FoldMap::new(text)
  assert_eq(folds.visible_text(), text)
  assert_false(folds.is_folded(1))
  assert_true(folds.toggle(1))
  assert_true(folds.is_folded(1))
  assert_eq(
    folds.visible_text(),
    "前言😀\n函数 示例() { // 开始\n} // 结束\n尾声",
  )
  for visible, source in [0, 1, 4, 5] {
    assert_eq(folds.source_line(visible), Some(source))
    assert_eq(folds.visible_line(source), Some(visible))
  }
  assert_true(folds.visible_line(2) is None)
  assert_true(folds.visible_line(3) is None)
  assert_true(folds.source_line(4) is None)
  ignore(folds.toggle(1))
  assert_false(folds.is_folded(1))
  assert_eq(folds.visible_text(), text)
  assert_eq(folds.visible_line(3), Some(3))
}

///|
test "reveal opens nested folds containing the source line and leaves siblings folded" {
  let text = "outer {\n  inner {\n    body\n  }\n}\nother {\n  more\n}"
  let folds = @widgets.FoldMap::new(text)
  assert_true(folds.toggle(1))
  assert_eq(
    folds.visible_text(),
    "outer {\n  inner {\n  }\n}\nother {\n  more\n}",
  )
  assert_true(folds.toggle(0))
  assert_true(folds.toggle(5))
  assert_eq(folds.visible_text(), "outer {\n}\nother {\n}")
  assert_eq(folds.source_line(3), Some(7))
  assert_true(folds.visible_line(2) is None)
  folds.reveal(2)
  assert_false(folds.is_folded(0))
  assert_false(folds.is_folded(1))
  assert_true(folds.is_folded(5))
  assert_eq(folds.visible_line(2), Some(2))
  assert_true(folds.visible_line(6) is None)
  assert_eq(
    folds.visible_text(),
    "outer {\n  inner {\n    body\n  }\n}\nother {\n}",
  )
  folds.unfold_all()
  assert_false(folds.is_folded(5))
  assert_eq(folds.visible_text(), text)
  assert_eq(folds.source_line(6), Some(6))
}

///|
test "braces inside line comments and quoted strings cannot delimit folds" {
  let text = "// {\nlet s = \"{\"\nreal {\n  // }\n  let t = \"}\"\n  body\n}\nend"
  let folds = @widgets.FoldMap::new(text)
  assert_false(folds.toggle(0))
  assert_false(folds.toggle(1))
  assert_true(folds.toggle(2))
  assert_eq(folds.visible_text(), "// {\nlet s = \"{\"\nreal {\n}\nend")
  assert_eq(folds.source_line(3), Some(6))
}

///|
test "invalid source and visible lines leave the folded document unchanged" {
  let folds = @widgets.FoldMap::new("{\nbody\n}")
  assert_true(folds.toggle(0))
  for line in [-1, 3] {
    assert_false(folds.toggle(line))
    assert_false(folds.is_folded(line))
    assert_true(folds.visible_line(line) is None)
    assert_true(folds.source_line(line) is None)
    folds.reveal(line)
  }
  assert_false(folds.toggle(1))
  assert_false(folds.toggle(2))
  assert_true(folds.source_line(2) is None)
  assert_true(folds.is_folded(0))
  assert_eq(folds.visible_text(), "{\n}")
}

///|
test "app folds use inclusive last lines alongside brace folds and follow edits" {
  let (_, ed, a) = assist_fx("two\nthree\n  x\n  y\n{\nz\n}")
  a.set_folds([(1, 3), (-1, 4), (1, 9), (4, 3)])
  let map = a.fold_map()
  assert_true(map.toggle(1))
  assert_true(map.toggle(4))
  assert_eq(map.visible_text(), "two\nthree\n{\n}")
  assert_true(ed.buffer().set_text("three\n  x\n  y\n{\nz\n}"))
  let moved = a.fold_map()
  assert_true(moved.toggle(0))
  assert_eq(moved.visible_text(), "three\n{\nz\n}")
  assert_true(ed.set_selections([(0, 0)]))
  assert_true(ed.replace_selections("begin\n"))
  let shifted = a.fold_map()
  assert_true(shifted.toggle(1))
  assert_eq(shifted.visible_text(), "begin\nthree\n{\nz\n}")
  assert_true(ed.undo())
  assert_true(a.fold_map().toggle(0))
  a.set_folds([(0, 5)])
  let all = a.fold_map()
  assert_true(all.toggle(0))
  assert_eq(all.visible_text(), "three")
  all.reveal(5)
  assert_eq(all.visible_text(), ed.text())
  a.set_folds([])
  assert_false(a.fold_map().toggle(0))
}
