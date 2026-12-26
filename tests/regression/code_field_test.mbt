///|
priv struct CodeFixture {
  driver : @signal.SceneDriver
  buffer : @signal.TextBuffer
  field : @signal.NodeHandle
  sibling : @signal.NodeHandle
  ops : Array[@engine.EditOp]
  shaper : @engine.DeterministicMetricsShaper
  mut now : UInt64
}

///|
fn CodeFixture::new(
  text : String,
  anchor : Int32,
  focus : Int32,
) -> CodeFixture raise {
  let initial : @engine.TextEditState = {
    ..@engine.TextEditState::new(text~),
    anchor,
    focus,
  }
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
  let sc = root.scope()
  // Allow literal tabs so the field can test indentation.
  let buffer = @signal.TextBuffer::new(sc, initial=text, multiline=true, filter={
    allow: Any,
    drop_rejected: true,
    max_utf16_len: 1_000_000,
  })
  let ops = []
  let (_, field) = driver
    .mount_code_field(
      sc,
      root,
      2UL,
      buffer,
      layout=@engine.LayoutStyle::default().with_w(Pt(360.0)).with_h(Pt(80.0)),
      tab_inserts=true,
      on_edit_op=op => ops.push(op),
    )
    .unwrap()
  let sibling = driver
    .mount_text_field(
      sc,
      root,
      3UL,
      @signal.TextBuffer::new(sc),
      layout=@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(30.0)),
    )
    .unwrap()
  let fixture : CodeFixture = {
    driver,
    buffer,
    field,
    sibling,
    ops,
    shaper: @engine.DeterministicMetricsShaper::new(),
    now: 1UL,
  }
  assert_true(driver.set_edit_state(buffer, initial))
  fixture.frame()
  fixture.key(@engine.vk_tab)
  assert_eq(driver.scene().focused_id(), field.id())
  fixture
}

///|
fn CodeFixture::frame(self : CodeFixture) -> Unit raise {
  assert_true(self.driver.frame(self.shaper) is (Staged(Accepted) | Unchanged))
}

///|
fn CodeFixture::key(
  self : CodeFixture,
  code : UInt32,
  mods~ : UInt32 = 0U,
  chars~ : String = "",
  ime~ : Bool = false,
  interps~ : Array[@engine.KeyInterp] = [],
) -> Unit raise {
  self.now += 1UL
  let seq = if interps.is_empty() { 0UL } else { self.now }
  self.driver.push_host_key(
    Window,
    code,
    mods,
    ime~,
    session=self.driver.ime_session(),
    seq~,
    chars~,
    interps~,
  )
  self.frame()
}

///|
test "discarding a marked replacement emits a single IME operation" {
  let fixture = CodeFixture::new("Hello World", 6, 11)
  fixture.key(45U, ime=true, chars="n", interps=[
    SetMarkedText(-1, 0, 1, 0, "n", []),
  ])
  assert_true(fixture.buffer.is_composing())
  assert_eq(fixture.buffer.selection(), (7, 7))
  assert_true(fixture.ops.is_empty())
  fixture.key(53U, ime=true, interps=[SetMarkedText(-1, 0, 0, 0, "", [])])
  assert_eq(fixture.buffer.text(), "Hello ")
  assert_eq(fixture.ops.map(op => op.kind), [ImeCommit])
  assert_eq(fixture.ops[0].removed, "World")
  assert_eq(fixture.ops[0].start_u16, 6)
  assert_eq(fixture.buffer.selection(), (6, 6))
}

///|
test "code field selects a word on double click and a line on triple click" {
  let fixture = CodeFixture::new("alpha beta gamma\nsecond row", 0, 0)
  for
    i, (expected, selection) in [
      ("", (8, 8)),
      ("beta", (6, 10)),
      ("alpha beta gamma\n", (0, 17)),
    ] {
    let t = 100_000_000UL * (i + 1).to_uint64()
    let seq = (i + 1).reinterpret_as_uint()
    fixture.driver.push_pointer(65.0, 8.0, Down, now_ns=t, seq_id=seq)
    fixture.driver.push_pointer(65.0, 8.0, Up, now_ns=t + 1UL, seq_id=seq)
    fixture.frame()
    assert_eq(fixture.buffer.selected_text(), expected)
    assert_eq(fixture.buffer.selection(), selection)
    assert_true(fixture.ops.is_empty())
  }
}

///|
test "Tab indents, Shift Tab dedents and Ctrl Tab moves focus" {
  let fixture = CodeFixture::new("first\nsecond", 0, 0)
  fixture.key(@engine.vk_tab, chars="\t", interps=[
    Selector(@engine.sel_insert_tab),
  ])
  assert_eq(fixture.buffer.text(), "\tfirst\nsecond")
  assert_eq(fixture.driver.scene().focused_id(), fixture.field.id())
  fixture.key(@engine.vk_tab, mods=@engine.mod_shift, chars="\t", interps=[
    Selector(@engine.sel_insert_tab),
  ])
  assert_eq(fixture.buffer.text(), "first\nsecond")
  assert_eq(fixture.driver.scene().focused_id(), fixture.field.id())
  fixture.key(@engine.vk_tab, mods=@engine.mod_ctrl, chars="\t")
  assert_eq(fixture.driver.scene().focused_id(), fixture.sibling.id())
  assert_eq(fixture.ops.map(op => (op.removed, op.inserted)), [
    ("", "\t"),
    ("\t", ""),
  ])
}

///|
test "PageDown and PageUp move by the field viewport height" {
  let fixture = CodeFixture::new("Line_0_abcdef\n".repeat(30), 4, 4)
  fixture.key(@engine.vk_page_down)
  assert_eq(fixture.buffer.selection(), (46, 46))
  fixture.key(@engine.vk_page_up)
  assert_eq(fixture.buffer.selection(), (4, 4))
}

///|
test "inserts within repeated text retain their ranges and coalesce for undo" {
  let fixture = CodeFixture::new("abc", 0, 0)
  fixture.key(0U, interps=[InsertText(-1, 0, "a"), InsertText(-1, 0, "b")])
  assert_eq(fixture.buffer.text(), "ababc")
  assert_eq(fixture.ops.map(op => (op.start_u16, op.removed, op.inserted)), [
    (0, "", "a"),
    (1, "", "b"),
  ])
  let history = @engine.EditHistory::empty()
    .push(fixture.ops[0])
    .push(fixture.ops[1])
  assert_eq(history.undo(fixture.buffer.state()).0.text, "abc")
}

///|
test "insertBacktab selector dedents" {
  let fixture = CodeFixture::new("  abc", 2, 2)
  fixture.key(@engine.vk_tab, interps=[Selector(@engine.sel_insert_backtab)])
  assert_eq(fixture.buffer.text(), "abc")
  assert_eq(fixture.buffer.selection(), (0, 0))
  assert_eq(fixture.ops.map(op => (op.start_u16, op.removed, op.inserted)), [
    (0, "  ", ""),
  ])
}
