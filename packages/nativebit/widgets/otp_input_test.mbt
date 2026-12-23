///|
priv struct OtpFixture {
  f : Fx
  value : @signal.Signal[String]
  changes : Array[String]
  complete : Array[String]
}

///|
fn otp_fixture(
  kind~ : @widgets.OtpKind = Digits,
  masked~ : Bool = false,
  accept~ : Bool = true,
  enabled~ : Bool = true,
  error~ : String = "",
) -> OtpFixture raise {
  let f = fx()
  let value = f.scope.signal("")
  let changes = []
  let complete = []
  f.ui.otp_input(
    f.scope,
    f.root,
    60UL,
    "Code",
    () => value.get(),
    text => {
      changes.push(text)
      if accept {
        value.set(text)
      }
    },
    on_complete=text => complete.push(text),
    kind~,
    masked~,
    groups=[3, 3],
    error=() => error,
    enabled=() => enabled,
  )
  |> ignore
  f.frame()
  f.step_key(@engine.vk_tab)
  { f, value, changes, complete, }
}

///|
fn OtpFixture::type_code(self : OtpFixture, text : String) -> Unit raise {
  self.f.driver.push_key(@signal.KeyInput::text(text)) |> ignore
  self.f.frame()
}

///|
fn OtpFixture::edit(self : OtpFixture, selector : UInt32) -> Unit raise {
  self.f.driver.push_key(@signal.KeyInput::selector(selector)) |> ignore
  self.f.frame()
}

///|
test "OTP filters typed characters, advances and overwrites the middle or a clicked cell" {
  let t = otp_fixture()
  let f = t.f
  assert_true(f.on(60UL))
  for s in ["1", "x", "２", "3", "4", "5", "6"] {
    t.type_code(s)
  }
  assert_eq(t.changes, ["1", "12", "123", "1234", "12345", "123456"])
  assert_eq(t.complete, ["123456"])
  t.edit(@engine.sel_move_left)
  t.edit(@engine.sel_move_left)
  t.type_code("9")
  assert_eq(t.value.get(), "123496")
  f.click_key(part_key_of(part_key_of(60UL, 0x43454C00UL), 1UL))
  f.frame()
  t.type_code("7")
  assert_eq(t.complete, ["123456", "123496", "173496"])
  t.edit(@engine.sel_move_right)
  t.edit(@engine.sel_delete_backward)
  assert_eq(t.value.get(), "17496")
  assert_eq(f.ax_by_key(60UL).value, "17496")
  let alpha = otp_fixture(kind=Alphanumeric)
  alpha.type_code("ab-Ｃ０４z")
  assert_eq(alpha.complete, ["ABC04Z"])
}

///|
test "OTP paste takes a whole code, truncates extras and only user edits complete it" {
  let t = otp_fixture()
  let f = t.f
  for
    (paste, expected) in [
      ("123-456", "123456"),
      ("98765432", "987654"),
      ("22 33 44", "223344"),
    ] {
    assert_true(f.driver.push_paste(paste))
    f.frame()
    assert_eq(t.value.get(), expected)
    assert_eq(f.ax_by_key(60UL).value, expected)
  }
  t.value.set("555555")
  f.frame()
  assert_eq(f.ax_by_key(60UL).value, "555555")
  assert_eq(t.changes, ["123456", "987654", "223344"])
  assert_eq(t.complete, t.changes)
}

///|
test "OTP paste over a selected cell counts the replaced digit" {
  let second = part_key_of(part_key_of(60UL, 0x43454C00UL), 1UL)
  for
    (paste, expected) in [
      ("987654", "987654"),
      ("98", "198456"),
      ("9", "193456"),
    ] {
    let t = otp_fixture()
    t.type_code("123456")
    t.f.click_key(second)
    t.f.frame()
    assert_true(t.f.driver.push_paste(paste))
    t.f.frame()
    assert_eq(t.value.get(), expected)
    assert_eq(t.complete, ["123456", expected])
  }
}

///|
test "OTP keeps its place when keys arrive faster than their reports" {
  let t = otp_fixture()
  let d = t.f.driver
  t.type_code("12345")
  for _ in 0..<4 {
    t.edit(@engine.sel_move_left)
  }
  // Both keys are queued, so the report of the first runs after the second.
  d.push_app_input(t.f.scope, () => {
    d.push_key(@signal.KeyInput::text("8")) |> ignore
    d.push_key(@signal.KeyInput::text("9")) |> ignore
  })
  |> ignore
  t.f.frame()
  assert_eq(t.value.get(), "18945")
  t.type_code("0")
  assert_eq(t.value.get(), "18905")
  assert_eq(t.changes, ["12345", "18345", "18945", "18905"])
}

///|
test "OTP waits for IME commit and restores a value refused by the caller" {
  let t = otp_fixture()
  let d = t.f.driver
  let session = d.ime_session()
  assert_true(d.push_ime_marked("１２３４５６", session~))
  t.f.frame()
  assert_true(t.changes.is_empty() && t.complete.is_empty())
  assert_true(d.push_ime_commit("１２３４５６", session~))
  t.f.frame()
  assert_eq(t.changes, ["123456"])
  assert_eq(t.complete, t.changes)
  let refused = otp_fixture(accept=false)
  refused.value.set("12")
  refused.f.frame()
  refused.type_code("3456")
  assert_eq(refused.changes, ["123456"])
  assert_true(refused.complete.is_empty())
  assert_eq(refused.f.ax_by_key(60UL).value, "12")
}

///|
fn input_scene_text(
  scene : @engine.Scene,
  id : @engine.StableId,
) -> Array[String] {
  let texts = []
  if scene.text_of(id) is Some((s, _)) {
    texts.push(s)
  }
  for child in scene.children_ids(id) {
    for s in input_scene_text(scene, child) {
      texts.push(s)
    }
  }
  texts
}

///|
test "masked OTP shows grouped dots and keeps digits out of every AX and scene text node" {
  let t = otp_fixture(masked=true)
  let f = t.f
  for s in ["12", "34", "56"] {
    t.type_code(s)
    let texts = input_scene_text(f.scene(), f.scene().root_id())
    assert_eq(texts.filter(text => text == "–").length(), 1)
    assert_eq(
      texts.filter(text => text == "•").length(),
      t.value.get().length(),
    )
    for r in f.ax() {
      texts.push(r.label)
      texts.push(r.value)
    }
    for text in texts {
      assert_false(text.to_array().any(c => c >= '0' && c <= '9'))
    }
  }
  assert_eq(t.complete, ["123456"])
}

///|
test "disabled OTP rejects edits and exposes its error" {
  let t = otp_fixture(enabled=false, error="Expired")
  let f = t.f
  let rec = f.ax_by_key(60UL)
  assert_eq(rec.label, "Code")
  assert_true(has(rec.flags, ax_invalid))
  assert_false(has(rec.flags, ax_enabled))
  assert_true(f.ax().any(r => r.role == 24U && r.label == "Expired"))
  f.click_key(part_key_of(part_key_of(60UL, 0x43454C00UL), 0UL))
  t.type_code("123456")
  assert_false(f.on(60UL))
  assert_true(t.changes.is_empty() && t.complete.is_empty())
}

///|
test "OTP AX SetValue replaces the entire code and completes once even under a mask" {
  for masked in [false, true] {
    let t = otp_fixture(masked~)
    t.type_code("12")
    for (text, want) in [("987654", "987654"), ("12345678", "123456")] {
      let field = t.f.ax_by_key(60UL)
      assert_true(t.f.driver.push_ax_action_packed(3, field.packed, value=text))
      t.f.frame()
      assert_eq(t.value.get(), want)
    }
    assert_eq(t.changes, ["12", "987654", "123456"])
    assert_eq(t.complete, ["987654", "123456"])
  }
}

///|
test "a pasted OTP replaces a partial prefix, a clicked cell or a mid-code caret" {
  for masked in [false, true] {
    for position in ["end", "selected", "middle"] {
      let t = otp_fixture(masked~)
      t.type_code("1234")
      if position == "selected" {
        t.f.click_key(part_key_of(part_key_of(60UL, 0x43454C00UL), 1UL))
        t.f.frame()
      } else if position == "middle" {
        t.edit(@engine.sel_move_left)
        t.edit(@engine.sel_move_left)
      }
      assert_true(t.f.driver.push_paste("987654"))
      t.f.frame()
      assert_eq(t.changes, ["1234", "987654"])
      assert_eq(t.complete, ["987654"])
    }
  }
}

///|
test "a rejected OTP keystroke or composition leaves the selected digit selected" {
  for ime in [false, true] {
    let t = otp_fixture()
    let d = t.f.driver
    t.type_code("123456")
    t.f.click_key(part_key_of(part_key_of(60UL, 0x43454C00UL), 1UL))
    t.f.frame()
    let before = d.ime_model().unwrap()
    assert_eq((before.sel_start, before.sel_len), (1, 1))
    if ime {
      let session = d.ime_session()
      assert_true(d.push_ime_marked("X", session~))
      t.f.frame()
      assert_true(d.push_ime_commit("X", session~))
      t.f.frame()
    } else {
      t.type_code("X")
    }
    let after = d.ime_model().unwrap()
    assert_eq((after.sel_start, after.sel_len), (1, 1))
    assert_eq(after.text, "123456")
    assert_eq(t.changes, ["123456"])
    assert_eq(t.complete, ["123456"])
    t.type_code("9")
    assert_eq(t.value.get(), "193456")
  }
}

///|
test "OTP composition defers an outside code until refusal or cancellation" {
  for finish in ["commit", "refused", "filtered", "cancel"] {
    let t = otp_fixture(accept=finish != "refused")
    let d = t.f.driver
    let session = d.ime_session()
    assert_true(d.push_ime_marked("１２３", session~))
    t.f.frame()
    t.value.set("98")
    t.f.frame()
    let model = d.ime_model().unwrap()
    assert_eq(model.text, "１２３")
    assert_eq(model.marked_len, 3)
    assert_true(t.changes.is_empty())
    let text = match finish {
      "cancel" => ""
      "filtered" => "X"
      _ => "１２３"
    }
    d.push_ime_commit(text, session~) |> ignore
    t.f.frame()
    let expected = if finish == "commit" { "123" } else { "98" }
    assert_eq(t.f.ax_by_key(60UL).value, expected)
    assert_eq(t.value.get(), expected)
    assert_eq(
      t.changes,
      if finish == "commit" || finish == "refused" {
        ["123"]
      } else {
        []
      },
    )
  }
}

///|
test "a masked OTP keeps the caret at the end for Backspace and forward deletion" {
  let t = otp_fixture(masked=true)
  t.type_code("123456")
  t.edit(@engine.sel_move_left)
  t.edit(@engine.sel_move_to_beginning_of_line)
  t.edit(@engine.sel_delete_word_forward)
  assert_eq(t.changes, ["123456"])
  t.edit(@engine.sel_move_to_beginning_of_line)
  t.edit(@engine.sel_delete_backward)
  assert_eq(t.changes, ["123456", "12345"])
}
