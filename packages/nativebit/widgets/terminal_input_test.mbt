///|
test "terminal captures only its keys, keeps preedit local, and filters paste" {
  let f = fx()
  let out = []
  let t = @terminal.Terminal::new(3, 12)
  let mut app = 0
  let sizes = []
  let view = f.ui.terminal_input(
    f.scope,
    f.root,
    33UL,
    t,
    option_as_meta=() => true,
    viewport_h=88,
    on_input=b => out.push(@utf8.decode_lossy(b)),
    on_resize=(r, c) => sizes.push((r, c)),
    shortcut=k => {
      if k.key_code == @engine.vk_f1 {
        Some(() => app += 1)
      } else {
        None
      }
    },
  )
  f.ui.button(f.scope, f.root, 88UL, () => "Next", () => ()) |> ignore
  f.frame()
  f.frame()
  view.pane.region.take_focus()
  f.frame()
  assert_true(f.ax().any(r => r.label.contains("Ctrl+Tab")))
  assert_true(sizes.length() > 0 && sizes.last() == Some(t.size()))
  f.press(@engine.vk_f1) |> ignore
  assert_eq(app, 1)
  f.press(@engine.vk_tab) |> ignore
  f.press(@engine.vk_up) |> ignore
  t.feed(b"\x1b[?1;2004h")
  f.press(@engine.vk_up) |> ignore
  f.press(@engine.vk_f5, mods=@engine.mod_ctrl) |> ignore
  f.driver.push_key(@signal.KeyInput::chord(@engine.mod_alt, 'b')) |> ignore
  assert_eq(out, ["\t", "\u001b[A", "\u001bOA", "\u001b[15;5~", "\u001bb"])
  out.clear()
  f.driver.push_host_key(
    Window,
    0x100U,
    @engine.mod_alt,
    chars="l",
    session=f.driver.ime_model().unwrap().session,
    interps=[InsertText(-1, 0, "@")],
  )
  assert_eq(out, ["\u001bl"])
  out.clear()
  let session = f.driver.ime_model().unwrap().session
  assert_true(f.driver.push_ime_marked("ben", session~))
  f.frame()
  assert_true(out.is_empty())
  assert_eq(f.driver.ime_model().unwrap().text, "ben")
  assert_true(f.driver.push_ime_commit("本", session~))
  assert_true(f.driver.push_paste("x\u001b[201~\u0000\t\r\ny\n"))
  assert_eq(out, ["本", "\u001b[200~x[201~\t\ry\r\u001b[201~"])
  f.press(@engine.vk_tab, mods=@engine.mod_ctrl) |> ignore
  assert_false(f.is_focused(view.pane.region.node))
  f.press(@engine.vk_tab, mods=@engine.mod_ctrl | @engine.mod_shift) |> ignore
  assert_true(f.is_focused(view.pane.region.node))
}

///|
test "terminal copies a stable selection on Windows, then sends interrupt" {
  let f = fx()
  f.driver.set_primary_mod(@engine.mod_ctrl)
  f.driver.set_clipboard_reader(Some(() => "test"))
  let bytes = []
  let t = @terminal.Terminal::new(4, 12)
  let v = f.ui.terminal_input(
    f.scope,
    f.root,
    3UL,
    t,
    viewport_h=88,
    on_input=b => bytes.push(b),
    on_resize=(_, _) => (),
  )
  f.frame()
  f.frame()
  t.feed(b"one\r\ntwo\r\nthree\r\nfour")
  f.frame()
  let region = v.pane.region
  region.take_focus()
  f.frame()
  let key = t.first_key()
  assert_true(region.select({ key, offset: 0, }, { key, offset: 3, }))
  t.feed(b"\r\nfive")
  f.frame()
  assert_eq(region.selected_text(), "one")
  let ctrl = @engine.mod_ctrl
  f.driver.push_key(@signal.KeyInput::chord(ctrl, 'c')) |> ignore
  assert_eq(f.driver.take_clipboard_writes().map(x => x.text), ["one"])
  assert_false(region.has_selection())
  f.driver.push_key(@signal.KeyInput::chord(ctrl, 'c')) |> ignore
  f.driver.push_key(@signal.KeyInput::chord(ctrl | @engine.mod_shift, 'v'))
  |> ignore
  assert_eq(bytes, [b"\x03", b"test"])
}

///|
test "terminal asks for focus and SGR mouse, Shift drag stays local" {
  let f = fx()
  let bytes = []
  let t = @terminal.Terminal::new(4, 12)
  let v = f.ui.terminal_input(
    f.scope,
    f.root,
    3UL,
    t,
    viewport_h=88,
    on_input=b => bytes.push(b),
    on_resize=(_, _) => (),
  )
  f.frame()
  f.frame()
  t.feed(b"\x1b[?1004;1002;1006habc\x1b[6n")
  v.pane.region.take_focus()
  f.frame()
  assert_eq(bytes, [b"\x1b[1;4R", b"\x1b[I"])
  bytes.clear()
  let rect = f.scene().abs_rect(v.pane.region.node.id()).unwrap()
  let (x, y) = (rect.x + 7, rect.y + 11)
  f.drag((x, y), (x, y + 22))
  assert_eq(bytes, [b"\x1b[<0;1;1M", b"\x1b[<32;1;2M", b"\x1b[<0;1;2m"])
  bytes.clear()
  f.driver.push_pointer(x, y, Down, mods=@engine.mod_shift)
  f.driver.push_pointer(x + 50, y, Move, mods=@engine.mod_shift)
  f.driver.push_pointer(x + 50, y, Up, mods=@engine.mod_shift)
  assert_eq(bytes, [])
  assert_eq(v.pane.region.selected_text(), "abc")
  f.driver.push_window_focus(false)
  f.frame()
  assert_eq(bytes, [b"\x1b[O"])
}

///|
test "terminal coalesces writes and retains untouched row identities, including during AltGr" {
  let f = fx()
  let t = @terminal.Terminal::new(4, 10)
  let sent = []
  let v = f.ui.terminal_input(
    f.scope,
    f.root,
    4UL,
    t,
    viewport_h=88,
    on_input=b => sent.push(@utf8.decode_lossy(b)),
    on_resize=(_, _) => (),
  )
  f.frame()
  f.frame()
  let region = v.pane.region
  region.take_focus()
  t.feed(b"first\r\nnext")
  f.frame()
  let shown = () => (region.text_items().shown)()
  let before = shown()
  for _ in 0..<100 {
    t.feed(b"\rstatus")
  }
  f.frame()
  let after = shown()
  assert_eq(before[0].1, after[0].1)
  assert_true(before[1].1 != after[1].1)
  assert_eq(before[2].1, after[2].1)
  f.driver.push_host_key(
    Window,
    0x100U,
    @engine.mod_ctrl | @engine.mod_alt,
    session=f.driver.ime_model().unwrap().session,
    interps=[InsertText(-1, 0, "€")],
  )
  assert_eq(sent, ["€"])
  f.driver.set_primary_mod(@engine.mod_ctrl)
  f.driver.push_key(@signal.KeyInput::chord(@engine.mod_alt, 'l')) |> ignore
  assert_eq(sent, ["€", "\u001bl"])
}

///|
test "German Option-L and a dead key stay with the Mac input method" {
  let f = fx()
  let out = []
  let t = @terminal.Terminal::new(4, 12)
  let v = f.ui.terminal_input(
    f.scope,
    f.root,
    5UL,
    t,
    viewport_h=88,
    on_input=b => out.push(b),
    on_resize=(_, _) => (),
  )
  f.frame()
  f.frame()
  v.pane.region.take_focus()
  f.frame()
  let alt = @engine.mod_alt
  let session = f.driver.ime_model().unwrap().session
  let l = @signal.KeyInput::chord(alt, 'l')
  assert_false(f.driver.has_key_meaning(l))
  f.driver.push_host_key(Window, l.key_code, alt, chars="l", session~, interps=[
    InsertText(-1, 0, "@"),
  ])
  f.driver.push_host_key(Window, 0x100U, alt, chars="e", session~, interps=[
    SetMarkedText(-1, 0, 1, 0, "´", []),
  ])
  assert_eq(out, [b"@"])
  f.driver.push_host_key(Window, 0x100U, 0U, chars="e", session~, interps=[
    InsertText(-1, 0, "é"),
  ])
  f.press(@engine.vk_backspace, mods=alt) |> ignore
  f.press(@engine.vk_left, mods=alt) |> ignore
  assert_eq(out, [b"@", b"\xc3\xa9", b"\x1b\x7f", b"\x1b[1;3D"])
}

///|
test "terminal reports motion only once in each cell" {
  let f = fx()
  let out = []
  let t = @terminal.Terminal::new(4, 12)
  let v = f.ui.terminal_input(
    f.scope,
    f.root,
    5UL,
    t,
    viewport_h=88,
    on_input=b => out.push(b),
    on_resize=(_, _) => (),
  )
  f.frame()
  f.frame()
  t.feed(b"\x1b[?1002;1006h")
  let rect = f.scene().abs_rect(v.pane.region.node.id()).unwrap()
  let (x, y) = (rect.x + 7, rect.y + 5)
  f.driver.push_pointer(x, y, Down)
  for i in 0..<20 {
    f.driver.push_pointer(x, y + Float::from_int(i) / 2, Move)
  }
  f.driver.push_pointer(x, y, Up)
  assert_eq(out, [b"\x1b[<0;1;1M", b"\x1b[<32;1;1M", b"\x1b[<0;1;1m"])
  out.clear()
  t.feed(b"\x1b[?1003h")
  for i in 0..<20 {
    f.driver.push_pointer(x, y + Float::from_int(i) / 2, Move)
    f.frame()
  }
  assert_eq(out, [b"\x1b[<35;1;1M"])
}

///|
test "alternate screen wheel follows application cursor mode until DEC 1007 is cleared" {
  let f = fx()
  let out = []
  let t = @terminal.Terminal::new(4, 12)
  let v = f.ui.terminal_input(
    f.scope,
    f.root,
    5UL,
    t,
    viewport_h=88,
    on_input=b => out.push(b),
    on_resize=(_, _) => (),
  )
  f.frame()
  f.frame()
  let rect = f.scene().abs_rect(v.pane.region.node.id()).unwrap()
  let wheel = dy => {
    f.frame()
    f.driver.push_scroll(rect.x + 15, rect.y + 15, 0, dy, precise=false)
    |> ignore
    f.frame()
  }
  wheel(-1)
  assert_true(out.is_empty())
  t.feed(b"\x1b[?1049h")
  wheel(-1)
  t.feed(b"\x1b[?1h")
  wheel(1)
  t.feed(b"\x1b[?1007l")
  wheel(1)
  assert_eq(out, [b"\x1b[A\x1b[A\x1b[A", b"\x1bOB\x1bOB\x1bOB"])
}

///|
test "precise terminal wheel consumes only whole rows and drops remainder on reversal" {
  let f = fx()
  let out = []
  let t = @terminal.Terminal::new(4, 12)
  let v = f.ui.terminal_input(
    f.scope,
    f.root,
    5UL,
    t,
    viewport_h=88,
    on_input=b => out.push(b),
    on_resize=(_, _) => (),
  )
  f.frame()
  f.frame()
  t.feed(b"\x1b[?1049h")
  let rect = f.scene().abs_rect(v.pane.region.node.id()).unwrap()
  let step = (dy, phase) => {
    f.driver.push_scroll(rect.x + 15, rect.y + 15, 0, dy, precise=true, phase~)
    |> ignore
    f.frame()
  }
  for _ in 0..<20 {
    step(2.5, None)
  }
  assert_eq(out, [b"\x1b[B", b"\x1b[B"])
  out.clear()
  for _ in 0..<20 {
    step(-2.5, None)
  }
  assert_eq(out, [b"\x1b[A", b"\x1b[A"])
  out.clear()
  step(-15, None)
  step(22, None)
  assert_eq(out, [b"\x1b[B"])
  t.feed(b"\x1b[?1002;1006h")
  out.clear()
  step(20, Began)
  step(0, Ended)
  step(4, None)
  assert_true(out.is_empty())
  step(40, None)
  assert_eq(out.length(), 2)
}
