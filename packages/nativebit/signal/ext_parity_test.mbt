///|
fn ext_parity_step_to_settle(
  driver : @signal.SceneDriver,
  start_ns : UInt64,
  step_ns~ : UInt64 = 8_000_000UL,
  max_frames~ : Int32 = 400,
) -> (Int32, UInt64) {
  let mut t = start_ns
  let mut frames = 0
  while driver.ext_needs_frame() && frames < max_frames {
    t = t + step_ns
    ignore(ext_frame(driver, t, Accepted))
    frames = frames + 1
  }
  (frames, t)
}

///|
priv struct MismatchedEpochPort {
  ep : UInt32
  mut released_id : UInt32
  mut released_ep : UInt32
}

///|
impl @engine.IconPort for MismatchedEpochPort with fn icon_epoch(self) {
  self.ep
}

///|
impl @engine.IconPort for MismatchedEpochPort with fn resolve_icon(self, _src) {
  Some({
    icon_id: 77U,
    icon_epoch: self.ep + 1U,
    width_pt: 16.0,
    height_pt: 16.0,
  })
}

///|
impl @engine.IconPort for MismatchedEpochPort with fn release_icon(
  self,
  icon_id,
  expected_epoch,
) {
  self.released_id = icon_id
  self.released_ep = expected_epoch
}

///|
test "ext_parity: 120Hz springs, mid-flight retarget continuity, config swap, and Retry isolation" {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=300.0,
    viewport_h=200.0,
  )
  let root = driver.mount_root(1UL).unwrap()
  let ext = @signal.WorkbenchExt::new(driver)
  let tx = root.scope().signal((0.0 : Float))
  let box_w = root.scope().signal((80.0 : Float))
  let opacity = root.scope().signal((1.0 : Float))
  let text_color = root.scope().signal(@nb.Color::rgb(255, 255, 255))

  let card = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    10UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(40.0)),
  )
  card.bind_layout(() => {
    @engine.LayoutStyle::default().with_w(Pt(box_w.get())).with_h(Pt(40.0))
  })
  card.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(59, 130, 246),
      opacity: opacity.get(),
    })
  })
  ext.bind_transform(card, () => {
    ..@engine.TransformStyle::default(),
    translate_x_pt: tx.get(),
  })
  let label = @signal.NodeHandle::text(
    root.scope(),
    driver.scene(),
    11UL,
    "hello",
  )
  root
  .scope()
  .effect(() => {
    ignore(
      driver
      .scene()
      .set_text_style(label.id(), {
        ..@engine.TextStyle::default(),
        color: text_color.get(),
      }),
    )
  })
  ignore(card.append(label))
  let static_sib = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    12UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(40.0)).with_h(Pt(20.0)),
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(16, 185, 129), },
  )
  ext.bind_transform(static_sib, () => {
    ..@engine.TransformStyle::default(),
    translate_x_pt: 12.0,
  })
  ignore(root.append(card))
  ignore(root.append(static_sib))
  ignore(
    ext.set_springs(card, [
      @engine.SpringSpec::new(TranslateX, @engine.SpringConfig::snappy()),
      @engine.SpringSpec::new(Opacity, @engine.SpringConfig::snappy()),
    ]),
  )
  ignore(
    ext.set_springs(label, [
      @engine.SpringSpec::new(TextColor, @engine.SpringConfig::snappy()),
    ]),
  )
  assert_true(ext.install())

  let mut t = 1_000_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  assert_eq(driver.scene().active_spring_count(), 0)
  assert_false(driver.ext_needs_frame())
  assert_true((ext.presented_rect(static_sib).unwrap().x - 12.0).abs() < 0.01)

  // A(0) -> B(100) at 120Hz; mid-flight retarget + config swap keeps C1 position continuity.
  tx.set(100.0)
  t = t + 8_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  assert_true(driver.scene().has_active_springs())
  assert_true(driver.ext_needs_frame())
  t = t + 8_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  t = t + 8_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  let x_before_retarget = ext.presented_rect(card).unwrap().x
  assert_true(x_before_retarget > 0.5 && x_before_retarget < 99.0)

  ignore(
    ext.set_springs(card, [
      @engine.SpringSpec::new(TranslateX, @engine.SpringConfig::bouncy()),
      @engine.SpringSpec::new(Opacity, @engine.SpringConfig::bouncy()),
    ]),
  )
  tx.set(0.0)
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  let x_after_retarget = ext.presented_rect(card).unwrap().x
  assert_true((x_after_retarget - x_before_retarget).abs() < 1.0e-3)

  let (frames, t_done) = ext_parity_step_to_settle(driver, t)
  assert_true(frames > 5 && frames < 350)
  assert_false(driver.ext_needs_frame())
  assert_eq(driver.scene().active_spring_count(), 0)
  assert_true(ext.presented_rect(card).unwrap().x.abs() < 0.01)

  // Same-generation relayout + Retry must NOT pollute presented_rect.
  box_w.set(150.0)
  t = t_done + 8_000_000UL
  assert_true(ext_frame(driver, t, Retry) is Staged(_))
  assert_true((ext.presented_rect(card).unwrap().w - 80.0).abs() < 0.01)
  // Retry keeps frame InFlight; accepting the held packet updates presented_rect.
  assert_true(ext_frame(driver, t + 8_000_000UL, Accepted) is HeldForRetry)
  driver.on_submit_result_ext(Accepted)
  assert_true((ext.presented_rect(card).unwrap().w - 150.0).abs() < 0.01)

  // Opacity & TextColor springs run and settle cleanly.
  opacity.set(0.2)
  text_color.set(@nb.Color::rgb(255, 0, 0))
  t = t + 16_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  assert_true(driver.scene().has_active_springs())
  let (_, _) = ext_parity_step_to_settle(driver, t)
  assert_false(driver.ext_needs_frame())
  let (base_pkt, _, _) = ext.last_accepted().unwrap()
  let quads = @engine.decode_packet(base_pkt).quads
  assert_true(quads.length() >= 1)
  assert_true(quads[0].fill.a() >= 45 && quads[0].fill.a() <= 58)
}

///|
test "ext_parity: occluded window pauses springs and exposed first frame does not prematurely retire retarget" {
  let (driver, root, card) = ext_fixture()
  let ext = @signal.WorkbenchExt::new(driver)
  let tx = root.scope().signal((0.0 : Float))
  ext.bind_transform(card, () => {
    ..@engine.TransformStyle::default(),
    translate_x_pt: tx.get(),
  })
  ignore(
    ext.set_springs(card, [
      @engine.SpringSpec::new(TranslateX, @engine.SpringConfig::snappy()),
    ]),
  )
  assert_true(ext.install())

  let mut t = 1_000_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))

  // A(0) -> B(60), then jump 5s so B reaches terminal awaiting accept, answered Retry.
  tx.set(60.0)
  t = t + 8_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  t = t + 5_000_000_000UL
  assert_true(ext_frame(driver, t, Retry) is Staged(_))
  assert_true(driver.scene().has_active_springs())

  // Window occluded: retires in-flight Retry, does NOT advance springs, ext_needs_frame == false.
  driver.set_occluded(true)
  assert_false(driver.ext_needs_frame())
  t = t + 8_000_000UL
  assert_eq(ext_frame(driver, t, Accepted), Unchanged)

  // Retarget B(60) -> C(120) while occluded; advancing clock while hidden must not draw or advance.
  tx.set(120.0)
  t = t + 5_000_000_000UL
  assert_eq(ext_frame(driver, t, Accepted), Unchanged)
  assert_false(driver.ext_needs_frame())

  // Expose at t_expose: first Accepted frame MUST NOT retire C prematurely and must time from expose.
  driver.set_occluded(false)
  t = t + 8_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  assert_true(driver.scene().has_active_springs())
  assert_true(driver.ext_needs_frame())
  let pr_expose = ext.presented_rect(card).unwrap()
  assert_true(pr_expose.x < 119.0)

  let (frames, _) = ext_parity_step_to_settle(driver, t)
  assert_true(frames > 3 && frames < 350)
  assert_false(driver.ext_needs_frame())
  assert_true((ext.presented_rect(card).unwrap().x - 120.0).abs() < 0.01)
}

///|
test "ext_parity: exiting layer exit collected on spring-terminal Accepted and layered root Move uses presented hover" {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=300.0,
    viewport_h=200.0,
  )
  let main_root = driver
    .mount_layered_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(200.0)),
    )
    .unwrap()
  let ext = @signal.WorkbenchExt::new(driver)

  // A shifted box inside the main root to verify layered-root Move uses presented hover.
  let shifted = @signal.NodeHandle::box(
    main_root.scope(),
    driver.scene(),
    10UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(40.0)).with_h(Pt(40.0)),
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(50, 80, 120), },
  )
  ext.bind_transform(
    shifted,
    () => { ..@engine.TransformStyle::default(), translate_x_pt: 120.0, },
    deltas=[
      {
        mask: @engine.StateMask::hover(),
        patch: @engine.TransformPatch::new().translate(120.0, 2.0),
      },
    ],
  )
  ignore(main_root.append(shifted))

  let open = main_root.scope().signal(true)
  let exit_done = Ref(0)
  let spec = @signal.LayerSpec::new(200UL, exit_phase=true)
  assert_true(
    driver.show_layer(
      main_root.scope(),
      () => open.get(),
      spec,
      (sc, layer_box) => {
        let body = @signal.NodeHandle::box(
          sc,
          driver.scene(),
          201UL,
          layout=@engine.LayoutStyle::default()
            .with_w(Pt(80.0))
            .with_h(Pt(40.0)),
        )
        body.bind_paint(() => {
          Some({
            ..@engine.PaintStyle::default(),
            bg: @nb.Color::rgb(30, 41, 59),
            opacity: if open.get() {
              1.0
            } else {
              0.0
            },
          })
        })
        ignore(
          ext.set_springs(body, [
            @engine.SpringSpec::new(Opacity, @engine.SpringConfig::snappy()),
          ]),
        )
        ignore(layer_box.append(body))
      },
      on_exit_done=() => exit_done.val += 1,
    ),
  )
  assert_true(ext.install())

  let mut t = 1_000_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  assert_eq(exit_done.val, 0)

  // Layered root Move hits presented rect (120..160), not logical (0..40).
  driver.push_pointer(10.0, 10.0, Move, now_ns=t)
  assert_true(driver.scene().hovered_id() != shifted.id())
  driver.push_pointer(135.0, 15.0, Move, now_ns=t + 1UL)
  assert_eq(driver.scene().hovered_id(), shifted.id())

  // Transition overlay Open -> Exiting: spring runs, exit_done must not fire yet.
  open.set(false)
  t = t + 8_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  assert_true(driver.scene().has_active_springs())
  assert_eq(exit_done.val, 0)

  // At terminal time the host first asks for the same packet again; the
  // resent packet's Accepted still retires the spring and collects the exit once.
  t = t + 5_000_000_000UL
  assert_true(ext_frame(driver, t, Retry) is Staged(_))
  assert_eq(exit_done.val, 0)
  driver.on_submit_result_ext(Accepted)
  // Next frame boundary drains the queued exit_done callback exactly once.
  t = t + 8_000_000UL
  ignore(ext_frame(driver, t, Accepted))
  assert_eq(exit_done.val, 1)
  assert_false(driver.scene().has_active_springs())
  t = t + 8_000_000UL
  ignore(ext_frame(driver, t, Accepted))
  assert_eq(exit_done.val, 1)
}

///|
test "ext_parity: IconPort resolve, NeedIconRefresh 2-stage + epoch recovery, unmount eviction, mismatched epoch" {
  let (driver, root, card) = ext_fixture()
  let port = @engine.DeterministicIconPort::new()
  let show = root.scope().signal(true)
  let ext = @signal.WorkbenchExt::new(
    driver,
    host_caps=@engine.host_cap_all,
    icon_port=port,
  )
  ext.bind_icon(card, () => {
    if show.get() {
      Some((SfSymbol("star.fill", 16.0, 1), @nb.Color::rgb(250, 204, 21)))
    } else {
      None
    }
  })
  assert_true(ext.install())

  let mut t = 1_000_000UL
  // First NeedIconRefresh: releases and re-resolves at current epoch, keeps icon cap.
  assert_true(ext_frame(driver, t, NeedIconRefresh) is Staged(_))
  assert_eq(ext.held_icons(), 0)
  assert_eq(port.live_icon_count(), 0)
  assert_eq(ext.effective_caps(), @engine.host_cap_all)
  assert_true(driver.needs_frame())

  t = t + 1_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  assert_eq(ext.held_icons(), 1)
  assert_eq(port.live_icon_count(), 1)
  assert_true(ext.last_accepted() is Some((_, Some(_), _)))

  // Two consecutive NeedIconRefresh: 1st re-resolves, 2nd drops r8_icon_atlas -> placeholder Accepted.
  driver.scene().mark_dirty(@engine.dirty_paint)
  t = t + 1_000_000UL
  assert_true(ext_frame(driver, t, NeedIconRefresh) is Staged(_))
  assert_eq(ext.effective_caps(), @engine.host_cap_all)
  t = t + 1_000_000UL
  assert_true(ext_frame(driver, t, NeedIconRefresh) is Staged(_))
  assert_eq(ext.effective_caps() & @engine.host_cap_r8_icon_atlas, 0U)
  t = t + 1_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  assert_true(ext.last_accepted() is Some((_, None, 0U)))

  // Port epoch bump restores r8_icon_atlas automatically on next frame.
  ignore(port.bump_icon_epoch())
  driver.scene().mark_dirty(@engine.dirty_paint)
  t = t + 1_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  assert_eq(ext.effective_caps(), @engine.host_cap_all)
  assert_true(ext.last_accepted() is Some((_, Some(_), _)))

  // Clearing icon evicts handle cleanly from IconPort.
  show.set(false)
  t = t + 1_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  assert_eq(ext.held_icons(), 0)
  assert_eq(port.live_icon_count(), 0)

  // Mismatched epoch returned by resolve_icon is released immediately with its actual epoch.
  let bad_port : MismatchedEpochPort = {
    ep: 5U,
    released_id: 0U,
    released_ep: 0U,
  }
  ext.set_icon_port(Some(bad_port))
  show.set(true)
  t = t + 1_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  assert_eq(bad_port.released_id, 77U)
  assert_eq(bad_port.released_ep, 6U)
  assert_eq(ext.held_icons(), 0)
  assert_true(ext.last_accepted() is Some((_, None, 0U)))

  // Switching to None port falls back to placeholder cleanly.
  ext.set_icon_port(None)
  t = t + 1_000_000UL
  assert_true(ext_frame(driver, t, Accepted) is Staged(_))
  assert_true(ext.last_accepted() is Some((_, None, 0U)))
}

///|
test "ext_parity: UnsupportedFeature cause isolation, cross-cap recovery, and active-spring halt" {
  // 1. UnsupportedFeature on icon -> epoch bump MUST NOT re-enable icon cap.
  let (d1, _r1, c1) = ext_fixture()
  let port1 = @engine.DeterministicIconPort::new()
  let ext1 = @signal.WorkbenchExt::new(
    d1,
    host_caps=@engine.host_cap_all,
    icon_port=port1,
  )
  ext1.bind_icon(c1, () => {
    Some((SfSymbol("star.fill", 16.0, 1), @nb.Color::rgb(255, 255, 255)))
  })
  assert_true(ext1.install())
  assert_true(ext_frame(d1, 1_000UL, UnsupportedFeature) is Staged(_))
  assert_eq(ext1.effective_caps() & @engine.host_cap_r8_icon_atlas, 0U)
  assert_true(d1.needs_frame())
  assert_true(ext_frame(d1, 2_000UL, Accepted) is Staged(_))
  ignore(port1.bump_icon_epoch())
  d1.scene().mark_dirty(@engine.dirty_paint)
  assert_true(ext_frame(d1, 3_000UL, Accepted) is Staged(_))
  assert_eq(ext1.effective_caps() & @engine.host_cap_r8_icon_atlas, 0U)
  assert_true(ext1.last_accepted() is Some((_, None, 0U)))

  // 2. Cross-cap recovery: NeedIconRefresh x2 strips icon cap -> rounded UnsupportedFeature
  //    strips rounded cap -> icon_epoch bump restores ONLY icon cap.
  let (d2, r2, c2) = ext_fixture()
  let port2 = @engine.DeterministicIconPort::new()
  let ext2 = @signal.WorkbenchExt::new(
    d2,
    host_caps=@engine.host_cap_rounded_clip | @engine.host_cap_r8_icon_atlas,
    icon_port=port2,
  )
  ext2.bind_icon(c2, () => {
    Some((SfSymbol("star.fill", 16.0, 1), @nb.Color::rgb(255, 255, 255)))
  })
  assert_true(ext2.install())
  assert_true(ext_frame(d2, 1_000UL, NeedIconRefresh) is Staged(_))
  assert_true(ext_frame(d2, 2_000UL, NeedIconRefresh) is Staged(_))
  assert_eq(ext2.effective_caps(), @engine.host_cap_rounded_clip)
  assert_true(ext_frame(d2, 3_000UL, Accepted) is Staged(_))

  let rbox = @signal.NodeHandle::box(
    r2.scope(),
    d2.scene(),
    30UL,
    layout={
      ..@engine.LayoutStyle::default().with_w(Pt(40.0)).with_h(Pt(40.0)),
      overflow: Clip,
    },
    paint={
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(30, 41, 59),
      radius: @nb.Corners::all(8.0),
    },
  )
  ignore(r2.append(rbox))
  ignore(d2.scene().set_control_flags(rbox.id(), @engine.ctrl_clip_rounded))
  assert_true(ext_frame(d2, 4_000UL, UnsupportedFeature) is Staged(_))
  assert_eq(ext2.effective_caps(), @engine.host_cap_none)
  assert_true(ext_frame(d2, 5_000UL, Accepted) is Staged(_))

  ignore(port2.bump_icon_epoch())
  d2.scene().mark_dirty(@engine.dirty_paint)
  assert_true(ext_frame(d2, 6_000UL, Accepted) is Staged(_))
  assert_eq(ext2.effective_caps(), @engine.host_cap_r8_icon_atlas)
  assert_true(ext2.last_accepted() is Some((_, Some(_), _)))

  // 3. Exhausted downgrade (caps=0) with an active spring halts immediately without 120Hz spin.
  let (d3, r3, c3) = ext_fixture()
  let ext3 = @signal.WorkbenchExt::new(d3, host_caps=0U)
  let tx3 = r3.scope().signal((0.0 : Float))
  ext3.bind_transform(c3, () => {
    ..@engine.TransformStyle::default(),
    translate_x_pt: tx3.get(),
  })
  ignore(
    ext3.set_springs(c3, [
      @engine.SpringSpec::new(TranslateX, @engine.SpringConfig::snappy()),
    ]),
  )
  assert_true(ext3.install())
  assert_true(ext_frame(d3, 1_000_000UL, Accepted) is Staged(_))
  tx3.set(80.0)
  assert_true(ext_frame(d3, 9_000_000UL, Accepted) is Staged(_))
  assert_true(d3.ext_needs_frame())
  assert_true(ext_frame(d3, 17_000_000UL, UnsupportedFeature) is Staged(_))
  assert_false(d3.needs_frame())
  assert_false(d3.ext_needs_frame())
  assert_eq(ext_frame(d3, 25_000_000UL, Accepted), Unchanged)
}

///|
test "ext_parity: poll_surfaces two-window independent tracking, zero-layout repaint, occlusion, destroy, and cap gate" {
  let port = @engine.MockSurfacePort::new()
  let sref = port.create(100, 60)

  let (da, ra, ca) = ext_fixture()
  let (db, rb, cb) = ext_fixture()
  let show_b = rb.scope().signal(true)
  let ext_a = @signal.WorkbenchExt::new(da, host_caps=@engine.host_cap_all)
  let ext_b = @signal.WorkbenchExt::new(db, host_caps=@engine.host_cap_all)
  let spec : @engine.SurfaceSpec = {
    surface: sref,
    fit: TopLeft1to1,
    straight_alpha: false,
  }
  ext_a.bind_surface(ca, () => Some(spec))
  ext_b.bind_surface(cb, () => if show_b.get() { Some(spec) } else { None })
  assert_true(ext_a.install())
  assert_true(ext_b.install())

  assert_true(ext_frame(da, 1_000UL, Accepted) is Staged(_))
  assert_true(ext_frame(db, 1_000UL, Accepted) is Staged(_))
  assert_true(ext_a.last_accepted() is Some((_, Some(_), _)))
  assert_true(ext_b.last_accepted() is Some((_, Some(_), _)))

  // Seed each window's private revision map, then verify idle polls return false.
  assert_true(ext_a.poll_surfaces(port))
  assert_true(ext_b.poll_surfaces(port))
  assert_true(ext_frame(da, 2_000UL, Accepted) is Staged(_))
  assert_true(ext_frame(db, 2_000UL, Accepted) is Staged(_))
  assert_false(ext_a.poll_surfaces(port))
  assert_false(ext_b.poll_surfaces(port))
  assert_false(da.needs_frame())
  assert_false(db.needs_frame())

  // Publish updates BOTH windows independently with ZERO extra layout runs.
  let lay_a0 = da.layout_runs()
  let lay_b0 = db.layout_runs()
  assert_true(port.publish(sref))
  assert_true(ext_a.poll_surfaces(port))
  assert_true(ext_b.poll_surfaces(port))
  assert_true(da.needs_frame())
  assert_true(db.needs_frame())
  assert_true(ext_frame(da, 3_000UL, Accepted) is Staged(_))
  assert_true(ext_frame(db, 3_000UL, Accepted) is Staged(_))
  assert_eq(da.layout_runs(), lay_a0)
  assert_eq(db.layout_runs(), lay_b0)

  // Occluded Window B holds repaint until exposed.
  db.set_occluded(true)
  assert_true(port.publish(sref))
  assert_true(ext_b.poll_surfaces(port))
  assert_eq(ext_frame(db, 4_000UL, Accepted), Unchanged)
  db.set_occluded(false)
  assert_true(ext_frame(db, 5_000UL, Accepted) is Staged(_))

  // Destroy drops revision to 0 -> both windows independently detect it.
  assert_true(port.destroy(sref))
  assert_true(ext_a.poll_surfaces(port))
  assert_true(ext_b.poll_surfaces(port))
  assert_false(ext_a.poll_surfaces(port))

  // UnsupportedFeature strips ONLY offscreen_surface; afterwards poll_surfaces returns false and never dirties paint.
  assert_true(ext_frame(da, 6_000UL, UnsupportedFeature) is Staged(_))
  assert_eq(
    ext_a.effective_caps(),
    @engine.host_cap_all & @engine.host_cap_offscreen_surface.lnot(),
  )
  assert_true(ext_frame(da, 6_500UL, Accepted) is Staged(_))
  let sref2 = port.create(40, 40)
  let (dc, _, cc) = ext_fixture()
  let ext_c = @signal.WorkbenchExt::new(
    dc,
    host_caps=@engine.host_cap_rounded_clip | @engine.host_cap_r8_icon_atlas,
  )
  ext_c.bind_surface(cc, () => {
    Some({ surface: sref2, fit: TopLeft1to1, straight_alpha: false, })
  })
  assert_true(ext_c.install())
  assert_true(ext_frame(dc, 7_000UL, Accepted) is Staged(_))
  assert_true(ext_c.last_accepted() is Some((_, None, 0U)))
  assert_true(port.publish(sref2))
  assert_false(ext_c.poll_surfaces(port))
  assert_false(dc.needs_frame())
  assert_eq(ext_frame(dc, 7_500UL, Accepted), Unchanged)

  // Unmounting surface clears revision tracking cleanly.
  show_b.set(false)
  assert_true(ext_frame(db, 8_000UL, Accepted) is Staged(_))
  assert_false(ext_b.poll_surfaces(port))
  let _ = ra
}

///|
test "ext_parity: hook encode raising PacketError yields EncodeFailed and never falls back to base" {
  let (driver, _root, _card) = ext_fixture()
  let hook = @signal.FrameExtHook::new(encode=(_, _, _, _) => {
    let enc = @engine.PacketEncoder::new(
      1U,
      10,
      10,
      1.0,
      @nb.Color::rgb(0, 0, 0),
    )
    enc.pop_clip()
    None
  })
  assert_true(driver.set_frame_ext(Some(hook)))
  let outcome = driver.begin_frame_ext(
    300.0,
    200.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.DeterministicMetricsShaper::new(),
  )
  assert_eq(outcome, EncodeFailed)
  assert_true(driver.staged_packet() is None)
  assert_true(driver.staged_ext_packet() is None)
  assert_true(driver.phase() is Idle)
  assert_eq(driver.staged_frames(), 0)
  assert_true(driver.set_frame_ext(None))
}

///|
test "ext_parity: rounded-clip presented hover matches host_caps (corner rejected with cap, accepted without)" {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=200.0,
    viewport_h=200.0,
  )
  let root = driver
    .mount_layered_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(200.0)),
    )
    .unwrap()
  let ext = @signal.WorkbenchExt::new(driver, host_caps=@engine.host_cap_all)
  let btn = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    101UL,
    layout={
      ..@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(100.0)),
      overflow: Clip,
    },
    paint={
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(30, 41, 59),
      radius: @nb.Corners::all(24.0),
    },
  )
  ignore(driver.scene().set_control_flags(btn.id(), @engine.ctrl_clip_rounded))
  ignore(driver.register_action(btn, 1))
  ignore(root.append(btn))
  assert_true(ext.install())

  let shaper = @engine.DeterministicMetricsShaper::new()
  driver.set_frame_time_ns(1_000_000UL)
  assert_true(
    driver.begin_frame_ext(200.0, 200.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper)
    is Staged(_),
  )
  driver.on_submit_result_ext(Accepted)
  assert_true(ext.last_accepted() is Some((_, Some(_), _)))

  // Corner (2, 2) lies outside radius=24 -> not hovered; center (50, 50) -> hovered.
  driver.push_pointer(2.0, 2.0, Move, now_ns=2_000_000UL)
  assert_true(driver.scene().hovered_id() != btn.id())
  driver.push_pointer(50.0, 50.0, Move, now_ns=2_100_000UL)
  assert_eq(driver.scene().hovered_id(), btn.id())

  // Downgrade to base-only (host_cap_none): corner (2, 2) becomes hoverable (visual == hit parity).
  ext.set_host_caps(@engine.host_cap_none)
  driver.set_frame_time_ns(3_000_000UL)
  assert_true(
    driver.begin_frame_ext(200.0, 200.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper)
    is Staged(_),
  )
  driver.on_submit_result_ext(Accepted)
  assert_true(ext.last_accepted() is Some((_, None, 0U)))
  driver.push_pointer(2.0, 2.0, Move, now_ns=3_100_000UL)
  assert_eq(driver.scene().hovered_id(), btn.id())
}

///|
test "ext_parity: rounded clip survives Retry and gates press, focus and click like hover" {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=200.0,
    viewport_h=200.0,
  )
  let root = driver
    .mount_layered_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(200.0)),
    )
    .unwrap()
  let ext = @signal.WorkbenchExt::new(driver, host_caps=@engine.host_cap_all)
  let btn = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    101UL,
    layout={
      ..@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(100.0)),
      overflow: Clip,
    },
    paint={
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(30, 41, 59),
      radius: @nb.Corners::all(24.0),
    },
  )
  ignore(driver.scene().set_control_flags(btn.id(), @engine.ctrl_clip_rounded))
  ignore(driver.register_action(btn, 1))
  ignore(root.append(btn))
  assert_true(ext.install())
  let shaper = @engine.DeterministicMetricsShaper::new()
  driver.set_frame_time_ns(1_000_000UL)
  assert_true(
    driver.begin_frame_ext(200.0, 200.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper)
    is Staged(_),
  )
  // The host asks for the same frozen packet again, then accepts it.
  driver.on_submit_result_ext(Retry)
  driver.on_submit_result_ext(Accepted)
  assert_true(ext.last_accepted() is Some((_, Some(_), _)))
  driver.push_pointer(2.0, 2.0, Move, now_ns=2_000_000UL)
  assert_true(driver.scene().hovered_id() != btn.id())
  driver.push_pointer(2.0, 2.0, Down, now_ns=2_100_000UL)
  driver.push_pointer(2.0, 2.0, Up, now_ns=2_200_000UL)
  assert_eq(driver.take_actions(), [])
  assert_true(driver.scene().focused_id() != btn.id())
  driver.push_pointer(50.0, 50.0, Down, now_ns=2_300_000UL)
  driver.push_pointer(50.0, 50.0, Up, now_ns=2_400_000UL)
  assert_eq(driver.take_actions().length(), 1)
}
