///|
test "initials use the first code point of the first and last nonempty words" {
  assert_eq(@widgets.initials(""), "?")
  assert_eq(@widgets.initials("   "), "?")
  assert_eq(@widgets.initials("guest"), "G")
  assert_eq(@widgets.initials("  ada   byron  lovelace  "), "AL")
  assert_eq(@widgets.initials("𠮷田 太郎"), "𠮷太")
  assert_eq(@widgets.initials("123"), "1")
  assert_eq(@widgets.initials("ß"), "ß")
  assert_eq(@widgets.initials("李"), "李")
}

///|
test "initials uppercase Latin, Cyrillic and accented Greek letters" {
  assert_eq(@widgets.initials("élise dubois"), "ÉD")
  assert_eq(@widgets.initials("мария смирнова"), "МС")
  assert_eq(@widgets.initials("žofie"), "Ž")
  assert_eq(@widgets.initials("ύψος ώρα"), "ΎΏ")
  assert_eq(@widgets.initials("έλενα άλφα"), "ΈΆ")
}

///|
test "badge, key cap and avatar expose their names without decorative initials" {
  let f = fx()
  f.ui.badge(f.scope, f.root, () => "Draft") |> ignore
  f.ui.kbd(f.scope, f.root, () => "Ctrl+K") |> ignore
  f.ui.avatar(f.scope, f.root, () => "Ada Lovelace") |> ignore
  assert_eq(f.ax().map(r => r.label).filter(s => !s.is_empty()), [
    "Draft", "Ctrl+K", "Ada Lovelace",
  ])
}

///|
test "avatar group updates both the visible count and spoken names as the list shrinks and grows" {
  let f = fx()
  let names = f.scope.signal(["Ada", "Grace", "Alan", "Edsger"])
  f.ui.avatar_group(f.scope, f.root, "Team", () => names.get(), max=2) |> ignore
  fn check(labels : Array[String], visible : Array[String]) -> Unit raise {
    assert_eq(f.ax().map(r => r.label).filter(s => !s.is_empty()), labels)
    let text = f
      .scene()
      .collect_ax_scene_nodes()
      .map(n => n.text)
      .filter(s => !s.is_empty())
    assert_eq(text, visible)
  }
  check(["Team", "Ada", "Grace", "2 more"], ["A", "G", "+2"])
  names.set(["Lin"])
  check(["Team", "Lin"], ["L"])
  names.set(["Lin", "Alan", "Grace"])
  check(["Team", "Lin", "Alan", "1 more"], ["L", "A", "+1"])
}
