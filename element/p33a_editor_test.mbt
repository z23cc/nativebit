///|
priv struct P33aState {
  ed : @engine.TextEditState
  hist : @engine.EditHistory
  ops : Array[@engine.EditOp]
  show_popover : Bool
  popover_dismissed : Int32
  other_clicks : Int32
}

///|
priv enum P33aMsg {
  P33aEdit(@engine.TextEditState)
  P33aEditOp(@engine.TextEditState, @engine.EditOp)
  P33aUndo
  P33aRedo
  P33aDismissPopover
  P33aOtherClick
}

///|
test "p33a_ime_selection_replace_discard_and_blur_commit_single_op" {
  let app : @element.App[P33aState, P33aMsg] = {
    update: fn(st, msg) {
      match msg {
        P33aEdit(next) => { ..st, ed: next, }
        P33aEditOp(next, op) => {
          let next_ops = st.ops.copy()
          next_ops.push(op)
          { ..st, ed: next, hist: st.hist.push(op), ops: next_ops, }
        }
        P33aUndo => {
          let (next_ed, next_hist, _) = st.hist.undo(st.ed)
          { ..st, ed: next_ed, hist: next_hist, }
        }
        P33aRedo => {
          let (next_ed, next_hist, _) = st.hist.redo(st.ed)
          { ..st, ed: next_ed, hist: next_hist, }
        }
        P33aDismissPopover =>
          {
            ..st,
            show_popover: false,
            popover_dismissed: st.popover_dismissed + 1,
          }
        P33aOtherClick => { ..st, other_clicks: st.other_clicks + 1, }
      }
    },
    view: fn(st) {
      @element.div()
      .key(1UL)
      .w_pt(400.0)
      .h_pt(200.0)
      .col()
      .child(
        @element.text_input(
          st.ed,
          fn(e) { P33aEdit(e) },
          multiline=true,
          tab_inserts=true,
          on_edit_op=fn(e, op) { P33aEditOp(e, op) },
        )
        .key(2UL)
        .w_pt(360.0)
        .h_pt(80.0),
      )
      .child(
        @element.div()
        .key(3UL)
        .w_pt(100.0)
        .h_pt(30.0)
        .focusable()
        .on_click(P33aOtherClick),
      )
    },
    on_host: fn(_) { None },
  }
  let init_ed = @engine.TextEditState::{
    ..@engine.TextEditState::new(text="Hello World"),
    anchor: 6,
    focus: 11,
  }
  let rt = @element.Runtime::new(
    app,
    {
      ed: init_ed,
      hist: @engine.EditHistory::empty(),
      ops: [],
      show_popover: false,
      popover_dismissed: 0,
      other_clicks: 0,
    },
    400.0,
    200.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let _ = rt.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  // Focus editor via Tab (keeps pre-set selection "World" intact!)
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        1_000UL,
        48U,
        0U,
        Down,
        false,
        false,
        0U,
        0UL,
        "\t",
        [],
      ),
    ],
    1_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.state().ed.selected_text(), "World")

  // 1. IME SetMarkedText("ni") replaces selected "World", then empty SetMarkedText("") discards!
  //    MUST emit ONE ImeCommit removing "World" so Undo cleanly restores "Hello World"!
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        2_000UL,
        45U,
        0U,
        Down,
        false,
        false,
        1U,
        1UL,
        "n",
        [SetMarkedText(-1, 0, 2, 0, "ni", [])],
      ),
    ],
    2_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_true(rt.state().ed.has_marked())
  assert_eq(rt.state().ops.length(), 0) // Zero ops emitted while composing!

  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        3_000UL,
        53U,
        0U,
        Down,
        true,
        false,
        1U,
        2UL,
        "",
        [SetMarkedText(-1, 0, 0, 0, "", [])],
      ),
    ],
    3_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_true(!rt.state().ed.has_marked())
  assert_eq(rt.state().ed.text, "Hello ")
  assert_eq(rt.state().ops.length(), 1)
  assert_eq(rt.state().ops[0].kind, ImeCommit)
  assert_eq(rt.state().ops[0].removed, "World")
  assert_eq(rt.state().ops[0].inserted, "")

  // Undo restores "Hello World" with "World" selected; Redo re-applies removal, then Undo again!
  rt.dispatch_msg(P33aUndo)
  let _ = rt.frame_with_host([], 4_000UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  assert_eq(rt.state().ed.text, "Hello World")
  assert_eq(rt.state().ed.selected_text(), "World")
  rt.dispatch_msg(P33aRedo)
  let _ = rt.frame_with_host([], 4_500UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  assert_eq(rt.state().ed.text, "Hello ")
  rt.dispatch_msg(P33aUndo)
  let _ = rt.frame_with_host([], 4_800UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  assert_eq(rt.state().ed.text, "Hello World")
  assert_eq(rt.state().ed.selected_text(), "World")

  // 2. Blur-commit via focus loss emits ONE ImeCommit via commit_text_edit!
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        5_000UL,
        45U,
        0U,
        Down,
        false,
        false,
        1U,
        3UL,
        "n",
        [SetMarkedText(-1, 0, 2, 0, "你好", [])],
      ),
    ],
    5_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_true(rt.state().ed.has_marked())
  // Click outside editor onto focusable sibling button -> triggers sync_ime_owner_change blur-commit!
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Pointer(1U, 6_000UL, 1U, Down, Primary, 0U, 20.0, 95.0),
      @engine.HostEvent::Pointer(1U, 6_500UL, 1U, Up, Primary, 0U, 20.0, 95.0),
    ],
    6_500UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_true(!rt.state().ed.has_marked())
  assert_eq(rt.state().ed.text, "Hello 你好")
  assert_eq(rt.state().ops.length(), 2)
  assert_eq(rt.state().ops[1].kind, ImeCommit)
  assert_eq(rt.state().ops[1].removed, "World")
  assert_eq(rt.state().ops[1].inserted, "你好")
}

///|
test "p33a_click_tracker_double_triple_drag_and_resets" {
  let app : @element.App[P33aState, P33aMsg] = {
    update: fn(st, msg) {
      match msg {
        P33aEdit(next) => { ..st, ed: next, }
        P33aEditOp(next, op) => { ..st, ed: next, hist: st.hist.push(op), }
        P33aDismissPopover =>
          {
            ..st,
            show_popover: false,
            popover_dismissed: st.popover_dismissed + 1,
          }
        _ => st
      }
    },
    view: fn(st) {
      let main_l = @element.div()
        .key(1UL)
        .w_pt(400.0)
        .h_pt(200.0)
        .child(
          @element.text_input(st.ed, fn(e) { P33aEdit(e) }, multiline=true, on_edit_op=fn(
            e,
            op,
          ) {
            P33aEditOp(e, op)
          })
          .key(2UL)
          .w_pt(380.0)
          .h_pt(120.0),
        )
      let overlays : Array[@element.OverlayEntry[P33aMsg]] = []
      if st.show_popover {
        overlays.push(
          @element.overlay_entry(
            99UL,
            @element.div().key(99UL).w_pt(60.0).h_pt(40.0),
            dismiss_on_outside=true,
            placement=ViewportOffset(300.0, 140.0),
            on_dismiss=fn(_) { P33aDismissPopover },
          ),
        )
      }
      @element.layer_stack(main_l, overlays)
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(
    app,
    {
      ed: @engine.TextEditState::new(text="alpha beta gamma\nsecond row"),
      hist: @engine.EditHistory::empty(),
      ops: [],
      show_popover: false,
      popover_dismissed: 0,
      other_clicks: 0,
    },
    400.0,
    200.0,
    1.0,
  )
  rt.set_double_click_interval_ns(500_000_000UL)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let _ = rt.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })

  // 1st click on "beta" (around x=65, y=8): single caret
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        100_000_000UL,
        1U,
        Down,
        Primary,
        0U,
        65.0,
        8.0,
      ),
      @engine.HostEvent::Pointer(
        1U,
        110_000_000UL,
        1U,
        Up,
        Primary,
        0U,
        65.0,
        8.0,
      ),
    ],
    110_000_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.state().ed.selected_text(), "")

  // 2nd click within 500ms & 4pt: double-click selects "beta", then drag right onto "gamma"
  // extends at Word granularity to "beta gamma"!
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        200_000_000UL,
        2U,
        Down,
        Primary,
        0U,
        66.0,
        8.0,
      ),
    ],
    200_000_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.state().ed.selected_text(), "beta")

  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        220_000_000UL,
        2U,
        Move,
        Primary,
        0U,
        115.0,
        8.0,
      ),
      @engine.HostEvent::Pointer(
        1U,
        230_000_000UL,
        2U,
        Up,
        Primary,
        0U,
        115.0,
        8.0,
      ),
    ],
    230_000_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.state().ed.selected_text(), "beta gamma")

  // 3rd click within 500ms & 4pt of click 2: triple-click selects hard paragraph "alpha beta gamma\n"!
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        350_000_000UL,
        3U,
        Down,
        Primary,
        0U,
        66.0,
        8.0,
      ),
      @engine.HostEvent::Pointer(
        1U,
        360_000_000UL,
        3U,
        Up,
        Primary,
        0U,
        66.0,
        8.0,
      ),
    ],
    360_000_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.state().ed.selected_text(), "alpha beta gamma\n")

  // WindowFocusChanged(false) MUST reset click_count so next fast click is a single click!
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        1_000_000_000UL,
        4U,
        Down,
        Primary,
        0U,
        66.0,
        8.0,
      ),
      @engine.HostEvent::Pointer(
        1U,
        1_010_000_000UL,
        4U,
        Up,
        Primary,
        0U,
        66.0,
        8.0,
      ),
      @engine.HostEvent::Signal(1U, 1_020_000_000UL, WindowFocusChanged(false)),
      @engine.HostEvent::Signal(1U, 1_030_000_000UL, WindowFocusChanged(true)),
      @engine.HostEvent::Pointer(
        1U,
        1_050_000_000UL,
        5U,
        Down,
        Primary,
        0U,
        66.0,
        8.0,
      ),
      @engine.HostEvent::Pointer(
        1U,
        1_060_000_000UL,
        5U,
        Up,
        Primary,
        0U,
        66.0,
        8.0,
      ),
    ],
    1_060_000_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.state().ed.selected_text(), "")
}

///|
test "p33a_multiline_page_up_down_tab_inserts_shift_tab_and_ctrl_tab_escape" {
  let lines_sb = StringBuilder()
  for i = 0; i < 30; i = i + 1 {
    if i > 0 {
      lines_sb.write_char('\n')
    }
    lines_sb.write_string("Line_\{i}_abcdef")
  }
  let app : @element.App[P33aState, P33aMsg] = {
    update: fn(st, msg) {
      match msg {
        P33aEdit(next) => { ..st, ed: next, }
        P33aEditOp(next, op) => { ..st, ed: next, hist: st.hist.push(op), }
        _ => st
      }
    },
    view: fn(st) {
      @element.div()
      .key(1UL)
      .w_pt(400.0)
      .h_pt(200.0)
      .col()
      .child(
        @element.text_input(
          st.ed,
          fn(e) { P33aEdit(e) },
          multiline=true,
          tab_inserts=true,
          on_edit_op=fn(e, op) { P33aEditOp(e, op) },
        )
        .key(2UL)
        .w_pt(360.0)
        .h_pt(80.0),
      )
      .child(
        @element.div()
        .key(3UL)
        .w_pt(100.0)
        .h_pt(30.0)
        .focusable()
        .on_click(P33aOtherClick),
      )
    },
    on_host: fn(_) { None },
  }
  let init_ed = @engine.TextEditState::{
    ..@engine.TextEditState::new(text=lines_sb.to_string()),
    anchor: 4,
    focus: 4,
  }
  let rt = @element.Runtime::new(
    app,
    {
      ed: init_ed,
      hist: @engine.EditHistory::empty(),
      ops: [],
      show_popover: false,
      popover_dismissed: 0,
      other_clicks: 0,
    },
    400.0,
    200.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let _ = rt.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  // Tab to focus editor (key 2)
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        1_000UL,
        48U,
        0U,
        Down,
        false,
        false,
        0U,
        0UL,
        "\t",
        [],
      ),
    ],
    1_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  let ed_id = rt.scene().find_unique_by_key(2UL)
  let btn_id = rt.scene().find_unique_by_key(3UL)
  assert_eq(rt.scene().focused_id(), ed_id)

  // 1. PageDown (keycode 121, empty interps per Probe 2) moves caret down by editor viewport height!
  let before_pg = rt.state().ed.focus
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        2_000UL,
        121U,
        0U,
        Down,
        false,
        false,
        1U,
        0UL,
        "",
        [],
      ),
    ],
    2_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  let after_pg_down = rt.state().ed.focus
  assert_true(after_pg_down > before_pg + 20)
  // PageUp (keycode 116) returns toward top!
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        3_000UL,
        116U,
        0U,
        Down,
        false,
        false,
        1U,
        0UL,
        "",
        [],
      ),
    ],
    3_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.state().ed.focus, before_pg)

  // 2. Tab inserts `\t` (does NOT leave editor); Shift+Tab with Probe-2 `insert_tab + mod_shift` dedents!
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        4_000UL,
        48U,
        0U,
        Down,
        false,
        false,
        1U,
        0UL,
        "\t",
        [Selector(@engine.sel_insert_tab)],
      ),
    ],
    4_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.scene().focused_id(), ed_id)
  assert_true(rt.state().ed.text.has_prefix("Line\t_0_abcdef"))

  // Move caret to line start and test Shift+Tab (macOS Probe 2: insert_tab + mod_shift!)
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        5_000UL,
        48U,
        @engine.mod_shift,
        Down,
        false,
        false,
        1U,
        0UL,
        "\t",
        [Selector(@engine.sel_insert_tab)],
      ),
    ],
    5_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.scene().focused_id(), ed_id)

  // 3. Ctrl+Tab (Probe 2: interps=[], mod_ctrl, keycode 48) ESCAPES focus to next focusable button!
  let _ = rt.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        6_000UL,
        48U,
        @engine.mod_ctrl,
        Down,
        false,
        false,
        1U,
        0UL,
        "\t",
        [],
      ),
    ],
    6_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt.scene().focused_id(), btn_id)
}

///|
priv struct OverrideImeState {
  ed : @engine.TextEditState
  ops : Array[@engine.EditOp]
  override_on_marked : Bool
}

///|
priv enum OverrideImeMsg {
  OvEdit(@engine.TextEditState)
  OvOp(@engine.TextEditState, @engine.EditOp)
}

///|
test "p33a_multi_interp_controlled_override_and_filtered_op_kind_and_word_glyph_hit" {
  // 1. P1 #1: Controlled IME override during a multi-interp Key (`[SetMarkedText("n"), InsertText("中")]`):
  //    App replaces controlled text with "external" and clears history on first on_edit.
  //    Remaining interp MUST be abandoned and zero bogus ImeCommit emitted.
  let app_ov : @element.App[OverrideImeState, OverrideImeMsg] = {
    update: fn(st, msg) {
      match msg {
        OvEdit(es) =>
          if st.override_on_marked && es.has_marked() {
            {
              ed: @engine.TextEditState::new(text="external"),
              ops: [],
              override_on_marked: false,
            }
          } else {
            { ..st, ed: es, }
          }
        OvOp(es, op) => {
          let next_ops = st.ops.copy()
          next_ops.push(op)
          { ..st, ed: es, ops: next_ops, }
        }
      }
    },
    view: fn(st) {
      @element.div()
      .w_pt(400.0)
      .h_pt(200.0)
      .child(
        @element.text_input(st.ed, fn(es) { OvEdit(es) }, multiline=true, on_edit_op=fn(
          es,
          op,
        ) {
          OvOp(es, op)
        })
        .key_str("ov-ed")
        .w_pt(300.0)
        .h_pt(100.0),
      )
    },
    on_host: fn(_) { None },
  }
  let init_ed = @engine.TextEditState::{
    ..@engine.TextEditState::new(text="Hello World"),
    anchor: 6,
    focus: 11,
  }
  let rt_ov = @element.Runtime::new(
    app_ov,
    { ed: init_ed, ops: [], override_on_marked: true, },
    400.0,
    200.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let _ = rt_ov.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  // Click to focus editor
  let _ = rt_ov.frame_with_host(
    [
      @engine.HostEvent::Pointer(1U, 100UL, 1U, Down, Primary, 0U, 20.0, 20.0),
      @engine.HostEvent::Pointer(1U, 200UL, 1U, Up, Primary, 0U, 20.0, 20.0),
    ],
    200UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  // Restore selection "World" (6..11) and deliver [SetMarkedText("n"), InsertText("中")] in ONE Key!
  rt_ov.dispatch_msg(OvEdit(init_ed))
  let _ = rt_ov.frame_with_host([], 300UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let _ = rt_ov.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        400UL,
        45U,
        0U,
        Down,
        false,
        false,
        1U,
        1UL,
        "n",
        [SetMarkedText(-1, 0, 1, 0, "n", []), InsertText(-1, 0, "中")],
      ),
    ],
    400UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt_ov.state().ed.text, "external")
  assert_true(!rt_ov.state().ed.has_marked())
  assert_eq(rt_ov.state().ops.length(), 0)
  assert_true(host.discard_ime_count > 0)

  // 2. P1 #5: Filtered structural edit turning appending "!" to "Hello World" into "reformatted"
  //    MUST reclassify kind from Insert -> Replace, while filtered Paste keeps Paste!
  let app_flt : @element.App[OverrideImeState, OverrideImeMsg] = {
    update: fn(st, msg) {
      match msg {
        OvEdit(es) => { ..st, ed: es, }
        OvOp(es, op) => {
          let next_ops = st.ops.copy()
          next_ops.push(op)
          { ..st, ed: es, ops: next_ops, }
        }
      }
    },
    view: fn(st) {
      @element.div()
      .w_pt(400.0)
      .h_pt(200.0)
      .child(
        @element.text_input(
          st.ed,
          fn(es) { OvEdit(es) },
          multiline=true,
          filter=fn(_prev, proposed) {
            if proposed.text.has_suffix("!") {
              @engine.TextEditState::new(text="reformatted")
            } else {
              proposed
            }
          },
          on_edit_op=fn(es, op) { OvOp(es, op) },
        )
        .key_str("flt-ed")
        .w_pt(300.0)
        .h_pt(100.0),
      )
    },
    on_host: fn(_) { None },
  }
  let rt_flt = @element.Runtime::new(
    app_flt,
    {
      ed: @engine.TextEditState::{
        ..@engine.TextEditState::new(text="Hello World"),
        anchor: 11,
        focus: 11,
      },
      ops: [],
      override_on_marked: false,
    },
    400.0,
    200.0,
    1.0,
  )
  let _ = rt_flt.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  let _ = rt_flt.frame_with_host(
    [
      @engine.HostEvent::Pointer(1U, 100UL, 1U, Down, Primary, 0U, 20.0, 20.0),
      @engine.HostEvent::Pointer(1U, 200UL, 1U, Up, Primary, 0U, 20.0, 20.0),
    ],
    200UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  // Move caret to end then insert "!" -> filter rewrites to "reformatted" -> kind MUST be Replace!
  rt_flt.dispatch_msg(
    OvEdit(@engine.TextEditState::{
      ..@engine.TextEditState::new(text="Hello World"),
      anchor: 11,
      focus: 11,
    }),
  )
  let _ = rt_flt.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        300UL,
        18U,
        @engine.mod_shift,
        Down,
        false,
        false,
        1U,
        1UL,
        "!",
        [InsertText(-1, 0, "!")],
      ),
    ],
    300UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt_flt.state().ed.text, "reformatted")
  assert_eq(rt_flt.state().ops.length(), 1)
  assert_eq(rt_flt.state().ops[0].kind, @engine.EditOpKind::Replace)
  assert_eq(rt_flt.state().ops[0].removed, "Hello Worl")
  assert_eq(rt_flt.state().ops[0].inserted, "reformatte")

  // Filtered Paste MUST preserve explicit Paste intent!
  let _ = @element.ClipboardPort::set_text(clip, "!")
  rt_flt.dispatch_msg(
    OvEdit(@engine.TextEditState::{
      ..@engine.TextEditState::new(text="abc"),
      anchor: 3,
      focus: 3,
    }),
  )
  let _ = rt_flt.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        500UL,
        9U,
        @engine.mod_meta,
        Down,
        false,
        false,
        1U,
        3UL,
        "v",
        [],
      ),
    ],
    500UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt_flt.state().ed.text, "reformatted")
  assert_eq(rt_flt.state().ops.length(), 2)
  assert_eq(rt_flt.state().ops[1].kind, @engine.EditOpKind::Paste)

  // 3. P1 #6: Double-click on the right half of beta's final 'a' (x=79 in 14pt "alpha beta gamma")
  //    MUST select "beta" (glyph under pointer), while single-click at x=79 keeps nearest-caret (10)!
  let app_hit : @element.App[OverrideImeState, OverrideImeMsg] = {
    update: fn(st, msg) {
      match msg {
        OvEdit(es) => { ..st, ed: es, }
        OvOp(es, _) => { ..st, ed: es, }
      }
    },
    view: fn(st) {
      @element.div()
      .w_pt(400.0)
      .h_pt(120.0)
      .child(
        @element.text_input(
          st.ed,
          fn(es) { OvEdit(es) },
          size_pt=14.0,
          multiline=true,
        )
        .key_str("hit-ed")
        .w_pt(300.0)
        .h_pt(80.0),
      )
    },
    on_host: fn(_) { None },
  }
  let rt_hit = @element.Runtime::new(
    app_hit,
    {
      ed: @engine.TextEditState::new(text="alpha beta gamma\nsecond"),
      ops: [],
      override_on_marked: false,
    },
    400.0,
    120.0,
    1.0,
  )
  let _ = rt_hit.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  // Single-click at x=79: nearest caret boundary after 'a' is 10
  let _ = rt_hit.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        100_000_000UL,
        1U,
        Down,
        Primary,
        0U,
        79.0,
        8.0,
      ),
      @engine.HostEvent::Pointer(
        1U,
        110_000_000UL,
        1U,
        Up,
        Primary,
        0U,
        79.0,
        8.0,
      ),
    ],
    110_000_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt_hit.state().ed.focus, 10)
  assert_eq(rt_hit.state().ed.selected_text(), "")
  // Second click at x=79 within doubleClickInterval: MUST select "beta" (NOT " ")!
  let _ = rt_hit.frame_with_host(
    [
      @engine.HostEvent::Pointer(
        1U,
        200_000_000UL,
        2U,
        Down,
        Primary,
        0U,
        79.0,
        8.0,
      ),
      @engine.HostEvent::Pointer(
        1U,
        210_000_000UL,
        2U,
        Up,
        Primary,
        0U,
        79.0,
        8.0,
      ),
    ],
    210_000_000UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt_hit.state().ed.selected_text(), "beta")

  // 4. Round-2 P1 #1: Pointer Down outside marked text commits IME, dispatching on_edit_op.
  //    If the app replaces the field with "external" and clears history on ImeCommit, the
  //    subsequent caret move MUST NOT silently restore stale "Hello n"!
  let app_ptr_ov : @element.App[OverrideImeState, OverrideImeMsg] = {
    update: fn(st, msg) {
      match msg {
        OvEdit(es) => { ..st, ed: es, }
        OvOp(es, op) =>
          if st.override_on_marked && op.kind is ImeCommit {
            {
              ed: @engine.TextEditState::new(text="external"),
              ops: [],
              override_on_marked: false,
            }
          } else {
            let next_ops = st.ops.copy()
            next_ops.push(op)
            { ..st, ed: es, ops: next_ops, }
          }
      }
    },
    view: fn(st) {
      @element.div()
      .w_pt(400.0)
      .h_pt(200.0)
      .child(
        @element.text_input(
          st.ed,
          fn(es) { OvEdit(es) },
          size_pt=14.0,
          multiline=true,
          on_edit_op=fn(es, op) { OvOp(es, op) },
        )
        .key_str("ptr-ov-ed")
        .w_pt(300.0)
        .h_pt(100.0),
      )
    },
    on_host: fn(_) { None },
  }
  let rt_ptr_ov = @element.Runtime::new(
    app_ptr_ov,
    { ed: init_ed, ops: [], override_on_marked: true, },
    400.0,
    200.0,
    1.0,
  )
  let _ = rt_ptr_ov.frame_with_host([], 0UL, shaper, host, clip, fn(_) {
    @engine.SubmitResult::Accepted
  })
  // Click to focus editor, restore selection "World" (6..11), then compose "n"
  let _ = rt_ptr_ov.frame_with_host(
    [
      @engine.HostEvent::Pointer(1U, 100UL, 1U, Down, Primary, 0U, 20.0, 20.0),
      @engine.HostEvent::Pointer(1U, 200UL, 1U, Up, Primary, 0U, 20.0, 20.0),
    ],
    200UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  rt_ptr_ov.dispatch_msg(OvEdit(init_ed))
  let _ = rt_ptr_ov.frame_with_host(
    [
      @engine.HostEvent::Key(
        1U,
        300UL,
        45U,
        0U,
        Down,
        false,
        false,
        1U,
        1UL,
        "n",
        [SetMarkedText(-1, 0, 1, 0, "n", [])],
      ),
    ],
    300UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_true(rt_ptr_ov.state().ed.has_marked())
  assert_eq(rt_ptr_ov.state().ed.text, "Hello n")
  // Click at start of the same editor (x=2, y=8 -> offset 0, outside marked range 6..7):
  // commits IME -> app replaces with "external" -> caret move MUST NOT restore "Hello n"!
  let _ = rt_ptr_ov.frame_with_host(
    [
      @engine.HostEvent::Pointer(1U, 400UL, 2U, Down, Primary, 0U, 2.0, 8.0),
      @engine.HostEvent::Pointer(1U, 410UL, 2U, Up, Primary, 0U, 2.0, 8.0),
    ],
    410UL,
    shaper,
    host,
    clip,
    fn(_) { @engine.SubmitResult::Accepted },
  )
  assert_eq(rt_ptr_ov.state().ed.text, "external")
  assert_true(!rt_ptr_ov.state().ed.has_marked())
  assert_eq(rt_ptr_ov.state().ops.length(), 0)
}
