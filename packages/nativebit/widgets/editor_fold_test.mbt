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
