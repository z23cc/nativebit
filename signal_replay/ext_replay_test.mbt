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

///|
test "an extended window without a sidecar is audited with the extended checks" {
  let (replay, app) = ext_min_replay()
  let d = app.host().driver()
  let ext = @signal.WorkbenchExt::new(d, host_caps=@engine.host_cap_all)
  assert_true(ext.install())
  assert_true(replay.enable_extended_packets(@engine.host_cap_all))
  ignore(@signal_replay.replay_script(replay, "frame 1000 accepted"))
  let root = d.root().unwrap()
  let vl = @signal.mount_var_list(
    ext,
    root.scope(),
    root,
    0x7701UL,
    viewport_h=400.0,
    () => 100,
    (sc, row, _) => {
      ignore(
        row.append(
          @signal.NodeHandle::box(
            sc,
            d.scene(),
            0UL,
            layout=@engine.LayoutStyle::default().with_h(Pt(20.0)),
          ),
        ),
      )
    },
    initial_est_pt=100.0,
    overscan_pt=0.0,
  )
  ignore(@signal_replay.replay_script(replay, "frame 2000 accepted"))
  assert_true(replay.last_accepted_sidecar() is None)
  let clean = replay.audit_last_accepted().warn_count()
  // Indexed heights that disagree with the rows are caught.
  let bad = d
    .scene()
    .var_vl_child_heights(vl.id())
    .map(p => p.1 + (50.0 : Float))
  d.scene().set_var_vl_indexed_heights(vl.id(), bad)
  assert_true(replay.audit_last_accepted().warn_count() > clean)
}

///|
test "a replay group resubmits in-frame and applies the NeedFull it took" {
  let (w1, app1) = ext_min_replay(window_id=1U)
  let d1 = app1.host().driver()
  let ext1 = @signal.WorkbenchExt::new(
    d1,
    host_caps=@engine.host_cap_all,
    icon_port=@engine.DeterministicIconPort::new(),
  )
  assert_true(ext1.install())
  assert_true(w1.enable_extended_packets(@engine.host_cap_all))
  let group = @signal_replay.SignalReplayGroup::new([w1])
  ignore(@signal_replay.replay_script_group(group, "frame 1000 accepted"))
  let root = d1.root().unwrap()
  let icon_node = @signal.NodeHandle::box(
    root.scope(),
    d1.scene(),
    0x7702UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(16.0)).with_h(Pt(16.0)),
  )
  ext1.bind_icon(icon_node, () => {
    Some((SfSymbol("star.fill", 16.0, 1), @nb.Color::rgb(255, 255, 255)))
  })
  ignore(root.append(icon_node))
  let before = w1.submits()
  w1.plan_submits([NeedIconRefresh])
  assert_eq(@signal_replay.replay_script_group(group, "frame 2000 accepted"), [
    [Some(Accepted)],
  ])
  assert_eq(w1.submits() - before, 2)
  // A frame with nothing to submit cannot consume a refusal.
  let unconsumed = try
    @signal_replay.replay_script_group(group, "frame 3000 need_full 640 480 2")
  catch {
    err => Err(err)
  } noraise {
    _ => Ok(())
  }
  assert_true(unconsumed is Err(UnconsumedSubmitSpec(0, _)))
  d1.scene().mark_dirty(@engine.dirty_paint)
  ignore(
    @signal_replay.replay_script_group(group, "frame 4000 need_full 640 480 2"),
  )
  ignore(@signal_replay.replay_script_group(group, "frame 4500 accepted"))
  assert_true(d1.viewport() != (480.0, 400.0))
  // A planned answer is what the submit took: the frame's NeedFull is not.
  let vp = d1.viewport()
  d1.scene().mark_dirty(@engine.dirty_paint)
  w1.plan_submits([Accepted])
  ignore(
    @signal_replay.replay_script_group(group, "frame 5000 need_full 900 700 1"),
  )
  ignore(@signal_replay.replay_script_group(group, "frame 6000 accepted"))
  assert_eq(d1.viewport(), vp)
}

///|
test "a replay group owes a frame's answer once: one window drawing consumes it" {
  let (w1, _) = ext_min_replay(window_id=1U)
  let (w2, app2) = ext_min_replay(window_id=2U)
  let group = @signal_replay.SignalReplayGroup::new([w1, w2])
  ignore(@signal_replay.replay_script_group(group, "frame 1000 accepted"))
  // Only window 2 has something to draw.
  app2.host().driver().scene().mark_dirty(@engine.dirty_paint)
  assert_eq(@signal_replay.replay_script_group(group, "frame 2000 retry"), [
    [None, Some(Retry)],
  ])
  // A frame no window draws cannot consume a refusal.
  let (v1, _) = ext_min_replay(window_id=1U)
  let (v2, _) = ext_min_replay(window_id=2U)
  let idle = @signal_replay.SignalReplayGroup::new([v1, v2])
  ignore(@signal_replay.replay_script_group(idle, "frame 1000 accepted"))
  let res = try
    @signal_replay.replay_script_group(idle, "frame 2000 retry")
  catch {
    err => Err(err)
  } noraise {
    _ => Ok(())
  }
  assert_true(res is Err(UnconsumedSubmitSpec(0, Retry)))
}
