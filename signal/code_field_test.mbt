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
  let buffer = @signal.TextBuffer::new(scope, multiline=true, initial=text, filter={
    ..@signal.InputFilterSpec::default(),
    max_utf16_len: 1_000_000,
  })
  let ops = []
  let (_, field) = driver
    .mount_code_field(
      scope,
      root,
      2UL,
      buffer,
      layout=@engine.LayoutStyle::default().with_w(Pt(360.0)).with_h(Pt(80.0)),
      line_numbers?=if line_numbers {
        Some(@nb.Color::rgb(120, 120, 120))
      } else {
        None
      },
      tab_inserts~,
      on_edit_op=op => ops.push(op),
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
test "code field smoke: tab indents, ctrl+tab leaves, ops record kinds" {
  let fx = code_fx("Hello World")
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
  assert_eq(fx.driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L3)
  assert_eq(fx.buffer.text(), "\tHello World")
  assert_eq(fx.ops.length(), 1)
  assert_eq(fx.ops[0].kind, Insert)
  assert_eq(
    fx.driver.push_key(
      @signal.KeyInput::key(@engine.vk_tab, mods=@engine.mod_shift),
    ),
    L3,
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
  // Traversal, not indentation (the field is the only stop, so focus wraps to it).
  assert_eq(fx.buffer.text(), "!Hello World")
  assert_eq(fx.ops.length(), 3)
}

///|
test "code field smoke: composition ends in one ImeCommit from its base" {
  let fx = code_fx("Hello World")
  fx.frame()
  ignore(fx.driver.push_key(@signal.KeyInput::key(@engine.vk_tab)))
  let st = fx.buffer.state()
  assert_true(
    fx.driver.set_edit_state(fx.buffer, { ..st, anchor: 6, focus: 11, }),
  )
  let session = fx.driver.ime_session()
  assert_true(fx.driver.push_ime_marked("ni", session~))
  assert_eq(fx.ops.length(), 0)
  assert_true(fx.driver.push_ime_marked("", session~))
  assert_eq(fx.buffer.text(), "Hello ")
  assert_eq(fx.ops.length(), 1)
  assert_eq(fx.ops[0].kind, ImeCommit)
  assert_eq(fx.ops[0].removed, "World")
}

///|
test "code field smoke: double and triple click select word and line" {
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
  click(66.0, 200_000_000UL)
  assert_eq(fx.buffer.selected_text(), "beta")
  fx.frame()
  click(66.0, 350_000_000UL)
  assert_eq(fx.buffer.selected_text(), "alpha beta gamma\n")
}

///|
test "code field smoke: gutter and page down" {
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
}
