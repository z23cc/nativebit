///|
test "ext_replay_parity: sidecar records rounded/icon/surface, audit_scene_ext 0 hard, svg ext, and script clock drives springs" {
  let (replay, app) = ext_min_replay()
  let driver = app.host().driver()
  let icon_port = @engine.DeterministicIconPort::new()
  let surf_port = @engine.MockSurfacePort::new()
  let sref = surf_port.create(60, 40)
  let ext = @signal.WorkbenchExt::new(
    driver,
    host_caps=@engine.host_cap_all,
    clock=() => replay.now_ns(),
    icon_port~,
  )
  assert_true(ext.install())
  assert_true(replay.enable_extended_packets(@engine.host_cap_all))
  assert_eq(@signal_replay.replay_script(replay, "frame 1000000000 accepted"), [
    Some(Accepted),
  ])
  assert_eq(replay.now_ns(), 1_000_000_000UL)

  let root = driver.root().unwrap()
  let tx = root.scope().signal((0.0 : Float))
  let card = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    0xA001UL,
    layout={
      ..@engine.LayoutStyle::default().with_w(Pt(120.0)).with_h(Pt(60.0)),
      overflow: Clip,
    },
    paint={
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(30, 60, 90),
      radius: @nb.Corners::all(10.0),
    },
  )
  ignore(driver.scene().set_control_flags(card.id(), @engine.ctrl_clip_rounded))
  ext.bind_transform(card, () => {
    ..@engine.TransformStyle::default(),
    translate_x_pt: tx.get(),
  })
  ignore(
    ext.set_springs(card, [
      @engine.SpringSpec::new(TranslateX, @engine.SpringConfig::snappy()),
    ]),
  )
  let icon_node = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    0xA002UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(16.0)).with_h(Pt(16.0)),
  )
  ext.bind_icon(icon_node, () => {
    Some((SfSymbol("star.fill", 16.0, 1), @nb.Color::rgb(250, 204, 21)))
  })
  let surf_node = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    0xA003UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(60.0)).with_h(Pt(40.0)),
  )
  ext.bind_surface(surf_node, () => {
    Some({ surface: sref, fit: TopLeft1to1, straight_alpha: false, })
  })
  ignore(card.append(icon_node))
  ignore(card.append(surf_node))
  ignore(root.append(card))

  assert_eq(@signal_replay.replay_script(replay, "frame 1008000000 accepted"), [
    Some(Accepted),
  ])
  assert_true(replay.last_accepted_sidecar() is Some(_))
  assert_eq(replay.audit_last_accepted().hard_count(), 0)
  let svg = replay.last_accepted_svg().unwrap()
  assert_true(svg.contains("data-surface-id=\"\{sref.id}\""))

  // Script clock drives springs across subsequent frames with zero input.
  tx.set(100.0)
  let res = @signal_replay.replay_script(
    replay, "frame 1016000000 accepted\nframe 1032000000 accepted\nframe 6000000000 accepted",
  )
  assert_eq(res, [Some(Accepted), Some(Accepted), Some(Accepted)])
  assert_eq(replay.now_ns(), 6_000_000_000UL)
  assert_true((ext.presented_rect(card).unwrap().x - 100.0).abs() < 0.01)
  assert_eq(replay.audit_last_accepted().hard_count(), 0)
}

///|
test "ext_replay_parity: plan_submits NeedIconRefresh in-frame recovery, 2-stage fallback, and 3-submit cap" {
  let (replay, app) = ext_min_replay()
  let driver = app.host().driver()
  let icon_port = @engine.DeterministicIconPort::new()
  let ext = @signal.WorkbenchExt::new(
    driver,
    host_caps=@engine.host_cap_all,
    icon_port~,
  )
  assert_true(ext.install())
  assert_true(replay.enable_extended_packets(@engine.host_cap_all))
  ignore(@signal_replay.replay_script(replay, "frame 1000 accepted"))

  let root = driver.root().unwrap()
  let icon_node = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    0xB001UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(16.0)).with_h(Pt(16.0)),
  )
  ext.bind_icon(icon_node, () => {
    Some((SfSymbol("sparkles", 16.0, 1), @nb.Color::rgb(250, 204, 21)))
  })
  ignore(root.append(icon_node))

  // 1. Single NeedIconRefresh recovers in-frame (2 submits) with sidecar intact.
  let s0 = replay.submits()
  replay.plan_submits([NeedIconRefresh])
  assert_eq(@signal_replay.replay_script(replay, "frame 2000 accepted"), [
    Some(Accepted),
  ])
  assert_eq(replay.submits() - s0, 2)
  assert_true(replay.last_accepted_sidecar() is Some(_))
  assert_eq(ext.effective_caps(), @engine.host_cap_all)

  // 2. Two NeedIconRefresh in-frame -> 3 submits -> strips r8_icon_atlas, 3rd accepted as placeholder (no sidecar).
  let s1 = replay.submits()
  replay.plan_submits([NeedIconRefresh, NeedIconRefresh])
  driver.scene().mark_dirty(@engine.dirty_paint)
  assert_eq(@signal_replay.replay_script(replay, "frame 3000 accepted"), [
    Some(Accepted),
  ])
  assert_eq(replay.submits() - s1, 3)
  assert_eq(ext.effective_caps() & @engine.host_cap_r8_icon_atlas, 0U)
  assert_true(replay.last_accepted_sidecar() is None)

  // 3. Persistent NeedIconRefresh (3x) hits the 3-submit per-frame cap without spinning.
  ignore(icon_port.bump_icon_epoch())
  let s2 = replay.submits()
  replay.plan_submits([NeedIconRefresh, NeedIconRefresh, NeedIconRefresh])
  driver.scene().mark_dirty(@engine.dirty_paint)
  assert_eq(@signal_replay.replay_script(replay, "frame 4000 accepted"), [
    Some(NeedIconRefresh),
  ])
  assert_eq(replay.submits() - s2, 3)
}

///|
test "ext_replay_parity: enable_ax records published AX packets in chronological order" {
  let (replay, _app) = ext_min_replay()
  assert_eq(replay.ax_packets().length(), 0)
  // Without enable_ax, accepted frames publish no AX packets.
  assert_eq(@signal_replay.replay_script(replay, "frame 1000 accepted"), [
    Some(Accepted),
  ])
  assert_eq(replay.ax_packets().length(), 0)

  // After enable_ax, frames with changes publish AX packets oldest-first.
  replay.enable_ax()
  let script =
    #|frame 200000000 accepted
    #|ptr down x=80 y=44 seq=1
    #|ptr up x=80 y=44 seq=1
    #|frame 500000000 accepted
    #|ptr down x=80 y=44 seq=2
    #|ptr up x=80 y=44 seq=2
  assert_eq(@signal_replay.replay_script(replay, script), [
    Some(Accepted),
    Some(Accepted),
  ])
  let pkts = replay.ax_packets()
  assert_eq(pkts.length(), 2)
  assert_true(pkts[0].length() > 0 && pkts[1].length() > 0)
  assert_true(pkts[0] != pkts[1])
  // Mutating returned copy must not corrupt recorded packets.
  let saved0 = pkts[0][0]
  pkts[0][0] = b'\xff'
  assert_eq(replay.ax_packets()[0][0], saved0)
}

///|
test "ext_replay_parity: 3-window SignalReplayGroup routes by window id, drops unknown ids, ops go to first window only" {
  let (w1, _) = ext_min_replay(window_id=1U)
  let (w2, _) = ext_min_replay(window_id=2U)
  let (w3, _) = ext_min_replay(window_id=3U)
  let group = @signal_replay.SignalReplayGroup::new([w1, w2, w3])
  assert_true(group.window(1U) is Some(_))
  assert_true(group.window(2U) is Some(_))
  assert_true(group.window(3U) is Some(_))
  assert_true(group.window(99U) is None)

  let script =
    #|frame 1000 accepted
    #|frame 2000 accepted
    #|ptr down win=2 x=80 y=44 seq=1
    #|ptr up win=2 x=80 y=44 seq=1
    #|ptr down win=99 x=80 y=44 seq=2
    #|ptr up win=99 x=80 y=44 seq=2
    #|frame 3000 accepted
    #|paste "hello-w1"
    #|ptr down win=3 x=80 y=44 seq=3
    #|ptr up win=3 x=80 y=44 seq=3
  let res = @signal_replay.replay_script_group(group, script)
  assert_eq(res.length(), 3)
  // Frame 0: all three windows mount and accept.
  assert_eq(res[0], [Some(Accepted), Some(Accepted), Some(Accepted)])
  // Frame 1: only window 2 receives click; win=99 dropped; windows 1 & 3 idle.
  assert_eq(res[1], [None, Some(Accepted), None])
  // Frame 2: only window 3 receives click; paste op applies only to first window (w1).
  assert_eq(res[2], [None, None, Some(Accepted)])
  assert_eq(w1.clipboard(), "hello-w1")
  assert_eq(w2.clipboard(), "")
  assert_eq(w3.clipboard(), "")
  assert_eq(w1.now_ns(), 3000UL)
  assert_eq(w2.now_ns(), 3000UL)
  assert_eq(w3.now_ns(), 3000UL)
  assert_true(w1.last_accepted_packet() != w2.last_accepted_packet())
  assert_true(w1.last_accepted_packet() != w3.last_accepted_packet())
}
