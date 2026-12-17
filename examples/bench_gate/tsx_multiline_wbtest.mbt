///|
/// A TSX multiline `Field` end to end: `tsx/Multiline.tsx` through QuickJS and
/// the RuntimeHost, with the editor form's backend in `GateForms`.

///|
/// Mounts the screen with its form seeded by `seed`, settles a frame and
/// focuses the field, its caret at the end.
fn multiline_gate(
  seed : String,
) -> (@runtime_abi.RuntimeHost, GateForms, @engine.DeterministicMetricsShaper) raise {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let forms = GateForms::new(seeds=[seed])
  let (host, _) = tsx_gate("Multiline", @engine.mod_meta, forms)
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(host.driver().push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  (host, forms, shaper)
}

///|
fn multiline_frame(
  host : @runtime_abi.RuntimeHost,
  shaper : @engine.DeterministicMetricsShaper,
) -> Unit raise {
  assert_eq(host.dispatch_pending(), 0)
  // A refused edit leaves nothing to stage.
  assert_true(
    host.flush(shaper)
    is (Frame(Staged(_), Some(Accepted)) | Frame(Unchanged, _)),
  )
}

///|
fn multiline_shown(host : @runtime_abi.RuntimeHost) -> String {
  let scene = host.driver().scene()
  scene.text_of(gate_child(host, "editor", 0)).unwrap().0
}

///|
fn multiline_text(host : @runtime_abi.RuntimeHost) -> String {
  host.driver().ime_model().unwrap().text
}

///|
test "TSX multiline field keeps line breaks from the seed, a paste and a reload" {
  let (host, forms, shaper) = multiline_gate("one\ntwo")
  defer ignore(host.close())
  let driver = host.driver()
  assert_eq(multiline_shown(host), "one\ntwo")
  assert_eq(forms.writes, 0)
  assert_eq(driver.push_key(@signal.KeyInput::text("!")), L1)
  multiline_frame(host, shaper)
  assert_eq(forms.texts[0], "one\ntwo!")
  driver.set_clipboard_reader(Some(() => "a\nb"))
  assert_eq(
    driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'v', key_code=9U)),
    L2,
  )
  multiline_frame(host, shaper)
  assert_eq(forms.texts[0], "one\ntwo!a\nb")
  assert_eq(multiline_shown(host), "one\ntwo!a\nb")
  forms.texts[0] = "refresh\nline"
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(multiline_shown(host), "refresh\nline")
  assert_eq(multiline_text(host), "refresh\nline")
}

///|
test "TSX multiline field loads an over-budget value intact and never grows it" {
  let seed = "ab\n".repeat(400)
  let (host, forms, shaper) = multiline_gate(seed)
  defer ignore(host.close())
  let driver = host.driver()
  assert_eq(multiline_shown(host), seed)
  assert_eq(forms.writes, 0)
  let key = (sel : UInt32) => @signal.KeyInput::selector(sel)
  ignore(driver.push_key(key(@engine.sel_insert_newline)))
  ignore(driver.push_key(@signal.KeyInput::text("x")))
  multiline_frame(host, shaper)
  assert_eq(multiline_text(host), seed)
  assert_eq(forms.writes, 0)
  assert_eq(driver.push_key(key(@engine.sel_delete_backward)), L1)
  multiline_frame(host, shaper)
  let kept = "ab\n".repeat(399) + "ab"
  assert_eq(forms.texts[0], kept)
  assert_eq(multiline_shown(host), kept)
}

///|
test "TSX multiline field caps Enter at the length budget" {
  let (host, forms, shaper) = multiline_gate("")
  defer ignore(host.close())
  let driver = host.driver()
  assert_eq(driver.push_key(@signal.KeyInput::text("x".repeat(1050))), L1)
  multiline_frame(host, shaper)
  let full = "x".repeat(1024)
  assert_eq(forms.texts[0], full)
  ignore(
    driver.push_key(@signal.KeyInput::selector(@engine.sel_insert_newline)),
  )
  multiline_frame(host, shaper)
  assert_eq(forms.texts[0], full)
  assert_eq(multiline_text(host), full)
}

///|
test "TSX multiline field moves and deletes by line, batched or frame by frame" {
  for framed in [false, true] {
    let msg = if framed { "frame by frame" } else { "batched" }
    let (host, forms, shaper) = multiline_gate("")
    defer ignore(host.close())
    let driver = host.driver()
    let key = (sel : UInt32) => @signal.KeyInput::selector(sel)
    let step = () => if framed { multiline_frame(host, shaper) }
    for i, line in ["first", "second", "third"] {
      if i > 0 {
        assert_eq(driver.push_key(key(@engine.sel_insert_newline)), L1, msg~)
      }
      assert_eq(driver.push_key(@signal.KeyInput::text(line)), L1, msg~)
    }
    step()
    let carets = []
    for
      sel in [
        @engine.sel_move_up, @engine.sel_move_down, @engine.sel_delete_to_beginning_of_line,
      ] {
      assert_eq(driver.push_key(key(sel)), L1, msg~)
      carets.push(driver.ime_model().unwrap().sel_start)
      step()
    }
    // Up from the end of "third" keeps column 5 in "second", Down returns,
    // and the deletion takes only "third".
    assert_eq(carets, [11, 18, 13], msg~)
    multiline_frame(host, shaper)
    assert_eq(forms.texts[0], "first\nsecond\n", msg~)
    assert_eq(multiline_shown(host), "first\nsecond\n", msg~)
  }
}
