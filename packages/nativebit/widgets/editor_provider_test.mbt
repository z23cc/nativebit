///|
fn provider_fixture(
  enqueue~ : Bool = true,
) -> (
  Fx,
  @widgets.CodeEditor,
  @widgets.EditorAssist,
  Array[@widgets.CompletionRequest],
) {
  let f = layered_fx(w=640.0, h=320.0)
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, "le", language=MoonBit)
  assist_caret(f, ed, 2)
  let requests = []
  let assist = @widgets.EditorAssist::new(
    f.scope,
    ed,
    provider=req => {
      requests.push(req)
      enqueue
    },
    provider_status=() => "Ready",
  )
  (f, ed, assist, requests)
}

///|
test "a declining provider immediately opens local suggestions for the same prefix" {
  let (_, _, assist, requests) = provider_fixture(enqueue=false)
  assert_true(assist.complete())
  assert_eq(requests.length(), 1)
  assert_eq(requests[0].prefix, "le")
  assert_true(assist.completions().contains("let"))
  assert_false(assist.publish_completions(requests[0], ["length"]))
}

///|
test "provider failure can fall back locally only while its request is pending" {
  let (f, ed, assist, requests) = provider_fixture()
  assert_true(assist.complete())
  assert_true(assist.completions().is_empty())
  assist_caret(f, ed, 1)
  assist_caret(f, ed, 2)
  assert_false(assist.complete_local(requests[0]))
  assert_true(assist.completions().is_empty())
  assert_true(assist.complete())
  assert_true(assist.complete_local(requests[1]))
  assert_true(assist.completions().contains("let"))
  assert_false(assist.publish_completions(requests[1], ["length"]))
}

///|
test "a second provider request at the same caret owns publication and acceptance" {
  let (_, ed, assist, requests) = provider_fixture()
  assert_true(assist.complete())
  assert_true(assist.complete())
  assert_eq(requests.length(), 2)
  assert_false(assist.complete_local(requests[0]))
  assert_false(assist.publish_completions(requests[0], ["legacy"]))
  assert_true(assist.completions().is_empty())
  assert_true(assist.publish_completions(requests[1], ["length", "level"]))
  assert_false(assist.complete_local(requests[1]))
  assert_eq(assist.completions(), ["length", "level"])
  assert_true(assist.accept_completion())
  assert_eq(ed.text(), "length")
  assert_true(assist.completions().is_empty())
}

///|
test "Escape in the code field cancels pending Ctrl+Space and restores provider status" {
  let (f, ed, assist, requests) = provider_fixture()
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    81UL,
    ed,
    width=640.0,
    height=320.0,
    assist~,
  )
  f.frame()
  f.click(field)
  assist_caret(f, ed, 2)
  f.frame()
  assert_true(f.is_focused(field))
  let scene = f.scene()
  let status = scene.find_unique_by_key(part_key_of(81UL, 0x454405UL))
  assert_eq(scene.text_of(status).unwrap().0, "Ready")
  ignore(f.press(@engine.vk_space, mods=@engine.mod_ctrl))
  f.frame()
  assert_eq(requests.length(), 1)
  assert_eq(scene.text_of(status).unwrap().0, "Completing…")
  f.step_key(@engine.vk_escape)
  assert_eq(scene.text_of(status).unwrap().0, "Ready")
  assert_true(f.is_focused(field))
  assert_false(assist.complete_local(requests[0]))
  assert_false(assist.publish_completions(requests[0], ["length"]))
  assert_eq(ed.text(), "le")
}
