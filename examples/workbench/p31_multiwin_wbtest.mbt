///|
priv struct P31NativeState {
  title : String
}

///|
priv enum P31NativeMsg {
  Rename(String)
}

///|
fn p31_native_app() -> @element.App[P31NativeState, P31NativeMsg] {
  {
    update: fn(_st, msg) {
      match msg {
        Rename(t) => { title: t, }
      }
    },
    view: fn(st) {
      @element.div()
      .key_str("p31-root")
      .w(Pct(100.0))
      .h(Pct(100.0))
      .padding(12.0)
      .gap(8.0)
      .bg(@nb.Color::rgb(20, 24, 34))
      .child(
        @element.text(
          st.title,
          size_pt=15.0,
          color=@nb.Color::rgb(240, 244, 250),
        ),
      )
      .child(
        @element.icon(
          @engine.IconSource::SfSymbol("gearshape.fill", 16.0, 0),
          size_pt=16.0,
          color=@nb.Color::rgb(120, 180, 255),
        ),
      )
    },
    on_host: fn(_) { None },
  }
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
  let host = @element.NoopHostOutbound::new()
  let clip = @element.NoopClipboard::new()

  let rt1 = @element.Runtime::new(
    p31_native_app(),
    { title: "Window One", },
    320.0,
    220.0,
    1.0,
  )
  let rt2 = @element.Runtime::new(
    p31_native_app(),
    { title: "Window Two", },
    320.0,
    220.0,
    1.0,
  )
  let rt_p = @element.Runtime::new(
    p31_native_app(),
    { title: "Panel Iso", },
    260.0,
    200.0,
    1.0,
  )
  rt1.set_host_caps(app.caps())
  rt2.set_host_caps(app.caps())
  rt_p.set_host_caps(app.caps())

  let off1 = @macos_host.OffscreenTarget::new_for_window(w1, 320, 220)
  let off2 = @macos_host.OffscreenTarget::new_for_window(w2, 320, 220)
  let off_p = @macos_host.OffscreenTarget::new_for_window(panel, 260, 200)

  let r1 = rt1.frame_with_host_ext([], 100UL, sh1, ic1, host, clip, fn(b, s) {
    off1.submit_packet_ext(b, s)
  })
  let r2 = rt2.frame_with_host_ext([], 200UL, sh2, ic2, host, clip, fn(b, s) {
    off2.submit_packet_ext(b, s)
  })
  let rp = rt_p.frame_with_host_ext([], 300UL, sh_p, ic_p, host, clip, fn(
    b,
    s,
  ) {
    off_p.submit_packet_ext(b, s)
  })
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
  rt2.dispose(sh2, ic2)
  off2.destroy()
  w2.destroy()
  assert_eq(app.font_epoch(), ep_font0)
  assert_eq(app.icon_epoch(), ep_icon0)
  assert_eq(app.icon_count(), 1)
  rt1.dispatch_msg(Rename("Window One Alive"))
  let r1b = rt1.frame_with_host_ext([], 400UL, sh1, ic1, host, clip, fn(b, s) {
    off1.submit_packet_ext(b, s)
  })
  assert_true(r1b is Some(Accepted))

  // Dispose panel + Peer 1 -> shared mainDomain hits exact 0 shapes and 0 icons without epoch bump!
  rt_p.dispose(sh_p, ic_p)
  off_p.destroy()
  panel.destroy()
  rt1.dispose(sh1, ic1)
  off1.destroy()
  w1.destroy()
  assert_eq(app.shape_count(), 0)
  assert_eq(app.icon_count(), 0)
  assert_eq(app.font_epoch(), ep_font0)
  assert_eq(app.icon_epoch(), ep_icon0)
  app.destroy()
}
