///|
test "shortcut labels and commands preserve the recorded chord on each platform" {
  for
    (primary, label, arrow) in [
      (@engine.mod_meta, "⇧⌘K", "⌥←"),
      (@engine.mod_ctrl, "Ctrl+Shift+K", "Alt+Left"),
    ] {
    let chord = @engine.chord_char(primary | @engine.mod_shift, 'k')
    assert_eq(@widgets.chord_label(chord, primary), label)
    assert_eq(
      @widgets.chord_label(
        @engine.chord_key(@engine.mod_alt, @engine.vk_left),
        primary,
      ),
      arrow,
    )
    let shortcut = @widgets.Shortcut::from_chord(chord, primary, "Open").unwrap()
    assert_eq(shortcut.chord, chord)
    assert_eq(shortcut.command, "Open")
    assert_eq(shortcut.label, label)
    assert_eq(@widgets.chord_label(0U, primary), "")
    assert_true(@widgets.Shortcut::from_chord(0U, primary, "Open") is None)
  }
}

///|
fn recorder(
  f : Fx,
  enabled~ : () -> Bool = () => true,
  validate~ : (UInt32) -> String = _ => "",
) -> @signal.Signal[UInt32] raise {
  let v = f.scope.signal(@engine.chord_key(0U, @engine.vk_f1))
  f.ui.shortcut_input(
    f.scope,
    f.root,
    40UL,
    "Open",
    () => v.get(),
    c => v.set(c),
    enabled~,
    validate~,
  )
  |> ignore
  f.ui.button(f.scope, f.root, 41UL, () => "Next", () => ()) |> ignore
  f.frame()
  f.step_key(@engine.vk_tab)
  v
}

///|
test "shortcut recorder starts by keyboard, click or AX Press and takes even plain Return and Space" {
  let f = fx()
  let v = recorder(f)
  for key in [@engine.vk_return, @engine.vk_space] {
    f.step_key(key)
    assert_eq(f.ax_by_key(40UL).label, "Open, recording")
    f.step_key(key)
    assert_eq(v.get(), @engine.chord_key(0U, key))
    assert_true(f.ax_by_key(40UL).label != "Open, recording")
  }
  f.click_key(40UL)
  f.frame()
  f.step_key(@engine.vk_f3)
  assert_eq(v.get(), @engine.chord_key(0U, @engine.vk_f3))
  f.step_key(@engine.vk_tab)
  assert_true(f.on(41UL))
  assert_true(f.driver.push_ax_action(1, 40UL))
  f.frame()
  assert_true(f.on(40UL))
  f.step_key(@engine.vk_f4)
  assert_eq(v.get(), @engine.chord_key(0U, @engine.vk_f4))
}

///|
test "shortcut recorder ignores modifiers alone, shows refusals and intercepts ancestor chords" {
  let f = fx()
  let mods = @engine.mod_ctrl | @engine.mod_shift
  let chord = @engine.chord_char(mods, 'k')
  let runs = Ref(0)
  assert_true(f.driver.on_keys(f.root, () => [(chord, () => runs.val += 1)]))
  let v = recorder(f, validate=c => if c == chord { "" } else { "Reserved" })
  let before = v.get()
  let key = @signal.KeyInput::chord(mods, 'k')
  f.driver.push_key(key) |> ignore
  assert_eq(runs.val, 1)
  f.step_key(@engine.vk_return)
  f.press(56U, mods=@engine.mod_shift) |> ignore
  f.frame()
  assert_eq(f.ax_by_key(40UL).label, "Open, recording")
  assert_false(f.ax().any(r => r.label == "Reserved"))
  f.step_key(@engine.vk_f2)
  assert_true(f.ax().any(r => r.label == "Reserved"))
  assert_eq(v.get(), before)
  assert_eq(f.ax_by_key(40UL).label, "Open, recording")
  f.driver.push_key(key) |> ignore
  f.frame()
  assert_eq(runs.val, 1)
  assert_eq(v.get(), chord)
  assert_false(f.ax().any(r => r.label == "Reserved"))
}

///|
test "shortcut recorder cancels on Escape, Tab, blur, outside press, second click or disable" {
  for action in ["Escape", "Tab", "Blur", "Outside", "Click", "Disable"] {
    let f = fx()
    let enabled = f.scope.signal(true)
    let v = recorder(f, enabled=() => enabled.get())
    let before = v.get()
    f.step_key(@engine.vk_return)
    assert_eq(f.ax_by_key(40UL).label, "Open, recording")
    match action {
      "Escape" => f.step_key(@engine.vk_escape)
      "Tab" => f.step_key(@engine.vk_tab)
      "Blur" =>
        assert_true(f.driver.focus_id(f.scene().find_unique_by_key(41UL)))
      "Outside" => f.driver.push_pointer(460.0, 600.0, Down)
      "Click" => f.click_key(40UL)
      _ => {
        enabled.set(false)
        f.frame()
        assert_false(has(f.ax_by_key(40UL).flags, ax_enabled))
        enabled.set(true)
      }
    }
    f.frame()
    assert_eq(f.ax_by_key(40UL).label, "Open, F1")
    f.step_key(@engine.vk_f2)
    assert_eq(v.get(), before)
  }
}

///|
test "shortcut Backspace and Delete clear when idle or recording" {
  for recording in [false, true] {
    for key in [@engine.vk_backspace, @engine.vk_forward_delete] {
      let f = fx()
      let v = recorder(f)
      if recording {
        f.step_key(@engine.vk_return)
      }
      f.step_key(key)
      assert_eq(v.get(), 0U)
      assert_eq(f.ax_by_key(40UL).label, "Open, none")
    }
  }
}

///|
test "Escape cancels recording before it closes the enclosing dialog" {
  let f = layered_fx()
  let shown = f.scope.signal(true)
  f.ui.dialog(
    f.scope,
    90UL,
    () => shown.get(),
    "Dialog",
    (s, parent) => {
      f.ui.shortcut_input(s, parent, 40UL, "Open", () => 0U, _ => ()) |> ignore
    },
    _ => shown.set(false),
  )
  |> ignore
  f.frame()
  f.frame()
  f.click_key(40UL)
  f.frame()
  assert_eq(f.ax_by_key(40UL).label, "Open, recording")
  f.step_key(@engine.vk_escape)
  assert_true(shown.get())
  assert_eq(f.ax_by_key(40UL).label, "Open, none")
  f.step_key(@engine.vk_escape)
  assert_false(shown.get())
}

///|
test "unrecordable layout keys cannot escape the recorder and focus loss stops it" {
  for stop in ["Tab", "Escape", "window"] {
    let f = fx()
    let hits = Ref(0)
    let chord = @engine.chord_key(@engine.mod_meta, 40U)
    let key = @signal.KeyInput::key(40U, mods=@engine.mod_meta, chars="ж")
    assert_true(f.driver.on_keys(f.root, () => [(chord, () => hits.val += 1)]))
    let v = recorder(f)
    let before = v.get()
    f.driver.push_key(key) |> ignore
    assert_eq(hits.val, 1)
    f.step_key(@engine.vk_return)
    f.driver.push_key(key) |> ignore
    f.frame()
    assert_eq(hits.val, 1)
    assert_eq(f.ax_by_key(40UL).label, "Open, recording")
    match stop {
      "Tab" => {
        f.step_key(@engine.vk_tab)
        assert_true(f.on(41UL))
      }
      "Escape" => f.step_key(@engine.vk_escape)
      _ => f.driver.push_window_focus(false)
    }
    f.frame()
    assert_eq(f.ax_by_key(40UL).label, "Open, F1")
    assert_eq(v.get(), before)
  }
}
