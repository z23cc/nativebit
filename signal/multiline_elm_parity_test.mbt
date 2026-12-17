///|
test "multiline Signal and Elm agree on typed CRLF and a rendered line-edit sequence" {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=48.0,
    viewport_h=200.0,
  )
  let layout = @engine.LayoutStyle::default().with_w(Pt(48.0)).with_h(Pt(200.0))
  let root = driver.mount_root(1UL, layout~).unwrap()
  let buffer = @signal.TextBuffer::new(root.scope(), multiline=true)
  ignore(
    driver.mount_text_field(root.scope(), root, 2UL, buffer, layout~).unwrap(),
  )

  let app : @element.App[@engine.TextEditState, @engine.TextEditState] = {
    update: (_, next) => next,
    view: edit => {
      @element.text_input(edit, next => next, multiline=true)
      .w_pt(48.0)
      .h_pt(200.0)
    },
    on_host: _ => None,
  }
  let elm = @element.Runtime::new(
    app,
    @engine.TextEditState::new(),
    48.0,
    200.0,
    1.0,
  )
  let signal_shaper = @engine.DeterministicMetricsShaper::new()
  let elm_shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let frame = (events, now) => {
    ignore(
      elm.frame_with_host(events, now, elm_shaper, host, clip, _ => Accepted),
    )
  }
  frame([], 1UL)
  ignore(driver.frame(signal_shaper))
  frame(
    [Key(1U, 2UL, @engine.vk_tab, 0U, Down, false, false, 0U, 0UL, "", [])],
    2UL,
  )
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  ignore(driver.frame(signal_shaper))

  let text = "first\r\nsecond\nthird\rlast\n"
  frame(
    [
      Key(
        1U,
        3UL,
        0U,
        0U,
        Down,
        false,
        false,
        elm.ime_session_id(),
        1UL,
        text,
        [InsertText(-1, 0, text)],
      ),
    ],
    3UL,
  )
  assert_eq(driver.push_key(@signal.KeyInput::text(text)), L1)
  ignore(driver.frame(signal_shaper))
  assert_eq(buffer.text(), text)
  assert_eq(elm.state(), buffer.state())

  let sequence = [
    @engine.sel_move_up, @engine.sel_move_up, @engine.sel_move_down, @engine.sel_move_to_beginning_of_line,
    @engine.sel_move_to_end_of_line_and_modify_selection, @engine.sel_move_up_and_modify_selection,
    @engine.sel_move_down, @engine.sel_move_to_end_of_line, @engine.sel_delete_to_beginning_of_line,
  ]
  for index in 0..<sequence.length() {
    let sel = sequence[index]
    let t = (index + 4).to_uint64()
    frame(
      [
        Key(1U, t, 0U, 0U, Down, false, false, elm.ime_session_id(), t, "", [
          Selector(sel),
        ]),
      ],
      t,
    )
    assert_eq(driver.push_key(@signal.KeyInput::selector(sel)), L1)
    ignore(driver.frame(signal_shaper))
    assert_eq(elm.state(), buffer.state(), msg="selector \{sel}")
  }
  for
    index, selector in [
      @engine.sel_delete_to_beginning_of_line, @engine.sel_move_up,
    ] {
    let seed = "abcdefghijklmnop"
    let now = 100UL + index.to_uint64() * 10UL
    let initial = @engine.TextEditState::new(text=seed)
    elm.dispatch_msg(initial)
    ignore(buffer.set_text(seed))
    frame([], now)
    ignore(driver.frame(signal_shaper))
    let session = elm.ime_session_id()
    let write : @engine.HostEvent = Key(
      1U,
      now + 1UL,
      0U,
      0U,
      Down,
      false,
      false,
      session,
      now + 1UL,
      "x",
      [InsertText(-1, 0, "x")],
    )
    let route : @engine.HostEvent = Key(
      1U,
      now + 2UL,
      0U,
      0U,
      Down,
      false,
      false,
      session,
      now + 2UL,
      "",
      [Selector(selector)],
    )
    if selector == @engine.sel_move_up {
      // At the old end of the last run, compare against laid-out Elm:
      // its own batched Up can still derive the column from the old shape.
      frame([write], now + 1UL)
      frame([route], now + 2UL)
    } else {
      frame([write, route], now + 2UL)
    }
    assert_eq(driver.push_key(@signal.KeyInput::text("x")), L1)
    assert_eq(driver.push_key(@signal.KeyInput::selector(selector)), L1)
    assert_eq(buffer.state(), elm.state())
  }
}

///|
test "single-line controlled source retains LF in both Elm and Signal" {
  let value = "one\ntwo\t\u{0001}"
  let shaper = @engine.DeterministicMetricsShaper::new()
  let app : @element.App[@engine.TextEditState, @engine.TextEditState] = {
    update: (_, next) => next,
    view: edit => @element.text_input(edit, next => next),
    on_host: _ => None,
  }
  let elm = @element.Runtime::new(
    app,
    @engine.TextEditState::new(text=value),
    100.0,
    40.0,
    1.0,
  )
  ignore(
    elm.frame_with_host(
      [],
      1UL,
      shaper,
      @element.NoopHostOutbound::new(),
      @element.MemoryClipboard::new(),
      _ => Accepted,
    ),
  )
  let scene = elm.scene()
  let leaf = scene.text_slot_of(scene.root_id())
  assert_eq(scene.text_of(leaf).unwrap().0, value)

  let buffer = @signal.TextBuffer::new(
    @signal.Scope::root(@signal.Graph::new()),
    initial=value,
  )
  assert_eq(buffer.state(), elm.state())
  assert_false(buffer.is_dirty())
}
