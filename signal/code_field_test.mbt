///|
priv struct CodeFx {
  driver : @signal.SceneDriver
  buffer : @signal.TextBuffer
  field : @signal.NodeHandle
  ops : Array[@engine.EditOp]
  shaper : @engine.DeterministicMetricsShaper
}

///|
fn code_fx(
  text : String,
  tab_inserts~ : Bool = true,
  line_numbers~ : Bool = false,
  filter~ : @signal.InputFilterSpec = {
    allow: Any,
    drop_rejected: true,
    max_utf16_len: 1_000_000,
  },
  on_op? : (@signal.SceneDriver, @signal.TextBuffer, @engine.EditOp) -> Unit,
) -> CodeFx {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=200.0,
  )
  let root = driver
    .mount_root(1UL, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(200.0)),
      direction: Column,
    })
    .unwrap()
  let scope = root.scope()
  let buffer = @signal.TextBuffer::new(
    scope,
    multiline=true,
    initial=text,
    filter~,
  )
  let ops = []
  let (_, field) = driver
    .mount_code_field(
      scope,
      root,
      2UL,
      buffer,
      layout=@engine.LayoutStyle::default().with_w(Pt(360.0)).with_h(Pt(80.0)),
      line_numbers?=if line_numbers {
        Some(() => @nb.Color::rgb(120, 120, 120))
      } else {
        None
      },
      tab_inserts~,
      on_edit_op=op => {
        ops.push(op)
        if on_op is Some(handle) {
          handle(driver, buffer, op)
        }
      },
    )
    .unwrap()
  {
    driver,
    buffer,
    field,
    ops,
    shaper: @engine.DeterministicMetricsShaper::new(),
  }
}

///|
fn CodeFx::frame(self : CodeFx) -> Unit raise {
  assert_true(self.driver.frame(self.shaper) is (Staged(_) | Unchanged))
}

///|
fn CodeFx::sibling(self : CodeFx) -> @signal.NodeHandle {
  let root = self.driver.root().unwrap()
  self.driver
  .mount_text_field(
    root.scope(),
    root,
    3UL,
    @signal.TextBuffer::new(root.scope()),
    layout=field_layout(),
  )
  .unwrap()
}

///|
test "code field tab indents, shift tab dedents and ctrl tab leaves" {
  let fx = code_fx("Hello World")
  let sibling = fx.sibling()
  fx.frame()
  assert_eq(fx.driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_eq(fx.driver.scene().focused_id(), fx.field.id())
  assert_true(
    fx.driver.set_edit_state(fx.buffer, {
      ..fx.buffer.state(),
      anchor: 0,
      focus: 0,
    }),
  )
  assert_eq(fx.driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L1)
  assert_eq(fx.buffer.text(), "\tHello World")
  assert_eq(fx.ops.length(), 1)
  assert_eq(fx.ops[0].kind, Insert)
  assert_eq(
    fx.driver.push_key(
      @signal.KeyInput::key(@engine.vk_tab, mods=@engine.mod_shift),
    ),
    L1,
  )
  assert_eq(fx.buffer.text(), "Hello World")
  assert_eq(fx.ops[1].kind, Delete)
  assert_true(fx.driver.push_paste("!"))
  assert_eq(fx.ops[2].kind, Paste)
  fx.frame()
  assert_eq(
    fx.driver.push_key(
      @signal.KeyInput::key(@engine.vk_tab, mods=@engine.mod_ctrl),
    ),
    L4,
  )
  assert_eq(fx.driver.scene().focused_id(), sibling.id())
  assert_eq(fx.buffer.text(), "!Hello World")
  assert_eq(fx.ops.length(), 3)
}

///|
test "code field discard and blur each commit once from the selected base" {
  let fx = code_fx("Hello World")
  let sibling = fx.sibling()
  fx.select_world()
  let session = fx.driver.ime_session()
  assert_true(fx.driver.push_ime_marked("ni", session~))
  assert_true(fx.buffer.is_composing())
  assert_eq(fx.ops.length(), 0)
  assert_true(fx.driver.push_ime_marked("", session~))
  assert_false(fx.buffer.is_composing())
  assert_eq(fx.buffer.text(), "Hello ")
  assert_eq(fx.ops.length(), 1)
  assert_eq(fx.ops[0].kind, ImeCommit)
  assert_eq(fx.ops[0].removed, "World")
  assert_eq(fx.ops[0].inserted, "")
  let history = @engine.EditHistory::empty().push(fx.ops[0])
  let (restored, history, ok) = history.undo(fx.buffer.state())
  assert_true(ok)
  assert_eq(restored.text, "Hello World")
  assert_eq(restored.selected_text(), "World")
  let (deleted, history, ok) = history.redo(restored)
  assert_true(ok)
  assert_eq(deleted.text, "Hello ")
  let (restored, _, ok) = history.undo(deleted)
  assert_true(ok)
  assert_true(fx.driver.set_edit_state(fx.buffer, restored))
  assert_eq(fx.buffer.selected_text(), "World")
  assert_true(
    fx.driver.push_ime_marked("你好", session=fx.driver.ime_session()),
  )
  assert_eq(fx.ops.length(), 1)
  fx.frame()
  click_node(fx.driver, sibling)
  fx.frame()
  assert_eq(fx.driver.scene().focused_id(), sibling.id())
  assert_false(fx.buffer.is_composing())
  assert_eq(fx.buffer.text(), "Hello 你好")
  assert_eq(fx.ops.length(), 2)
  assert_eq(fx.ops[1].kind, ImeCommit)
  assert_eq((fx.ops[1].removed, fx.ops[1].inserted), ("World", "你好"))
}

///|
test "code field double click drags by word and triple click selects a line" {
  let fx = code_fx("alpha beta gamma\nsecond row", tab_inserts=false)
  fx.frame()
  let r = fx.driver.scene().abs_rect(fx.field.id()).unwrap()
  let click = (x : Float, ns : UInt64) => {
    fx.driver.push_pointer(r.x + x, r.y + 8.0, Down, now_ns=ns)
    fx.driver.push_pointer(r.x + x, r.y + 8.0, Up, now_ns=ns + 10UL)
  }
  click(65.0, 100_000_000UL)
  fx.frame()
  assert_eq(fx.buffer.selected_text(), "")
  fx.driver.push_pointer(r.x + 66.0, r.y + 8.0, Down, now_ns=200_000_000UL)
  assert_eq(fx.buffer.selected_text(), "beta")
  fx.frame()
  fx.driver.push_pointer(r.x + 104.0, r.y + 8.0, Move, now_ns=240_000_000UL)
  assert_eq(fx.buffer.selected_text(), "beta gamma")
  fx.driver.push_pointer(r.x + 104.0, r.y + 8.0, Up, now_ns=250_000_000UL)
  fx.frame()
  click(66.0, 350_000_000UL)
  assert_eq(fx.buffer.selected_text(), "alpha beta gamma\n")
}

///|
test "code field page navigation with a gutter and shift selection" {
  let lines = StringBuilder()
  for i in 0..<30 {
    if i > 0 {
      lines.write_char('\n')
    }
    lines.write_string("Line_\{i}_abcdef")
  }
  let fx = code_fx(lines.to_string(), line_numbers=true)
  fx.frame()
  ignore(fx.driver.push_key(@signal.KeyInput::key(@engine.vk_tab)))
  fx.frame()
  let st = fx.buffer.state()
  assert_true(
    fx.driver.set_edit_state(fx.buffer, { ..st, anchor: 4, focus: 4, }),
  )
  let before = fx.buffer.state().focus
  assert_eq(fx.driver.push_key(@signal.KeyInput::key(@engine.vk_page_down)), L3)
  assert_true(fx.buffer.state().focus > before + 20)
  fx.frame()
  ignore(fx.driver.push_key(@signal.KeyInput::key(@engine.vk_page_up)))
  assert_eq(fx.buffer.state().focus, before)
  assert_eq(
    fx.driver.push_key(
      @signal.KeyInput::key(@engine.vk_page_down, mods=@engine.mod_shift),
    ),
    L3,
  )
  assert_eq(fx.buffer.state().anchor, before)
  assert_true(fx.buffer.state().focus > before + 20)
  fx.frame()
  assert_eq(
    fx.driver.push_key(
      @signal.KeyInput::key(@engine.vk_page_up, mods=@engine.mod_shift),
    ),
    L3,
  )
  assert_eq(fx.buffer.selection(), (before, before))
  assert_true(fx.ops.is_empty())
}

///|
test "code field click counts reset on blur and use the glyph under the pointer" {
  let fx = code_fx("alpha beta gamma")
  fx.frame()
  let scene = fx.driver.scene()
  let rect = scene.abs_rect(fx.field.id()).unwrap()
  let shape = scene.shaped_of(fx.field.id()).unwrap()
  let edge = fx.shaper.caret_x_for_utf16(shape.shape_id, 0, 10).unwrap()
  let click = (x : Float, time : UInt64, mods : UInt32) => {
    fx.driver.push_pointer(rect.x + x, rect.y + 8.0, Down, now_ns=time, mods~)
    fx.driver.push_pointer(rect.x + x, rect.y + 8.0, Up, now_ns=time, mods~)
  }
  click(edge - 1.0, 100UL, 0U)
  assert_eq(fx.buffer.selection(), (10, 10))
  fx.driver.push_window_focus(false)
  fx.driver.push_window_focus(true)
  fx.frame()
  click(edge - 1.0, 200UL, 0U)
  assert_eq(fx.buffer.selection(), (10, 10))
  fx.frame()
  click(edge - 1.0, 300UL, 0U)
  assert_eq(fx.buffer.selected_text(), "beta")
  fx.frame()
  click(1.0, 0UL, 0U)
  click(1.0, 0UL, 0U)
  assert_eq(fx.buffer.selection(), (0, 0))
  click(edge - 1.0, 400UL, @engine.mod_shift)
  assert_eq(fx.buffer.selected_text(), "alpha beta")
}

///|
fn CodeFx::select_world(self : CodeFx) -> Unit raise {
  self.frame()
  assert_eq(self.driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_true(
    self.driver.set_edit_state(self.buffer, {
      ..self.buffer.state(),
      anchor: 6,
      focus: 11,
    }),
  )
  self.frame()
}

///|
test "code field controlled reload during marked text stops the rest of the host key" {
  let fx = code_fx("Hello World")
  fx.select_world()
  let session = fx.driver.ime_session()
  fx.driver
  .root_scope()
  .effect(() => {
    ignore(fx.buffer.display())
    if fx.buffer.is_composing() {
      ignore(fx.driver.reload_text(fx.buffer, "external"))
    }
  })
  fx.driver.push_host_key(Window, 45U, 0U, session~, seq=1UL, chars="n", interps=[
    SetMarkedText(-1, 0, 1, 0, "n", []),
    InsertText(-1, 0, "中"),
  ])
  fx.frame()
  assert_eq(
    (
      fx.buffer.text(),
      fx.buffer.is_composing(),
      fx.ops.map(op => (op.kind, op.inserted)),
      fx.driver.take_actions().contains(DiscardIme(session)),
    ),
    ("external", false, [], true),
  )
}

///|
test "code field outside-mark press preserves the commit callback's reload and caret" {
  let fx = code_fx("Hello World", on_op=(driver, buffer, _) => {
    ignore(driver.reload_text(buffer, "external"))
  })
  fx.select_world()
  assert_true(fx.driver.push_ime_marked("n", session=fx.driver.ime_session()))
  fx.frame()
  assert_eq(fx.buffer.display(), "Hello n")
  click_node(fx.driver, fx.field)
  fx.frame()
  assert_eq(fx.ops.length(), 1)
  assert_eq(fx.ops[0].kind, ImeCommit)
  assert_eq((fx.ops[0].removed, fx.ops[0].inserted), ("World", "n"))
  assert_false(fx.buffer.is_composing())
  assert_eq(fx.buffer.text(), "external")
  assert_eq(fx.buffer.selection(), (8, 8))
}

///|
/// Signal filters incoming characters declaratively. A filtered replacement
/// that keeps the selected prefix is a deletion in the committed diff.
test "code field classifies the filtered diff and preserves explicit paste intent" {
  let fx = code_fx("123", filter={
    allow: AsciiDigits,
    drop_rejected: true,
    max_utf16_len: 3,
  })
  fx.frame()
  assert_eq(fx.driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_true(
    fx.driver.set_edit_state(fx.buffer, {
      ..fx.buffer.state(),
      anchor: 1,
      focus: 3,
    }),
  )
  assert_eq(fx.driver.push_key(@signal.KeyInput::text("2!")), L1)
  assert_eq(fx.buffer.text(), "12")
  assert_eq(fx.ops.length(), 1)
  assert_eq(fx.ops[0].kind, Delete)
  assert_eq((fx.ops[0].removed, fx.ops[0].inserted), ("3", ""))
  assert_true(fx.driver.push_paste("x45"))
  assert_eq(fx.buffer.text(), "124")
  assert_eq(fx.ops.length(), 2)
  assert_eq(fx.ops[1].kind, Paste)
  assert_eq(fx.ops[1].inserted, "4")
  assert_true(
    fx.driver.set_edit_state(fx.buffer, {
      ..fx.buffer.state(),
      anchor: 1,
      focus: 3,
    }),
  )
  assert_eq(fx.driver.push_key(@signal.KeyInput::text("x98")), L1)
  assert_eq(fx.buffer.text(), "198")
  assert_eq(fx.ops.length(), 3)
  assert_eq(fx.ops[2].kind, Replace)
  assert_eq((fx.ops[2].removed, fx.ops[2].inserted), ("24", "98"))
}

///|
test "composing code field hands Tab to traversal and commits once" {
  let fx = code_fx("Hello World")
  let sibling = fx.sibling()
  fx.select_world()
  assert_true(fx.driver.push_ime_marked("ni", session=fx.driver.ime_session()))
  fx.frame()
  ignore(fx.driver.push_key(@signal.KeyInput::key(@engine.vk_tab)))
  fx.frame()
  assert_eq(fx.driver.scene().focused_id(), sibling.id())
  assert_eq(fx.buffer.text(), "Hello ni")
  assert_eq(fx.ops.map(op => op.kind), [ImeCommit])
}

///|
test "code field counts only timed clicks within the configured interval and distance" {
  let fx = code_fx("alpha beta")
  fx.driver.set_double_click_interval_ns(100UL)
  fx.frame()
  let r = fx.driver.scene().abs_rect(fx.field.id()).unwrap()
  let click = (x : Float, ns : UInt64) => {
    fx.driver.push_pointer(r.x + x, r.y + 8.0, Down, now_ns=ns)
    fx.driver.push_pointer(r.x + x, r.y + 8.0, Up, now_ns=ns)
  }
  click(2.0, 1_000UL)
  click(2.0, 1_101UL)
  assert_eq(fx.buffer.selected_text(), "")
  click(7.0, 1_151UL)
  assert_eq(fx.buffer.selected_text(), "")
  click(11.0, 1_251UL)
  assert_eq(fx.buffer.selected_text(), "alpha")
  click(11.0, 0UL)
  assert_eq(fx.buffer.selected_text(), "")
}

///|
test "an untimed press cannot start a double click" {
  let fx = code_fx("alpha beta")
  fx.frame()
  let rect = fx.driver.scene().abs_rect(fx.field.id()).unwrap()
  for time in [0UL, 50_000_000UL] {
    fx.driver.push_pointer(rect.x + 8.0, rect.y + 8.0, Down, now_ns=time)
    fx.driver.push_pointer(rect.x + 8.0, rect.y + 8.0, Up, now_ns=time)
    fx.frame()
    assert_eq(fx.buffer.selected_text(), "")
  }
}

///|
test "a code field's discarded composition puts back the source it replaced" {
  // Hidden: the composition is discarded, and the selection it replaced returns.
  let fx = code_fx("Hello World")
  fx.select_world()
  assert_true(fx.driver.push_ime_marked("n", session=fx.driver.ime_session()))
  fx.frame()
  assert_eq(fx.driver.committed_source(fx.buffer), "Hello World")
  assert_true(fx.driver.set_hidden(fx.field, true))
  fx.frame()
  assert_eq(fx.buffer.state().text, "Hello World")
  assert_eq(fx.buffer.selection(), (6, 11))
  assert_false(fx.buffer.is_composing())
  assert_true(fx.ops.is_empty())
  // Disposed: the same, after the field is gone.
  let fx = code_fx("Hello World")
  fx.select_world()
  assert_true(fx.driver.push_ime_marked("n", session=fx.driver.ime_session()))
  fx.frame()
  fx.field.scope().dispose()
  fx.frame()
  assert_eq(fx.buffer.state().text, "Hello World")
  assert_true(fx.driver.take_actions().iter().any(a => a is DiscardIme(_)))
  assert_true(fx.ops.is_empty())
}

///|
test "a code field records an edit before the effects it wakes" {
  // An effect that moves focus while the field composes commits the composition once.
  let fx = code_fx("Hello World")
  let sibling = fx.sibling()
  fx.select_world()
  fx.driver
  .root_scope()
  .effect(() => {
    ignore(fx.buffer.display())
    if fx.buffer.is_composing() {
      ignore(fx.driver.focus_id(sibling.id()))
    }
  })
  ignore(fx.driver.push_ime_marked("ni", session=fx.driver.ime_session()))
  fx.frame()
  assert_eq(fx.driver.scene().focused_id(), sibling.id())
  assert_eq(fx.buffer.text(), "Hello ni")
  assert_eq(fx.ops.map(op => (op.kind, op.removed, op.inserted)), [
    (ImeCommit, "World", "ni"),
  ])
}

///|
test "two code fields on one buffer each hear their own edits" {
  let fx = code_fx("hello")
  let root = fx.driver.root().unwrap()
  let ops = []
  let (_, second) = fx.driver
    .mount_code_field(
      root.scope(),
      root,
      55UL,
      fx.buffer,
      layout=field_layout(),
      on_edit_op=op => ops.push(op),
    )
    .unwrap()
  fx.frame()
  assert_true(fx.driver.focus_id(second.id()))
  ignore(fx.driver.push_key(@signal.KeyInput::text("!")))
  assert_eq(fx.ops.length(), 0)
  assert_eq(ops.length(), 1)
  // An AX value set on the field without focus is that field's edit.
  assert_true(fx.driver.focus_id(fx.field.id()))
  fx.frame()
  let id = second.id()
  let pk = (id.gen.to_uint64() << 32) | id.idx.reinterpret_as_uint().to_uint64()
  ignore(fx.driver.encode_ax_packet_v5(1U).unwrap())
  assert_true(fx.driver.push_ax_action_packed(3, pk, value="other"))
  assert_eq(fx.buffer.text(), "other")
  assert_eq(fx.ops.length(), 0)
  assert_eq(ops.map(op => op.kind), [Insert, AxSetValue])
}

///|
test "a code field disposed by the effects of its edit has heard the edit" {
  let fx = code_fx("Hello World")
  fx.select_world()
  fx.driver
  .root_scope()
  .effect(() => {
    if fx.buffer.display() == "Hello !" {
      fx.field.scope().dispose()
    }
  })
  ignore(fx.driver.push_key(@signal.KeyInput::text("!")))
  assert_false(fx.field.is_alive())
  assert_eq(fx.ops.map(op => (op.kind, op.removed, op.inserted)), [
    (Replace, "World", "!"),
  ])
}

///|
test "code field ops keep the real edit range so repeated characters coalesce" {
  let fx = code_fx("abc")
  fx.frame()
  assert_true(fx.driver.focus_id(fx.field.id()))
  assert_true(
    fx.driver.set_edit_state(fx.buffer, {
      ..fx.buffer.state(),
      anchor: 0,
      focus: 0,
    }),
  )
  ignore(fx.driver.push_key(@signal.KeyInput::text("a")))
  ignore(fx.driver.push_key(@signal.KeyInput::text("b")))
  assert_eq(fx.ops.map(op => (op.start_u16, op.inserted)), [(0, "a"), (1, "b")])
  let history = @engine.EditHistory::empty().push(fx.ops[0]).push(fx.ops[1])
  assert_eq(history.undo(fx.buffer.state()).0.text, "abc")
  // A backspace and a forward delete in repeated text delete where the caret is.
  ignore(
    fx.driver.push_key(@signal.KeyInput::selector(@engine.sel_delete_backward)),
  )
  assert_eq(
    (fx.ops[2].kind, fx.ops[2].start_u16, fx.ops[2].removed),
    (Delete, 1, "b"),
  )
}

///|
test "code field indentation obeys the field's character policy and length" {
  let fx = code_fx("123", filter={
    allow: AsciiDigits,
    max_utf16_len: 3,
    drop_rejected: true,
  })
  fx.frame()
  ignore(fx.driver.push_key(@signal.KeyInput::key(@engine.vk_tab)))
  assert_eq(fx.driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L1)
  assert_eq(fx.buffer.text(), "123")
  assert_true(fx.ops.is_empty())
  let fx = code_fx("ab", filter={
    allow: Any,
    max_utf16_len: 2,
    drop_rejected: true,
  })
  fx.frame()
  ignore(fx.driver.push_key(@signal.KeyInput::key(@engine.vk_tab)))
  ignore(fx.driver.push_key(@signal.KeyInput::key(@engine.vk_tab)))
  assert_eq(fx.buffer.text(), "ab")
}

///|
test "code field Tab follows the insertTab and insertBacktab selectors" {
  // The selector alone indents.
  let fx = code_fx("hello")
  fx.sibling() |> ignore
  fx.frame()
  ignore(fx.driver.push_key(@signal.KeyInput::key(@engine.vk_tab)))
  assert_eq(
    fx.driver.push_key(@signal.KeyInput::selector(@engine.sel_insert_tab)),
    L1,
  )
  assert_eq(fx.driver.scene().focused_id(), fx.field.id())
  assert_eq(fx.buffer.text(), "hello\t")
  // Tab whose selector is insertBacktab dedents, Shift or not.
  let fx = code_fx("  hello")
  let sibling = fx.sibling()
  fx.frame()
  ignore(fx.driver.push_key(@signal.KeyInput::key(@engine.vk_tab)))
  fx.driver.push_host_key(
    Window,
    @engine.vk_tab,
    0U,
    session=fx.driver.ime_session(),
    interps=[Selector(@engine.sel_insert_backtab)],
  )
  assert_eq(fx.buffer.text(), "hello")
  assert_eq(fx.ops.map(op => op.kind), [Delete])
  // Ctrl+Tab and Ctrl+Shift+Tab leave the field even as insertTab.
  fx.driver.push_host_key(
    Window,
    @engine.vk_tab,
    @engine.mod_ctrl,
    session=fx.driver.ime_session(),
    interps=[Selector(@engine.sel_insert_tab)],
  )
  assert_eq(fx.driver.scene().focused_id(), sibling.id())
  assert_eq(fx.buffer.text(), "hello")
  let fx = code_fx("a")
  let other = fx.sibling()
  fx.frame()
  assert_true(fx.driver.focus_id(fx.field.id()))
  fx.driver.push_host_key(
    Window,
    @engine.vk_tab,
    @engine.mod_ctrl | @engine.mod_shift,
    session=fx.driver.ime_session(),
    chars="\t",
  )
  assert_eq(fx.driver.scene().focused_id(), other.id())
  assert_eq(fx.buffer.text(), "a")
  assert_true(fx.ops.is_empty())
}

///|
test "a cancel, another button or a press elsewhere breaks a click run" {
  let fx = code_fx("hello world")
  fx.frame()
  let r = fx.driver.scene().abs_rect(fx.field.id()).unwrap()
  fx.driver.push_pointer(r.x + 12.0, r.y + 4.0, Down, now_ns=100UL, seq_id=1U)
  fx.driver.push_pointer(r.x + 12.0, r.y + 4.0, Cancel, now_ns=200UL, seq_id=1U)
  fx.driver.push_pointer(r.x + 12.0, r.y + 4.0, Down, now_ns=300UL, seq_id=2U)
  fx.driver.push_pointer(r.x + 12.0, r.y + 4.0, Up, now_ns=400UL, seq_id=2U)
  assert_eq(fx.buffer.selected_text(), "")
  for elsewhere in [true, false] {
    let fx = code_fx("hello world")
    fx.frame()
    let r = fx.driver.scene().abs_rect(fx.field.id()).unwrap()
    let d = fx.driver
    let click = (t : UInt64) => {
      d.push_pointer(r.x + 12.0, r.y + 4.0, Down, now_ns=t)
      d.push_pointer(r.x + 12.0, r.y + 4.0, Up, now_ns=t + 1UL)
    }
    click(100UL)
    if elsewhere {
      d.push_pointer(390.0, 180.0, Down, now_ns=200UL)
      d.push_pointer(390.0, 180.0, Up, now_ns=201UL)
    } else {
      d.push_pointer(
        r.x + 12.0,
        r.y + 4.0,
        Down,
        button=Secondary,
        now_ns=200UL,
      )
      d.push_pointer(r.x + 12.0, r.y + 4.0, Up, button=Secondary, now_ns=201UL)
    }
    click(300UL)
    assert_eq(fx.buffer.selected_text(), "")
    // Without one in between, the same two clicks select the word.
    click(400UL)
    assert_eq(fx.buffer.selected_text(), "hello")
  }
}

///|
test "a code field's selection drag ends when focus or input leaves it" {
  // Focus moved away.
  let fx = code_fx("hello world")
  let sibling = fx.sibling()
  fx.frame()
  let r = fx.driver.scene().abs_rect(fx.field.id()).unwrap()
  fx.driver.push_pointer(r.x + 1.0, r.y + 4.0, Down, seq_id=1U)
  assert_true(fx.driver.dragging())
  ignore(fx.driver.focus_id(sibling.id()))
  fx.frame()
  assert_false(fx.driver.dragging())
  ignore(fx.driver.focus_id(fx.field.id()))
  fx.frame()
  fx.driver.push_pointer(r.x + 70.0, r.y + 4.0, Up, seq_id=1U)
  assert_eq(fx.buffer.selected_text(), "")
  // The field disabled.
  let fx = code_fx("hello world")
  fx.frame()
  let r = fx.driver.scene().abs_rect(fx.field.id()).unwrap()
  fx.driver.push_pointer(r.x + 1.0, r.y + 4.0, Down, seq_id=1U)
  let s = fx.driver.scene()
  ignore(
    s.set_control_flags(
      fx.field.id(),
      s.control_flags_of(fx.field.id()) | @engine.ctrl_disabled,
    ),
  )
  fx.driver.push_pointer(r.x + 70.0, r.y + 4.0, Move, seq_id=1U)
  assert_false(fx.driver.dragging())
  assert_eq(fx.buffer.selected_text(), "")
  // The window blurred.
  let fx = code_fx("hello world")
  fx.frame()
  let r = fx.driver.scene().abs_rect(fx.field.id()).unwrap()
  fx.driver.push_pointer(r.x + 1.0, r.y + 4.0, Down, seq_id=1U)
  fx.driver.push_window_focus(false)
  fx.driver.push_pointer(r.x + 70.0, r.y + 4.0, Move, seq_id=1U)
  assert_false(fx.driver.dragging())
  assert_eq(fx.buffer.selected_text(), "")
}

///|
test "an outside-mark press yields to the selection the commit callback set" {
  let fx = code_fx("Hello World", on_op=(driver, b, _) => {
    ignore(driver.set_edit_state(b, { ..b.state(), anchor: 1, focus: 4, }))
  })
  fx.select_world()
  assert_true(fx.driver.push_ime_marked("n", session=fx.driver.ime_session()))
  fx.frame()
  let r = fx.driver.scene().abs_rect(fx.field.id()).unwrap()
  fx.driver.push_pointer(r.x + 1.0, r.y + 4.0, Down)
  fx.driver.push_pointer(r.x + 1.0, r.y + 4.0, Up)
  assert_eq(fx.ops.map(op => op.kind), [ImeCommit])
  assert_eq(fx.buffer.selection(), (1, 4))
  assert_eq(fx.buffer.selected_text(), "ell")
}

///|
fn ax_textarea_rect(b : FixedArray[Byte]) -> @nb.Rect raise {
  let n = ax_i32(b, 16)
  for i in 0..<n {
    let r = 32 + i * 72
    if ax_u32(b, r + 12) == 4U {
      return @nb.Rect::new(
        Float::reinterpret_from_uint(ax_u32(b, r + 16)),
        Float::reinterpret_from_uint(ax_u32(b, r + 20)),
        Float::reinterpret_from_uint(ax_u32(b, r + 24)),
        Float::reinterpret_from_uint(ax_u32(b, r + 28)),
      )
    }
  }
  fail("TextArea not found in AX packet")
}

///|
test "code field AX rect tracks clipped scroll box even when text overflows and scrolls" {
  let lines = StringBuilder()
  for i in 0..<20 {
    if i > 0 {
      lines.write_char('\n')
    }
    lines.write_string("line ")
    lines.write_string(i.to_string())
  }
  let fx = code_fx(lines.to_string(), line_numbers=true)
  fx.frame()
  let inner_r = fx.driver.scene().abs_rect(fx.field.id()).unwrap()
  assert_true(inner_r.h > 80.0)
  let r0 = ax_textarea_rect(fx.driver.encode_ax_packet_v5(1U).unwrap())
  assert_eq(r0, @nb.Rect::new(0.0, 0.0, 360.0, 80.0))
  assert_true(fx.driver.push_scroll(10.0, 10.0, 0.0, 40.0))
  fx.frame()
  let inner_r1 = fx.driver.scene().abs_rect(fx.field.id()).unwrap()
  assert_true(inner_r1.y < inner_r.y)
  let r1 = ax_textarea_rect(fx.driver.encode_ax_packet_v5(2U).unwrap())
  assert_eq(r1, @nb.Rect::new(0.0, 0.0, 360.0, 80.0))
}
