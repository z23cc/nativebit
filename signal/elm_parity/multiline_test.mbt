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
    frame([write, route], now + 2UL)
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

///|
#derive(Eq)
enum LineEditTiming {
  Framed
  Batched
  Retried
}

///|
fn assert_line_edit_geometry(
  width : @engine.Dim,
  pad : Float,
  border : Float,
  multiline : Bool,
  seed : String,
  insert : String,
  selector : UInt32,
  expected_text : String,
  expected_focus : Int32,
  initial_width? : @engine.Dim,
  sibling_width? : Float,
  grow~ : Float = 0.0,
) -> Unit raise {
  let root_layout : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(200.0)),
    direction: Row,
  }
  let field_layout : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default()
    .with_w(initial_width.unwrap_or(width))
    .with_h(Pt(100.0)),
    pad_l: pad,
    pad_r: pad,
    border_width: border,
    flex_grow: grow,
  }
  let text_style : @engine.TextStyle = {
    ..@engine.TextStyle::default(),
    wrap: multiline,
  }
  let app : @element.App[
    (@engine.TextEditState, @engine.Dim),
    @engine.TextEditState?,
  ] = {
    update: (state, next) => {
      match next {
        Some(edit) => (edit, state.1)
        None => (state.0, width)
      }
    },
    view: state => {
      let (edit, field_width) = state
      @element.div()
      .row()
      .w_pt(200.0)
      .h_pt(200.0)
      .child(
        @element.text_input(edit, next => Some(next), multiline~)
        .w(field_width)
        .h_pt(100.0)
        .flex_grow(grow)
        .padding_xy(pad, 0.0)
        .border(border, @nb.Color::rgb(0, 0, 0)),
      )
      .child_opt(
        sibling_width.map(w => @element.text("side").w_pt(w).flex_shrink(0.0)),
      )
    },
    on_host: _ => None,
  }
  let mut reference = None
  for timing in [Framed, Batched, Retried] {
    let signal = @signal.SceneDriver::new(
      @signal.Graph::new(),
      viewport_w=200.0,
      viewport_h=200.0,
    )
    let root = signal.mount_root(1UL, layout=root_layout).unwrap()
    let buffer = @signal.TextBuffer::new(root.scope(), initial=seed, multiline~)
    let field = signal
      .mount_text_field(
        root.scope(),
        root,
        2UL,
        buffer,
        layout=field_layout,
        style=text_style,
      )
      .unwrap()
    if sibling_width is Some(w) {
      let side = @signal.NodeHandle::text(
        root.scope(),
        signal.scene(),
        3UL,
        "side",
        layout={
          ..@engine.LayoutStyle::default().with_w(Pt(w)),
          flex_shrink: 0.0,
        },
      )
      assert_true(root.append(side))
    }
    let elm = @element.Runtime::new(
      app,
      (@engine.TextEditState::new(text=seed), initial_width.unwrap_or(width)),
      200.0,
      200.0,
      1.0,
    )
    let signal_shaper = @engine.DeterministicMetricsShaper::new()
    let elm_shaper = @engine.DeterministicMetricsShaper::new()
    let host = @element.NoopHostOutbound::new()
    let clip = @element.MemoryClipboard::new()
    let mut elm_packet = None
    let elm_frame = (events, now, result) => {
      elm.frame_with_host(events, now, elm_shaper, host, clip, packet => {
        elm_packet = Some(packet)
        result
      })
    }
    ignore(elm_frame([], 1UL, Accepted))
    ignore(signal.frame(signal_shaper))
    ignore(
      elm_frame(
        [Key(1U, 2UL, @engine.vk_tab, 0U, Down, false, false, 0U, 0UL, "", [])],
        2UL,
        Accepted,
      ),
    )
    assert_eq(signal.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
    ignore(signal.frame(signal_shaper))
    if initial_width is Some(_) {
      let old_shape = signal.scene().shaped_of(field.id()).unwrap().shape_id
      let scene = elm.scene()
      let outer = scene.children_ids(scene.root_id())[0]
      let leaf = scene.text_slot_of(outer)
      let old_elm_shape = scene.shaped_of(leaf).unwrap().shape_id
      assert_true(field.write_layout(field_layout.with_w(width)))
      elm.dispatch_msg(None)
      ignore(signal.frame(signal_shaper))
      ignore(elm_frame([], 3UL, Accepted))
      if sibling_width is None {
        assert_eq(
          signal.scene().shaped_of(field.id()).unwrap().shape_id,
          old_shape,
        )
        assert_eq(scene.shaped_of(leaf).unwrap().shape_id, old_elm_shape)
      }
    }
    let session = elm.ime_session_id()
    let input : @engine.HostEvent = Key(
      1U,
      4UL,
      0U,
      0U,
      Down,
      false,
      false,
      session,
      4UL,
      insert,
      [InsertText(-1, 0, insert)],
    )
    let line : @engine.HostEvent = Key(
      1U,
      5UL,
      0U,
      0U,
      Down,
      false,
      false,
      session,
      5UL,
      "",
      [Selector(selector)],
    )
    let write = @signal.KeyInput::text(insert)
    let route = @signal.KeyInput::selector(selector)
    match timing {
      Framed => {
        ignore(elm_frame([input], 4UL, Accepted))
        ignore(elm_frame([line], 5UL, Accepted))
        assert_eq(signal.push_key(write), L1)
        ignore(signal.frame(signal_shaper))
        assert_eq(signal.push_key(route), L1)
      }
      Batched => {
        ignore(elm_frame([input, line], 5UL, Accepted))
        assert_eq(signal.push_key(write), L1)
        assert_eq(signal.push_key(route), L1)
      }
      Retried => {
        elm.scene().mark_dirty(@engine.dirty_paint)
        let mut submitted = false
        ignore(
          elm.frame_with_host([], 3UL, elm_shaper, host, clip, _ => {
            submitted = true
            Retry
          }),
        )
        assert_true(submitted)
        // Elm receives the pending host events together on the retry frame.
        assert_eq(elm_frame([input, line], 5UL, Accepted), Some(Accepted))
        signal.scene().mark_dirty(@engine.dirty_paint)
        assert_true(
          signal.begin_frame(
            200.0,
            200.0,
            1.0,
            @nb.Color::rgb(0, 0, 0),
            signal_shaper,
          )
          is Staged(_),
        )
        let pending_packet = signal.staged_packet()
        let accepted_caret = signal.ime_caret_rect()
        let layout_before = signal.layout_runs()
        signal.on_submit_result(Retry)
        assert_eq(signal.push_key(write), Queued)
        assert_eq(signal.push_key(route), Queued)
        assert_eq(buffer.text(), seed)
        assert_eq(signal.layout_runs(), layout_before)
        assert_eq(signal.staged_packet(), pending_packet)
        signal.on_submit_result(Accepted)
        assert_eq(signal.layout_runs(), layout_before + 1)
        assert_eq(signal.staged_packet(), pending_packet)
        assert_eq(signal.ime_caret_rect(), accepted_caret)
      }
    }
    let edit = buffer.state()
    assert_eq(edit, elm.state().0)
    assert_eq(edit.text, expected_text)
    assert_eq((edit.anchor, edit.focus), (expected_focus, expected_focus))
    assert_true(signal.frame(signal_shaper) is Staged(_))
    assert_eq(signal.ime_caret_rect().unwrap().0, expected_focus)
    assert_eq(signal.scene().text_of(field.id()).unwrap().0, expected_text)
    let caret_color = @engine.TextOverlayStyle::default().caret_color
    let signal_caret = @engine.decode_packet(signal.staged_packet().unwrap()).quads.filter(q => {
        q.fill == caret_color
      },
    )
    let elm_caret = @engine.decode_packet(elm_packet.unwrap()).quads.filter(q => {
      q.fill == caret_color
    })
    assert_eq(signal_caret.length(), 1)
    assert_eq(elm_caret.length(), 1)
    let rendered = (edit, signal_caret, elm_caret)
    if reference is Some(framed) {
      assert_eq(rendered, framed)
    }
    reference = Some(rendered)
  }
}

///|
test "padded bordered editor uses its inner wrap width across batches and Retry" {
  assert_line_edit_geometry(
    Pt(48.0),
    6.0,
    2.0,
    true,
    "abcdefghijklmnopqrstuvwx",
    "y",
    @engine.sel_delete_to_beginning_of_line,
    "abcdefghijklmnopqrstuvwx",
    24,
  )
}

///|
test "content-sized editor keeps its parent wrap constraint across batches and Retry" {
  assert_line_edit_geometry(
    Auto,
    0.0,
    0.0,
    true,
    "abc",
    "defghijkl",
    @engine.sel_delete_to_beginning_of_line,
    "",
    0,
  )
}

///|
test "single-line editor honors an existing LF across batches and Retry" {
  assert_line_edit_geometry(
    Pt(180.0),
    0.0,
    0.0,
    false,
    "line1\nline2",
    "!",
    @engine.sel_delete_to_beginning_of_line,
    "line1\n",
    6,
  )
  assert_line_edit_geometry(
    Pt(180.0),
    0.0,
    0.0,
    false,
    "line1\nline2",
    "!",
    @engine.sel_move_to_beginning_of_line,
    "line1\nline2!",
    6,
  )
  assert_line_edit_geometry(
    Pt(180.0),
    0.0,
    0.0,
    false,
    "line1\nline2",
    "!",
    @engine.sel_move_up,
    "line1\nline2!",
    5,
  )
}

///|
test "resized editor refreshes reused shape constraints across batches and Retry" {
  assert_line_edit_geometry(
    Pt(40.0),
    0.0,
    0.0,
    true,
    "abc",
    "defghijkl",
    @engine.sel_delete_to_beginning_of_line,
    "abcdefgh",
    8,
    initial_width=Pt(200.0),
  )
}

///|
test "row editor wraps against its fixed-width sibling across batches and Retry" {
  for grow in [(0.0 : Float), 1.0] {
    assert_line_edit_geometry(
      Auto,
      0.0,
      0.0,
      true,
      "ab",
      "cdefghijklmnopqrstuvwxyz0123456789",
      @engine.sel_delete_to_beginning_of_line,
      "abcdefghijklmnopqrstuvwxyz0123456",
      33,
      sibling_width=100.0,
      grow~,
    )
  }
}

///|
test "resizing a row field respects final shrink and grow across batches and Retry" {
  for (width, grow) in [((120.0 : Float), (0.0 : Float)), (40.0, 1.0)] {
    assert_line_edit_geometry(
      Pt(width),
      0.0,
      0.0,
      true,
      "ab",
      "cdefghijklmnopqrstuvwxyz0123456789",
      @engine.sel_delete_to_beginning_of_line,
      "abcdefghijklmnopqrstuvwxyz0123456",
      33,
      initial_width=Pt(200.0),
      sibling_width=100.0,
      grow~,
    )
  }
}

///|
test "a line selector on current geometry does not run layout in either runtime" {
  let signal = @signal.SceneDriver::new(@signal.Graph::new())
  let root = signal.mount_root(1UL).unwrap()
  let buffer = @signal.TextBuffer::new(root.scope(), initial="abc")
  ignore(signal.mount_text_field(root.scope(), root, 2UL, buffer).unwrap())
  let signal_shaper = @engine.DeterministicMetricsShaper::new()
  ignore(signal.frame(signal_shaper))
  assert_eq(signal.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  ignore(signal.frame(signal_shaper))
  let signal_layouts = signal.layout_runs()
  let flushes = signal.graph().flushes()
  let selector = @engine.sel_move_to_beginning_of_line
  assert_eq(signal.push_key(@signal.KeyInput::selector(selector)), L1)
  assert_eq(buffer.selection(), (0, 0))
  assert_eq(signal.layout_runs(), signal_layouts)
  assert_eq(signal.graph().flushes(), flushes)

  let app : @element.App[@engine.TextEditState, @engine.TextEditState] = {
    update: (_, next) => next,
    view: edit => @element.text_input(edit, next => next).w_pt(200.0).h_pt(40.0),
    on_host: _ => None,
  }
  let elm = @element.Runtime::new(
    app,
    @engine.TextEditState::new(text="abc"),
    200.0,
    40.0,
    1.0,
  )
  let elm_shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  ignore(elm.frame_with_host([], 1UL, elm_shaper, host, clip, _ => Accepted))
  ignore(
    elm.frame_with_host(
      [Key(1U, 2UL, @engine.vk_tab, 0U, Down, false, false, 0U, 0UL, "", [])],
      2UL,
      elm_shaper,
      host,
      clip,
      _ => Accepted,
    ),
  )
  let (_, elm_layouts, elm_encodes) = elm.stats()
  elm.process_events_with_host(
    [
      Key(1U, 3UL, 0U, 0U, Down, false, false, elm.ime_session_id(), 3UL, "", [
        Selector(selector),
      ]),
    ],
    3UL,
    elm_shaper,
    host,
    clip,
  )
  assert_eq(elm.state(), buffer.state())
  assert_eq(elm.stats().1, elm_layouts)
  assert_eq(elm.stats().2, elm_encodes)
}
