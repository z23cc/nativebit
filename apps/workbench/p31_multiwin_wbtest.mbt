///|
/// A one-window Signal app: a title and an SF Symbol on a dark root.
priv struct P31Window {
  driver : @signal.SceneDriver
  ext : @signal.WorkbenchExt
  title : @signal.Signal[String]
  w : Float
  h : Float
}

///|
fn p31_window(
  title : String,
  w : Float,
  h : Float,
  caps : UInt32,
  icon_port : &@engine.IconPort,
) -> P31Window raise {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=w,
    viewport_h=h,
  )
  let ext = @signal.WorkbenchExt::new(driver, host_caps=caps, icon_port~)
  guard ext.install() else { fail("p31: extension refused") }
  let scene = driver.scene()
  guard driver.mount_root(@wb_app.wb_key("p31-root"), layout={
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
      pad_l: 12.0,
      pad_r: 12.0,
      pad_t: 12.0,
      pad_b: 12.0,
      gap: 8.0,
    })
    is Some(root) else {
    fail("p31: no root")
  }
  root.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(20, 24, 34), })
  })
  let sc = root.scope()
  let t = sc.signal(title)
  let text = @signal.NodeHandle::text(sc, scene, 0UL, title, style={
    ..@engine.TextStyle::default(),
    font_size_pt: 15.0,
    color: @nb.Color::rgb(240, 244, 250),
    wrap: false,
  })
  text.bind_text(() => t.get())
  root.append(text) |> ignore
  let icon = @signal.NodeHandle::box(
    sc,
    scene,
    0UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(16.0)).with_h(Pt(16.0)),
  )
  ext.bind_icon(icon, () => {
    Some((SfSymbol("gearshape.fill", 16.0, 0), @nb.Color::rgb(120, 180, 255)))
  })
  root.append(icon) |> ignore
  { driver, ext, title: t, w, h, }
}

///|
/// One frame drawn into `target`.
fn[T : @engine.TextLayoutPort] P31Window::frame(
  self : P31Window,
  shaper : T,
  target : @macos_host.OffscreenTarget,
  now_ns : UInt64,
) -> @engine.SubmitResult? {
  self.driver.set_frame_time_ns(now_ns)
  match
    self.driver.begin_frame_ext(
      self.w,
      self.h,
      1.0,
      @nb.Color::rgb(20, 24, 34),
      shaper,
    ) {
    Staged(_) => {
      let r = match self.driver.staged_ext_packet() {
        Some({ base, sidecar: Some(sc), .. }) =>
          target.submit_packet_ext(base, sc)
        Some({ base, sidecar: None, .. }) => target.submit_packet(base)
        None => return None
      }
      self.driver.on_submit_result_ext(r)
      Some(r)
    }
    _ => None
  }
}

///|
/// Releases the window's shaped text and icons.
fn[T : @engine.TextLayoutPort] P31Window::dispose(
  self : P31Window,
  shaper : T,
) -> Unit {
  self.ext.release_icons()
  self.driver.scene().release_all_shapes(shaper)
}

///|
test "p31_native_dual_peer_shared_domain_and_isolated_panel_teardown" {
  let app = @macos_host.AppContext::new()
  let w1 = @macos_host.NativeWindow::open(app, {
    title_utf8: b"P3.1 Peer 1",
    width_pt: 320,
    height_pt: 220,
    role: Peer,
    domain_policy: MainShared,
    owner_window_id: 0U,
  })
  let w2 = @macos_host.NativeWindow::open(app, {
    title_utf8: b"P3.1 Peer 2",
    width_pt: 320,
    height_pt: 220,
    role: Peer,
    domain_policy: MainShared,
    owner_window_id: 0U,
  })
  let panel = @macos_host.NativeWindow::open(app, {
    title_utf8: b"P3.1 Panel",
    width_pt: 260,
    height_pt: 200,
    role: AuxiliaryNonactivating,
    domain_policy: NewIsolated,
    owner_window_id: w1.window_id(),
  })

  // Distinct monotonic window IDs; Peer 1 & 2 share mainDomain, panel has isolated domain.
  assert_true(w1.window_id() > 0U)
  assert_true(w2.window_id() > w1.window_id())
  assert_true(panel.window_id() > w2.window_id())
  assert_eq(w1.resource_domain_handle(), w2.resource_domain_handle())
  assert_true(panel.resource_domain_handle() != w1.resource_domain_handle())

  // Invalid owner_window_id fails cleanly.
  let bad_owner = try {
    let _ = @macos_host.NativeWindow::open(app, {
      title_utf8: b"Bad",
      width_pt: 200,
      height_pt: 150,
      role: AuxiliaryNonactivating,
      domain_policy: NewIsolated,
      owner_window_id: 999999U,
    })
    false
  } catch {
    @macos_host.HostError::WindowInitFailed => true
    _ => false
  }
  assert_true(bad_owner)

  // Real Metal frames via offscreen targets bound to each window's domain.
  let sh1 = @macos_host.MacosTextShaper::for_window(app, w1)
  let sh2 = @macos_host.MacosTextShaper::for_window(app, w2)
  let sh_p = @macos_host.MacosTextShaper::for_window(app, panel)
  let ic1 = @macos_host.MacosIconPort::for_window(app, w1)
  let ic2 = @macos_host.MacosIconPort::for_window(app, w2)
  let ic_p = @macos_host.MacosIconPort::for_window(app, panel)

  let rt1 = p31_window("Window One", 320.0, 220.0, app.caps(), ic1)
  let rt2 = p31_window("Window Two", 320.0, 220.0, app.caps(), ic2)
  let rt_p = p31_window("Panel Iso", 260.0, 200.0, app.caps(), ic_p)

  let off1 = @macos_host.OffscreenTarget::new_for_window(w1, 320, 220)
  let off2 = @macos_host.OffscreenTarget::new_for_window(w2, 320, 220)
  let off_p = @macos_host.OffscreenTarget::new_for_window(panel, 260, 200)

  let r1 = rt1.frame(sh1, off1, 100UL)
  let r2 = rt2.frame(sh2, off2, 200UL)
  let rp = rt_p.frame(sh_p, off_p, 300UL)
  assert_true(r1 is Some(Accepted))
  assert_true(r2 is Some(Accepted))
  assert_true(rp is Some(Accepted))
  assert_true(app.shape_count() >= 2)
  assert_eq(app.icon_count(), 2)
  let ep_font0 = app.font_epoch()
  let ep_icon0 = app.icon_epoch()

  // ProMotion frame demand toggle, idle display-link pause == 0, & interleaved dual-window poll_dispatch
  w1.set_frame_demand(true)
  w1.set_frame_demand(false)
  assert_eq(app.active_display_links(), 0)
  assert_true(w1.max_fps() >= 30 && w1.max_fps() <= 240)
  // Drain any initial window-creation AppKit signals before enqueuing interleaved w1 -> w2 -> w1 events.
  let pre = app.poll_dispatch(wait_ms=0)
  if pre.max_barrier_serial != 0UL {
    app.ack_barrier(pre.max_barrier_serial)
  }
  assert_eq(app.test_enqueue_sample_events(w1.window_id()), 4)
  assert_eq(app.test_enqueue_sample_events(w2.window_id()), 4)
  assert_eq(app.test_enqueue_sample_events(w1.window_id()), 4)
  let batch = app.poll_dispatch(wait_ms=0)
  assert_eq(batch.items.length(), 12)
  assert_true(batch.max_barrier_serial != 0UL)
  // Verify strict arrival order: first 4 belong to w1, middle 4 to w2, last 4 to w1.
  match (batch.items[0], batch.items[4], batch.items[8]) {
    (Events(id0, _), Events(id4, _), Events(id8, _)) => {
      assert_eq(id0, w1.window_id())
      assert_eq(id4, w2.window_id())
      assert_eq(id8, w1.window_id())
    }
    _ => assert_true(false)
  }
  app.ack_barrier(batch.max_barrier_serial)

  // Alternating teardown: dispose Peer 2 first -> Peer 1 keeps rendering cleanly, no epoch bump!
  rt2.dispose(sh2)
  off2.destroy()
  w2.destroy()
  assert_eq(app.font_epoch(), ep_font0)
  assert_eq(app.icon_epoch(), ep_icon0)
  assert_eq(app.icon_count(), 1)
  rt1.title.set("Window One Alive")
  let r1b = rt1.frame(sh1, off1, 400UL)
  assert_true(r1b is Some(Accepted))

  // Dispose panel + Peer 1 -> shared mainDomain hits exact 0 shapes and 0 icons without epoch bump!
  rt_p.dispose(sh_p)
  off_p.destroy()
  panel.destroy()
  rt1.dispose(sh1)
  off1.destroy()
  w1.destroy()
  assert_eq(app.shape_count(), 0)
  assert_eq(app.icon_count(), 0)
  assert_eq(app.font_epoch(), ep_font0)
  assert_eq(app.icon_epoch(), ep_icon0)
  app.destroy()
}
