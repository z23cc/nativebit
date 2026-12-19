///|
priv struct CodePair {
  driver : @signal.SceneDriver
  buffer : @signal.TextBuffer
  field : @signal.NodeHandle
  sibling : @signal.NodeHandle
  ops : Array[@engine.EditOp]
  elm : @element.Runtime[
    @engine.TextEditState,
    (@engine.TextEditState, @engine.EditOp?),
  ]
  elm_ops : Array[@engine.EditOp]
  signal_shaper : @engine.DeterministicMetricsShaper
  elm_shaper : @engine.DeterministicMetricsShaper
  mut now : UInt64
}

///|
fn CodePair::new(
  text : String,
  anchor : Int32,
  focus : Int32,
) -> CodePair raise {
  let initial : @engine.TextEditState = {
    ..@engine.TextEditState::new(text~),
    anchor,
    focus,
  }
  let elm_ops = []
  let app : @element.App[
    @engine.TextEditState,
    (@engine.TextEditState, @engine.EditOp?),
  ] = {
    update: (_, next) => {
      if next.1 is Some(op) {
        elm_ops.push(op)
      }
      next.0
    },
    view: edit => {
      @element.div()
      .key(1UL)
      .w_pt(400.0)
      .h_pt(200.0)
      .col()
      .child(
        @element.text_input(
          edit,
          next => (next, None),
          multiline=true,
          tab_inserts=true,
          on_edit_op=(next, op) => (next, Some(op)),
        )
        .key(2UL)
        .w_pt(360.0)
        .h_pt(80.0),
      )
      .child(@element.div().key(3UL).w_pt(100.0).h_pt(30.0).focusable())
    },
    on_host: _ => None,
  }
  let elm = @element.Runtime::new(app, initial, 400.0, 200.0, 1.0)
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
  // Elm's text input has no character policy; Signal's default refuses Tab.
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
  let pair : CodePair = {
    driver,
    buffer,
    field,
    sibling,
    ops,
    elm,
    elm_ops,
    signal_shaper: @engine.DeterministicMetricsShaper::new(),
    elm_shaper: @engine.DeterministicMetricsShaper::new(),
    now: 1UL,
  }
  assert_true(driver.set_edit_state(buffer, initial))
  pair.frame([])
  pair.key(@engine.vk_tab)
  assert_eq(driver.scene().focused_id(), field.id())
  pair
}

///|
fn CodePair::frame(
  self : CodePair,
  events : Array[@engine.HostEvent],
) -> Unit raise {
  ignore(self.elm.frame(events, self.now, self.elm_shaper, _ => Accepted))
  assert_true(self.driver.frame(self.signal_shaper) is (Staged(_) | Unchanged))
  assert_eq(self.buffer.state(), self.elm.state())
  assert_eq(self.ops, self.elm_ops)
  let scene = self.elm.scene()
  assert_eq(
    self.driver.scene().focused_id() == self.field.id(),
    scene.focused_id() == scene.find_by_key(2UL),
  )
  assert_eq(
    self.driver.scene().focused_id() == self.sibling.id(),
    scene.focused_id() == scene.find_by_key(3UL),
  )
}

///|
fn CodePair::key(
  self : CodePair,
  code : UInt32,
  mods~ : UInt32 = 0U,
  chars~ : String = "",
  ime~ : Bool = false,
  interps~ : Array[@engine.KeyInterp] = [],
) -> Unit raise {
  self.now += 1UL
  let seq = if interps.is_empty() { 0UL } else { self.now }
  let event : @engine.HostEvent = Key(
    1U,
    self.now,
    code,
    mods,
    Down,
    ime,
    false,
    self.elm.ime_session_id(),
    seq,
    chars,
    interps,
  )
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
  self.frame([event])
}

///|
test "code fields agree on the single IME operation after discarding a marked replacement" {
  let pair = CodePair::new("Hello World", 6, 11)
  pair.key(45U, ime=true, chars="n", interps=[
    SetMarkedText(-1, 0, 1, 0, "n", []),
  ])
  assert_true(pair.buffer.is_composing())
  assert_true(pair.ops.is_empty())
  pair.key(53U, ime=true, interps=[SetMarkedText(-1, 0, 0, 0, "", [])])
  assert_eq(pair.buffer.text(), "Hello ")
  assert_eq(pair.ops.map(op => op.kind), [ImeCommit])
  assert_eq(pair.ops[0].removed, "World")
}

///|
test "code fields agree on double click word and triple click line" {
  let pair = CodePair::new("alpha beta gamma\nsecond row", 0, 0)
  for i, expected in ["", "beta", "alpha beta gamma\n"] {
    let t = 100_000_000UL * (i + 1).to_uint64()
    pair.now = t + 1UL
    let seq = (i + 1).reinterpret_as_uint()
    pair.driver.push_pointer(65.0, 8.0, Down, now_ns=t, seq_id=seq)
    pair.driver.push_pointer(65.0, 8.0, Up, now_ns=t + 1UL, seq_id=seq)
    pair.frame([
      Pointer(1U, t, seq, Down, Primary, 0U, 65.0, 8.0),
      Pointer(1U, t + 1UL, seq, Up, Primary, 0U, 65.0, 8.0),
    ])
    assert_eq(pair.buffer.selected_text(), expected)
  }
}

///|
test "code fields agree on Tab, Shift Tab and Ctrl Tab traversal" {
  let pair = CodePair::new("first\nsecond", 0, 0)
  pair.key(@engine.vk_tab, chars="\t", interps=[
    Selector(@engine.sel_insert_tab),
  ])
  assert_eq(pair.buffer.text(), "\tfirst\nsecond")
  assert_eq(pair.driver.scene().focused_id(), pair.field.id())
  pair.key(@engine.vk_tab, mods=@engine.mod_shift, chars="\t", interps=[
    Selector(@engine.sel_insert_tab),
  ])
  assert_eq(pair.buffer.text(), "first\nsecond")
  assert_eq(pair.driver.scene().focused_id(), pair.field.id())
  pair.key(@engine.vk_tab, mods=@engine.mod_ctrl, chars="\t")
  assert_eq(pair.driver.scene().focused_id(), pair.sibling.id())
  assert_eq(pair.ops.length(), 2)
}

///|
test "code fields agree on PageDown and PageUp by the field viewport height" {
  let pair = CodePair::new("Line_0_abcdef\n".repeat(30), 4, 4)
  pair.key(@engine.vk_page_down)
  assert_true(pair.buffer.state().focus > 24)
  pair.key(@engine.vk_page_up)
  assert_eq(pair.buffer.selection(), (4, 4))
}

///|
/// Both frontends' ops carry the range really edited, so inserts into repeated
/// text coalesce the same way.
test "code fields agree on the ranges of edits in repeated text" {
  let pair = CodePair::new("abc", 0, 0)
  pair.now += 1UL
  let it : Array[@engine.KeyInterp] = [
    InsertText(-1, 0, "a"),
    InsertText(-1, 0, "b"),
  ]
  let event : @engine.HostEvent = Key(
    1U,
    pair.now,
    0U,
    0U,
    Down,
    false,
    false,
    pair.elm.ime_session_id(),
    pair.now,
    "",
    it,
  )
  pair.driver.push_host_key(
    Window,
    0U,
    0U,
    session=pair.driver.ime_session(),
    seq=pair.now,
    interps=it,
  )
  ignore(pair.elm.frame([event], pair.now, pair.elm_shaper, _ => Accepted))
  ignore(pair.driver.frame(pair.signal_shaper))
  assert_eq(pair.ops, pair.elm_ops)
  let history = @engine.EditHistory::empty().push(pair.ops[0]).push(pair.ops[1])
  assert_eq(history.undo(pair.buffer.state()).0.text, "abc")
}

///|
test "code fields agree that an insertBacktab selector dedents" {
  let pair = CodePair::new("  abc", 2, 2)
  pair.now += 1UL
  let it : Array[@engine.KeyInterp] = [Selector(@engine.sel_insert_backtab)]
  let event : @engine.HostEvent = Key(
    1U,
    pair.now,
    @engine.vk_tab,
    0U,
    Down,
    false,
    false,
    pair.elm.ime_session_id(),
    pair.now,
    "",
    it,
  )
  pair.driver.push_host_key(
    Window,
    @engine.vk_tab,
    0U,
    session=pair.driver.ime_session(),
    seq=pair.now,
    interps=it,
  )
  ignore(pair.elm.frame([event], pair.now, pair.elm_shaper, _ => Accepted))
  ignore(pair.driver.frame(pair.signal_shaper))
  assert_eq(pair.buffer.state(), pair.elm.state())
  assert_eq(pair.buffer.text(), "abc")
  assert_eq(pair.ops, pair.elm_ops)
}
