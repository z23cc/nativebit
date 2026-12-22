///|
fn p1_vl_spec() -> VirtualListWindowSpec {
  {
    row_h_pt: 20.0,
    total_rows: 100,
    first_row: 0,
    bucket_h_pt: 80.0,
    rendered_bucket: 0,
  }
}

///|
fn p1_vl_layout(overflow : Overflow) -> LayoutStyle {
  { ..LayoutStyle::default().with_w(Pt(120.0)).with_h(Pt(80.0)), overflow, }
}

///|
fn p1_vl_columns(scene : Scene, list : StableId) -> VirtualListWindowSpec {
  let slot = list.idx
  {
    row_h_pt: scene.vl_row_h[slot],
    total_rows: scene.vl_total_rows[slot],
    first_row: scene.vl_first_row[slot],
    bucket_h_pt: scene.vl_bucket_h[slot],
    rendered_bucket: scene.vl_rendered_bucket[slot],
  }
}

///|
fn p1_vl_assert_rejected(
  scene : Scene,
  list : StableId,
  submitted_list : StableId,
  spec : VirtualListWindowSpec,
  rows : Array[StableId],
  defect : VirtualListDefect,
) -> Unit raise {
  let columns = p1_vl_columns(scene, list)
  let slot = list.idx
  let derived = (scene.vl_origin_d[slot], scene.vl_total_h_d[slot])
  let parents = scene.parents.copy()
  let first_child = scene.first_child.copy()
  let next_sibling = scene.next_sibling.copy()
  let live = scene.live_node_count()
  let flags = scene.control_flags_of(list)
  let dirty = scene.dirty_flags()
  assert_eq(
    scene.set_virtual_list_window(submitted_list, spec, rows),
    Err(defect),
  )
  assert_eq(scene.parents, parents)
  assert_eq(scene.first_child, first_child)
  assert_eq(scene.next_sibling, next_sibling)
  assert_eq(scene.live_node_count(), live)
  assert_eq(scene.control_flags_of(list), flags)
  assert_eq(p1_vl_columns(scene, list), columns)
  assert_eq((scene.vl_origin_d[slot], scene.vl_total_h_d[slot]), derived)
  assert_eq(scene.dirty_flags(), dirty)
}

///|
test "P1 D2 validation failures preserve both virgin and committed windows" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, LayoutStyle::default())
  let list = scene.create_box(2UL, p1_vl_layout(Clip))
  let held = scene.create_box(3UL, LayoutStyle::default())
  let foreign = scene.create_box(4UL, LayoutStyle::default())
  let orphan = scene.create_box(5UL, LayoutStyle::default())
  let old_row = scene.create_box(6UL, LayoutStyle::default())
  let invalid = StableId::invalid()
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, list))
  assert_true(scene.append_child(root, held))
  assert_true(scene.append_child(held, foreign))
  let valid = p1_vl_spec()
  for committed in [false, true] {
    if committed {
      assert_true(
        scene.set_virtual_list_window(list, valid, [old_row]) is Ok(_),
      )
      assert_true(scene.validate_virtual_list(list).is_empty())
    } else {
      assert_eq(scene.control_flags_of(list) & ctrl_virtual_list, 0U)
      assert_true(scene.virtual_list_state(list) is None)
    }
    scene.clear_dirty(scene.dirty_flags())
    for
      (spec, defect) in [
        ({ ..valid, row_h_pt: 0.0, }, NonPositiveRowHeight(0.0)),
        ({ ..valid, bucket_h_pt: -1.0, }, NonPositiveBucketHeight(-1.0)),
        ({ ..valid, first_row: -1, }, NegativeFirstRow(-1)),
        ({ ..valid, total_rows: 3, first_row: 4, }, FirstRowPastTotal(4, 3)),
        (
          { ..valid, total_rows: 3, first_row: 3, },
          MountedExceedsRemaining(1, 0),
        ),
        ({ ..valid, rendered_bucket: 1, }, BucketWindowMismatch(1, 0)),
      ] {
      p1_vl_assert_rejected(scene, list, list, spec, [orphan], defect)
    }
    p1_vl_assert_rejected(
      scene,
      list,
      invalid,
      valid,
      [orphan],
      InvalidListNode,
    )
    for
      bad_rows in [
        [orphan, invalid],
        [orphan, orphan],
        [orphan, root],
        [orphan, list],
        [orphan, foreign],
      ] {
      p1_vl_assert_rejected(scene, list, list, valid, bad_rows, InvalidListNode)
    }
  }
}

///|
test "P1 D2 direct row audit detects a wrapper and replacing it frees its subtree" {
  let scene = Scene::new()
  let list = scene.create_box(1UL, p1_vl_layout(Clip))
  let wrapper = scene.create_box(2UL, LayoutStyle::default())
  let nested = scene.create_box(3UL, LayoutStyle::default())
  let row = scene.create_box(4UL, LayoutStyle::default())
  assert_true(scene.set_root_node(list))
  assert_true(scene.append_child(wrapper, nested))
  let spec = p1_vl_spec()
  assert_true(scene.set_virtual_list_window(list, spec, [wrapper]) is Ok(_))
  assert_eq(scene.validate_virtual_list(list), [NonDirectRowWrapperSuspected(1)])
  let before = scene.live_node_count()

  assert_true(
    scene.set_virtual_list_window(
      list,
      { ..spec, first_row: 4, rendered_bucket: 1, },
      [row],
    )
    is Ok(_),
  )
  assert_eq(scene.live_node_count(), before - 2)
  assert_false(scene.is_valid(wrapper))
  assert_false(scene.is_valid(nested))
  assert_eq(scene.children_ids(list), [row])
  assert_eq(scene.control_flags_of(list) & ctrl_virtual_list, ctrl_virtual_list)
  assert_eq(scene.virtual_list_state(list), Some((20.0, 100, 4, 80.0, 1, 1)))
  assert_true(scene.validate_virtual_list(list).is_empty())
}

///|
test "P1 D11 fixed-row reveal scrolls minimally and clamps both ends" {
  let scene = Scene::new()
  let list = scene.create_box(1UL, p1_vl_layout(Clip))
  assert_true(scene.set_root_node(list))
  assert_true(scene.set_virtual_list_window(list, p1_vl_spec(), []) is Ok(_))
  scene.layout(120.0, 80.0, DeterministicMetricsShaper::new())
  scene.clear_dirty(dirty_layout | dirty_hit | dirty_scroll)
  assert_false(scene.reveal_virtual_list_row(list, 3))
  assert_eq(scene.dirty_flags() & (dirty_hit | dirty_scroll), 0U)
  assert_true(scene.reveal_virtual_list_row(list, 4))
  assert_eq(scene.scroll_offset_d(list), Some((0.0, 20.0)))
  assert_true(scene.reveal_virtual_list_row(list, 10))
  assert_eq(scene.scroll_offset_d(list), Some((0.0, 140.0)))
  assert_true(scene.reveal_virtual_list_row(list, 2))
  assert_eq(scene.scroll_offset_d(list), Some((0.0, 40.0)))
  assert_true(scene.reveal_virtual_list_row(list, -200))
  assert_eq(scene.scroll_offset_d(list), Some((0.0, 0.0)))
  assert_true(scene.reveal_virtual_list_row(list, 200))
  assert_eq(scene.scroll_offset_d(list), Some((0.0, 1920.0)))
  assert_false(scene.reveal_virtual_list_row(list, 99))
}

///|
test "P1 D11 refuses Visible containers and nonpositive row height" {
  let shaper = DeterministicMetricsShaper::new()
  let scene = Scene::new()
  let list = scene.create_box(1UL, p1_vl_layout(Visible))
  assert_true(scene.set_root_node(list))
  assert_true(scene.set_virtual_list_window(list, p1_vl_spec(), []) is Ok(_))
  scene.layout(120.0, 80.0, shaper)
  scene.clear_dirty(scene.dirty_flags())
  assert_false(scene.reveal_virtual_list_row(list, 20))
  assert_eq(scene.scroll_offset_d(list), Some((0.0, 0.0)))
  assert_eq(scene.dirty_flags(), 0U)

  let arena = FrameArena::new()
  let root = arena.push_box(-1, 1UL, p1_vl_layout(Clip), None, -1, -1)
  arena.set_virtual_list(root, 0.0, 100, 0, 80.0, 0)
  arena.set_root(root)
  scene.reconcile(arena)
  scene.layout(120.0, 80.0, shaper)
  scene.clear_dirty(scene.dirty_flags())
  assert_eq(scene.vl_total_rows[list.idx], 100)
  assert_eq(scene.vl_row_h[list.idx], 0.0)
  assert_false(scene.reveal_virtual_list_row(list, 20))
  assert_eq(scene.scroll_offset_d(list), Some((0.0, 0.0)))
  assert_eq(scene.dirty_flags(), 0U)
}

///|
test "window replacement recovers from rejected prefixes and frees only dropped subtrees" {
  let scene = Scene::new()
  let layout = LayoutStyle::default()
  let ancestor = scene.create_box(1UL, layout)
  let list = scene.create_box(2UL, p1_vl_layout(Clip))
  assert_true(scene.append_child(ancestor, list))
  let rows = Array::makei(6, i => scene.create_box(i.to_uint64() + 10UL, layout))
  let nested = scene.create_box(30UL, layout)
  assert_true(scene.append_child(rows[2], nested))
  let spec = p1_vl_spec()
  assert_true(scene.set_virtual_list_window(list, spec, rows) is Ok(_))
  let fresh = scene.create_box(31UL, layout)
  for bad in [rows[1], ancestor, StableId::invalid()] {
    p1_vl_assert_rejected(
      scene,
      list,
      list,
      spec,
      [rows[1], fresh, rows[5], bad],
      InvalidListNode,
    )
  }
  let kept = [rows[5], fresh, rows[1], rows[3]]
  assert_true(scene.set_virtual_list_window(list, spec, kept) is Ok(_))
  assert_eq(scene.children_ids(list), kept)
  for id in [rows[0], rows[2], rows[4], nested] {
    assert_false(scene.is_valid(id))
  }
  let reused = scene.create_box(32UL, layout)
  assert_eq(reused.idx, rows[4].idx)
  assert_false(scene.replace_children(list, [fresh, rows[4]]))
  assert_eq(scene.children_ids(list), kept)
  assert_true(scene.replace_children(list, [fresh, reused]))
  assert_eq(scene.children_ids(list), [fresh, reused])
  assert_true(scene.replace_children(list, []))
  assert_eq(scene.live_node_count(), 2)
}

///|
test "window audit preserves defect ordering" {
  let scene = Scene::new()
  let list = scene.create_box(1UL, p1_vl_layout(Clip))
  let spec = p1_vl_spec()
  assert_true(scene.set_virtual_list_window(list, spec, []) is Ok(_))
  scene.vl_row_h[list.idx] = 0.0
  scene.vl_bucket_h[list.idx] = -1.0
  scene.vl_first_row[list.idx] = -2
  scene.vl_rendered_bucket[list.idx] = -1
  assert_eq(scene.validate_virtual_list(list), [
    NonPositiveRowHeight(0.0),
    NonPositiveBucketHeight(-1.0),
    NegativeFirstRow(-2),
    BucketWindowMismatch(-1, -2),
  ])
}
