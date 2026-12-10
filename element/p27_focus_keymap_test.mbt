///|
struct P27AppState {
  clicks : Int32
  default_submits : Int32
  commands : Array[UInt32]
  dismisses : Int32
  modal_open : Bool
  query : @engine.TextEditState
  list_bucket : Int32
  active_row : Int32
  activated : Array[Int32]
  submitted : Array[String]
}

///|
enum P27AppMsg {
  P27Clicked
  P27DefaultSubmit
  P27RunCmd(UInt32)
  P27DismissModal
  P27EditQuery(@engine.TextEditState)
  P27SetBucket(Int32)
  P27SetActive(Int32)
  P27ActivateRow(Int32)
  P27SubmitQuery(String)
}

///|
fn p27_key(
  keycode : UInt32,
  mods : UInt32,
  phase~ : @engine.KeyPhase = Down,
  composing_before~ : Bool = false,
  synthetic~ : Bool = false,
  session~ : UInt32 = 0U,
  seq~ : UInt64 = 0UL,
  unmod~ : String = "",
  interps~ : Array[@engine.KeyInterp] = [],
) -> @engine.HostEvent {
  Key(
    1U, 1000UL, keycode, mods, phase, composing_before, synthetic, session, seq,
    unmod, interps,
  )
}

///|
fn make_p27_app() -> @element.App[P27AppState, P27AppMsg] {
  let cmd_k = @engine.chord_char(@engine.mod_meta, 'k')
  let cmd_s = @engine.chord_char(@engine.mod_meta, 's')
  let ctrl_a = @engine.chord_char(@engine.mod_ctrl, 'a')
  let ret_chord = @engine.chord_key(0U, 36U)
  let list_key = @element.hash_key_str("p27_combo_list")
  {
    update: fn(s, msg) {
      match msg {
        P27Clicked => { ..s, clicks: s.clicks + 1, }
        P27DefaultSubmit => { ..s, default_submits: s.default_submits + 1, }
        P27RunCmd(id) => {
          let next = s.commands.copy()
          next.push(id)
          if id == 1U {
            { ..s, commands: next, modal_open: true, }
          } else {
            { ..s, commands: next, }
          }
        }
        P27DismissModal =>
          { ..s, dismisses: s.dismisses + 1, modal_open: false, }
        P27EditQuery(es) => { ..s, query: es, }
        P27SetBucket(b) => { ..s, list_bucket: b, }
        P27SetActive(r) => { ..s, active_row: r, }
        P27ActivateRow(r) => {
          let next = s.activated.copy()
          next.push(r)
          { ..s, activated: next, }
        }
        P27SubmitQuery(txt) => {
          let next = s.submitted.copy()
          next.push(txt)
          { ..s, submitted: next, }
        }
      }
    },
    view: fn(s) {
      let btn = @element.div()
        .key_str("main_btn")
        .w_pt(100.0)
        .h_pt(32.0)
        .focusable()
        .on_click(P27Clicked)
      let roving = @element.div()
        .key_str("toolbar")
        .row()
        .w_pt(240.0)
        .h_pt(32.0)
        .focus_group(@engine.focus_group_roving_h)
        .children([
          @element.div().key_str("r1").w_pt(60.0).h_pt(28.0).focusable(),
          @element.div().key_str("r2").w_pt(60.0).h_pt(28.0).focusable(),
          @element.div().key_str("r3").w_pt(60.0).h_pt(28.0).focusable(),
        ])
      let modal_opt : @element.Element[P27AppMsg]? = if s.modal_open {
        let inp = @element.text_input(
            s.query,
            fn(es) { P27EditQuery(es) },
            size_pt=14.0,
            multiline=false,
            on_submit=fn(txt) { P27SubmitQuery(txt) },
          )
          .key_str("palette_input")
          .w_pt(240.0)
          .h_pt(32.0)
          .padding(4.0)
          .active_descendant(
            list_key,
            100,
            s.active_row,
            20.0,
            fn(r) { P27SetActive(r) },
            on_activate=fn(r) { P27ActivateRow(r) },
          )
        let vl = @element.virtual_list(
          list_key,
          100,
          20.0,
          100.0,
          s.list_bucket,
          fn(b) { P27SetBucket(b) },
          fn(row) {
            @element.div()
            .w_pt(240.0)
            .h_pt(20.0)
            .child(@element.text("row-\{row}"))
          },
          active_row=s.active_row,
        )
        let m = @element.div()
          .key_str("palette_modal")
          .col()
          .w_pt(260.0)
          .h_pt(160.0)
          .focus_scope(trap=true, restore=true, autofocus=true)
          .on_dismiss(P27DismissModal)
          .keymap([(cmd_s, 99U)], fn(id) { P27RunCmd(id) })
          .children([inp, vl])
        Some(m)
      } else {
        None
      }
      @element.div()
      .key_str("root")
      .col()
      .w_pt(400.0)
      .h_pt(300.0)
      .keymap([(cmd_k, 1U), (cmd_s, 2U), (ctrl_a, 3U), (ret_chord, 4U)], fn(
        id,
      ) {
        if id == 4U {
          P27DefaultSubmit
        } else {
          P27RunCmd(id)
        }
      })
      .children([btn, roving])
      .child_opt(modal_opt)
    },
    on_host: fn(_) { None },
  }
}

///|
fn initial_p27_state() -> P27AppState {
  {
    clicks: 0,
    default_submits: 0,
    commands: [],
    dismisses: 0,
    modal_open: false,
    query: @engine.TextEditState::new(text=""),
    list_bucket: 0,
    active_row: -1,
    activated: [],
    submitted: [],
  }
}

///|
test "p27: keymap-only root does NOT swallow pointer clicks or hover on children" {
  let rt = @element.Runtime::new(
    make_p27_app(),
    initial_p27_state(),
    400.0,
    300.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  // Hover & click main_btn at (20, 16) inside keymap-bearing root
  let _ = rt.frame_with_host(
    [
      Pointer(1U, 2000UL, 1U, Move, Primary, 0U, 20.0, 16.0),
      Pointer(1U, 2010UL, 1U, Down, Primary, 0U, 20.0, 16.0),
      Pointer(1U, 2020UL, 1U, Up, Primary, 0U, 20.0, 16.0),
    ],
    2020UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().clicks, 1)
  assert_eq(
    rt.scene().focused_id(),
    rt.scene().find_by_key(@element.hash_key_str("main_btn")),
  )
  // Clicking blank area of keymap-only root (350, 250) must NOT fire anything or crash
  let _ = rt.frame_with_host(
    [
      Pointer(1U, 3000UL, 2U, Down, Primary, 0U, 350.0, 250.0),
      Pointer(1U, 3010UL, 2U, Up, Primary, 0U, 350.0, 250.0),
    ],
    3010UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().clicks, 1)
}

///|
test "p27: L2.5 Space click vs Return L3 default button, Roving arrows & single Tab stop" {
  let rt = @element.Runtime::new(
    make_p27_app(),
    initial_p27_state(),
    400.0,
    300.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  // Tab -> main_btn
  let _ = rt.frame_with_host([p27_key(48U, 0U)], 2000UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  let main_btn = rt.scene().find_by_key(@element.hash_key_str("main_btn"))
  let r1 = rt.scene().find_by_key(@element.hash_key_str("r1"))
  let r2 = rt.scene().find_by_key(@element.hash_key_str("r2"))
  assert_eq(rt.scene().focused_id(), main_btn)

  // Space activates main_btn's click; Return bubbles to L3 default button keymap!
  let _ = rt.frame_with_host(
    [p27_key(49U, 0U, unmod=" "), p27_key(36U, 0U, unmod="\r")],
    3000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().clicks, 1)
  assert_eq(rt.state().default_submits, 1)

  // Tab -> r1 -> Right -> r2 -> Tab wraps back to main_btn -> Tab lands on remembered r2!
  let _ = rt.frame_with_host([p27_key(48U, 0U)], 4000UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  assert_eq(rt.scene().focused_id(), r1)
  let _ = rt.frame_with_host([p27_key(124U, 0U)], 5000UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  assert_eq(rt.scene().focused_id(), r2)
  let _ = rt.frame_with_host([p27_key(48U, 0U)], 6000UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  assert_eq(rt.scene().focused_id(), main_btn)
  let _ = rt.frame_with_host([p27_key(48U, 0U)], 7000UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  assert_eq(rt.scene().focused_id(), r2)
}

///|
test "p27: AutoFocus + IME sync on Cmd+K modal, composing blocks L1a/L2/L3/L4, F1 Esc/Cmd+. dismiss & Restore" {
  let rt = @element.Runtime::new(
    make_p27_app(),
    initial_p27_state(),
    400.0,
    300.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  // Focus main_btn before opening modal
  let _ = rt.frame_with_host([p27_key(48U, 0U)], 2000UL, shaper, host, clip, fn(
    _,
  ) {
    Accepted
  })
  let main_btn = rt.scene().find_by_key(@element.hash_key_str("main_btn"))
  assert_eq(rt.scene().focused_id(), main_btn)

  // Press Cmd+K -> L3 opens modal -> post-layout AutoFocus moves focus to palette_input & starts IME!
  let _ = rt.frame_with_host(
    [p27_key(40U, @engine.mod_meta, unmod="k")],
    3000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(rt.state().modal_open)
  let palette_inp = rt
    .scene()
    .find_by_key(@element.hash_key_str("palette_input"))
  assert_eq(rt.scene().focused_id(), palette_inp)
  assert_true(rt.ime_session_id() > 0U)
  let sess = rt.ime_session_id()

  // Start IME composition "ni" inside palette_input
  let _ = rt.frame_with_host(
    [
      p27_key(45U, 0U, session=sess, seq=1UL, unmod="n", interps=[
        SetMarkedText(-1, 0, 2, 0, "ni", []),
      ]),
    ],
    4000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(rt.state().query.has_marked())

  // During active composition, ALL downstream layers MUST stay silent (0 dispatches, 0 discard_ime):
  // - Cmd+K (L3), Cmd+S (L3 Trap), Esc (L3 Dismiss), Cmd+. (L3 Dismiss),
  // - Down Sel(4) (L1a), PageDown (L1a), Cmd+A (L2), Tab (L4)
  let cmds_before = rt.state().commands.length()
  let _ = rt.frame_with_host(
    [
      p27_key(
        40U,
        @engine.mod_meta,
        composing_before=true,
        session=sess,
        unmod="k",
      ),
      p27_key(
        1U,
        @engine.mod_meta,
        composing_before=true,
        session=sess,
        unmod="s",
      ),
      p27_key(53U, 0U, composing_before=true, session=sess, interps=[
        Selector(@engine.sel_cancel_operation),
      ]),
      p27_key(
        47U,
        @engine.mod_meta,
        composing_before=true,
        session=sess,
        unmod=".",
        interps=[Selector(@engine.sel_cancel_operation)],
      ),
      p27_key(125U, 0U, composing_before=true, session=sess, interps=[
        Selector(@engine.sel_move_down),
      ]),
      p27_key(121U, 0U, composing_before=true, session=sess),
      p27_key(
        0U,
        @engine.mod_meta,
        composing_before=true,
        session=sess,
        unmod="a",
      ),
      p27_key(48U, 0U, composing_before=true, session=sess, interps=[
        Selector(@engine.sel_insert_tab),
      ]),
    ],
    5000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(rt.state().modal_open)
  assert_eq(rt.state().dismisses, 0)
  assert_eq(rt.state().commands.length(), cmds_before)
  assert_eq(rt.state().active_row, -1)
  assert_eq(rt.scene().focused_id(), palette_inp)
  assert_eq(host.discard_ime_count, 0)

  // Commit composition ("ni") and select all via L2 Cmd+A (normalize_chord)
  let _ = rt.frame_with_host(
    [
      p27_key(36U, 0U, composing_before=true, session=sess, seq=2UL, interps=[
        UnmarkText,
      ]),
      p27_key(0U, @engine.mod_meta, session=sess, unmod="a"),
    ],
    6000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_false(rt.state().query.has_marked())
  assert_eq(rt.state().query.selected_text(), "ni")

  // Cocoa Ctrl+A stays in TextInput L1 (moves to line start), NOT stolen by root keymap cmd 3!
  let _ = rt.frame_with_host(
    [
      p27_key(0U, @engine.mod_ctrl, session=sess, unmod="a", interps=[
        Selector(@engine.sel_move_to_beginning_of_line),
      ]),
    ],
    6500UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().commands.length(), cmds_before)
  assert_eq(rt.state().query.focus, 0)

  // Select all again so Esc collapses selection FIRST without dismissing modal!
  let _ = rt.frame_with_host(
    [
      p27_key(0U, @engine.mod_meta, session=sess, unmod="a"),
      p27_key(53U, 0U, session=sess, interps=[
        Selector(@engine.sel_cancel_operation),
      ]),
    ],
    7000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(rt.state().modal_open)
  assert_eq(rt.state().dismisses, 0)
  assert_eq(rt.state().query.selected_text(), "")

  // Shift+Esc and Cmd+Shift+. MUST NOT dismiss even when selection is empty!
  let _ = rt.frame_with_host(
    [
      p27_key(53U, @engine.mod_shift, session=sess, interps=[
        Selector(@engine.sel_cancel_operation),
      ]),
      p27_key(
        47U,
        @engine.mod_meta | @engine.mod_shift,
        session=sess,
        unmod=".",
        interps=[Selector(@engine.sel_cancel_operation)],
      ),
    ],
    7500UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(rt.state().modal_open)
  assert_eq(rt.state().dismisses, 0)

  // Modal Trap shadows root Cmd+S (dispatches modal's 99U, never root's 2U)
  let _ = rt.frame_with_host(
    [p27_key(1U, @engine.mod_meta, session=sess, unmod="s")],
    7600UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().commands[rt.state().commands.length() - 1], 99U)

  // Plain Cmd+. (no selection) bubbles via F1 to L3 Dismiss -> closes modal & Restores main_btn!
  let _ = rt.frame_with_host(
    [
      p27_key(47U, @engine.mod_meta, session=sess, unmod=".", interps=[
        Selector(@engine.sel_cancel_operation),
      ]),
    ],
    8000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_false(rt.state().modal_open)
  assert_eq(rt.state().dismisses, 1)
  assert_eq(rt.scene().focused_id(), main_btn)
}

///|
test "p27: Combobox L1a routes Up/Down/Ctrl+N/P/PageDown/Return to AD target_key without breaking Shift+Down or on_submit" {
  let rt = @element.Runtime::new(
    make_p27_app(),
    {
      ..initial_p27_state(),
      modal_open: true,
      query: @engine.TextEditState::new(text="abc"),
    },
    400.0,
    300.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  let sess = rt.ime_session_id()
  assert_eq(rt.state().active_row, -1)

  // When active_row == -1, Return falls through L1a to L1 on_submit (not on_activate).
  let _ = rt.frame_with_host(
    [
      p27_key(36U, 0U, session=sess, interps=[
        Selector(@engine.sel_insert_newline),
      ]),
    ],
    2000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().submitted, ["abc"])
  assert_eq(rt.state().activated, [])

  // Ctrl+N (Sel 4) -> active 0; Down (Sel 4) -> active 1; PageDown (kc 121, interps=[]) -> active 6 (100pt / 20pt = 5 rows)
  let _ = rt.frame_with_host(
    [
      p27_key(45U, @engine.mod_ctrl, session=sess, unmod="n", interps=[
        Selector(@engine.sel_move_down),
      ]),
      p27_key(125U, 0U, session=sess, interps=[Selector(@engine.sel_move_down)]),
      p27_key(121U, 0U, session=sess),
    ],
    3000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().active_row, 6)
  // RevealActive scrolled target VirtualList so row 6 (y=120..140) fits inside 100pt viewport (sy=40)
  let vl_id = rt.scene().find_by_key(@element.hash_key_str("p27_combo_list"))
  assert_eq(rt.scene().scroll_offset_d(vl_id), Some((0.0, 40.0)))

  // Shift+Down (Sel 16) is NOT intercepted by L1a -> extends text selection instead!
  let _ = rt.frame_with_host(
    [
      p27_key(123U, 0U, session=sess, interps=[
        Selector(@engine.sel_move_to_beginning_of_line),
      ]),
      p27_key(125U, @engine.mod_shift, session=sess, interps=[
        Selector(@engine.sel_move_down_and_modify_selection),
      ]),
    ],
    4000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().active_row, 6)
  assert_eq(rt.state().query.selected_text(), "abc")

  // Return when active_row == 6 fires ONLY on_activate(6), NEVER on_submit!
  let _ = rt.frame_with_host(
    [
      p27_key(36U, 0U, session=sess, interps=[
        Selector(@engine.sel_insert_newline),
      ]),
    ],
    5000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().activated, [6])
  assert_eq(rt.state().submitted, ["abc"])
}

///|
test "p27: --script replay exercises Cmd+K AutoFocus -> Esc Dismiss -> Restore" {
  let script =
    #|frame 1000 accepted
    #|
    #|frame 2000 accepted
    #|key down code=48
    #|
    #|frame 3000 accepted
    #|key down code=40 mod=meta unmod="k"
    #|
    #|frame 4000 accepted
    #|key down code=53 ;; selector cancel_operation
    #|
  let rt = @element.Runtime::new(
    make_p27_app(),
    initial_p27_state(),
    400.0,
    300.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let _ = @element.replay_script(rt, script, shaper, host, clip)
  assert_false(rt.state().modal_open)
  assert_eq(rt.state().commands, [1U])
  assert_eq(rt.state().dismisses, 1)
  let main_btn = rt.scene().find_by_key(@element.hash_key_str("main_btn"))
  assert_eq(rt.scene().focused_id(), main_btn)
}

///|
test "p27: L3 never routes to unmounted modal across same-batch [Esc, Esc], [Esc, Cmd+S], or Retry" {
  // Case A: same-batch [Esc(Sel10), Esc] -> modal dismisses once (dismisses == 1)
  {
    let rt = @element.Runtime::new(
      make_p27_app(),
      initial_p27_state(),
      400.0,
      300.0,
      1.0,
    )
    let shaper = @engine.DeterministicMetricsShaper::new()
    let host = @element.RecordingHostOutbound::new()
    let clip = @element.MemoryClipboard::new()
    let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) {
      Accepted
    })
    let _ = rt.frame_with_host(
      [p27_key(48U, 0U), p27_key(40U, @engine.mod_meta, unmod="k")],
      2000UL,
      shaper,
      host,
      clip,
      fn(_) { Accepted },
    )
    assert_true(rt.state().modal_open)
    let sess = rt.ime_session_id()
    let _ = rt.frame_with_host(
      [
        p27_key(53U, 0U, session=sess, interps=[
          Selector(@engine.sel_cancel_operation),
        ]),
        p27_key(53U, 0U),
      ],
      3000UL,
      shaper,
      host,
      clip,
      fn(_) { Accepted },
    )
    assert_false(rt.state().modal_open)
    assert_eq(rt.state().dismisses, 1)
  }

  // Case B: same-batch [Esc(Sel10), Cmd+S] -> root Cmd+S (2U), NOT unmounted modal's 99U!
  {
    let rt = @element.Runtime::new(
      make_p27_app(),
      initial_p27_state(),
      400.0,
      300.0,
      1.0,
    )
    let shaper = @engine.DeterministicMetricsShaper::new()
    let host = @element.RecordingHostOutbound::new()
    let clip = @element.MemoryClipboard::new()
    let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) {
      Accepted
    })
    let _ = rt.frame_with_host(
      [p27_key(48U, 0U), p27_key(40U, @engine.mod_meta, unmod="k")],
      2000UL,
      shaper,
      host,
      clip,
      fn(_) { Accepted },
    )
    assert_true(rt.state().modal_open)
    let sess = rt.ime_session_id()
    let _ = rt.frame_with_host(
      [
        p27_key(53U, 0U, session=sess, interps=[
          Selector(@engine.sel_cancel_operation),
        ]),
        p27_key(1U, @engine.mod_meta, unmod="s"),
      ],
      3000UL,
      shaper,
      host,
      clip,
      fn(_) { Accepted },
    )
    assert_false(rt.state().modal_open)
    assert_eq(rt.state().dismisses, 1)
    assert_eq(rt.state().commands, [1U, 2U])
  }

  // Case C: Esc frame returns Retry -> next frame [Cmd+S, Esc] still sees live unmounted modal!
  let rt = @element.Runtime::new(
    make_p27_app(),
    initial_p27_state(),
    400.0,
    300.0,
    1.0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let _ = rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted })
  let _ = rt.frame_with_host(
    [p27_key(48U, 0U), p27_key(40U, @engine.mod_meta, unmod="k")],
    2000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(rt.state().modal_open)
  let sess = rt.ime_session_id()
  let res_retry = rt.frame_with_host(
    [
      p27_key(53U, 0U, session=sess, interps=[
        Selector(@engine.sel_cancel_operation),
      ]),
    ],
    3000UL,
    shaper,
    host,
    clip,
    fn(_) { Retry },
  )
  assert_eq(res_retry, Some(Retry))
  assert_false(rt.state().modal_open)
  assert_eq(rt.state().dismisses, 1)

  // Next frame after Retry: accepted_keymap is still from Frame 2, yet live checks block stale modal!
  let _ = rt.frame_with_host(
    [p27_key(1U, @engine.mod_meta, unmod="s"), p27_key(53U, 0U)],
    4000UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().dismisses, 1)
  assert_eq(rt.state().commands, [1U, 2U])
}
