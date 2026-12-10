///|
struct TextInputDemoState {
  a : @engine.TextEditState
  b : @engine.TextEditState
  submitted : Array[String]
  show_a : Bool
  disable_a : Bool
  max_len_a : Int32
}

///|
enum TextInputDemoMsg {
  EditA(@engine.TextEditState)
  EditB(@engine.TextEditState)
  SubmitA(String)
  HideA
  DisableA
  ForceOverrideA(String)
}

///|
fn make_ti_app() -> @element.App[TextInputDemoState, TextInputDemoMsg] {
  {
    update: fn(s, msg) {
      match msg {
        EditA(es) => { ..s, a: es, }
        EditB(es) => { ..s, b: es, }
        SubmitA(txt) => {
          let next = s.submitted.copy()
          next.push(txt)
          { ..s, submitted: next, }
        }
        HideA => { ..s, show_a: false, }
        DisableA => { ..s, disable_a: true, }
        ForceOverrideA(txt) => { ..s, a: @engine.TextEditState::new(text=txt), }
      }
    },
    view: fn(s) {
      let children : Array[@element.Element[TextInputDemoMsg]] = []
      if s.show_a {
        let mut inp_a = @element.text_input(
            s.a,
            fn(es) { EditA(es) },
            size_pt=14.0,
            multiline=false,
            filter=fn(_prev, proposed) {
              if s.max_len_a > 0 && proposed.text.length() > s.max_len_a {
                {
                  ..proposed,
                  text: proposed.text.unsafe_substring(start=0, end=s.max_len_a),
                  anchor: s.max_len_a,
                  focus: s.max_len_a,
                }
              } else {
                proposed
              }
            },
            on_submit=fn(txt) { SubmitA(txt) },
          )
          .key_str("input_a")
          .w_pt(120.0)
          .h_pt(32.0)
          .padding(6.0)
        if s.disable_a {
          inp_a = inp_a.disabled()
        }
        children.push(inp_a)
      }
      children.push(
        @element.text_input(
          s.b,
          fn(es) { EditB(es) },
          size_pt=14.0,
          multiline=true,
        )
        .key_str("input_b")
        .w_pt(160.0)
        .h_pt(48.0)
        .padding(4.0),
      )
      @element.div()
      .col()
      .w_pt(300.0)
      .h_pt(200.0)
      .gap(10.0)
      .padding(10.0)
      .children(children)
    },
    on_host: fn(_) { None },
  }
}

///|
test "Phase 2 P2.2 core-check gate: multi-key ordering, filter, arbitration, clipboard, focus commit, drag, and RecordingHostOutbound" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new(initial="CLIP")
  let init : TextInputDemoState = {
    a: @engine.TextEditState::new(text=""),
    b: @engine.TextEditState::new(
      text="line0\nline1\nline2\nline3\nline4\nline5",
    ),
    submitted: [],
    show_a: true,
    disable_a: false,
    max_len_a: 0,
  }
  let rt = @element.Runtime::new(make_ti_app(), init, 300.0, 200.0, 2.0)
  // Frame 0: initial layout & snapshot
  assert_eq(
    rt.frame_with_host([], 1000UL, shaper, host, clip, fn(_) { Accepted }),
    Some(Accepted),
  )

  // 1. Focus Input A by clicking inside (30, 20); verify cursor becomes IBeam and session advances to 1
  assert_eq(
    rt.frame_with_host(
      [
        Pointer(1U, 1500UL, 0U, Move, Primary, 0U, 30.0, 20.0),
        Pointer(1U, 2000UL, 1U, Down, Primary, 0U, 30.0, 20.0),
        Pointer(1U, 2100UL, 1U, Up, Primary, 0U, 30.0, 20.0),
      ],
      2200UL,
      shaper,
      host,
      clip,
      fn(_) { Accepted },
    ),
    Some(Accepted),
  )
  let sess_a = rt.ime_session_id()
  assert_eq(sess_a, 1U)
  assert_eq(host.last_cursor, @element.CursorKind::IBeam)
  assert_true(host.geometry_sync_count >= 1)

  // 2. Same-frame multi-key "a" + "b" + "c" + Return MUST NOT swallow characters and on_submit sees "abc"
  let _ = rt.frame_with_host(
    [
      Key(1U, 3000UL, 0U, 0U, Down, false, false, sess_a, 1UL, "a", [
        InsertText(-1, 0, "a"),
      ]),
      Key(1U, 3100UL, 11U, 0U, Down, false, false, sess_a, 2UL, "b", [
        InsertText(-1, 0, "b"),
      ]),
      Key(1U, 3200UL, 8U, 0U, Down, false, false, sess_a, 3UL, "c", [
        InsertText(-1, 0, "c"),
      ]),
      Key(1U, 3300UL, 36U, 0U, Down, false, false, sess_a, 0UL, "\r", [
        Selector(@engine.sel_insert_newline),
      ]),
    ],
    3400UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().a.text, "abc")
  assert_eq(rt.state().submitted, ["abc"])
  assert_eq(rt.ime_confirmed_seq(), 3UL)

  // Duplicate seq (<= 3) MUST be ignored
  let _ = rt.frame_with_host(
    [
      Key(1U, 3500UL, 0U, 0U, Down, false, false, sess_a, 3UL, "z", [
        InsertText(-1, 0, "z"),
      ]),
    ],
    3600UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().a.text, "abc")

  // 3. Cmd+A, Cmd+C, Cmd+V via MemoryClipboard
  let _ = rt.frame_with_host(
    [
      Key(
        1U,
        4000UL,
        0U,
        @engine.mod_meta,
        Down,
        false,
        false,
        sess_a,
        0UL,
        "a",
        [],
      ),
      Key(
        1U,
        4100UL,
        8U,
        @engine.mod_meta,
        Down,
        false,
        false,
        sess_a,
        0UL,
        "c",
        [],
      ),
    ],
    4200UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(clip.text, "abc")
  clip.text = "hello world very long single line text"
  let _ = rt.frame_with_host(
    [
      Key(
        1U,
        4300UL,
        9U,
        @engine.mod_meta,
        Down,
        false,
        false,
        sess_a,
        0UL,
        "v",
        [],
      ),
    ],
    4400UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().a.text, "hello world very long single line text")
  // Auto-reveal scrolled Input A horizontally so end-of-line caret stays visible!
  let inp_a_id = rt.scene().focused_id()
  let (sx_a, _) = rt.scene().scroll_offset(inp_a_id).unwrap()
  assert_true(sx_a > 0.0)

  // 4. Composition active: Escape/Return do NOT leak, Tab does NOT move focus, focus leave commits (macOS convention)
  let _ = rt.frame_with_host(
    [
      Key(1U, 5000UL, 45U, 0U, Down, false, false, sess_a, 4UL, "n", [
        SetMarkedText(-1, 0, 0, 5, "nihao", [
          { start: 0U, len: 5U, style: @engine.clause_style_selected, },
        ]),
      ]),
      // Escape and Tab during composition MUST be blocked
      Key(1U, 5100UL, 53U, 0U, Down, true, false, sess_a, 0UL, "\u{1B}", []),
      Key(1U, 5200UL, 48U, 0U, Down, true, false, sess_a, 0UL, "\t", []),
    ],
    5300UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(rt.state().a.has_marked())
  assert_eq(rt.ime_session_id(), sess_a)

  // Click Input B (at y = 65): commits Input A's marked text ("nihao") in place & advances session to 2!
  // Also send a stale session-1 Key in the same batch: MUST NOT route to Input B!
  let _ = rt.frame_with_host(
    [
      Pointer(1U, 6000UL, 2U, Down, Primary, 0U, 40.0, 65.0),
      Pointer(1U, 6100UL, 2U, Up, Primary, 0U, 40.0, 65.0),
      Key(1U, 6200UL, 0xFFFFFFFFU, 0U, Down, false, true, sess_a, 5UL, "", [
        InsertText(-1, 0, "STALE_SHOULD_DROP"),
      ]),
    ],
    6300UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(!rt.state().a.has_marked())
  assert_true(rt.state().a.text.has_suffix("nihao"))
  let sess_b = rt.ime_session_id()
  assert_eq(sess_b, 2U)
  assert_true(!rt.state().b.text.contains("STALE_SHOULD_DROP"))

  // 5. RecordingHostOutbound Gate: composition active in scrollable Input B -> Scroll + Retry -> Accepted:
  //    discard_ime MUST remain 0, model channel runs on Retry, geometry channel ONLY runs on Accepted
  //    with updated caret_y_pt and scroll is NOT snapped back!
  let _ = rt.frame_with_host(
    [
      Key(1U, 7000UL, 45U, 0U, Down, false, false, sess_b, 1UL, "z", [
        SetMarkedText(-1, 0, 0, 4, "测试中!", [
          { start: 0U, len: 4U, style: @engine.clause_style_selected, },
        ]),
      ]),
    ],
    7100UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_true(rt.state().b.has_marked())
  let (_, _, caret_before_scroll, _) = host.last_geom.unwrap()
  let discard_before = host.discard_ime_count
  let geom_before_retry = host.geometry_sync_count
  // Trackpad scroll Input B down by 20pt while GPU returns Retry
  let _ = rt.frame_with_host(
    [Scroll(1U, 7500UL, Changed, None, true, 0U, 40.0, 65.0, 0.0, 20.0)],
    7600UL,
    shaper,
    host,
    clip,
    fn(_) { Retry },
  )
  assert_eq(host.discard_ime_count, discard_before)
  assert_eq(host.geometry_sync_count, geom_before_retry) // Geometry MUST NOT publish on Retry!

  // Next frame Accepted: geometry publishes with shifted caret_y_pt and discard_ime STILL 0!
  assert_eq(
    rt.frame_with_host([], 7700UL, shaper, host, clip, fn(_) { Accepted }),
    Some(Accepted),
  )
  assert_eq(host.discard_ime_count, discard_before)
  assert_eq(host.geometry_sync_count, geom_before_retry + 1)
  let (g_sess, _, caret_after_scroll, g_inv) = host.last_geom.unwrap()
  assert_eq(g_sess, sess_b)
  assert_true(g_inv)
  assert_true(caret_after_scroll.y < caret_before_scroll.y - 10.0)
  // User scroll was NOT reverted by auto_reveal
  let (_, sy_b) = rt.scene().scroll_offset(rt.scene().focused_id()).unwrap()
  assert_true(sy_b >= 19.0)

  // 6. Pointer drag selection on Input B (even dragging outside the right edge clamps cleanly)
  let _ = rt.frame_with_host(
    [
      Key(1U, 8000UL, 0xFFFFFFFFU, 0U, Down, true, true, sess_b, 2UL, "", [
        UnmarkText,
      ]),
    ],
    8100UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  let _ = rt.frame_with_host(
    [
      Pointer(1U, 8500UL, 3U, Down, Primary, 0U, 15.0, 60.0),
      Pointer(1U, 8600UL, 3U, Move, Primary, 0U, 260.0, 60.0),
      Pointer(1U, 8700UL, 3U, Up, Primary, 0U, 260.0, 60.0),
    ],
    8800UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  let (ds, de) = rt.state().b.selection_range()
  assert_true(de > ds)

  // 7. Tab passthrough when NOT composing (Selector(InsertTab) -> moves focus from B back to A)
  let _ = rt.frame_with_host(
    [
      Key(1U, 9000UL, 48U, 0U, Down, false, false, sess_b, 0UL, "\t", [
        Selector(@engine.sel_insert_tab),
      ]),
    ],
    9100UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  let sess_a2 = rt.ime_session_id()
  assert_eq(sess_a2, 3U)

  // 8. External ForceOverrideA while composing MUST call discard_ime + bump session!
  let _ = rt.frame_with_host(
    [
      Key(1U, 9300UL, 45U, 0U, Down, false, false, sess_a2, 1UL, "x", [
        SetMarkedText(-1, 0, 0, 1, "x", []),
      ]),
    ],
    9350UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  let d_override_before = host.discard_ime_count
  rt.dispatch_msg(ForceOverrideA("reset"))
  let _ = rt.frame_with_host([], 9400UL, shaper, host, clip, fn(_) { Accepted })
  assert_eq(rt.state().a.text, "reset")
  // Cross-frame external override while composing MUST invoke discard_ime AND bump session!
  assert_eq(host.discard_ime_count, d_override_before + 1)
  let sess_after_override = rt.ime_session_id()
  assert_eq(sess_after_override, 4U)

  // External ForceOverrideA("RESET") followed immediately by Key(InsertText("x")) MUST NOT lose "RESET"!
  rt.dispatch_msg(ForceOverrideA("RESET"))
  let _ = rt.frame_with_host(
    [
      Key(
        1U,
        9450UL,
        7U,
        0U,
        Down,
        false,
        false,
        sess_after_override,
        1UL,
        "x",
        [InsertText(-1, 0, "x")],
      ),
    ],
    9460UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().a.text, "RESETx")

  // Single-line IME commit + Selector(InsertNewline) in the SAME Key MUST NOT fire on_submit!
  let sub_count_before = rt.state().submitted.length()
  let _ = rt.frame_with_host(
    [
      Key(
        1U,
        9470UL,
        45U,
        0U,
        Down,
        false,
        false,
        sess_after_override,
        2UL,
        "n",
        [SetMarkedText(-1, 0, 0, 2, "ni", [])],
      ),
    ],
    9475UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  let _ = rt.frame_with_host(
    [
      Key(
        1U,
        9480UL,
        36U,
        0U,
        Down,
        true,
        false,
        sess_after_override,
        3UL,
        "\r",
        [InsertText(-1, 0, "你"), Selector(@engine.sel_insert_newline)],
      ),
    ],
    9485UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().a.text, "RESETx你")
  assert_eq(rt.state().submitted.length(), sub_count_before)

  // Cmd+X when ClipboardPort::set_text returns false (NoopClipboard) MUST NOT delete selected text!
  let noop_clip = @element.NoopClipboard::new()
  let _ = rt.frame_with_host(
    [
      Key(
        1U,
        9490UL,
        0U,
        @engine.mod_meta,
        Down,
        false,
        false,
        sess_after_override,
        0UL,
        "a",
        [],
      ),
      Key(
        1U,
        9492UL,
        7U,
        @engine.mod_meta,
        Down,
        false,
        false,
        sess_after_override,
        0UL,
        "x",
        [],
      ),
    ],
    9495UL,
    shaper,
    host,
    noop_clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().a.text, "RESETx你")

  // Re-enter composition and unmount Input A -> discard_ime called!
  let _ = rt.frame_with_host(
    [
      Key(
        1U,
        9500UL,
        45U,
        0U,
        Down,
        false,
        false,
        sess_after_override,
        4UL,
        "y",
        [SetMarkedText(-1, 0, 0, 1, "y", [])],
      ),
    ],
    9600UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  let d_unmount_before = host.discard_ime_count
  rt.dispatch_msg(HideA)
  let _ = rt.frame_with_host([], 9700UL, shaper, host, clip, fn(_) { Accepted })
  assert_eq(host.discard_ime_count, d_unmount_before + 1)
  assert_eq(rt.ime_session_id(), 5U)

  // DisableA also cleanly deactivates when tested on a fresh Runtime
  let rt2 = @element.Runtime::new(make_ti_app(), init, 300.0, 200.0, 2.0)
  let host2 = @element.RecordingHostOutbound::new()
  let _ = rt2.frame_with_host([], 100UL, shaper, host2, clip, fn(_) { Accepted })
  let _ = rt2.frame_with_host(
    [Pointer(1U, 200UL, 1U, Down, Primary, 0U, 30.0, 20.0)],
    250UL,
    shaper,
    host2,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt2.ime_session_id(), 1U)
  rt2.dispatch_msg(DisableA)
  let _ = rt2.frame_with_host([], 300UL, shaper, host2, clip, fn(_) { Accepted })
  assert_eq(rt2.ime_session_id(), 2U)
  assert_eq(host2.last_cursor, @element.CursorKind::Arrow)
  assert_true(
    host2.calls[host2.calls.length() - 2]
    is SyncImeModel(false, 2U, 0UL, "", 0, 0, -1, 0),
  )

  // 9. WindowFocusChanged(false) deactivates IME cleanly
  let _ = rt.frame_with_host(
    [Pointer(1U, 10000UL, 4U, Down, Primary, 0U, 40.0, 20.0)],
    10100UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  let sess_before_blur = rt.ime_session_id()
  assert_eq(sess_before_blur, 6U)
  let _ = rt.frame_with_host(
    [Signal(1U, 10200UL, WindowFocusChanged(false))],
    10300UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.ime_session_id(), 7U)
  assert_true(
    host.calls[host.calls.length() - 1]
    is SyncImeModel(false, 7U, 0UL, "", 0, 0, -1, 0),
  )
}

///|
test "Phase 2 P2.2 regression: same-batch non-composing on_host override and on_submit rewrite refresh work_map" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let base_app = make_ti_app()
  let app : @element.App[TextInputDemoState, TextInputDemoMsg] = {
    update: fn(s, msg) {
      match msg {
        SubmitA(txt) => {
          let next = s.submitted.copy()
          next.push(txt)
          // Rewrite input value on submit (e.g. chat/search box reset or prefix)
          {
            ..s,
            submitted: next,
            a: @engine.TextEditState::new(text="CLEARED:"),
          }
        }
        _ => (base_app.update)(s, msg)
      }
    },
    view: base_app.view,
    on_host: fn(sig) {
      if sig is AppearanceChanged(true) {
        Some(ForceOverrideA("RESET"))
      } else {
        None
      }
    },
  }
  let init : TextInputDemoState = {
    a: @engine.TextEditState::new(text=""),
    b: @engine.TextEditState::new(text=""),
    submitted: [],
    show_a: true,
    disable_a: false,
    max_len_a: 0,
  }
  let rt = @element.Runtime::new(app, init, 300.0, 200.0, 2.0)
  let _ = rt.frame_with_host([], 100UL, shaper, host, clip, fn(_) { Accepted })
  // Focus Input A (session 1)
  let _ = rt.frame_with_host(
    [
      Pointer(1U, 200UL, 1U, Down, Primary, 0U, 30.0, 20.0),
      Pointer(1U, 250UL, 1U, Up, Primary, 0U, 30.0, 20.0),
    ],
    300UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  let sess = rt.ime_session_id()
  assert_eq(sess, 1U)

  // Case 1: non-composing InsertText("a") -> Signal(AppearanceChanged(true)) -> InsertText("b")
  // MUST produce "RESETb", NOT "ab" (work_map cleared unconditionally on reconcile).
  let _ = rt.frame_with_host(
    [
      Key(1U, 400UL, 0U, 0U, Down, false, false, sess, 1UL, "a", [
        InsertText(-1, 0, "a"),
      ]),
      Signal(1U, 410UL, AppearanceChanged(true)),
      Key(1U, 420UL, 11U, 0U, Down, false, false, sess, 2UL, "b", [
        InsertText(-1, 0, "b"),
      ]),
    ],
    450UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().a.text, "RESETb")
  assert_eq(rt.state().a.focus, 6)

  // Case 2a: same-batch separate Key events InsertText("!") -> Return (on_submit rewrites to "CLEARED:") -> InsertText("y")
  // MUST submit "RESETb!" and then append "y" to "CLEARED:" -> "CLEARED:y".
  let _ = rt.frame_with_host(
    [
      Key(1U, 500UL, 18U, 0U, Down, false, false, sess, 3UL, "!", [
        InsertText(-1, 0, "!"),
      ]),
      Key(1U, 510UL, 36U, 0U, Down, false, false, sess, 4UL, "\r", [
        Selector(@engine.sel_insert_newline),
      ]),
      Key(1U, 520UL, 16U, 0U, Down, false, false, sess, 5UL, "y", [
        InsertText(-1, 0, "y"),
      ]),
    ],
    550UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().submitted, ["RESETb!"])
  assert_eq(rt.state().a.text, "CLEARED:y")
  assert_eq(rt.state().a.focus, 9)

  // Case 2b: within a single Key's interps [Selector(sel_insert_newline), InsertText("z")],
  // on_submit also reconciles before the trailing InsertText runs.
  let _ = rt.frame_with_host(
    [
      Key(1U, 600UL, 36U, 0U, Down, false, false, sess, 6UL, "\r", [
        Selector(@engine.sel_insert_newline),
        InsertText(-1, 0, "z"),
      ]),
    ],
    650UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().submitted, ["RESETb!", "CLEARED:y"])
  assert_eq(rt.state().a.text, "CLEARED:z")
  assert_eq(rt.state().a.focus, 9)

  // Case 3: Stale-session empty-interps Tab key MUST be consumed and NOT move focus away from Input A
  let focus_before_stale = rt.scene().focused_id()
  let _ = rt.frame_with_host(
    [Key(1U, 700UL, 48U, 0U, Down, false, false, 99U, 0UL, "\t", [])],
    750UL,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  assert_eq(rt.scene().focused_id(), focus_before_stale)
  assert_eq(rt.ime_session_id(), sess)
}
