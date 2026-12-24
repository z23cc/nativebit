///|
fn p33_layout(height : Float, clip~ : Bool = false) -> @engine.LayoutStyle {
  {
    ..@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(height)),
    direction: Column,
    flex_shrink: 0.0,
    overflow: if clip {
      Clip
    } else {
      Visible
    },
  }
}

///|
fn p33_publish(scene : @engine.Scene) -> Unit {
  scene.layout(100.0, 100.0, @engine.DeterministicMetricsShaper::new())
  scene.clear_dirty(@engine.dirty_layout)
  scene.settle_focus_scopes(100.0, 100.0) |> ignore
  scene.publish_accepted_snapshot(100.0, 100.0)
  scene.publish_accepted_keymap()
}

///|
fn p33_visible(
  scene : @engine.Scene,
  target : @engine.StableId,
  clips : Array[@engine.StableId],
) -> Unit raise {
  assert_eq(scene.focused_id(), target)
  let r = scene.abs_rect(target).unwrap()
  assert_true(r.h > 0.0)
  for clip in clips {
    let c = scene.abs_rect(clip).unwrap()
    assert_true(r.y >= c.y && r.y + r.h <= c.y + c.h)
  }
}

///|
test "P33 scoped Tab skips virtual overscan while roving and focus_id reveal it" {
  for is_virtual in [false, true] {
    let scene = @engine.Scene::new()
    let outer = scene.create_box(1UL, p33_layout(100.0, clip=true))
    assert_true(scene.set_root_node(outer))
    let first = scene.create_box(2UL, p33_layout(20.0))
    let gap = scene.create_box(3UL, p33_layout(100.0))
    let inner = scene.create_box(4UL, p33_layout(60.0, clip=true))
    let after = scene.create_box(5UL, p33_layout(20.0))
    for node in [first, gap, inner, after] {
      assert_true(scene.append_child(outer, node))
    }
    let rows = Array::makei(8, i => {
      scene.create_box(10UL + i.to_uint64(), p33_layout(20.0))
    })
    if is_virtual {
      assert_true(
        scene.set_virtual_list_window(
          inner,
          {
            row_h_pt: 20.0,
            total_rows: 100,
            first_row: 0,
            bucket_h_pt: 80.0,
            rendered_bucket: 0,
          },
          rows,
        )
        is Ok(_),
      )
    } else {
      assert_true(scene.replace_children(inner, rows))
    }
    let last = rows[7]
    for node in [first, rows[1], last, after] {
      assert_true(scene.set_control_flags(node, @engine.ctrl_focusable))
    }
    scene.set_focus_hidden(rows[1], true)
    p33_publish(scene)
    assert_true(scene.abs_rect(last).unwrap().y >= 100.0)
    assert_false(scene.focus_id(rows[1], 100.0, 100.0))
    assert_true(scene.apply_tab_in_scope(false, 100.0, 100.0))
    p33_visible(scene, first, [outer])
    assert_true(scene.apply_tab_in_scope(false, 100.0, 100.0))
    if is_virtual {
      p33_visible(scene, after, [outer])
      assert_eq(scene.scroll_offset_d(inner).unwrap().1, 0.0)
    } else {
      p33_visible(scene, last, [outer, inner])
      assert_true(scene.scroll_offset_d(inner).unwrap().1 > 0.0)
    }
    assert_true(scene.apply_tab_in_scope(true, 100.0, 100.0))
    p33_visible(scene, first, [outer])
    if !is_virtual {
      assert_true(scene.apply_scroll_request(inner, 0.0, 0.0))
    }
    assert_true(scene.focus_id(last, 100.0, 100.0))
    p33_visible(scene, last, [outer, inner])
    assert_true(scene.set_focus_group(outer, @engine.focus_group_roving_v))
    assert_true(scene.apply_roving_arrow(@engine.vk_up, 100.0, 100.0))
    p33_visible(scene, first, [outer])
    assert_true(scene.apply_scroll_request(inner, 0.0, 0.0))
    assert_true(scene.apply_roving_arrow(@engine.vk_down, 100.0, 100.0))
    p33_visible(scene, last, [outer, inner])
  }
}

///|
test "P33 pending focus settles after layout and a collapsed clip stays unreachable" {
  let scene = @engine.Scene::new()
  let root = scene.create_box(1UL, p33_layout(100.0))
  let clip = scene.create_box(2UL, p33_layout(0.0, clip=true))
  let child = scene.create_box(3UL, p33_layout(20.0))
  let next = scene.create_box(4UL, p33_layout(20.0))
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, clip))
  assert_true(scene.append_child(clip, child))
  assert_true(scene.append_child(root, next))
  for node in [child, next] {
    assert_true(scene.set_control_flags(node, @engine.ctrl_focusable))
  }
  p33_publish(scene)
  assert_false(scene.focus_id(child, 100.0, 100.0))
  assert_true(scene.apply_tab_in_scope(false, 100.0, 100.0))
  assert_eq(scene.focused_id(), next)
  assert_true(scene.set_layout(clip, p33_layout(40.0, clip=true)))
  assert_true(scene.focus_id(child, 100.0, 100.0))
  assert_eq(scene.focused_id(), next)
  p33_publish(scene)
  p33_visible(scene, child, [clip])
}

///|
priv enum P33Loss {
  Remove
  Disable
  Hide
}

///|
test "P33 scoped Tab resumes beside a lost stop unless explicit focus supersedes it" {
  for loss in ([Remove, Disable, Hide] : Array[P33Loss]) {
    for backwards in [false, true] {
      for explicit in [false, true] {
        let scene = @engine.Scene::new()
        let root = scene.create_box(1UL, p33_layout(100.0))
        assert_true(scene.set_root_node(root))
        let nodes = Array::makei(5, i => {
          scene.create_box(10UL + i.to_uint64(), p33_layout(20.0))
        })
        assert_true(scene.replace_children(root, nodes))
        for node in nodes {
          assert_true(scene.set_control_flags(node, @engine.ctrl_focusable))
        }
        p33_publish(scene)
        assert_true(scene.focus_id(nodes[2], 100.0, 100.0))
        match loss {
          Remove => assert_true(scene.remove_subtree(nodes[2]))
          Disable =>
            assert_true(
              scene.set_control_flags(
                nodes[2],
                @engine.ctrl_focusable | @engine.ctrl_disabled,
              ),
            )
          Hide => scene.set_focus_hidden(nodes[2], true)
        }
        p33_publish(scene)
        if loss is Hide {
          assert_eq(scene.focused_id(), nodes[2])
        } else {
          assert_false(scene.focused_id().is_present())
        }
        if explicit {
          assert_true(
            scene.focus_id(nodes[if backwards { 4 } else { 0 }], 100.0, 100.0),
          )
        }
        assert_true(scene.apply_tab_in_scope(backwards, 100.0, 100.0))
        let expected = if backwards == explicit { 3 } else { 1 }
        assert_eq(scene.focused_id(), nodes[expected])
      }
    }
  }
}

///|
test "Tab passes a scope that is apart, stays in it, and leaves it with the scope" {
  let scene = @engine.Scene::new()
  let root = scene.create_box(1, p33_layout(100.0))
  assert_true(scene.set_root_node(root))
  let before = scene.create_box(2, p33_layout(10.0))
  let node = scene.create_box(3, p33_layout(20.0))
  let after = scene.create_box(4, p33_layout(10.0))
  let one = scene.create_box(5, p33_layout(10.0))
  let two = scene.create_box(6, p33_layout(10.0))
  for n in [before, node, after] {
    assert_true(scene.append_child(root, n))
  }
  for n in [one, two] {
    assert_true(scene.append_child(node, n))
  }
  for n in [before, after, one, two] {
    assert_true(scene.set_control_flags(n, @engine.ctrl_focusable))
  }
  assert_true(scene.set_focus_scope(node, @engine.scope_apart))
  p33_publish(scene)
  let tab = (back : Bool) => {
    assert_true(scene.apply_tab_in_scope(back, 100, 100))
    scene.focused_id()
  }
  assert_eq([tab(false), tab(false), tab(true)], [before, after, before])
  // A press, a key of the app and assistive technology still get in.
  assert_true(scene.focus_id(one, 100, 100))
  assert_eq([tab(false), tab(false), tab(true)], [two, one, two])
  // With no stop in it at all Tab stays where it is.
  for n in [one, two] {
    let skipped = @engine.ctrl_focusable | @engine.ctrl_skip_tab
    assert_true(scene.set_control_flags(n, skipped))
  }
  p33_publish(scene)
  assert_true(scene.focus_id(one, 100, 100))
  assert_eq([tab(false), tab(true)], [one, one])
  scene.set_focus_scope(node, 0) |> ignore
  assert_eq(tab(false), after)
}
