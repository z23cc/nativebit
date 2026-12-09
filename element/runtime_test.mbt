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
  _shape_id,
) {
  self.release_calls = self.release_calls + 1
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
