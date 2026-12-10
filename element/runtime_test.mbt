///|
struct CountingShaper {
  inner : @engine.DeterministicMetricsShaper
  mut shape_calls : Int32
  mut release_calls : Int32
}

///|
fn CountingShaper::new() -> CountingShaper {
  {
    inner: @engine.DeterministicMetricsShaper::new(),
    shape_calls: 0,
    release_calls: 0,
  }
}

///|
fn CountingShaper::bump_font_epoch(self : CountingShaper) -> UInt32 {
  self.inner.bump_font_epoch()
}

///|
impl @engine.TextLayoutPort for CountingShaper with fn font_epoch(self) {
  self.inner.current_font_epoch()
}

///|
impl @engine.TextLayoutPort for CountingShaper with fn shape_paragraph(
  self,
  text,
  font_size_pt,
  max_w_pt,
) {
  self.shape_calls = self.shape_calls + 1
  self.inner.shape_paragraph(text, font_size_pt, max_w_pt)
}

///|
impl @engine.TextLayoutPort for CountingShaper with fn release_shape(
  self,
  shape_id,
) {
  self.release_calls = self.release_calls + 1
  self.inner.release_shape(shape_id)
}

///|
impl @engine.TextLayoutPort for CountingShaper with fn caret_x_for_utf16(
  self,
  shape_id,
  line_idx,
  abs_utf16,
) {
  self.inner.caret_x_for_utf16(shape_id, line_idx, abs_utf16)
}

///|
impl @engine.TextLayoutPort for CountingShaper with fn utf16_for_x(
  self,
  shape_id,
  line_idx,
  x_pt,
) {
  self.inner.utf16_for_x(shape_id, line_idx, x_pt)
}

///|
fn read_pkt_u32(buf : FixedArray[Byte], off : Int32) -> UInt32 {
  buf[off].to_uint() |
  (buf[off + 1].to_uint() << 8) |
  (buf[off + 2].to_uint() << 16) |
  (buf[off + 3].to_uint() << 24)
}

///|
fn count_draw_shapes(pkt : FixedArray[Byte]) -> Int32 {
  let n = read_pkt_u32(pkt, 28).reinterpret_as_int()
  let off = read_pkt_u32(pkt, 36).reinterpret_as_int()
  let mut c = 0
  for i = 0; i < n; i = i + 1 {
    if read_pkt_u32(pkt, off + i * 32) == 3U {
      c = c + 1
    }
  }
  c
}

///|
#derive(Eq, Debug)
enum PipeMsg {
  Clicked
  BgBump
  MoveButton(Float)
}

///|
#derive(Eq, Debug)
struct PipeState {
  clicks : Int32
  bg_ticks : Int32
  btn_y : Float
}

///|
fn pipe_app() -> @element.App[PipeState, PipeMsg] {
  {
    update: fn(s, msg) {
      match msg {
        Clicked => { ..s, clicks: s.clicks + 1, }
        BgBump => { ..s, bg_ticks: s.bg_ticks + 1, }
        MoveButton(y) => { ..s, btn_y: y, }
      }
    },
    view: fn(s) {
      @element.div()
      .key_str("root")
      .w_pt(400.0)
      .h_pt(300.0)
      .bg(@nb.Color::rgb(20, 24, 34))
      .child(@element.div().key_str("spacer").w_pt(10.0).h_pt(s.btn_y))
      .child(
        @element.div()
        .key_str("btn")
        .w_pt(120.0)
        .h_pt(40.0)
        .bg(@nb.Color::rgb(59, 130, 246))
        .on_click(Clicked)
        .child(@element.text("Clicks:\{s.clicks} Bg:\{s.bg_ticks}")),
      )
      .child(
        @element.div()
        .key_str("scroller")
        .w_pt(200.0)
        .h_pt(100.0)
        .overflow(Clip)
        .child(
          @element.div()
          .key_str("tall-content")
          .w_pt(200.0)
          .h_pt(400.0)
          .flex_shrink(0.0)
          .bg(@nb.Color::rgb(40, 44, 56)),
        ),
      )
    },
    on_host: fn(_sig) { None },
  }
}

///|
test "Runtime::frame idle=0 GPU submits, Down capture survives bg layout shift, and Cancel aborts click" {
  let shaper = CountingShaper::new()
  let rt = @element.Runtime::new(
    pipe_app(),
    { clicks: 0, bg_ticks: 0, btn_y: 0.0, },
    400.0,
    300.0,
    2.0,
  )
  let mut submits = 0
  let accept = fn(_pkt : FixedArray[Byte]) -> @engine.SubmitResult {
    submits = submits + 1
    Accepted
  }

  let r1 = rt.frame([], 1000UL, shaper, accept)
  assert_eq(r1, Some(Accepted))
  assert_eq(submits, 1)
  assert_eq(rt.stats(), (1, 1, 1))
  assert_false(rt.needs_tick())

  let r2 = rt.frame([], 2000UL, shaper, accept)
  assert_eq(r2, None)
  assert_eq(submits, 1)
  assert_eq(rt.stats(), (1, 1, 1))

  // PointerDown on button at y=0, then background update shifts button to y=160 and is Accepted
  let _ = rt.frame(
    [Pointer(1U, 3000UL, 10U, Down, Primary, 0U, 20.0, 15.0)],
    3000UL,
    shaper,
    accept,
  )
  rt.dispatch_msg(BgBump)
  rt.dispatch_msg(MoveButton(160.0))
  let _ = rt.frame([], 4000UL, shaper, accept)
  assert_eq(rt.state().bg_ticks, 1)
  assert_eq(rt.state().btn_y, (160.0 : Float))

  // PointerUp at original Down point (20, 15) STILL delivers Clicked (never dropped by bg shift)
  let _ = rt.frame(
    [Pointer(1U, 5000UL, 10U, Up, Primary, 0U, 20.0, 15.0)],
    5000UL,
    shaper,
    accept,
  )
  assert_eq(rt.state().clicks, 1)

  // Reset button to y=0, then Down + Cancel + Up MUST NOT deliver click
  rt.dispatch_msg(MoveButton(0.0))
  let _ = rt.frame([], 5500UL, shaper, accept)
  let _ = rt.frame(
    [
      Pointer(1U, 6000UL, 11U, Down, Primary, 0U, 20.0, 15.0),
      Pointer(1U, 6100UL, 11U, Cancel, Primary, 0U, 20.0, 15.0),
      Pointer(1U, 6200UL, 11U, Up, Primary, 0U, 20.0, 15.0),
    ],
    6200UL,
    shaper,
    accept,
  )
  assert_eq(rt.state().clicks, 1)
}

///|
#derive(Eq, Debug)
enum RetryMsg {
  HitA
  HitB
  DeleteA
  WrapBtn
  SetClip
}

///|
#derive(Eq, Debug)
struct RetryState {
  a_hits : Int32
  b_hits : Int32
  show_a : Bool
  wrap_btn : Bool
  clip_parent : Bool
}

///|
test "Frozen Accepted snapshot prevents Retry reconcile from dropping or misrouting clicks" {
  let app : @element.App[RetryState, RetryMsg] = {
    update: fn(s, msg) {
      match msg {
        HitA => { ..s, a_hits: s.a_hits + 1, }
        HitB => { ..s, b_hits: s.b_hits + 1, }
        DeleteA => { ..s, show_a: false, }
        WrapBtn => { ..s, wrap_btn: true, }
        SetClip => { ..s, clip_parent: true, }
      }
    },
    view: fn(s) {
      let ov : @engine.Overflow = if s.clip_parent { Clip } else { Visible }
      let box = @element.div().w_pt(200.0).h_pt(40.0).overflow(ov)
      let box2 = if s.show_a {
        let a = @element.div()
          .w_pt(100.0)
          .h_pt(30.0)
          .flex_shrink(0.0)
          .on_click(HitA)
        if s.wrap_btn {
          box.child(
            @element.div()
            .key_str("wrap")
            .w_pt(100.0)
            .h_pt(30.0)
            .flex_shrink(0.0)
            .child(a),
          )
        } else {
          box.child(a)
        }
      } else {
        box
      }
      box2.child(
        @element.div().w_pt(100.0).h_pt(40.0).flex_shrink(0.0).on_click(HitB),
      )
    },
    on_host: fn(_sig) { None },
  }
  let shaper = CountingShaper::new()
  let rt = @element.Runtime::new(
    app,
    { a_hits: 0, b_hits: 0, show_a: true, wrap_btn: false, clip_parent: false, },
    200.0,
    200.0,
    1.0,
  )
  let _ = rt.frame([], 1000UL, shaper, fn(_p) { Accepted })

  // Case 0: wrap A in new keyed wrapper and host returns Retry -> clicking old A (10,10) MUST still hit A!
  rt.dispatch_msg(WrapBtn)
  let _ = rt.frame([], 1500UL, shaper, fn(_p) { Retry })
  let _ = rt.frame(
    [
      Pointer(1U, 1600UL, 99U, Down, Primary, 0U, 10.0, 10.0),
      Pointer(1U, 1700UL, 99U, Up, Primary, 0U, 10.0, 10.0),
    ],
    1700UL,
    shaper,
    fn(_p) { Retry },
  )
  assert_eq(rt.state().a_hits, 1)

  // Case 1: delete unkeyed A (B reuses slot 0), host returns Retry -> clicking old A (10,10) MUST hit A, NOT B!
  rt.dispatch_msg(DeleteA)
  let _ = rt.frame([], 2000UL, shaper, fn(_p) { Retry })
  let _ = rt.frame(
    [
      Pointer(1U, 2100UL, 1U, Down, Primary, 0U, 10.0, 10.0),
      Pointer(1U, 2200UL, 1U, Up, Primary, 0U, 10.0, 10.0),
    ],
    2200UL,
    shaper,
    fn(_p) { Retry },
  )
  assert_eq(rt.state().a_hits, 2)
  assert_eq(rt.state().b_hits, 0)

  // Case 2: parent changes Visible -> Clip and host returns Retry -> clicking overflowing B at (10, 55) MUST still hit B!
  rt.dispatch_msg(SetClip)
  let _ = rt.frame([], 3000UL, shaper, fn(_p) { Retry })
  let _ = rt.frame(
    [
      Pointer(1U, 3100UL, 2U, Down, Primary, 0U, 10.0, 55.0),
      Pointer(1U, 3200UL, 2U, Up, Primary, 0U, 10.0, 55.0),
    ],
    3200UL,
    shaper,
    fn(_p) { Accepted },
  )
  assert_eq(rt.state().b_hits, 1)
}

///|
test "Runtime::frame NeedFull skips view/layout on scale change and NeedReshape preserves DrawShape without release_shape" {
  let shaper = CountingShaper::new()
  let rt = @element.Runtime::new(
    pipe_app(),
    { clicks: 0, bg_ticks: 0, btn_y: 0.0, },
    400.0,
    300.0,
    1.0,
  )
  let mut last_pkt : FixedArray[Byte] = FixedArray::make(0, b'\x00')
  let capture_accept = fn(p : FixedArray[Byte]) -> @engine.SubmitResult {
    last_pkt = p
    Accepted
  }
  let _ = rt.frame([], 1000UL, shaper, capture_accept)
  assert_true(count_draw_shapes(last_pkt) > 0)

  // Scale-only NeedFull: skips BOTH view and layout, only re-encodes
  let (v0, l0, e0) = rt.stats()
  rt.apply_need_full_metrics(400.0, 300.0, 2.0)
  let _ = rt.frame([], 3000UL, shaper, capture_accept)
  assert_eq(rt.stats(), (v0, l0, e0 + 1))

  // NeedReshape: host bumps font_epoch, MUST NOT call release_shape, reruns layout+encode (NEVER view),
  // AND the recovered packet MUST still emit DrawShape!
  let rel_before = shaper.release_calls
  let shape_before = shaper.shape_calls
  let (v1, l1, e1) = rt.stats()
  let _ = shaper.bump_font_epoch()
  rt.scene().on_submit_result(NeedReshape, 400.0, 300.0)
  let _ = rt.frame([], 4000UL, shaper, capture_accept)
  assert_eq(shaper.release_calls, rel_before)
  assert_true(shaper.shape_calls > shape_before)
  assert_eq(rt.stats(), (v1, l1 + 1, e1 + 1))
  assert_eq(rt.scene().font_epoch(), 2U)
  assert_true(count_draw_shapes(last_pkt) > 0)

  // Dual-window shared shaper: Window B gets only WindowExposed (paint-only) after host bumps epoch 2 -> 3.
  // B MUST detect the epoch mismatch before skipping layout, re-shape with epoch 3, and emit fresh shape_id!
  let rt_b = @element.Runtime::new(
    pipe_app(),
    { clicks: 0, bg_ticks: 0, btn_y: 0.0, },
    400.0,
    300.0,
    1.0,
  )
  let mut pkt_b : FixedArray[Byte] = FixedArray::make(0, b'\x00')
  let accept_b = fn(p : FixedArray[Byte]) -> @engine.SubmitResult {
    pkt_b = p
    Accepted
  }
  let _ = rt_b.frame([], 5000UL, shaper, accept_b)
  assert_eq(rt_b.scene().font_epoch(), 2U)
  let btn_b = rt_b.scene().children_ids(rt_b.scene().root_id())[1]
  let txt_b = rt_b.scene().children_ids(btn_b)[0]
  let old_shape_id = rt_b.scene().shaped_paragraph(txt_b).unwrap().shape_id

  // Host bumps shared font_epoch to 3 (e.g. triggered by Window A)
  let _ = shaper.bump_font_epoch()
  let shapes_before_b = shaper.shape_calls
  let rels_before_b = shaper.release_calls
  let (vb0, lb0, eb0) = rt_b.stats()
  // Window B only receives WindowExposed (paint-only dirty)
  let _ = rt_b.frame(
    [Signal(2U, 6000UL, WindowExposed)],
    6000UL,
    shaper,
    accept_b,
  )
  assert_eq(rt_b.scene().font_epoch(), 3U)
  assert_eq(shaper.release_calls, rels_before_b) // never releases old-epoch shape_id
  assert_true(shaper.shape_calls > shapes_before_b)
  assert_eq(rt_b.stats(), (vb0, lb0 + 1, eb0 + 1)) // layout+encode ran, view did NOT
  let new_shape_id = rt_b.scene().shaped_paragraph(txt_b).unwrap().shape_id
  assert_true(new_shape_id != old_shape_id)
  assert_true(count_draw_shapes(pkt_b) > 0)
}

///|
test "Scroll double-inertia guard, Cancelled/Ended phases, and deterministic byte-identical dump_tree & NBFP output" {
  let shaper = CountingShaper::new()
  let rt = @element.Runtime::new(
    pipe_app(),
    { clicks: 0, bg_ticks: 0, btn_y: 0.0, },
    400.0,
    300.0,
    2.0,
  )
  let _ = rt.frame([], 1000UL, shaper, fn(_p) { Accepted })
  let (v0, l0, _) = rt.stats()

  let scroller_id = rt.scene().children_ids(rt.scene().root_id())[2]
  // Trackpad OS momentum scroll integrates delta directly and NEVER activates engine inertia
  let _ = rt.frame(
    [Scroll(1U, 2000UL, None, Changed, true, 0U, 50.0, 60.0, 0.0, 24.0)],
    2000UL,
    shaper,
    fn(_p) { Accepted },
  )
  assert_eq(rt.scene().scroll_offset(scroller_id), Some((0.0, 24.0)))
  assert_false(rt.scene().has_active_scroll_inertia())

  // MomentumPhase::Ended integrates any final delta and leaves OS momentum inactive
  let _ = rt.frame(
    [Scroll(1U, 2500UL, None, Ended, true, 0U, 50.0, 60.0, 0.0, 6.0)],
    2500UL,
    shaper,
    fn(_p) { Accepted },
  )
  assert_eq(rt.scene().scroll_offset(scroller_id), Some((0.0, 30.0)))
  assert_false(rt.scene().has_active_scroll_inertia())

  // ScrollPhase::Cancelled MUST NOT integrate delta or arm inertia
  let _ = rt.frame(
    [Scroll(1U, 2600UL, Cancelled, None, false, 0U, 50.0, 60.0, 0.0, 50.0)],
    2600UL,
    shaper,
    fn(_p) { Accepted },
  )
  assert_eq(rt.scene().scroll_offset(scroller_id), Some((0.0, 30.0)))
  assert_false(rt.scene().has_active_scroll_inertia())

  let (v1, l1, _) = rt.stats()
  assert_eq(v1, v0)
  assert_eq(l1, l0)

  // Discrete mouse wheel activates engine inertia and decays to stop
  let _ = rt.frame(
    [Scroll(1U, 3000UL, None, None, false, 0U, 50.0, 60.0, 0.0, 20.0)],
    3000UL,
    shaper,
    fn(_p) { Accepted },
  )
  assert_eq(rt.scene().scroll_offset(scroller_id), Some((0.0, 50.0)))
  assert_true(rt.scene().has_active_scroll_inertia())
  let mut t = 3000UL
  let mut steps = 0
  while rt.scene().has_active_scroll_inertia() && steps < 200 {
    t = t + 16_000_000UL
    let _ = rt.frame([], t, shaper, fn(_p) { Accepted })
    steps = steps + 1
  }
  assert_false(rt.scene().has_active_scroll_inertia())
  let (_, sy_final) = rt.scene().scroll_offset(scroller_id).unwrap()
  assert_true(sy_final > (50.0 : Float))

  // Determinism check: two independent runtimes with identical event streams match byte-for-byte
  let evs : Array[@engine.HostEvent] = [
    Pointer(1U, 1000UL, 1U, Down, Primary, 0U, 10.0, 10.0),
    Pointer(1U, 2000UL, 1U, Up, Primary, 0U, 10.0, 10.0),
  ]
  let sh_a = @engine.DeterministicMetricsShaper::new()
  let sh_b = @engine.DeterministicMetricsShaper::new()
  let rt_a = @element.Runtime::new(
    pipe_app(),
    { clicks: 0, bg_ticks: 0, btn_y: 0.0, },
    400.0,
    300.0,
    2.0,
  )
  let rt_b = @element.Runtime::new(
    pipe_app(),
    { clicks: 0, bg_ticks: 0, btn_y: 0.0, },
    400.0,
    300.0,
    2.0,
  )
  let mut pkt_a : FixedArray[Byte] = FixedArray::make(0, b'\x00')
  let mut pkt_b : FixedArray[Byte] = FixedArray::make(0, b'\x00')
  let _ = rt_a.frame([], 500UL, sh_a, fn(p) {
    pkt_a = p
    Accepted
  })
  let _ = rt_b.frame([], 500UL, sh_b, fn(p) {
    pkt_b = p
    Accepted
  })
  let _ = rt_a.frame(evs, 2000UL, sh_a, fn(p) {
    pkt_a = p
    Accepted
  })
  let _ = rt_b.frame(evs, 2000UL, sh_b, fn(p) {
    pkt_b = p
    Accepted
  })
  assert_eq(rt_a.scene().dump_tree(), rt_b.scene().dump_tree())
  assert_eq(pkt_a.length(), pkt_b.length())
  for i = 0; i < pkt_a.length(); i = i + 1 {
    assert_eq(pkt_a[i], pkt_b[i])
  }
}

///|
test "M1.1 pointer button isolation: Secondary/Aux never trigger on_click or clobber Primary chording" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let rt = @element.Runtime::new(
    pipe_app(),
    { clicks: 0, bg_ticks: 0, btn_y: 0.0, },
    400.0,
    300.0,
    2.0,
  )
  let _ = rt.frame([], 1000UL, shaper, fn(_p) { Accepted })
  assert_eq(rt.state().clicks, 0)

  // Standalone Secondary (right) and Aux (middle) clicks must NOT trigger on_click
  let _ = rt.frame(
    [
      Pointer(1U, 2000UL, 1U, Down, Secondary, 0U, 20.0, 15.0),
      Pointer(1U, 2100UL, 1U, Up, Secondary, 0U, 20.0, 15.0),
      Pointer(1U, 2200UL, 2U, Down, Aux, 0U, 20.0, 15.0),
      Pointer(1U, 2300UL, 2U, Up, Aux, 0U, 20.0, 15.0),
    ],
    2500UL,
    shaper,
    fn(_p) { Accepted },
  )
  assert_eq(rt.state().clicks, 0)

  // Chording: Primary Down (seq=3) -> Secondary Down/Up (seq=4) -> Primary Up (seq=3)
  // Primary capture must survive intact and complete the click exactly once.
  let _ = rt.frame(
    [
      Pointer(1U, 3000UL, 3U, Down, Primary, 0U, 20.0, 15.0),
      Pointer(1U, 3100UL, 4U, Down, Secondary, 0U, 20.0, 15.0),
      Pointer(1U, 3200UL, 4U, Up, Secondary, 0U, 20.0, 15.0),
      Pointer(1U, 3300UL, 3U, Up, Primary, 0U, 20.0, 15.0),
    ],
    3500UL,
    shaper,
    fn(_p) { Accepted },
  )
  assert_eq(rt.state().clicks, 1)

  // Stray seq=0 Up or Cancel must never trigger or clear anything
  let _ = rt.frame(
    [
      Pointer(1U, 4000UL, 5U, Down, Primary, 0U, 20.0, 15.0),
      Pointer(1U, 4100UL, 0U, Up, Primary, 0U, 20.0, 15.0),
      Pointer(1U, 4200UL, 0U, Cancel, Primary, 0U, 20.0, 15.0),
      Pointer(1U, 4300UL, 5U, Up, Primary, 0U, 20.0, 15.0),
    ],
    4500UL,
    shaper,
    fn(_p) { Accepted },
  )
  assert_eq(rt.state().clicks, 2)
}

///|
priv struct M12State {
  theme_idx : Int32
  clicks : Int32
  last_btn : Int32
  settled_x : Float
  settled_y : Float
  settled_count : Int32
  disable_second : Bool
}

///|
priv enum M12Msg {
  M12Click(Int32)
  M12Settled(Float, Float)
  M12SwitchTheme
}

///|
fn m12_app() -> @element.App[M12State, M12Msg] {
  {
    update: fn(s, m) {
      match m {
        M12Click(id) => { ..s, clicks: s.clicks + 1, last_btn: id, }
        M12Settled(sx, sy) =>
          {
            ..s,
            settled_x: sx,
            settled_y: sy,
            settled_count: s.settled_count + 1,
          }
        M12SwitchTheme => { ..s, theme_idx: s.theme_idx + 1, }
      }
    },
    view: fn(s) {
      let base_c = @nb.Color::rgb(30 + s.theme_idx * 5, 40, 50)
      let hover_c = @nb.Color::rgb(60 + s.theme_idx * 5, 80, 120)
      let active_c = @nb.Color::rgb(90 + s.theme_idx * 5, 130, 200)
      let focus_c = @nb.Color::rgb(56, 189, 248)
      let disabled_c = @nb.Color::rgb(100, 100, 100)
      let btn_a = @element.div()
        .key_str("btn-a")
        .w_pt(100.0)
        .h_pt(40.0)
        .bg(base_c)
        .radius(6.0)
        .focusable()
        // Active declared BEFORE Hover so Active wins on bg when both Active|Hover are set
        .active_bg(active_c)
        .hover_bg(hover_c)
        .focus_outline(2.0, focus_c, offset_pt=2.0)
        .on_click(M12Click(1))
      let btn_b = @element.div()
        .key_str("btn-b")
        .w_pt(100.0)
        .h_pt(40.0)
        .bg(base_c)
        .focusable()
        .disabled(enabled=s.disable_second)
        .state(
          @engine.StateMask::disabled(),
          @element.patch().bg(disabled_c).opacity(0.5),
        )
        .hover_bg(hover_c)
        .focus_outline(2.0, focus_c)
        .on_click(M12Click(2))
      let btn_c = @element.div()
        .key_str("btn-c")
        .w_pt(100.0)
        .h_pt(40.0)
        .bg(base_c)
        .focusable()
        .hover_bg(hover_c)
        .focus_outline(2.0, focus_c)
        .on_click(M12Click(3))
      let scroller = @element.div()
        .key_str("m12-scroller")
        .w_pt(200.0)
        .h_pt(80.0)
        .overflow(Clip)
        .on_scroll_settled(fn(sx, sy) { M12Settled(sx, sy) })
        .child(@element.div().w_pt(180.0).h_pt(300.0).flex_shrink(0.0))
      @element.div()
      .key_str("m12-root")
      .w(Pct(100.0))
      .h(Pct(100.0))
      .gap(10.0)
      .child(btn_a)
      .child(btn_b)
      .child(btn_c)
      .child(scroller)
    },
    on_host: fn(_sig) { None },
  }
}

///|
fn read_u32_le(pkt : FixedArray[Byte], off : Int32) -> UInt32 {
  pkt[off].to_uint() |
  (pkt[off + 1].to_uint() << 8) |
  (pkt[off + 2].to_uint() << 16) |
  (pkt[off + 3].to_uint() << 24)
}

///|
fn count_quads_in_packet(pkt : FixedArray[Byte]) -> UInt32 {
  read_u32_le(pkt, 32)
}

///|
test "M1.2 Exit Gate 1: PaintPatch/StateMask zero-view hover/active, Disabled gate, Tab focus outline, StyleTable GC, and on_scroll_settled" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let rt = @element.Runtime::new(
    m12_app(),
    {
      theme_idx: 0,
      clicks: 0,
      last_btn: 0,
      settled_x: 0.0,
      settled_y: 0.0,
      settled_count: 0,
      disable_second: true,
    },
    400.0,
    400.0,
    2.0,
  )
  let mut last_pkt : FixedArray[Byte] = FixedArray::make(0, b'\x00')
  let capture_submit = fn(p : FixedArray[Byte]) -> @engine.SubmitResult {
    last_pkt = p
    Accepted
  }
  assert_eq(rt.frame([], 1000UL, shaper, capture_submit), Some(Accepted))
  assert_eq(rt.stats(), (1, 1, 1))
  let kids = rt.scene().children_ids(rt.scene().root_id())
  let btn_a = kids[0]
  let btn_b = kids[1]
  let btn_c = kids[2]
  let base_quad_count = count_quads_in_packet(last_pkt)
  let initial_styles = rt.scene().style_table_live_count()
  assert_true(initial_styles > 0)

  // 1. Hover over btn_a -> StateMask::hover, resolved bg changes, ZERO view/layout reruns!
  assert_eq(
    rt.frame(
      [Pointer(1U, 2000UL, 0U, Move, Primary, 0U, 20.0, 20.0)],
      2000UL,
      shaper,
      capture_submit,
    ),
    Some(Accepted),
  )
  assert_eq(rt.stats(), (1, 1, 2))
  assert_eq(rt.scene().hovered_id(), btn_a)
  assert_eq(rt.scene().node_state_mask(btn_a), @engine.StateMask::hover())
  assert_eq(
    rt.scene().resolved_paint(btn_a).unwrap().bg,
    @nb.Color::rgb(60, 80, 120),
  )

  // 2. Press btn_a -> Active|Hover, Active declared first wins on bg, still ZERO view/layout reruns!
  assert_eq(
    rt.frame(
      [Pointer(1U, 2500UL, 1U, Down, Primary, 0U, 20.0, 20.0)],
      2500UL,
      shaper,
      capture_submit,
    ),
    Some(Accepted),
  )
  assert_eq(rt.stats(), (1, 1, 3))
  assert_eq(
    rt.scene().node_state_mask(btn_a),
    @engine.StateMask::hover().or(@engine.StateMask::active()),
  )
  assert_eq(
    rt.scene().resolved_paint(btn_a).unwrap().bg,
    @nb.Color::rgb(90, 130, 200),
  )
  // Release outside btn_a -> no click, Active clears, zero view reruns
  assert_eq(
    rt.frame(
      [Pointer(1U, 3000UL, 1U, Up, Primary, 0U, 300.0, 300.0)],
      3000UL,
      shaper,
      capture_submit,
    ),
    Some(Accepted),
  )
  assert_eq(rt.state().clicks, 0)
  assert_eq(rt.stats(), (1, 1, 4))

  // 3. Disabled gate on btn_b (y = 50..90): hover & click MUST be suppressed; state stays Disabled
  assert_eq(rt.scene().node_state_mask(btn_b), @engine.StateMask::disabled())
  assert_eq(
    rt.scene().resolved_paint(btn_b).unwrap().bg,
    @nb.Color::rgb(100, 100, 100),
  )
  let _ = rt.frame(
    [
      Pointer(1U, 3500UL, 0U, Move, Primary, 0U, 20.0, 60.0),
      Pointer(1U, 3600UL, 2U, Down, Primary, 0U, 20.0, 60.0),
      Pointer(1U, 3700UL, 2U, Up, Primary, 0U, 20.0, 60.0),
    ],
    3800UL,
    shaper,
    capture_submit,
  )
  assert_eq(rt.state().clicks, 0)
  assert_eq(rt.scene().hovered_id(), @engine.StableId::invalid())
  assert_eq(rt.scene().node_state_mask(btn_b), @engine.StateMask::disabled())

  // Step 2's Down on focusable btn_a focused it with focus_visible=false; clicking empty area blurs it.
  assert_eq(rt.scene().focused_id(), btn_a)
  assert_false(rt.scene().is_focus_visible())
  let _ = rt.frame(
    [
      Pointer(1U, 3900UL, 3U, Down, Primary, 0U, 350.0, 350.0),
      Pointer(1U, 3950UL, 3U, Up, Primary, 0U, 350.0, 350.0),
    ],
    3950UL,
    shaper,
    capture_submit,
  )
  assert_eq(rt.scene().focused_id(), @engine.StableId::invalid())

  // 4. Tab traversal consuming HostEvent::Key.chord (skips disabled btn_b; IME composing ignored)
  // composing_before=true MUST NOT steal Tab
  let _ = rt.frame(
    [Key(1U, 4000UL, 48U, 0U, Down, true, false, 0U, 0UL, "\t", [])],
    4000UL,
    shaper,
    capture_submit,
  )
  assert_eq(rt.scene().focused_id(), @engine.StableId::invalid())

  // Tab #1 -> focuses btn_a with focus_visible=true, emits +1 non-layout outline Quad, zero view/layout!
  let before_layout_a = rt.scene().layout_rect(btn_a)
  assert_eq(
    rt.frame(
      [Key(1U, 4100UL, 48U, 0U, Down, false, false, 0U, 0UL, "\t", [])],
      4100UL,
      shaper,
      capture_submit,
    ),
    Some(Accepted),
  )
  assert_eq(rt.stats().0, 1) // view_runs STILL 1
  assert_eq(rt.stats().1, 1) // layout_runs STILL 1
  assert_eq(rt.scene().focused_id(), btn_a)
  assert_true(rt.scene().is_focus_visible())
  assert_eq(rt.scene().layout_rect(btn_a), before_layout_a)
  assert_eq(count_quads_in_packet(last_pkt), base_quad_count + 1U)
  // Decode the emitted non-layout outline Quad (quad index 1, immediately after btn_a body quad 0):
  // verify fill.a == 0, shadow.a == 0, border_rgba == focus_c (#38BDF8), and border_width > 0.
  let quad_off = read_u32_le(last_pkt, 40).reinterpret_as_int()
  let oq_off = quad_off + 64
  let oq_fill = read_u32_le(last_pkt, oq_off + 32)
  let oq_border = read_u32_le(last_pkt, oq_off + 36)
  let oq_bw = Float::reinterpret_from_uint(read_u32_le(last_pkt, oq_off + 40))
  let oq_shadow = read_u32_le(last_pkt, oq_off + 48)
  assert_eq(oq_fill & 0xFF000000U, 0U)
  assert_eq(oq_shadow & 0xFF000000U, 0U)
  assert_eq(oq_border, @nb.Color::rgb(56, 189, 248).0)
  assert_eq(oq_bw, 4.0) // 2.0pt * 2.0x scale

  // Hover btn_a while focused -> per-property resolution composes hover bg AND focus outline!
  let _ = rt.frame(
    [Pointer(1U, 4200UL, 0U, Move, Primary, 0U, 20.0, 20.0)],
    4200UL,
    shaper,
    capture_submit,
  )
  let rp_a = rt.scene().resolved_paint(btn_a).unwrap()
  assert_eq(rp_a.bg, @nb.Color::rgb(60, 80, 120))
  assert_eq(rp_a.outline_width_pt, 2.0)

  // Tab #2 -> skips disabled btn_b, lands directly on btn_c!
  let _ = rt.frame(
    [Key(1U, 4300UL, 48U, 0U, Down, false, false, 0U, 0UL, "\t", [])],
    4300UL,
    shaper,
    capture_submit,
  )
  assert_eq(rt.scene().focused_id(), btn_c)

  // Shift+Tab -> wraps back to btn_a (skipping disabled btn_b)
  let _ = rt.frame(
    [
      Key(
        1U,
        4400UL,
        48U,
        @engine.mod_shift,
        Down,
        false,
        false,
        0U,
        0UL,
        "\t",
        [],
      ),
    ],
    4400UL,
    shaper,
    capture_submit,
  )
  assert_eq(rt.scene().focused_id(), btn_a)

  // 5. StyleTable pure structural hash + slot refcount GC across 10 Theme switches (0 leaks!)
  for t = 0; t < 10; t = t + 1 {
    rt.dispatch_msg(M12SwitchTheme)
    let _ = rt.frame([], 5000UL + t.to_uint64() * 100UL, shaper, capture_submit)
  }
  assert_eq(rt.scene().style_table_live_count(), initial_styles)
  assert_eq(rt.state().last_btn, 0)
  assert_eq(rt.state().settled_x, 0.0)

  // 6. on_scroll_settled fires once discrete inertia stops (and hover is suppressed during inertia)
  // Scroller starts at y = 3*(40+10) = 150..230
  let _ = rt.frame(
    [
      Pointer(1U, 7000UL, 0U, Move, Primary, 0U, 20.0, 20.0),
      Scroll(1U, 7100UL, None, None, false, 0U, 50.0, 180.0, 0.0, 20.0),
    ],
    7100UL,
    shaper,
    capture_submit,
  )
  assert_true(rt.scene().has_active_scroll_inertia())
  // Hover MUST be suppressed while scroll inertia is active
  assert_eq(rt.scene().hovered_id(), @engine.StableId::invalid())
  let mut now = 7100UL
  let mut steps = 0
  while rt.scene().has_active_scroll_inertia() && steps < 200 {
    now = now + 16_000_000UL
    let _ = rt.frame([], now, shaper, capture_submit)
    steps = steps + 1
  }
  assert_false(rt.scene().has_active_scroll_inertia())
  assert_eq(rt.state().settled_count, 1)
  assert_true(rt.state().settled_y > (20.0 : Float))

  // Trackpad slow drag & lift (no momentum): deferred 32ms grace window prevents premature settle
  let t_end = now + 2000UL
  let _ = rt.frame(
    [
      Scroll(1U, now + 1000UL, Changed, None, true, 0U, 50.0, 180.0, 0.0, 15.0),
      Scroll(1U, t_end, Ended, None, true, 0U, 50.0, 180.0, 0.0, 0.0),
    ],
    t_end,
    shaper,
    capture_submit,
  )
  // Immediately after finger lift: grace window active, NOT prematurely settled
  assert_eq(rt.state().settled_count, 1)
  assert_true(rt.needs_tick())
  // After 40ms with no OS momentum: settles exactly once and returns to idle
  let t_grace = t_end + 40_000_000UL
  let _ = rt.frame([], t_grace, shaper, capture_submit)
  assert_eq(rt.state().settled_count, 2)
  assert_true(rt.state().settled_y > (35.0 : Float))
  assert_false(rt.scene().has_pending_scroll_settle())

  // Trackpad flick: finger lift Ended followed by OS Momentum(Began -> Changed -> Ended)
  // MUST fire on_scroll_settled ONLY ONCE at final Momentum(Ended), NEVER mid-scroll!
  let t_f1 = t_grace + 10_000_000UL
  let _ = rt.frame(
    [
      Scroll(1U, t_f1, Changed, None, true, 0U, 50.0, 180.0, 0.0, 10.0),
      Scroll(
        1U,
        t_f1 + 4_000_000UL,
        Ended,
        None,
        true,
        0U,
        50.0,
        180.0,
        0.0,
        0.0,
      ),
    ],
    t_f1 + 4_000_000UL,
    shaper,
    capture_submit,
  )
  assert_eq(rt.state().settled_count, 2) // 0 premature settles on lift!
  let _ = rt.frame(
    [
      Scroll(
        1U,
        t_f1 + 12_000_000UL,
        None,
        Began,
        true,
        0U,
        50.0,
        180.0,
        0.0,
        12.0,
      ),
      Scroll(
        1U,
        t_f1 + 20_000_000UL,
        None,
        Changed,
        true,
        0U,
        50.0,
        180.0,
        0.0,
        8.0,
      ),
    ],
    t_f1 + 20_000_000UL,
    shaper,
    capture_submit,
  )
  assert_eq(rt.state().settled_count, 2) // still 0 during coasting
  assert_false(rt.scene().has_pending_scroll_settle())
  let _ = rt.frame(
    [
      Scroll(
        1U,
        t_f1 + 36_000_000UL,
        None,
        Ended,
        true,
        0U,
        50.0,
        180.0,
        0.0,
        2.0,
      ),
    ],
    t_f1 + 36_000_000UL,
    shaper,
    capture_submit,
  )
  assert_eq(rt.state().settled_count, 3) // fired ONCE at final resting position!
}

///|
priv struct RegState {
  clicks : Int32
  insert_c : Bool
  a_settled : Int32
  c_settled : Int32
}

///|
priv enum RegMsg {
  RegClick
  RegInsertC
  RegSettledA
  RegSettledC
}

///|
test "M1.2 review regressions: canonical PaintPatch +Inf isolation, nested hover/focusable child click pass-through, and Accepted slot-shift scroll settle" {
  let shaper = @engine.DeterministicMetricsShaper::new()

  // 1. Codex P1: raw struct literal { ..patch().opacity(0.0), opacity: +Inf } must NEVER poison sibling opacity(0.0)
  let inf_f : Float = (1.0 : Float) / (0.0 : Float)
  let raw_inf_patch : @engine.PaintPatch = {
    ..@element.patch().opacity(0.0),
    opacity: inf_f,
  }
  let clean_zero_patch = @element.patch().opacity(0.0)
  let arena = @engine.FrameArena::new()
  let scene = @engine.Scene::new()
  let root : @element.Element[Unit] = @element.div()
    .w_pt(200.0)
    .h_pt(200.0)
    .child(
      @element.div()
      .w_pt(50.0)
      .h_pt(50.0)
      .bg(@nb.Color::rgb(255, 0, 0))
      .state(@engine.StateMask::disabled(), raw_inf_patch),
    )
    .child(
      @element.div()
      .w_pt(50.0)
      .h_pt(50.0)
      .bg(@nb.Color::rgb(255, 0, 0))
      .disabled()
      .state(@engine.StateMask::disabled(), clean_zero_patch),
    )
  let _ = @element.lower(root, arena)
  scene.reconcile(arena)
  let kids = scene.children_ids(scene.root_id())
  assert_eq(scene.resolved_paint(kids[1]).unwrap().opacity, (0.0 : Float))
  // Direct resolve_paint_props with raw +Inf also canonicalizes to 0.0
  let direct = @engine.resolve_paint_props(
    None,
    [{ mask: @engine.StateMask::disabled(), patch: raw_inf_patch, }],
    @engine.state_disabled,
  )
  assert_eq(direct.opacity, (0.0 : Float))

  // 2. Claude P1-1 & P1-2: nested .hover_bg / .focusable children preserve parent on_click,
  // and inserting an earlier on_scroll_settled node mid-inertia + Accepted still dispatches to node A!
  let reg_app : @element.App[RegState, RegMsg] = {
    update: fn(s, m) {
      match m {
        RegClick => { ..s, clicks: s.clicks + 1, }
        RegInsertC => { ..s, insert_c: true, }
        RegSettledA => { ..s, a_settled: s.a_settled + 1, }
        RegSettledC => { ..s, c_settled: s.c_settled + 1, }
      }
    },
    view: fn(s) {
      let btn_with_hover_child = @element.div()
        .key_str("parent-hover")
        .w_pt(100.0)
        .h_pt(40.0)
        .on_click(RegClick)
        .child(
          @element.div()
          .key_str("hover-child")
          .w_pt(100.0)
          .h_pt(40.0)
          .hover_bg(@nb.Color::rgb(80, 90, 100)),
        )
      let btn_with_focus_child = @element.div()
        .key_str("parent-focus")
        .w_pt(100.0)
        .h_pt(40.0)
        .on_click(RegClick)
        .child(
          @element.div()
          .key_str("focus-child")
          .w_pt(100.0)
          .h_pt(40.0)
          .focusable(),
        )
      let scroller_c : @element.Element[RegMsg]? = if s.insert_c {
        Some(
          @element.div()
          .key_str("scroller-c")
          .w_pt(100.0)
          .h_pt(40.0)
          .overflow(Clip)
          .on_scroll_settled(fn(_, _) { RegSettledC })
          .child(@element.div().w_pt(80.0).h_pt(200.0).flex_shrink(0.0)),
        )
      } else {
        None
      }
      let scroller_a = @element.div()
        .key_str("scroller-a")
        .w_pt(100.0)
        .h_pt(60.0)
        .overflow(Clip)
        .on_scroll_settled(fn(_, _) { RegSettledA })
        .child(@element.div().w_pt(80.0).h_pt(300.0).flex_shrink(0.0))
      @element.div()
      .key_str("reg-root")
      .w_pt(200.0)
      .h_pt(300.0)
      .child(btn_with_hover_child)
      .child(btn_with_focus_child)
      .child_opt(scroller_c)
      .child(scroller_a)
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(
    reg_app,
    { clicks: 0, insert_c: false, a_settled: 0, c_settled: 0, },
    200.0,
    300.0,
    1.0,
  )
  let _ = rt.frame([], 1000UL, shaper, fn(_) { Accepted })
  // Click on hover-child (y=20) -> parent clicks=1
  let _ = rt.frame(
    [
      Pointer(1U, 2000UL, 1U, Down, Primary, 0U, 20.0, 20.0),
      Pointer(1U, 2100UL, 1U, Up, Primary, 0U, 20.0, 20.0),
    ],
    2100UL,
    shaper,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().clicks, 1)
  // Click on focus-child (y=60) -> parent clicks=2 AND focus-child gets focus
  let _ = rt.frame(
    [
      Pointer(1U, 3000UL, 2U, Down, Primary, 0U, 20.0, 60.0),
      Pointer(1U, 3100UL, 2U, Up, Primary, 0U, 20.0, 60.0),
    ],
    3100UL,
    shaper,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().clicks, 2)
  assert_true(rt.scene().focused_id().is_present())

  // Start discrete scroll inertia on scroller-a (y=80..140)
  let _ = rt.frame(
    [Scroll(1U, 4000UL, None, None, false, 0U, 20.0, 100.0, 0.0, 20.0)],
    4000UL,
    shaper,
    fn(_) { Accepted },
  )
  assert_true(rt.scene().has_active_scroll_inertia())
  // Mid-inertia background Msg inserts scroller-c BEFORE scroller-a and commits Accepted!
  rt.dispatch_msg(RegInsertC)
  let _ = rt.frame([], 4_016_000UL, shaper, fn(_) { Accepted })
  // Finish inertia ticks
  let mut t = 4_016_000UL
  let mut steps = 0
  while rt.scene().has_active_scroll_inertia() && steps < 200 {
    t = t + 16_000_000UL
    let _ = rt.frame([], t, shaper, fn(_) { Accepted })
    steps = steps + 1
  }
  assert_eq(rt.state().a_settled, 1)
  assert_eq(rt.state().c_settled, 0)

  // 3. Codex Round 2 P1: switching from scroller-a (y=120..180) to scroller-c (y=80..120)
  // within the 32ms precise grace window MUST settle scroller-a instead of dropping it!
  let base_t = t + 100_000_000UL
  let _ = rt.frame(
    [
      Scroll(
        1U,
        base_t + 1_000_000UL,
        Changed,
        None,
        true,
        0U,
        20.0,
        140.0,
        0.0,
        12.0,
      ),
      Scroll(
        1U,
        base_t + 2_000_000UL,
        Ended,
        None,
        true,
        0U,
        20.0,
        140.0,
        0.0,
        0.0,
      ),
    ],
    base_t + 2_000_000UL,
    shaper,
    fn(_) { Accepted },
  )
  assert_true(rt.scene().has_pending_scroll_settle())
  // 20ms later (< 32ms grace): user starts a new gesture on scroller-c (y=80..120)
  let _ = rt.frame(
    [
      Scroll(
        1U,
        base_t + 22_000_000UL,
        Began,
        None,
        true,
        0U,
        20.0,
        100.0,
        0.0,
        10.0,
      ),
      Scroll(
        1U,
        base_t + 24_000_000UL,
        Ended,
        None,
        true,
        0U,
        20.0,
        100.0,
        0.0,
        0.0,
      ),
    ],
    base_t + 24_000_000UL,
    shaper,
    fn(_) { Accepted },
  )
  // Scroller-a settled immediately when scroller-c started its new gesture!
  assert_eq(rt.state().a_settled, 2)
  assert_eq(rt.state().c_settled, 0)
  // After grace expires for scroller-c: scroller-c settles too!
  let _ = rt.frame([], base_t + 100_000_000UL, shaper, fn(_) { Accepted })
  assert_eq(rt.state().a_settled, 2)
  assert_eq(rt.state().c_settled, 1)

  // 4. Codex Round 3 P1-①: momentum starts on scroller-a then pointer shifts to scroller-c mid-momentum
  let t4 = base_t + 200_000_000UL
  let _ = rt.frame(
    [
      Scroll(
        1U,
        t4 + 1_000_000UL,
        Changed,
        None,
        true,
        0U,
        20.0,
        140.0,
        0.0,
        10.0,
      ),
      Scroll(1U, t4 + 2_000_000UL, Ended, None, true, 0U, 20.0, 140.0, 0.0, 0.0),
      Scroll(
        1U,
        t4 + 12_000_000UL,
        None,
        Began,
        true,
        0U,
        20.0,
        140.0,
        0.0,
        8.0,
      ),
      Scroll(
        1U,
        t4 + 20_000_000UL,
        None,
        Changed,
        true,
        0U,
        20.0,
        100.0,
        0.0,
        8.0,
      ),
      Scroll(
        1U,
        t4 + 24_000_000UL,
        None,
        Ended,
        true,
        0U,
        20.0,
        100.0,
        0.0,
        2.0,
      ),
    ],
    t4 + 24_000_000UL,
    shaper,
    fn(_) { Accepted },
  )
  let _ = rt.frame([], t4 + 100_000_000UL, shaper, fn(_) { Accepted })
  assert_eq(rt.state().a_settled, 3)
  assert_eq(rt.state().c_settled, 2)

  // 5. Codex Round 3 P1-②: scroller-a scrolls to bottom -> Ended (32ms grace) -> zero-delta discrete
  // wheel hits scroller-a at bottom 12ms later -> scroller-a MUST still settle (never stranded)!
  let t5 = t4 + 200_000_000UL
  let _ = rt.frame(
    [
      Scroll(
        1U,
        t5 + 1_000_000UL,
        Changed,
        None,
        true,
        0U,
        20.0,
        140.0,
        0.0,
        500.0,
      ),
      Scroll(1U, t5 + 2_000_000UL, Ended, None, true, 0U, 20.0, 140.0, 0.0, 0.0),
    ],
    t5 + 2_000_000UL,
    shaper,
    fn(_) { Accepted },
  )
  assert_true(rt.scene().has_pending_scroll_settle())
  let _ = rt.frame(
    [
      Scroll(
        1U,
        t5 + 14_000_000UL,
        None,
        None,
        false,
        0U,
        20.0,
        140.0,
        0.0,
        20.0,
      ),
    ],
    t5 + 14_000_000UL,
    shaper,
    fn(_) { Accepted },
  )
  let _ = rt.frame([], t5 + 100_000_000UL, shaper, fn(_) { Accepted })
  assert_eq(rt.state().a_settled, 4)

  // 6. Codex Round 4 P1: phaseless pixel-unit mouse wheel (precise=true, phase=None, momentum=None)
  // renews grace timer on consecutive ticks and settles ONCE after idle grace expires!
  let t6 = t5 + 200_000_000UL
  let _ = rt.frame(
    [
      Scroll(
        1U,
        t6 + 1_000_000UL,
        None,
        None,
        true,
        0U,
        20.0,
        140.0,
        0.0,
        -10.0,
      ),
    ],
    t6 + 1_000_000UL,
    shaper,
    fn(_) { Accepted },
  )
  assert_true(rt.scene().has_pending_scroll_settle())
  assert_eq(rt.state().a_settled, 4)
  // Second tick 15ms later renews timer without prematurely settling
  let _ = rt.frame(
    [
      Scroll(
        1U,
        t6 + 16_000_000UL,
        None,
        None,
        true,
        0U,
        20.0,
        140.0,
        0.0,
        -10.0,
      ),
    ],
    t6 + 16_000_000UL,
    shaper,
    fn(_) { Accepted },
  )
  assert_eq(rt.state().a_settled, 4)
  // 40ms after last tick: settles once and returns to idle
  let _ = rt.frame([], t6 + 60_000_000UL, shaper, fn(_) { Accepted })
  assert_eq(rt.state().a_settled, 5)
  assert_false(rt.scene().has_pending_scroll_settle())
}

///|
test "Full-repo audit regressions: padded text no false wrap, Auto-width Pct basis parity, ancestor-chain Hover, and negative radius clamp" {
  // 1. Claude P1-A: padded intrinsic-width text must stay 1 line (no 1-ulp false wrap)
  let sh = @engine.DeterministicMetricsShaper::new()
  let arena = @engine.FrameArena::new()
  let scene = @engine.Scene::new()
  let padded_row : @element.Element[Unit] = @element.div()
    .row()
    .w_pt(300.0)
    .h_pt(100.0)
    .child(@element.text("Hi", size_pt=18.0).padding(6.0))
  let _ = @element.lower(padded_row, arena)
  scene.reconcile(arena)
  scene.layout(300.0, 100.0, sh)
  let row_kids = scene.children_ids(scene.root_id())
  let sp = scene.shaped_paragraph(row_kids[0]).unwrap()
  assert_eq(sp.lines.length(), 1)
  let lr = scene.layout_rect(row_kids[0]).unwrap()
  assert_true(lr.content_h <= lr.h)

  // 2. Claude P1-B: Auto-width parent with Pct(50) text child keeps consistent measure & layout height
  let arena2 = @engine.FrameArena::new()
  let scene2 = @engine.Scene::new()
  let auto_col : @element.Element[Unit] = @element.div()
    .w_pt(400.0)
    .h_pt(300.0)
    .align_items(Start)
    .child(
      @element.div().child(
        @element.text("123456789012345678901234567890", size_pt=14.0).w(
          Pct(50.0),
        ),
      ),
    )
    .child(@element.div().w_pt(50.0).h_pt(20.0))
  let _ = @element.lower(auto_col, arena2)
  scene2.reconcile(arena2)
  scene2.layout(400.0, 300.0, sh)
  let col_kids = scene2.children_ids(scene2.root_id())
  let card_r = scene2.layout_rect(col_kids[0]).unwrap()
  let card_text_id = scene2.children_ids(col_kids[0])[0]
  let text_r = scene2.layout_rect(card_text_id).unwrap()
  let sib_r = scene2.layout_rect(col_kids[1]).unwrap()
  assert_true(card_r.h >= text_r.content_h)
  assert_true(sib_r.y >= card_r.y + card_r.h)

  // 3. Claude P1-C: ancestor-chain Hover preserves parent button hover_bg when hovering child label
  // that carries its own unrelated StateDelta (e.g. .state(Disabled, text_color))
  let hover_c = @nb.Color::rgb(64, 96, 160)
  let hover_app : @element.App[Unit, Unit] = {
    update: fn(_, _) { () },
    view: fn(_) {
      @element.div()
      .w_pt(200.0)
      .h_pt(100.0)
      .child(
        @element.div()
        .key_str("anc-btn")
        .w_pt(120.0)
        .h_pt(44.0)
        .bg(@nb.Color::rgb(20, 30, 40))
        .radius(-8.0) // Also verify negative radius is clamped to 0.0 in encoded packet
        .hover_bg(hover_c)
        .on_click(())
        .child(
          @element.text("Label", size_pt=14.0).state(
            @engine.StateMask::disabled(),
            @element.patch().text_color(@nb.Color::rgb(120, 120, 120)),
          ),
        ),
      )
    },
    on_host: fn(_) { None },
  }
  let mut last_pkt : FixedArray[Byte] = FixedArray::make(0, b'\x00')
  let rt = @element.Runtime::new(hover_app, (), 200.0, 100.0, 1.0)
  let _ = rt.frame([], 1000UL, sh, fn(p) {
    last_pkt = p
    Accepted
  })
  // Negative radius on quad 0 must be clamped to 0.0 (offset 16..32 inside quad)
  let q_off = read_u32_le(last_pkt, 40).reinterpret_as_int()
  assert_eq(
    Float::reinterpret_from_uint(read_u32_le(last_pkt, q_off + 16)),
    0.0,
  )
  // Move pointer directly onto the inner styled Text label -> parent button MUST stay Hovered!
  let _ = rt.frame(
    [Pointer(1U, 2000UL, 0U, Move, Primary, 0U, 20.0, 10.0)],
    2000UL,
    sh,
    fn(p) {
      last_pkt = p
      Accepted
    },
  )
  let btn_id = rt.scene().children_ids(rt.scene().root_id())[0]
  assert_true(
    rt.scene().node_state_mask(btn_id).contains(@engine.StateMask::hover()),
  )
  assert_eq(rt.scene().resolved_paint(btn_id).unwrap().bg, hover_c)

  // 4. Flex-shrunk explicit-width Text & Box+Pct(50) re-measurement parity (forced_w source fix):
  // Column(200) > Row(Auto h, Start) > text("a"*30).w(Pt(300)) + sibling
  let arena3 = @engine.FrameArena::new()
  let scene3 = @engine.Scene::new()
  let shrink_text_col : @element.Element[Unit] = @element.div()
    .w_pt(200.0)
    .h_pt(300.0)
    .child(
      @element.div()
      .row()
      .align_items(Start)
      .child(
        @element.text("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", size_pt=14.0).w_pt(
          300.0,
        ),
      ),
    )
    .child(@element.div().w_pt(50.0).h_pt(20.0))
  let _ = @element.lower(shrink_text_col, arena3)
  scene3.reconcile(arena3)
  scene3.layout(200.0, 300.0, sh)
  let c3_kids = scene3.children_ids(scene3.root_id())
  let row3_r = scene3.layout_rect(c3_kids[0]).unwrap()
  let txt3_id = scene3.children_ids(c3_kids[0])[0]
  let txt3_r = scene3.layout_rect(txt3_id).unwrap()
  let sib3_r = scene3.layout_rect(c3_kids[1]).unwrap()
  assert_eq(txt3_r.w, (200.0 : Float))
  assert_eq(scene3.shaped_paragraph(txt3_id).unwrap().lines.length(), 2)
  assert_true(row3_r.h >= txt3_r.content_h)
  assert_eq(txt3_r.h, txt3_r.content_h)
  assert_true(sib3_r.y >= row3_r.y + txt3_r.content_h)

  // Column(200) > Row(Auto h, Start) > Box.w(Pt(300)) > text("a"*30).w(Pct(50)) + sibling
  let arena4 = @engine.FrameArena::new()
  let scene4 = @engine.Scene::new()
  let shrink_box_col : @element.Element[Unit] = @element.div()
    .w_pt(200.0)
    .h_pt(300.0)
    .child(
      @element.div()
      .row()
      .align_items(Start)
      .child(
        @element.div()
        .w_pt(300.0)
        .child(
          @element.text("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", size_pt=14.0).w(
            Pct(50.0),
          ),
        ),
      ),
    )
    .child(@element.div().w_pt(50.0).h_pt(20.0))
  let _ = @element.lower(shrink_box_col, arena4)
  scene4.reconcile(arena4)
  scene4.layout(200.0, 300.0, sh)
  let c4_kids = scene4.children_ids(scene4.root_id())
  let row4_r = scene4.layout_rect(c4_kids[0]).unwrap()
  let box4_id = scene4.children_ids(c4_kids[0])[0]
  let box4_r = scene4.layout_rect(box4_id).unwrap()
  let txt4_id = scene4.children_ids(box4_id)[0]
  let txt4_r = scene4.layout_rect(txt4_id).unwrap()
  let sib4_r = scene4.layout_rect(c4_kids[1]).unwrap()
  assert_eq(box4_r.w, (200.0 : Float))
  assert_eq(txt4_r.w, (100.0 : Float))
  assert_eq(scene4.shaped_paragraph(txt4_id).unwrap().lines.length(), 3)
  assert_true(box4_r.h >= txt4_r.content_h)
  assert_true(row4_r.h >= txt4_r.content_h)
  assert_true(sib4_r.y >= row4_r.y + txt4_r.content_h)

  // 5. Residual P1-A' (multi-line padded text 1-ulp reuse) & P1-B' (Auto -> Pct -> Pct basis parity)
  let arena5 = @engine.FrameArena::new()
  let scene5 = @engine.Scene::new()
  let ml_pad : @element.Element[Unit] = @element.div()
    .w_pt(75.3)
    .h_pt(300.0)
    .align_items(Start)
    .child(
      @element.text("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", size_pt=14.0).padding(3.3),
    )
  let _ = @element.lower(ml_pad, arena5)
  scene5.reconcile(arena5)
  scene5.layout(75.3, 300.0, sh)
  let t5_id = scene5.children_ids(scene5.root_id())[0]
  let t5_r = scene5.layout_rect(t5_id).unwrap()
  assert_true(t5_r.content_h <= t5_r.h)

  let arena6 = @engine.FrameArena::new()
  let scene6 = @engine.Scene::new()
  let nested_pct : @element.Element[Unit] = @element.div()
    .w_pt(300.0)
    .h_pt(300.0)
    .align_items(Start)
    .child(
      @element.div().child(
        @element.div()
        .w(Pct(51.0))
        .child(
          @element.text("123456789012345678901234567890", size_pt=14.0).w(
            Pct(66.0),
          ),
        ),
      ),
    )
  let _ = @element.lower(nested_pct, arena6)
  scene6.reconcile(arena6)
  scene6.layout(300.0, 300.0, sh)
  let auto_outer = scene6.children_ids(scene6.root_id())[0]
  let pct_mid = scene6.children_ids(auto_outer)[0]
  let pct_leaf = scene6.children_ids(pct_mid)[0]
  let leaf6_r = scene6.layout_rect(pct_leaf).unwrap()
  let mid6_r = scene6.layout_rect(pct_mid).unwrap()
  assert_true(leaf6_r.content_h <= leaf6_r.h)
  assert_true(mid6_r.h >= leaf6_r.content_h)
}

///|
test "P2 cleanup regressions: -1 unconstrained text sentinel and Tab visibility filtering" {
  // 1. Degenerate width <= padding uses constrained 0.0 (NOT unconstrained -1.0)
  let sh = @engine.DeterministicMetricsShaper::new()
  assert_eq(sh.shape_paragraph("abc", 14.0, -1.0).lines.length(), 1)
  assert_eq(sh.shape_paragraph("abc", 14.0, 0.0).lines.length(), 3)
  let emoji0 = sh.shape_paragraph("🚀", 14.0, 0.0)
  assert_eq(emoji0.lines.length(), 1)
  assert_eq(emoji0.lines[0].utf16_len, 2)

  let csh = CountingShaper::new()
  let arena = @engine.FrameArena::new()
  let scene = @engine.Scene::new()
  let deg_tree : @element.Element[Unit] = @element.div()
    .w_pt(10.0)
    .h_pt(200.0)
    .child(@element.text("abc", size_pt=14.0).padding(8.0))
  let _ = @element.lower(deg_tree, arena)
  scene.reconcile(arena)
  scene.layout(10.0, 200.0, csh)
  let t_id = scene.children_ids(scene.root_id())[0]
  let t_sp = scene.shaped_paragraph(t_id).unwrap()
  let t_r = scene.layout_rect(t_id).unwrap()
  assert_eq(t_sp.lines.length(), 3)
  assert_eq(t_r.content_h, t_r.h)
  // Measure and layout_box agree on max_wq=0 -> exactly 1 shape call, 0 re-shapes
  assert_eq(csh.shape_calls, 1)

  // 2. Tab visibility filtering: skips 0-sized and off-screen clipped nodes; focuses once scrolled in
  let tab_app : @element.App[Unit, Unit] = {
    update: fn(_, _) { () },
    view: fn(_) {
      @element.div()
      .key_str("tab-root")
      .w_pt(200.0)
      .h_pt(200.0)
      .child(@element.div().key_str("vis-1").w_pt(100.0).h_pt(30.0).focusable())
      .child(@element.div().key_str("zero-w").w_pt(0.0).h_pt(30.0).focusable())
      .child(
        @element.div()
        .key_str("clip-box")
        .w_pt(100.0)
        .h_pt(40.0)
        .overflow(Clip)
        .child(@element.div().w_pt(80.0).h_pt(120.0).flex_shrink(0.0))
        .child(
          @element.div()
          .key_str("clipped-btn")
          .w_pt(80.0)
          .h_pt(30.0)
          .flex_shrink(0.0)
          .focusable(),
        ),
      )
      .child(@element.div().key_str("vis-2").w_pt(100.0).h_pt(30.0).focusable())
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(tab_app, (), 200.0, 200.0, 1.0)
  assert_eq(rt.frame([], 1000UL, sh, fn(_) { Accepted }), Some(Accepted))
  let kids = rt.scene().children_ids(rt.scene().root_id())
  let vis1 = kids[0]
  let clip_box = kids[2]
  let clipped_btn = rt.scene().children_ids(clip_box)[1]
  let vis2 = kids[3]

  // Tab #1 -> vis1; Tab #2 -> vis2 (skips zero-w and clipped-btn!); Tab #3 wraps to vis1
  let _ = rt.frame(
    [Key(1U, 2000UL, 48U, 0U, Down, false, false, 0U, 0UL, "\t", [])],
    2000UL,
    sh,
    fn(_) { Accepted },
  )
  assert_eq(rt.scene().focused_id(), vis1)
  let _ = rt.frame(
    [Key(1U, 3000UL, 48U, 0U, Down, false, false, 0U, 0UL, "\t", [])],
    3000UL,
    sh,
    fn(_) { Accepted },
  )
  assert_eq(rt.scene().focused_id(), vis2)
  let _ = rt.frame(
    [Key(1U, 4000UL, 48U, 0U, Down, false, false, 0U, 0UL, "\t", [])],
    4000UL,
    sh,
    fn(_) { Accepted },
  )
  assert_eq(rt.scene().focused_id(), vis1)

  // Scroll clip_box down by 110pt so clipped_btn enters the clip rect -> Tab now visits it!
  let _ = rt.frame(
    [Scroll(1U, 5000UL, None, None, false, 0U, 20.0, 75.0, 0.0, 110.0)],
    5000UL,
    sh,
    fn(_) { Accepted },
  )
  let _ = rt.frame(
    [Key(1U, 6000UL, 48U, 0U, Down, false, false, 0U, 0UL, "\t", [])],
    6000UL,
    sh,
    fn(_) { Accepted },
  )
  assert_eq(rt.scene().focused_id(), clipped_btn)

  // 3. Direct pre-publish Scene::apply_key also filters out 0-sized and clipped-out nodes
  let arena_pre = @engine.FrameArena::new()
  let scene_pre = @engine.Scene::new()
  let pre_root = (tab_app.view)(())
  let _ = @element.lower(pre_root, arena_pre)
  scene_pre.reconcile(arena_pre)
  scene_pre.layout(200.0, 200.0, sh)
  let pre_kids = scene_pre.children_ids(scene_pre.root_id())
  assert_true(scene_pre.apply_key(48U, 0U, Down, false, "\t"))
  assert_eq(scene_pre.focused_id(), pre_kids[0])
  assert_true(scene_pre.apply_key(48U, 0U, Down, false, "\t"))
  assert_eq(scene_pre.focused_id(), pre_kids[3])

  // 4. Hover-disabled consistency: when a hovered child flips to Disabled during reconcile,
  //    set_hovered(invalid) immediately clears parent HOVER as well (matches pointer-enter-disabled).
  let hover_dis_app : @element.App[Bool, Bool] = {
    update: fn(_, next) { next },
    view: fn(child_disabled) {
      @element.div()
      .key_str("hd-root")
      .w_pt(200.0)
      .h_pt(100.0)
      .child(
        @element.div()
        .key_str("hd-btn")
        .w_pt(120.0)
        .h_pt(40.0)
        .hover_bg(@nb.Color::rgb(60, 100, 180))
        .on_click(true)
        .child(
          @element.div()
          .key_str("hd-icon")
          .w_pt(40.0)
          .h_pt(40.0)
          .disabled(enabled=child_disabled)
          .hover_bg(@nb.Color::rgb(90, 140, 220)),
        ),
      )
    },
    on_host: fn(_) { None },
  }
  let rt_hd = @element.Runtime::new(hover_dis_app, false, 200.0, 100.0, 1.0)
  let _ = rt_hd.frame([], 1000UL, sh, fn(_) { Accepted })
  let _ = rt_hd.frame(
    [Pointer(1U, 2000UL, 0U, Move, Primary, 0U, 20.0, 20.0)],
    2000UL,
    sh,
    fn(_) { Accepted },
  )
  let hd_btn = rt_hd.scene().children_ids(rt_hd.scene().root_id())[0]
  assert_true(
    rt_hd.scene().node_state_mask(hd_btn).contains(@engine.StateMask::hover()),
  )
  rt_hd.dispatch_msg(true)
  let _ = rt_hd.frame([], 3000UL, sh, fn(_) { Accepted })
  assert_false(
    rt_hd.scene().node_state_mask(hd_btn).contains(@engine.StateMask::hover()),
  )
  assert_eq(rt_hd.scene().hovered_id(), @engine.StableId::invalid())
}
