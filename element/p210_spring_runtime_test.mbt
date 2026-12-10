///|
fn p210_ptr(
  seq : UInt32,
  phase : @engine.PointerPhase,
  x : Float,
  y : Float,
  t_ns~ : UInt64 = 0UL,
) -> @engine.HostEvent {
  Pointer(1U, t_ns, seq, phase, Primary, 0U, x, y)
}

///|
fn[State, Msg] p210_step_to_settle(
  rt : @element.Runtime[State, Msg],
  shaper : CountingShaper,
  start_ns : UInt64,
  step_ns~ : UInt64 = 8_000_000UL,
  max_frames~ : Int32 = 400,
) -> (Int32, UInt64) raise @engine.PacketError {
  let mut t = start_ns
  let mut frames = 0
  while rt.needs_tick() && frames < max_frames {
    t = t + step_ns
    let _ = rt.frame([], t, shaper, fn(_) { Accepted })
    frames = frames + 1
  }
  (frames, t)
}

///|
fn[State, Msg] p210_last_quads(
  rt : @element.Runtime[State, Msg],
) -> Array[@engine.NbQuad] raise @engine.PacketDecodeError {
  match rt.last_accepted_packet() {
    Some(pkt) => @engine.decode_packet(pkt).quads
    None => []
  }
}

///|
struct P210BasicState {
  tx : Float
  scale : Float
  opacity : Float
  use_bouncy : Bool
  box_w : Float
  text_color : @nb.Color
}

///|
enum P210BasicMsg {
  SetTx(Float)
  SetScale(Float)
  SetOpacity(Float)
  SetBouncy(Bool)
  SetBoxW(Float)
  SetTextColor(@nb.Color)
}

///|
test "p210_120hz_progression_retarget_occlude_and_static_transform" {
  let app : @element.App[P210BasicState, P210BasicMsg] = {
    update: fn(s, msg) {
      match msg {
        SetTx(v) => { ..s, tx: v, }
        SetScale(v) => { ..s, scale: v, }
        SetOpacity(v) => { ..s, opacity: v, }
        SetBouncy(b) => { ..s, use_bouncy: b, }
        SetBoxW(w) => { ..s, box_w: w, }
        SetTextColor(c) => { ..s, text_color: c, }
      }
    },
    view: fn(s) {
      let cfg = if s.use_bouncy {
        @engine.SpringConfig::bouncy()
      } else {
        @engine.SpringConfig::snappy()
      }
      @element.div()
      .col()
      .w_pt(300.0)
      .h_pt(200.0)
      .children([
        @element.div()
        .key_str("anim_card")
        .w_pt(s.box_w)
        .h_pt(40.0)
        .bg(@nb.Color::rgb(59, 130, 246))
        .opacity(s.opacity)
        .translate(s.tx, 0.0)
        .scale_uniform(s.scale)
        .spring(TranslateX, config=cfg)
        .spring(ScaleX, config=cfg)
        .spring(ScaleY, config=cfg)
        .spring(Opacity, config=cfg)
        .children([
          @element.text("hello", color=s.text_color)
          .key_str("anim_txt")
          .spring(TextColor, config=@engine.SpringConfig::snappy()),
        ]),
        // Static non-spring transform sibling
        @element.div()
        .key_str("static_xform")
        .w_pt(40.0)
        .h_pt(20.0)
        .bg(@nb.Color::rgb(16, 185, 129))
        .translate(12.0, 0.0)
        .on_click(SetTx(0.0)),
      ])
    },
    on_host: fn(_) { None },
  }
  let init : P210BasicState = {
    tx: 0.0,
    scale: 1.0,
    opacity: 1.0,
    use_bouncy: false,
    box_w: 80.0,
    text_color: @nb.Color::rgb(255, 255, 255),
  }
  let rt = @element.Runtime::new(app, init, 300.0, 200.0, 1.0)
  let shaper = CountingShaper::new()
  let mut t : UInt64 = 1_000_000_000UL

  // Frame 1: initial settle (0 active springs, static translate(12,0) active!)
  assert_true(rt.frame([], t, shaper, fn(_) { Accepted }) is Some(Accepted))
  assert_eq(rt.scene().active_spring_count(), 0)
  assert_true(!rt.needs_tick())

  // Verify static .translate(12, 0) moved second quad to x = 12.0
  let static_id = rt.scene().find_by_key(@element.hash_key_str("static_xform"))
  let static_pr = rt.scene().presented_rect(static_id).unwrap()
  assert_true((static_pr.x - 12.0).abs() < 0.01)

  // Trigger A(0) -> B(100) translate spring
  rt.dispatch_msg(SetTx(100.0))
  t = t + 8_000_000UL
  assert_true(rt.frame([], t, shaper, fn(_) { Accepted }) is Some(Accepted))
  assert_true(rt.scene().has_active_springs())
  assert_true(rt.needs_tick())

  // Next frame with zero events MUST STILL submit (no dirty==0 livelock!)
  t = t + 8_000_000UL
  assert_true(rt.frame([], t, shaper, fn(_) { Accepted }) is Some(Accepted))
  let anim_id = rt.scene().find_by_key(@element.hash_key_str("anim_card"))
  let pr_mid1 = rt.scene().presented_rect(anim_id).unwrap()
  assert_true(pr_mid1.x > 0.5 && pr_mid1.x < 99.0)

  // Mid-flight C1 retarget + SpringConfig change (snappy -> bouncy) at t + 8ms: position continuity!
  t = t + 8_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  let pr_before_retarget = rt.scene().presented_rect(anim_id).unwrap()
  rt.dispatch_msg(SetBouncy(true))
  rt.dispatch_msg(SetTx(0.0))
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  let pr_after_retarget = rt.scene().presented_rect(anim_id).unwrap()
  assert_true((pr_after_retarget.x - pr_before_retarget.x).abs() < 1.0e-3)

  // Run to full convergence -> needs_tick() == false
  let (frames, t_done) = p210_step_to_settle(rt, shaper, t)
  assert_true(frames > 5 && frames < 350)
  assert_true(!rt.needs_tick())
  assert_eq(rt.scene().active_spring_count(), 0)
  let pr_settled = rt.scene().presented_rect(anim_id).unwrap()
  assert_true(pr_settled.x.abs() < 0.01)

  // A(0) -> B(60) snap -> Retry -> WindowOccluded -> retarget B(60) -> C(120) while occluded -> WindowExposed -> Accepted
  t = t_done + 8_000_000UL
  rt.dispatch_msg(SetBouncy(false))
  rt.dispatch_msg(SetTx(60.0))
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  // Jump 5s ahead so A->B reaches TerminalAwaitingAccept, but submit returns Retry!
  t = t + 5_000_000_000UL
  assert_true(rt.frame([], t, shaper, fn(_) { Retry }) is Some(Retry))
  assert_true(rt.scene().has_active_springs())
  // WindowOccluded -> needs_tick() MUST be false!
  t = t + 8_000_000UL
  assert_true(
    rt.frame([Signal(1U, t, WindowOccluded)], t, shaper, fn(_) { Accepted })
    is None,
  )
  assert_true(!rt.needs_tick())
  // Retarget B(60) -> C(120) while occluded
  rt.dispatch_msg(SetTx(120.0))
  t = t + 16_000_000UL
  assert_true(rt.frame([], t, shaper, fn(_) { Accepted }) is None)
  // WindowExposed -> first Accepted frame MUST NOT retire C prematurely!
  t = t + 8_000_000UL
  assert_true(
    rt.frame([Signal(1U, t, WindowExposed)], t, shaper, fn(_) { Accepted })
    is Some(Accepted),
  )
  assert_true(rt.scene().has_active_springs())
  let pr_c_mid = rt.scene().presented_rect(anim_id).unwrap()
  assert_true(pr_c_mid.x > 60.0 && pr_c_mid.x < 120.0)
  let (_, t_c_done) = p210_step_to_settle(rt, shaper, t)
  assert_true(!rt.needs_tick())
  let pr_c_end = rt.scene().presented_rect(anim_id).unwrap()
  assert_true((pr_c_end.x - 120.0).abs() < 0.01)

  // Same-generation relayout + Retry must NOT pollute presented_rect!
  rt.dispatch_msg(SetBoxW(150.0))
  t = t_c_done + 8_000_000UL
  assert_true(rt.frame([], t, shaper, fn(_) { Retry }) is Some(Retry))
  let pr_after_retry = rt.scene().presented_rect(anim_id).unwrap()
  assert_true((pr_after_retry.w - 80.0).abs() < 0.01)
  t = t + 8_000_000UL
  assert_true(rt.frame([], t, shaper, fn(_) { Accepted }) is Some(Accepted))
  assert_true(
    (rt.scene().presented_rect(anim_id).unwrap().w - 150.0).abs() < 0.01,
  )

  // Hierarchical Opacity spring fades container AND child text alpha
  rt.dispatch_msg(SetOpacity(0.2))
  t = t + 8_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  let (_, t_op) = p210_step_to_settle(rt, shaper, t)
  let quads_op = p210_last_quads(rt)
  assert_true(quads_op.length() >= 1)
  assert_true(quads_op[0].fill.a() >= 45 && quads_op[0].fill.a() <= 58)

  // TextColor spring starts from text_styles.color (white -> red)
  rt.dispatch_msg(SetOpacity(1.0))
  rt.dispatch_msg(SetTextColor(@nb.Color::rgb(255, 0, 0)))
  t = t_op + 8_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  assert_true(rt.scene().has_active_springs())
  let (_, _) = p210_step_to_settle(rt, shaper, t)
  assert_true(!rt.needs_tick())

  // Bouncy scale 10 -> 1 negative undershoot projects to >= 0.001 (never inverted rect)
  rt.dispatch_msg(SetBouncy(true))
  rt.dispatch_msg(SetScale(10.0))
  t = t_op + 2_000_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  let (_, t_s10) = p210_step_to_settle(rt, shaper, t)
  rt.dispatch_msg(SetScale(1.0))
  let mut ts = t_s10
  for step = 0; step < 30; step = step + 1 {
    ts = ts + 8_000_000UL
    let _ = rt.frame([], ts, shaper, fn(_) { Accepted })
    for q in p210_last_quads(rt) {
      assert_true(q.w >= 0.0 && q.h >= 0.0)
    }
  }
}

///|
test "p210_hover_latch_no_oscillation_and_transform_only_div" {
  let app : @element.App[Int32, Int32] = {
    update: fn(s, m) { s + m },
    view: fn(_) {
      @element.div()
      .col()
      .w_pt(400.0)
      .h_pt(300.0)
      .children([
        // 1. Plain non-action div with ONLY .state_transform(Hover, ...)
        @element.div()
        .key_str("xform_only")
        .w_pt(80.0)
        .h_pt(40.0)
        .bg(@nb.Color::rgb(100, 100, 100))
        .state_transform(
          @engine.StateMask::hover(),
          @element.transform_patch().translate(0.0, -4.0),
        )
        .spring(TranslateY, config=@engine.SpringConfig::snappy()),
        // 2. Extreme teleport button: unhovered +100 -> hovered 0
        @element.div()
        .key_str("jump_btn")
        .w_pt(20.0)
        .h_pt(40.0)
        .bg(@nb.Color::rgb(200, 50, 50))
        .translate(100.0, 0.0)
        .state_transform(
          @engine.StateMask::hover(),
          @element.transform_patch().translate(0.0, 0.0),
        )
        .spring(TranslateX, config=@engine.SpringConfig::snappy())
        .on_click(1),
        // 3. paint=None + hover_bg with Bg spring
        @element.div()
        .key_str("ghost_btn")
        .w_pt(80.0)
        .h_pt(40.0)
        .hover_bg(@nb.Color::rgb(80, 160, 240))
        .spring(Bg, config=@engine.SpringConfig::snappy())
        .on_click(1),
      ])
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(app, 0, 400.0, 300.0, 1.0)
  let shaper = CountingShaper::new()
  let mut t = 1_000_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })

  // (a)+(b) Hover bottom edge (y=38) of transform-only div -> translates to y=-4; stationary & micro-moving pointer settles!
  t = t + 8_000_000UL
  let _ = rt.frame([p210_ptr(1U, Move, 40.0, 38.0, t_ns=t)], t, shaper, fn(_) {
    Accepted
  })
  let xform_id = rt.scene().find_by_key(@element.hash_key_str("xform_only"))
  assert_eq(rt.scene().hovered_id(), xform_id)
  assert_true(rt.scene().has_active_springs())
  t = t + 16_000_000UL
  let _ = rt.frame([p210_ptr(1U, Move, 41.0, 38.0, t_ns=t)], t, shaper, fn(_) {
    Accepted
  })
  assert_eq(rt.scene().hovered_id(), xform_id)
  let (f1, t1) = p210_step_to_settle(rt, shaper, t)
  assert_true(f1 < 350 && !rt.needs_tick())
  assert_eq(rt.scene().hovered_id(), xform_id)
  assert_true(
    (rt.scene().presented_rect(xform_id).unwrap().y - -4.0).abs() < 0.01,
  )

  // (c) Hover extreme jump_btn at unhovered presented position (x=115, y=60) -> moves to [0,20)! Zero oscillation!
  t = t1 + 8_000_000UL
  let _ = rt.frame([p210_ptr(1U, Move, 115.0, 60.0, t_ns=t)], t, shaper, fn(_) {
    Accepted
  })
  let jump_id = rt.scene().find_by_key(@element.hash_key_str("jump_btn"))
  assert_eq(rt.scene().hovered_id(), jump_id)
  let (f2, t2) = p210_step_to_settle(rt, shaper, t)
  assert_true(f2 < 350 && !rt.needs_tick())
  assert_eq(rt.scene().hovered_id(), jump_id)
  assert_true(rt.scene().presented_rect(jump_id).unwrap().x.abs() < 0.01)

  // (d) Hover ghost_btn then unhover -> Bg fades smoothly (has_quad retained mid-fade, omitted after settle!)
  t = t2 + 8_000_000UL
  let _ = rt.frame([p210_ptr(1U, Move, 40.0, 100.0, t_ns=t)], t, shaper, fn(_) {
    Accepted
  })
  let (_, t3) = p210_step_to_settle(rt, shaper, t)
  t = t3 + 8_000_000UL
  let _ = rt.frame([p210_ptr(1U, Move, 350.0, 250.0, t_ns=t)], t, shaper, fn(
    _,
  ) {
    Accepted
  })
  assert_true(rt.scene().has_active_springs())
  t = t + 16_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  assert_eq(p210_last_quads(rt).length(), 3)
  let (_, _) = p210_step_to_settle(rt, shaper, t)
  assert_true(!rt.needs_tick())
  assert_eq(p210_last_quads(rt).length(), 2)
}

///|
struct P210ExitState {
  phase_a : @element.OverlayPhase?
  phase_b : @element.OverlayPhase?
  a_has_cb : Bool
  a_reopens_b : Bool
  a_with_spring : Bool
  b_with_spring : Bool
  done_log : Array[String]
  outside_dismissed : Int32
  main_cmds : Int32
}

///|
enum P210ExitMsg {
  ExitDoneA
  ExitDoneB
  DismissA
  MainCmd
  SetPhases(@element.OverlayPhase?, @element.OverlayPhase?)
  SetAHasCb(Bool)
  SetAReopensB(Bool)
  SetSprings(Bool, Bool)
}

///|
test "p210_exiting_lifecycle_exact_once_reopen_no_starve_and_zero_leak" {
  let app : @element.App[P210ExitState, P210ExitMsg] = {
    update: fn(s, msg) {
      match msg {
        ExitDoneA => {
          let log = s.done_log.copy()
          log.push("A")
          let next_b = if s.a_reopens_b {
            Some(@element.OverlayPhase::Open)
          } else {
            s.phase_b
          }
          { ..s, phase_a: None, phase_b: next_b, done_log: log, }
        }
        ExitDoneB => {
          let log = s.done_log.copy()
          log.push("B")
          { ..s, phase_b: None, done_log: log, }
        }
        DismissA => { ..s, outside_dismissed: s.outside_dismissed + 1, }
        MainCmd => { ..s, main_cmds: s.main_cmds + 1, }
        SetPhases(pa, pb) => { ..s, phase_a: pa, phase_b: pb, }
        SetAHasCb(b) => { ..s, a_has_cb: b, }
        SetAReopensB(b) => { ..s, a_reopens_b: b, }
        SetSprings(sa, sb) => { ..s, a_with_spring: sa, b_with_spring: sb, }
      }
    },
    view: fn(s) {
      let main_root = @element.div()
        .key_str("main")
        .w_pt(400.0)
        .h_pt(300.0)
        .keymap([(0x0DU, 1U)], fn(_) { MainCmd })
      let layers : Array[@element.OverlayEntry[P210ExitMsg]] = []
      match s.phase_a {
        Some(pa) => {
          let mut body = @element.div()
            .key_str("layer_a_body")
            .w_pt(20.0)
            .h_pt(20.0)
            .bg(@nb.Color::rgb(30, 41, 59))
            .opacity(if pa is Exiting { 0.0 } else { 1.0 })
            .children([
              @element.div()
              .key_str("layer_a_child")
              .w_pt(20.0)
              .h_pt(20.0)
              .bg(@nb.Color::rgb(59, 130, 246))
              .translate(100.0, 0.0),
            ])
          if s.a_with_spring {
            body = body.spring(Opacity, config=@engine.SpringConfig::snappy())
          }
          let entry = if s.a_has_cb {
            @element.overlay_entry(
              @element.hash_key_str("ov_a"),
              body,
              phase=pa,
              modal=false,
              dismiss_on_outside=true,
              on_dismiss=fn(_) { DismissA },
              on_exit_done=ExitDoneA,
            )
          } else {
            @element.overlay_entry(
              @element.hash_key_str("ov_a"),
              body,
              phase=pa,
              modal=false,
              dismiss_on_outside=true,
              on_dismiss=fn(_) { DismissA },
            )
          }
          layers.push(entry)
        }
        None => ()
      }
      match s.phase_b {
        Some(pb) => {
          let mut body_b = @element.div()
            .key_str("layer_b_body")
            .w_pt(40.0)
            .h_pt(40.0)
            .bg(@nb.Color::rgb(15, 23, 42))
            .opacity(if pb is Exiting { 0.0 } else { 1.0 })
          if s.b_with_spring {
            body_b = body_b.spring(
              Opacity,
              config=@engine.SpringConfig::snappy(),
            )
          }
          layers.push(
            @element.overlay_entry(
              @element.hash_key_str("ov_b"),
              body_b,
              phase=pb,
              modal=false,
              on_exit_done=ExitDoneB,
            ),
          )
        }
        None => ()
      }
      @element.layer_stack(main_root, layers)
    },
    on_host: fn(_) { None },
  }
  let init : P210ExitState = {
    phase_a: Some(Open),
    phase_b: None,
    a_has_cb: true,
    a_reopens_b: false,
    a_with_spring: true,
    b_with_spring: true,
    done_log: [],
    outside_dismissed: 0,
    main_cmds: 0,
  }
  let rt = @element.Runtime::new(app, init, 400.0, 300.0, 1.0)
  let shaper = CountingShaper::new()
  let mut t = 1_000_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })

  // 1. Exact clipped-region union OutsideClick: gap between wrapper and +100pt child MUST dismiss,
  // while clicking directly inside the translated child MUST NOT dismiss!
  let body_pr = rt
    .scene()
    .presented_rect(
      rt.scene().find_by_key(@element.hash_key_str("layer_a_body")),
    )
    .unwrap()
  let child_pr = rt
    .scene()
    .presented_rect(
      rt.scene().find_by_key(@element.hash_key_str("layer_a_child")),
    )
    .unwrap()
  let gap_x = (body_pr.x + body_pr.w + child_pr.x) * 0.5
  let gap_y = body_pr.y + body_pr.h * 0.5
  t = t + 8_000_000UL
  let _ = rt.frame(
    [
      p210_ptr(1U, Down, gap_x, gap_y, t_ns=t),
      p210_ptr(1U, Up, gap_x, gap_y, t_ns=t),
    ],
    t,
    shaper,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().outside_dismissed, 1)
  // Click inside translated child MUST NOT dismiss!
  let child_cx = child_pr.x + child_pr.w * 0.5
  let child_cy = child_pr.y + child_pr.h * 0.5
  t = t + 8_000_000UL
  let _ = rt.frame(
    [
      p210_ptr(2U, Down, child_cx, child_cy, t_ns=t),
      p210_ptr(2U, Up, child_cx, child_cy, t_ns=t),
    ],
    t,
    shaper,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().outside_dismissed, 1)

  // 2. Same-key Exiting -> Open mid-flight reopen cancels on_exit_done!
  rt.dispatch_msg(SetPhases(Some(Exiting), None))
  t = t + 8_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  assert_true(rt.scene().has_active_springs())
  let rep_exit = rt.audit_last_accepted()
  assert_eq(rep_exit.hard_count(), 0)
  assert_eq(rt.state().done_log.length(), 0)
  rt.dispatch_msg(SetPhases(Some(Open), None))
  t = t + 16_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  let (_, t_reopen) = p210_step_to_settle(rt, shaper, t)
  assert_eq(rt.state().done_log.length(), 0)

  // 3. Two-layer race: A & B both zero-spring Exiting together, A reopens B -> B MUST NOT be deleted!
  rt.dispatch_msg(SetSprings(false, false))
  rt.dispatch_msg(SetAReopensB(true))
  rt.dispatch_msg(SetPhases(Some(Open), Some(Open)))
  t = t_reopen + 8_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  rt.dispatch_msg(SetPhases(Some(Exiting), Some(Exiting)))
  t = t + 8_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  assert_eq(rt.state().done_log, ["A"])
  assert_eq(rt.state().phase_b, Some(@element.OverlayPhase::Open))
  t = t + 8_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  assert_eq(rt.state().done_log, ["A"])
  assert_eq(rt.state().phase_b, Some(@element.OverlayPhase::Open))

  // 4. Callback-free A (on_exit_done=None) before B (on_exit_done=Some) MUST NOT starve B!
  rt.dispatch_msg(SetAReopensB(false))
  rt.dispatch_msg(SetAHasCb(false))
  rt.dispatch_msg(SetPhases(Some(Open), Some(Open)))
  t = t + 8_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  rt.dispatch_msg(SetPhases(Some(Exiting), Some(Exiting)))
  t = t + 8_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  assert_eq(rt.state().done_log, ["A", "B"])

  // 5. Zero-spring Exiting layer mount/exit/remove 50x -> exit_done_dispatched_count == 0 (zero leak!)
  rt.dispatch_msg(SetAHasCb(true))
  rt.dispatch_msg(SetPhases(None, None))
  t = t + 8_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  for iter = 0; iter < 50; iter = iter + 1 {
    rt.dispatch_msg(SetPhases(Some(Open), None))
    t = t + 8_000_000UL
    let _ = rt.frame([], t, shaper, fn(_) { Accepted })
    rt.dispatch_msg(SetPhases(Some(Exiting), None))
    t = t + 8_000_000UL
    let _ = rt.frame([], t, shaper, fn(_) { Accepted })
    t = t + 8_000_000UL
    let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  }
  assert_eq(rt.scene().exit_done_dispatched_count(), 0)
}

///|
test "p210_scaled_text_ime_caret_visibility_audit_and_style_leak" {
  let app : @element.App[
    (@engine.TextEditState, Float, Float, Bool),
    (@engine.TextEditState, Float, Float, Bool),
  ] = {
    update: fn(_, m) { m },
    view: fn(st) {
      let (ed, sx, tx, dark) = st
      let bg = if dark {
        @nb.Color::rgb(15, 23, 42)
      } else {
        @nb.Color::rgb(248, 250, 252)
      }
      @element.div()
      .col()
      .w_pt(400.0)
      .h_pt(200.0)
      .bg(bg)
      .children([
        @element.div()
        .key_str("scroll_box")
        .col()
        .w_pt(200.0)
        .h_pt(60.0)
        .overflow(Clip)
        .children([
          @element.text_input(ed, fn(ne) { (ne, sx, tx, dark) })
          .key_str("ti_scaled")
          .w_pt(160.0)
          .h_pt(32.0)
          .flex_shrink(0.0)
          .translate(tx, 0.0)
          .scale_uniform(sx)
          .pivot(0.0, 0.0)
          .spring(TranslateX, config=@engine.SpringConfig::snappy())
          .hover_bg(@nb.Color::rgb(51, 65, 85))
          .spring(Bg, config=@engine.SpringConfig::snappy()),
          @element.div().w_pt(160.0).h_pt(200.0).flex_shrink(0.0),
        ]),
      ])
    },
    on_host: fn(_) { None },
  }
  let init_ed = @engine.TextEditState::new(text="abcd")
  let rt = @element.Runtime::new(
    app,
    (init_ed, 2.0, 0.0, true),
    400.0,
    200.0,
    1.0,
  )
  let shaper = CountingShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.NoopClipboard::new()
  let mut t = 1_000_000_000UL
  let _ = rt.frame_with_host([], t, shaper, host, clip, fn(_) { Accepted })

  // Click into TextInput to focus it -> verify M(text_anchor) + 1.0x local_caret.origin (NOT 2x doubled!)
  t = t + 8_000_000UL
  let _ = rt.frame_with_host(
    [p210_ptr(1U, Down, 5.0, 10.0, t_ns=t), p210_ptr(1U, Up, 5.0, 10.0, t_ns=t)],
    t,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  rt.dispatch_msg((init_ed, 2.0, 0.0, true))
  t = t + 8_000_000UL
  let _ = rt.frame_with_host([], t, shaper, host, clip, fn(_) { Accepted })
  let mut last_geom : (Int32, @nb.Rect, Bool)? = None
  for call in host.calls {
    match call {
      SyncImeGeometry(_, u, r, vis) => last_geom = Some((u, r, vis))
      _ => ()
    }
  }
  let (u_end, r_end, vis_end) = last_geom.unwrap()
  assert_eq(u_end, 4)
  assert_true(vis_end)
  // CountingShaper advances 8pt per char -> 4 * 8 = 32pt (NOT 64pt!)
  assert_true((r_end.x - 32.0).abs() < 2.0)

  // Scroll scroll_box down by 120pt -> caret scrolls outside 60pt clip -> sync_ime_geometry(..., visible=false)!
  t = t + 8_000_000UL
  let _ = rt.frame_with_host(
    [Scroll(1U, t, Changed, None, true, 0U, 50.0, 30.0, 0.0, 120.0)],
    t,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  let mut vis_after_scroll = true
  for call in host.calls {
    match call {
      SyncImeGeometry(_, _, _, vis) => vis_after_scroll = vis
      _ => ()
    }
  }
  assert_true(!vis_after_scroll)

  // Scroll back to 0 and test audit #4 off-screen Warn exemption during TranslateX spring vs post-settle detection
  t = t + 8_000_000UL
  let _ = rt.frame_with_host(
    [Scroll(1U, t, Changed, None, true, 0U, 50.0, 30.0, 0.0, -120.0)],
    t,
    shaper,
    host,
    clip,
    fn(_) { Accepted },
  )
  rt.dispatch_msg((init_ed, 1.0, 600.0, true))
  t = t + 8_000_000UL
  let _ = rt.frame_with_host([], t, shaper, host, clip, fn(_) { Accepted })
  let rep_mid = rt.audit_last_accepted()
  assert_eq(rep_mid.hard_count(), 0)
  assert_eq(rep_mid.warn_count(), 0)
  let (_, t_off) = p210_step_to_settle(rt, shaper, t)
  let rep_settled = rt.audit_last_accepted()
  assert_true(rep_settled.warn_count() >= 1)

  // Reset to x=0 and run 100x Hover/Theme loop -> 0 style_table leak & 0 active springs
  rt.dispatch_msg((init_ed, 1.0, 0.0, true))
  let (_, t_base) = p210_step_to_settle(rt, shaper, t_off + 8_000_000UL)
  let base_styles = rt.scene().style_table_live_count()
  let mut tl = t_base
  for i = 0; i < 100; i = i + 1 {
    let dark = i % 2 == 0
    rt.dispatch_msg((init_ed, 1.0, 0.0, dark))
    tl = tl + 8_000_000UL
    let _ = rt.frame(
      [p210_ptr(10U, Move, if dark { 20.0 } else { 350.0 }, 15.0, t_ns=tl)],
      tl,
      shaper,
      fn(_) { Accepted },
    )
  }
  let (_, _) = p210_step_to_settle(rt, shaper, tl)
  assert_eq(rt.scene().active_spring_count(), 0)
  assert_eq(rt.scene().style_table_live_count(), base_styles)
}

///|
test "p210_slot_reuse_zero_aliasing_element_map_and_audit_overlap" {
  // Verify:
  // (a) Destroying an animating subtree and reusing its freed slot with a new key never aliases old spring channels
  // (b) Element::map preserves transform, transform_deltas, springs, and maps overlay_exit_done
  // (c) audit_scene #2 overlap Warn is exempted while transform spring is moving
  let app : @element.App[(Bool, Float, Int32), Int32] = {
    update: fn(st, m) {
      let (show_a, tx, exits) = st
      if m == 1 {
        (!show_a, tx, exits)
      } else if m == 2 {
        (show_a, 0.0, exits)
      } else if m == 3 {
        (show_a, 100.0, exits)
      } else {
        (show_a, tx, exits + 1)
      }
    },
    view: fn(st) {
      let (show_a, tx, _) = st
      let child : @element.Element[Bool] = if show_a {
        @element.div()
        .key_str("node_a")
        .w_pt(60.0)
        .h_pt(30.0)
        .bg(@nb.Color::rgb(239, 68, 68))
        .translate(tx, 0.0)
        .spring(TranslateX, config=@engine.SpringConfig::snappy())
      } else {
        // Fresh different key reuses node_a's freed slot index with higher gen (no transform/spring!)
        @element.div()
        .key_str("node_b")
        .w_pt(60.0)
        .h_pt(30.0)
        .bg(@nb.Color::rgb(34, 197, 94))
      }
      // Map Bool -> Int32 to verify Element::map preserves transform/spring declarations
      let mapped_child = child.map(fn(_) { 1 })
      @element.div()
      .row()
      .w_pt(300.0)
      .h_pt(100.0)
      .children([
        mapped_child,
        @element.div()
        .key_str("sibling_b")
        .w_pt(60.0)
        .h_pt(30.0)
        .bg(@nb.Color::rgb(59, 130, 246)),
      ])
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(app, (true, 0.0, 0), 300.0, 100.0, 1.0)
  let shaper = CountingShaper::new()
  let mut t = 1_000_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })

  // Start node_a moving right (+100) via mapped Element::spring
  rt.dispatch_msg(3)
  t = t + 8_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  assert_true(rt.scene().has_active_springs())
  t = t + 24_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  let id_a = rt.scene().find_by_key(@element.hash_key_str("node_a"))
  let pr_a = rt.scene().presented_rect(id_a).unwrap()
  assert_true(pr_a.x > 1.0)
  // Audit #2 exempts overlap during active transform spring
  assert_eq(rt.audit_last_accepted().hard_count(), 0)

  // Destroy node_a mid-flight and mount node_b reusing its slot!
  rt.dispatch_msg(1)
  t = t + 8_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })
  // Old channel must be pruned immediately (0 active springs, node_b at x=0, not node_a's x!)
  assert_eq(rt.scene().active_spring_count(), 0)
  assert_true(!rt.needs_tick())
  let id_b = rt.scene().find_by_key(@element.hash_key_str("node_b"))
  let pr_b = rt.scene().presented_rect(id_b).unwrap()
  assert_true(pr_b.x.abs() < 0.01)
}

///|
test "p210_review_regressions_hover_layout_shift_self_clip_multi_xform_and_p2" {
  // 1. Claude P1: non-transform column A + B, layout shift under still pointer & micro-move MUST switch hover to A
  let app1 : @element.App[Float, Float] = {
    update: fn(_, h) { h },
    view: fn(a_h) {
      @element.div()
      .col()
      .w_pt(200.0)
      .h_pt(300.0)
      .children([
        @element.div()
        .key_str("rev_a")
        .w_pt(200.0)
        .h_pt(a_h)
        .bg(@nb.Color::rgb(10, 10, 10))
        .hover_bg(@nb.Color::rgb(200, 0, 0))
        .on_click(a_h),
        @element.div()
        .key_str("rev_b")
        .w_pt(200.0)
        .h_pt(40.0)
        .bg(@nb.Color::rgb(10, 10, 10))
        .hover_bg(@nb.Color::rgb(0, 200, 0))
        .on_click(a_h),
      ])
    },
    on_host: fn(_) { None },
  }
  let rt1 = @element.Runtime::new(app1, 40.0, 200.0, 300.0, 1.0)
  let shaper = CountingShaper::new()
  let mut t = 1_000_000_000UL
  let _ = rt1.frame([], t, shaper, fn(_) { Accepted })
  let id_a = rt1.scene().find_by_key(@element.hash_key_str("rev_a"))
  let id_b = rt1.scene().find_by_key(@element.hash_key_str("rev_b"))
  t = t + 8_000_000UL
  let _ = rt1.frame([p210_ptr(1U, Move, 100.0, 50.0, t_ns=t)], t, shaper, fn(
    _,
  ) {
    Accepted
  })
  assert_eq(rt1.scene().hovered_id(), id_b)
  rt1.dispatch_msg(80.0)
  t = t + 8_000_000UL
  let _ = rt1.frame([], t, shaper, fn(_) { Accepted })
  assert_eq(rt1.scene().hovered_id(), id_a)
  t = t + 8_000_000UL
  let _ = rt1.frame([p210_ptr(1U, Move, 101.0, 51.0, t_ns=t)], t, shaper, fn(
    _,
  ) {
    Accepted
  })
  assert_eq(rt1.scene().hovered_id(), id_a)

  // 2. Codex P1 #2 (hover transform moves fully out of clip y=-110) +
  //    Codex P1 #3 (combining TranslateX initial=0->100 + ScaleX initial=2->1 on frame 1) +
  //    Codex P2 #1 (config-only color reanchor does not flash initial_color alpha=0) +
  //    Codex P2 #2 (removing last Opacity spec while idle clears stale baseline)
  let app2 : @element.App[(Bool, Bool, Float), (Bool, Bool, Float)] = {
    update: fn(_, m) { m },
    view: fn(st) {
      let (use_snappy, has_op_spring, op_val) = st
      let color_cfg = if use_snappy {
        @engine.SpringConfig::snappy()
      } else {
        @engine.SpringConfig::gentle()
      }
      let mut op_box = @element.div()
        .key_str("rev_op_box")
        .w_pt(40.0)
        .h_pt(20.0)
        .bg(@nb.Color::rgb(255, 255, 255))
        .opacity(op_val)
      if has_op_spring {
        op_box = op_box.spring(Opacity, config=@engine.SpringConfig::snappy())
      }
      @element.div()
      .col()
      .w_pt(300.0)
      .h_pt(200.0)
      .children([
        // Self-clipping hover transform (40pt box moves y=-110 completely outside viewport clip!)
        @element.div()
        .key_str("rev_self_clip")
        .w_pt(80.0)
        .h_pt(40.0)
        .bg(@nb.Color::rgb(100, 100, 100))
        .state_transform(
          @engine.StateMask::hover(),
          @element.transform_patch().translate(0.0, -110.0),
        )
        .spring(TranslateY, config=@engine.SpringConfig::snappy()),
        // Dual transform springs on first mount: TranslateX(0->100) + ScaleX(2->1), pivot (0,0)
        @element.div()
        .key_str("rev_dual_xf")
        .w_pt(50.0)
        .h_pt(20.0)
        .bg(@nb.Color::rgb(59, 130, 246))
        .pivot(0.0, 0.0)
        .translate(100.0, 0.0)
        .scale(1.0, 1.0)
        .spring(
          TranslateX,
          config=@engine.SpringConfig::snappy(),
          initial=Scalar(0.0),
        )
        .spring(
          ScaleX,
          config=@engine.SpringConfig::snappy(),
          initial=Scalar(2.0),
        ),
        // Color spring for config-only reanchor continuity
        @element.div()
        .key_str("rev_color_reanchor")
        .w_pt(40.0)
        .h_pt(20.0)
        .border(1.0, @nb.Color::rgb(1, 2, 3))
        .bg(@nb.Color::rgba(255, 255, 255, 255))
        .spring(
          Bg,
          config=color_cfg,
          initial=Color(@nb.Color::rgba(255, 255, 255, 0)),
        ),
        op_box,
      ])
    },
    on_host: fn(_) { None },
  }
  let rt2 = @element.Runtime::new(app2, (false, true, 1.0), 300.0, 200.0, 1.0)
  t = 1_000_000_000UL
  let _ = rt2.frame([], t, shaper, fn(_) { Accepted })
  // Check Codex P1 #3: first Accepted frame MUST keep x == 0.0 (NOT teleported to 100.0!)
  let dual_id = rt2.scene().find_by_key(@element.hash_key_str("rev_dual_xf"))
  let dual_pr0 = rt2.scene().presented_rect(dual_id).unwrap()
  assert_true(dual_pr0.x.abs() < 0.01)
  assert_true((dual_pr0.w - 100.0).abs() < 0.01)

  // Check Codex P2 #1: advance 60ms, read alpha (> 20), then switch gentle -> snappy at SAME timestamp t!
  t = t + 60_000_000UL
  let _ = rt2.frame([], t, shaper, fn(_) { Accepted })
  let alpha_before = p210_last_quads(rt2)[2].fill.a()
  assert_true(alpha_before > 20 && alpha_before < 250)
  rt2.dispatch_msg((true, true, 1.0))
  let _ = rt2.frame([], t, shaper, fn(_) { Accepted })
  let alpha_after = p210_last_quads(rt2)[2].fill.a()
  assert_eq(alpha_after, alpha_before)

  // Settle initial mount springs first
  let (_, t_settled) = p210_step_to_settle(rt2, shaper, t)
  assert_true(!rt2.needs_tick())

  // Check Codex P1 #2: hover self-clipping div at (40, 20) -> translates to y=-110 (clipped out),
  // MUST retain hover and settle cleanly with needs_tick() == false!
  t = t_settled + 8_000_000UL
  let _ = rt2.frame([p210_ptr(1U, Move, 40.0, 20.0, t_ns=t)], t, shaper, fn(_) {
    Accepted
  })
  let sc_id = rt2.scene().find_by_key(@element.hash_key_str("rev_self_clip"))
  assert_eq(rt2.scene().hovered_id(), sc_id)
  let (f_sc, t_sc) = p210_step_to_settle(rt2, shaper, t)
  assert_true(f_sc < 350 && !rt2.needs_tick())
  assert_eq(rt2.scene().hovered_id(), sc_id)

  // Check Codex P2 #2: remove Opacity spring while idle, set opacity=0.25, re-add spring -> alpha stays ~64 (no jump to 255!)
  rt2.dispatch_msg((true, false, 0.25))
  t = t_sc + 8_000_000UL
  let _ = rt2.frame([], t, shaper, fn(_) { Accepted })
  let op_a_plain = p210_last_quads(rt2)[2].fill.a() // self_clip is clipped off, so 3 quads remain: dual, color, op_box
  assert_true(op_a_plain >= 60 && op_a_plain <= 68)
  rt2.dispatch_msg((true, true, 0.25))
  t = t + 8_000_000UL
  let _ = rt2.frame([], t, shaper, fn(_) { Accepted })
  assert_eq(rt2.scene().active_spring_count(), 0)
  let op_a_readded = p210_last_quads(rt2)[2].fill.a()
  assert_eq(op_a_readded, op_a_plain)
}

///|
test "p210_review_regressions_retry_compaction_and_clipped_anchor" {
  // Codex P1 #1: Layer A exits -> accepted_hits compacted -> Retry frame -> clicking inside Layer B MUST stay InsideOverlay!
  // Codex P1 #4: 100x80 anchor clipped to 20x20 -> clicking (60, 10) inside raw anchor but outside 20x20 clip MUST DismissOutside!
  let app : @element.App[(@element.OverlayPhase?, Bool, Int32), Int32] = {
    update: fn(st, m) {
      let (pa, show_b, dismissed) = st
      if m == 1 {
        (Some(Exiting), show_b, dismissed)
      } else if m == 2 {
        (pa, show_b, dismissed + 1)
      } else {
        (None, true, dismissed)
      }
    },
    view: fn(st) {
      let (pa, show_b, _) = st
      let main_root = @element.div()
        .col()
        .w_pt(200.0)
        .h_pt(200.0)
        .children([
          // 20x20 clip containing a 100x80 anchor
          @element.div()
          .w_pt(20.0)
          .h_pt(20.0)
          .overflow(Clip)
          .children([
            @element.div()
            .key_str("clipped_anchor")
            .w_pt(100.0)
            .h_pt(80.0)
            .flex_shrink(0.0)
            .bg(@nb.Color::rgb(100, 100, 100)),
          ]),
        ])
      let layers : Array[@element.OverlayEntry[Int32]] = []
      match pa {
        Some(p) =>
          layers.push(
            @element.overlay_entry(
              @element.hash_key_str("rev_ov_a"),
              @element.div()
              .key_str("rev_ov_a_body")
              .w_pt(30.0)
              .h_pt(30.0)
              .bg(@nb.Color::rgb(50, 50, 50)),
              phase=p,
              modal=false,
              dismiss_on_outside=true,
              on_dismiss=fn(_) { 2 },
            ),
          )
        None => ()
      }
      if show_b {
        layers.push(
          @element.overlay_entry(
            @element.hash_key_str("rev_ov_b"),
            @element.div()
            .key_str("rev_ov_b_body")
            .w_pt(40.0)
            .h_pt(40.0)
            .bg(@nb.Color::rgb(80, 120, 200)),
            phase=Open,
            modal=false,
            dismiss_on_outside=true,
            anchor_key=@element.hash_key_str("clipped_anchor"),
            placement=BottomStart,
            on_dismiss=fn(_) { 2 },
          ),
        )
      }
      @element.layer_stack(main_root, layers)
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(app, (Some(Open), true, 0), 200.0, 200.0, 1.0)
  let shaper = CountingShaper::new()
  let mut t = 1_000_000_000UL
  let _ = rt.frame([], t, shaper, fn(_) { Accepted })

  let b_pr = rt
    .scene()
    .presented_rect(
      rt.scene().find_by_key(@element.hash_key_str("rev_ov_b_body")),
    )
    .unwrap()
  let bx = b_pr.x + b_pr.w * 0.5
  let by = b_pr.y + b_pr.h * 0.5
  assert_true(rt.scene().check_outside_click_accepted(bx, by) is InsideOverlay)

  // Codex P1 #1: transition Layer A -> Exiting, submit returns Retry (compacting accepted_hits!)
  rt.dispatch_msg(1)
  t = t + 8_000_000UL
  assert_true(rt.frame([], t, shaper, fn(_) { Retry }) is Some(Retry))
  // Probing Layer B's body MUST still be InsideOverlay!
  assert_true(rt.scene().check_outside_click_accepted(bx, by) is InsideOverlay)

  // Codex P1 #4: accept frame, then probe (60, 10) — inside raw 100x80 anchor, OUTSIDE 20x20 clip!
  t = t + 8_000_000UL
  assert_true(rt.frame([], t, shaper, fn(_) { Accepted }) is Some(Accepted))
  assert_true(
    rt.scene().check_outside_click_accepted(60.0, 10.0)
    is DismissOutside(_, _, _),
  )
  // Probing (10, 10) — inside visible 20x20 clipped anchor — MUST still be InsideOverlay!
  assert_true(
    rt.scene().check_outside_click_accepted(10.0, 10.0) is InsideOverlay,
  )
}
