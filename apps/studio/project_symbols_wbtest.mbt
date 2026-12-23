///|
test "symbol picks select a whole name in the header or a narrow enum range" {
  fn pick(text : String, name : String) -> String? {
    guard declaration_name(text, (0, text.length()), name) is Some((a, b)) else {
      return None
    }
    Some(text[a:b].to_owned())
  }
  assert_eq(pick("pub fn p() { () }", "pub fn p"), Some("p"))
  assert_eq(
    pick("pub fn[A] ident(a : A) -> A { a }", "pub fn ident"),
    Some("ident"),
  )
  assert_eq(pick("pub fn Point::new()", "pub fn Point::new"), Some("new"))
  assert_eq(pick("Green", "pub enum Color::Green"), Some("Green"))
  assert_eq(pick("pub fn previous() { p() }", "pub fn p"), None)
}

///|
test "workspace symbols reject foreign and malformed locations and bound unique results" {
  let loc : Json = {
    "uri": "file:///project/lib.mbt",
    "range": nav_test_range(0, 0, 1, 1),
  }
  let first : Json = { "location": loc, "name": "pub fn hello" }
  let rows : Array[Json] = [
    {
      "location": {
        "uri": "file:///other/a.mbt",
        "range": nav_test_range(0, 0, 0, 5),
      },
      "name": "external",
    },
    { "location": { "uri": "file:///project/a.mbt" }, "name": "unresolved" },
    first,
    first,
  ]
  let one = project_symbols("/project", 1, Json::array(rows))
  assert_eq(one.map(hit => hit.name), ["pub fn hello"])
  for i in 0..<512 {
    rows.push({ "location": loc, "name": Json::string("pub fn test_\{i}") })
  }
  let full = project_symbols("/project", 2, Json::array(rows))
  assert_eq(full.length(), 512)
  assert_true(one[0].item.id != full[0].item.id)
}

///|
async test "a late project search cannot publish against a newer prefix" {
  with_language_peer("symbols", replay => {
    let root = replay.studio.root
    replay.key(17U, modifiers=@engine.mod_meta, chars="t")
    assert_true(replay.node("Search symbols").focused)
    replay.key(@engine.key_code_synthetic_ime, chars="a", interps=[
      InsertText(-1, 0, "a"),
    ])
    wait_language(replay, () => @fs.exists(root + "/sent"))
    replay.key(@engine.key_code_synthetic_ime, chars="b", interps=[
      InsertText(-1, 0, "b"),
    ])
    @fs.write_text(root + "/release", "")
    wait_language(replay, () => {
      let nodes = replay.nodes()
      assert_false(nodes.any(n => n.label.contains("abandoned")))
      nodes.any(n => n.label == "pub fn about · lib.mbt:1")
    })
    assert_true(@fs.exists(root + "/cancelled"))
    replay.key(@engine.key_code_synthetic_ime, chars="z", interps=[
      InsertText(-1, 0, "z"),
    ])
    wait_language(replay, () => {
      replay.nodes().any(n => n.label == "No matching project symbols")
    })
    replay.key(@engine.vk_escape)
    assert_true(replay.node("Code editor").focused)
  })
}
