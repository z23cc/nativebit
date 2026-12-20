///|
fn ext_min_replay(
  window_id~ : UInt32 = 0U,
) -> (@signal_replay.SignalReplay, @signal_min.MinApp) {
  let app = @signal_min.MinApp::load(platform="replay") catch {
    err => abort("signal_min load: \{err}")
  }
  let replay = @signal_replay.SignalReplay::new(
    app.host(),
    @engine.DeterministicMetricsShaper::new(),
    width_pt=480.0,
    height_pt=400.0,
    window_id~,
  )
  (replay, app)
}

///|
test "replay records the sidecar, audits with it, and resubmits a recovered refusal in-frame" {
  let (replay, app) = ext_min_replay()
  let driver = app.host().driver()
  let ext = @signal.WorkbenchExt::new(driver, host_caps=@engine.host_cap_all)
  assert_true(ext.install())
  assert_true(replay.enable_extended_packets(@engine.host_cap_all))
  ignore(@signal_replay.replay_script(replay, "frame 1000 accepted"))
  // A rounded-clip card needs the sidecar.
  let root = driver.root().unwrap()
  let card = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    0xCA2DUL,
    layout={
      ..@engine.LayoutStyle::default().with_w(Pt(60.0)).with_h(Pt(30.0)),
      overflow: Clip,
    },
    paint={
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(30, 60, 90),
      radius: @nb.Corners::all(8.0),
    },
  )
  ignore(root.append(card))
  let inner = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    0xCA2EUL,
    layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(20.0)),
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(200, 0, 0), },
  )
  ignore(card.append(inner))
  ignore(driver.scene().set_control_flags(card.id(), @engine.ctrl_clip_rounded))
  assert_eq(@signal_replay.replay_script(replay, "frame 2000 accepted"), [
    Some(Accepted),
  ])
  assert_true(replay.last_accepted_sidecar() is Some(_))
  assert_eq(replay.audit_last_accepted().hard_count(), 0)
  assert_true(replay.last_accepted_svg() is Some(_))
  // The window refuses rounded clips once; the narrower packet goes out in
  // the same frame and is accepted without its sidecar.
  let before = replay.submits()
  replay.plan_submits([UnsupportedFeature])
  driver.scene().mark_dirty(@engine.dirty_paint)
  assert_eq(@signal_replay.replay_script(replay, "frame 3000 accepted"), [
    Some(Accepted),
  ])
  assert_eq(replay.submits() - before, 2)
  assert_eq(ext.effective_caps() & @engine.host_cap_rounded_clip, 0U)
  assert_true(replay.last_accepted_sidecar() is None)
  assert_eq(replay.now_ns(), 3000UL)
}

///|
test "a replay group routes each window's events and steps every window" {
  let (w1, _) = ext_min_replay(window_id=1U)
  let (w2, _) = ext_min_replay(window_id=2U)
  let group = @signal_replay.SignalReplayGroup::new([w1, w2])
  assert_true(group.window(2U) is Some(_))
  assert_true(group.window(9U) is None)
  let results = @signal_replay.replay_script_group(
    group,
    "frame 1000 accepted\nframe 2000 accepted\n" + click_button,
  )
  assert_eq(results[0], [Some(Accepted), Some(Accepted)])
  // Only window 1 received the click: it redraws, window 2 has nothing new.
  assert_eq(results[1], [Some(Accepted), None])
  assert_true(w1.last_accepted_packet() != w2.last_accepted_packet())
}
