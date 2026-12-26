///|
fn p1_hit_settle(scene : Scene) -> Unit {
  scene.layout(100.0, 80.0, DeterministicMetricsShaper::new())
  scene.clear_dirty(dirty_layout)
}

///|
fn p1_hit_submit(
  scene : Scene,
  presented : Bool,
  result : SubmitResult,
) -> Unit {
  let _ = scene.next_frame_id()
  if presented {
    scene.on_submit_result_presented(result, 100.0, 80.0)
  } else {
    scene.on_submit_result(result, 100.0, 80.0)
  }
  if result is Accepted {
    scene.publish_accepted_keymap()
  }
}

///|
fn p1_hit_expect(
  scene : Scene,
  presented : Bool,
  rebuild : Bool,
  mutation : String,
) -> Unit raise {
  p1_hit_settle(scene)
  assert_eq((scene.dirty_flags() & dirty_hit) != 0U, rebuild, msg=mutation)
  let before = scene.accepted_hits_rebuilds()
  p1_hit_submit(scene, presented, Accepted)
  assert_eq(
    scene.accepted_hits_rebuilds(),
    before + (if rebuild { 1U } else { 0U }),
    msg=mutation,
  )
  assert_eq(scene.dirty_flags() & dirty_hit, 0U, msg=mutation)
  assert_eq(scene.accepted_frame_id(), scene.frame_id(), msg=mutation)
}

///|
fn p1_hit_size(w : Float, h : Float) -> LayoutStyle {
  { ..LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)), flex_shrink: 0.0, }
}

///|
test "P1 hit publication honors the dirty whitelist on both submit paths" {
  for presented in [false, true] {
    let scene = Scene::new()
    let root = scene.create_box(1UL, {
      ..p1_hit_size(100.0, 80.0),
      overflow: Clip,
    })
    let row = scene.create_text(
      2UL,
      p1_hit_size(100.0, 24.0),
      "one",
      TextStyle::default(),
    )
    let overflow = scene.create_box(3UL, p1_hit_size(100.0, 200.0))
    assert_true(scene.set_root_node(root))
    assert_true(scene.append_child(root, row))
    assert_true(scene.append_child(root, overflow))
    p1_hit_expect(scene, presented, true, "initial placement")

    let red = @nb.Color::rgb(255, 0, 0)
    let blue = @nb.Color::rgb(0, 0, 255)
    assert_true(
      scene.set_paint(row, Some({ ..PaintStyle::default(), bg: red, })),
    )
    p1_hit_expect(scene, presented, false, "pure paint")
    assert_true(
      scene.set_text_style(row, { ..TextStyle::default(), color: blue, }),
    )
    p1_hit_expect(scene, presented, false, "text color")
    assert_true(scene.set_text(row, "two"))
    p1_hit_expect(scene, presented, false, "fixed text geometry")

    let hover = StateMask::hover()
    assert_true(
      scene.set_style_deltas(row, [{ mask: hover, patch: patch().bg(blue), }]),
    )
    p1_hit_expect(scene, presented, true, "gained style deltas")
    assert_true(
      scene.set_style_deltas(row, [{ mask: hover, patch: patch().bg(red), }]),
    )
    p1_hit_expect(scene, presented, false, "replaced existing style deltas")
    assert_true(scene.set_style_deltas(row, []))
    p1_hit_expect(scene, presented, true, "lost style deltas")

    assert_true(scene.set_layout(row, p1_hit_size(100.0, 30.0)))
    p1_hit_expect(scene, presented, true, "layout")
    assert_true(scene.set_action(row, 0, 31))
    p1_hit_expect(scene, presented, true, "action")
    assert_true(scene.set_control_flags(row, ctrl_disabled))
    p1_hit_expect(scene, presented, true, "disabled")
    assert_true(scene.set_text_target(root, row))
    p1_hit_expect(scene, presented, true, "text target")
    assert_true(scene.apply_scroll_request(root, 0.0, 40.0))
    p1_hit_expect(scene, presented, true, "scroll")
    assert_true(scene.remove_subtree(overflow))
    p1_hit_expect(scene, presented, true, "structure")

    let arena = FrameArena::new()
    let arena_root = arena.push_box(
      -1,
      1UL,
      p1_hit_size(100.0, 80.0),
      None,
      -1,
      -1,
    )
    arena.set_root(arena_root)
    scene.reconcile(arena)
    p1_hit_expect(scene, presented, true, "reconcile")
    scene.reconcile(arena)
    assert_eq(scene.dirty_flags() & dirty_layout, 0U)
    p1_hit_expect(scene, presented, true, "reconcile with no layout change")

    scene.mark_dirty(dirty_layout)
    assert_eq(scene.dirty_flags() & dirty_hit, 0U)
    p1_hit_expect(
      scene, presented, true, "full layout with no other hit change",
    )
  }
}

///|
test "P1 Retry preserves complete accepted hits and keymap until the next Accepted" {
  for presented in [false, true] {
    let scene = Scene::new()
    let root = scene.create_box(1UL, p1_hit_size(100.0, 80.0))
    let old = scene.create_box(2UL, p1_hit_size(100.0, 20.0))
    assert_true(scene.set_root_node(root))
    assert_true(scene.append_child(root, old))
    assert_true(scene.set_action(old, 0, 7))
    let chord = chord_char(0U, 'k')
    assert_true(scene.set_action(root, 0, 9))
    assert_true(scene.set_keymap(root, [chord], [41U]))
    p1_hit_expect(scene, presented, true, "initial publication")
    let before = scene.accepted_hits.copy()
    let count = scene.accepted_hits_rebuilds()
    let keymap = scene.cold.unwrap().accepted_keymap.unwrap()
    let nodes = keymap.nodes.copy()
    let chords = keymap.chords.copy()
    let commands = keymap.cmds.copy()
    let entries = keymap.entry_of_slot.copy()
    let generations = keymap.gen_of_slot.copy()
    let accepted = scene.accepted_frame_id()
    assert_eq(scene.hit_test_accepted(5.0, 5.0), old)
    assert_eq(scene.accepted_keymap_node_count(), 2)
    assert_true(scene.resolve_keymap_dispatch(chord) is Command(_, 0, 9, 41U))

    let new = scene.create_box(3UL, p1_hit_size(100.0, 30.0))
    assert_true(scene.insert_child_before(root, new, old))
    assert_true(scene.set_action(new, 0, 8))
    assert_true(scene.set_keymap(root, [chord], [42U]))
    p1_hit_settle(scene)
    p1_hit_submit(scene, presented, Retry)
    assert_eq(scene.accepted_hits_rebuilds(), count)
    assert_eq(scene.dirty_flags() & dirty_hit, dirty_hit)
    assert_eq(scene.accepted_hits, before)
    let still = scene.cold.unwrap().accepted_keymap.unwrap()
    assert_eq(still.nodes, nodes)
    assert_eq(still.chords, chords)
    assert_eq(still.cmds, commands)
    assert_eq(still.entry_of_slot, entries)
    assert_eq(still.gen_of_slot, generations)
    assert_eq(scene.accepted_frame_id(), accepted)
    assert_eq(scene.accepted_keymap_node_count(), 2)
    assert_eq(scene.hit_test_accepted(5.0, 5.0), old)
    assert_true(scene.resolve_keymap_dispatch(chord) is Command(_, 0, 9, 41U))

    p1_hit_expect(scene, presented, true, "pending rebuild after Retry")
    assert_eq(scene.accepted_hits_rebuilds(), count + 1U)
    assert_eq(scene.accepted_keymap_node_count(), 3)
    assert_eq(scene.hit_test_accepted(5.0, 5.0), new)
    assert_true(scene.resolve_keymap_dispatch(chord) is Command(_, 0, 9, 42U))
  }
}

///|
enum P1PresentedFeature {
  Overlay
  Animated
  RoundedClip
}

///|
test "P1 presented hit gate rebuilds paint-only frames with Overlay, springs or ext independently" {
  for feature in [P1PresentedFeature::Overlay, Animated, RoundedClip] {
    let scene = Scene::new()
    let arena = FrameArena::new()
    let root = arena.push_box(
      -1,
      1UL,
      { ..p1_hit_size(100.0, 80.0), overflow: Clip, },
      None,
      -1,
      -1,
    )
    arena.set_root(root)
    let child = arena.push_box(
      root,
      2UL,
      { ..p1_hit_size(100.0, 60.0), overflow: Clip, },
      None,
      0,
      2,
      control_flags=if feature is RoundedClip { ctrl_clip_rounded } else { 0U },
    )
    match feature {
      Overlay => {
        arena.set_layer_stack_root(root)
        let layer = arena.push_box(
          root,
          3UL,
          p1_hit_size(20.0, 20.0),
          None,
          0,
          3,
        )
        arena.set_overlay_layer(
          layer,
          layer_flag_layer,
          0UL,
          AnchorSpec::centered(),
        )
      }
      Animated =>
        arena.set_springs(child, [SpringSpec::new(Bg, SpringConfig::snappy())])
      RoundedClip => ()
    }
    scene.reconcile_with_springs(arena)
    scene.sync_cold_after_reconcile(arena, scene.root_id())
    let cold = scene.cold.unwrap()
    assert_eq(scene.has_layer_stack(), feature is Overlay)
    assert_eq(cold.springs is Some(_), feature is Animated)
    assert_eq(cold.ext is Some(_), feature is RoundedClip)
    if feature is Overlay {
      let shaper = DeterministicMetricsShaper::new()
      scene.clear_dirty(dirty_hit)
      scene.layout(100.0, 80.0, shaper)
      assert_eq(scene.dirty_flags() & dirty_hit, dirty_hit)
      scene.clear_dirty(dirty_hit | dirty_layout)
      assert_true(scene.place_overlay_layers(100.0, 80.0, shaper).is_empty())
      // An overlay follows an anchor that only scrolled, so placing one always publishes again.
      assert_eq(scene.dirty_flags() & dirty_hit, dirty_hit)
      scene.clear_dirty(dirty_hit)
      scene.layout(100.0, 80.0, shaper)
      assert_eq(scene.dirty_flags() & dirty_hit, 0U)
      scene.mark_dirty(dirty_hit)
    }
    p1_hit_expect(scene, true, true, "initial presented snapshot")
    let child_id = scene.children_ids(scene.root_id())[0]
    // A round clip is in the entries of the frames that drew it, so these are drawn.
    for blue in [9, 10] {
      let before = scene.accepted_hits_rebuilds()
      assert_true(
        scene.set_paint(
          child_id,
          Some({
            ..PaintStyle::default(),
            bg: @nb.Color::rgb(7, 8, blue),
            radius: @nb.Corners::all(6.0),
          }),
        ),
      )
      p1_hit_settle(scene)
      assert_eq(scene.dirty_flags() & dirty_hit, 0U)
      scene.encode_ext(100.0, 80.0, 1.0, @nb.Color::rgb(0, 0, 0), host_cap_all)
      |> ignore
      scene.on_submit_result_presented(Accepted, 100.0, 80.0)
      assert_eq(scene.accepted_hits_rebuilds(), before + 1U)
    }
    assert_eq(scene.hit_test_accepted(2.0, 2.0), child_id)
  }
}
