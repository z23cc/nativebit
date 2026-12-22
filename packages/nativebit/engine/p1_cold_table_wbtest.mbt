///|
test "P1 duplicate keys recover in either deletion order" {
  for remove_first in [false, true] {
    let scene = Scene::new()
    let root = scene.create_box(1UL, LayoutStyle::default())
    assert_true(scene.set_root_node(root))
    let first = scene.create_box(77UL, LayoutStyle::default())
    let second = scene.create_box(77UL, LayoutStyle::default())
    assert_true(scene.append_child(root, first))
    assert_true(scene.append_child(root, second))
    assert_true(scene.is_key_duplicated(77UL))
    assert_eq(scene.duplicate_key_count(), 1)
    assert_eq(scene.find_unique_by_key(77UL), StableId::invalid())

    let (drop, survivor) = if remove_first {
      (first, second)
    } else {
      (second, first)
    }
    assert_true(scene.remove_subtree(drop))
    assert_false(scene.is_key_duplicated(77UL))
    assert_eq(scene.duplicate_key_count(), 0)
    assert_eq(scene.find_unique_by_key(77UL), survivor)
    assert_true(scene.remove_subtree(survivor))
    assert_eq(scene.find_unique_by_key(77UL), StableId::invalid())
  }
}

///|
fn p1_check_cold_index(
  scene : Scene,
  root : StableId,
  live : Array[(UInt64, StableId)],
  retired : Array[StableId],
) -> Unit raise {
  let cold = scene.cold.unwrap()
  assert_eq(scene.live_node_count(), live.length() + 1)
  assert_eq(scene.children_ids(root), live.map(entry => entry.1))
  assert_eq(scene.find_unique_by_key(1UL), root)
  assert_eq(cold.key_primary.get(1UL), Some(root.idx))
  assert_eq(cold.focus_scope_flags.length(), live.length())
  assert_eq(cold.focus_group_mode.length(), live.length())
  assert_eq(cold.keymaps.length(), live.length())
  let missing = scene.validate_keymap_owners()
  assert_eq(missing.length(), live.length())
  for (_, id) in live {
    assert_true(scene.is_valid(id))
    assert_true(missing.contains(id))
    let packed = pack_stable_id(id)
    assert_true(cold.focus_scope_flags.contains(packed))
    assert_true(cold.focus_group_mode.contains(packed))
    assert_true(cold.keymaps.contains(packed))
  }
  for id in retired {
    assert_false(scene.is_valid(id))
    let packed = pack_stable_id(id)
    assert_false(cold.focus_scope_flags.contains(packed))
    assert_false(cold.focus_group_mode.contains(packed))
    assert_false(cold.keymaps.contains(packed))
  }

  let mut duplicate_count = 0
  let mut indexed_count = 1
  for k = 0; k < 6; k = k + 1 {
    let key = (10 + k).to_uint64()
    let ids = live.filter_map(entry => {
      if entry.0 == key {
        Some(entry.1)
      } else {
        None
      }
    })
    let duplicated = ids.length() > 1
    assert_eq(scene.is_key_duplicated(key), duplicated)
    match ids.length() {
      0 => {
        assert_eq(scene.find_unique_by_key(key), StableId::invalid())
        assert_eq(cold.key_primary.get(key), None)
        assert_eq(cold.key_dups.get(key), None)
      }
      1 => {
        indexed_count += 1
        assert_eq(scene.find_unique_by_key(key), ids[0])
        assert_eq(cold.key_primary.get(key), Some(ids[0].idx))
        assert_eq(cold.key_dups.get(key), None)
      }
      _ => {
        indexed_count += 1
        duplicate_count += 1
        assert_eq(scene.find_unique_by_key(key), StableId::invalid())
        let slots = cold.key_dups.get(key).unwrap()
        assert_eq(slots.length(), ids.length())
        for id in ids {
          assert_true(slots.contains(id.idx))
        }
      }
    }
  }
  assert_eq(scene.duplicate_key_count(), duplicate_count)
  assert_eq(cold.key_dups.length(), duplicate_count)
  assert_eq(cold.key_primary.length(), indexed_count)
}

///|
test "P1 cold owner tables stay exact over 100 seeded add and remove rounds" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, LayoutStyle::default())
  assert_true(scene.set_root_node(root))
  let live : Array[(UInt64, StableId)] = []
  let retired : Array[StableId] = []
  let mut seed = 0x9B30ACEDU
  let mut saw_duplicates = false
  for round = 0; round < 100; round = round + 1 {
    seed = seed * 1_664_525U + 1_013_904_223U
    if live.is_empty() || (live.length() < 20 && (seed >> 24) % 5U < 3U) {
      let key = 10UL + ((seed >> 12) % 6U).to_uint64()
      let id = scene.create_box(key, LayoutStyle::default())
      assert_true(scene.append_child(root, id))
      assert_true(scene.set_focus_scope(id, scope_trap))
      assert_true(scene.set_focus_group(id, focus_group_roving_v))
      assert_true(scene.set_keymap(id, [chord_char(0U, 'k')], [42U]))
      live.push((key, id))
    } else {
      let index = ((seed >> 8) % live.length().reinterpret_as_uint()).reinterpret_as_int()
      let (_, id) = live.remove(index)
      assert_true(scene.remove_subtree(id))
      retired.push(id)
    }
    p1_check_cold_index(scene, root, live, retired)
    saw_duplicates = saw_duplicates || scene.duplicate_key_count() > 0
  }
  assert_true(saw_duplicates)
  assert_false(retired.is_empty())
  assert_true(scene.remove_subtree(root))
  let cold = scene.cold.unwrap()
  assert_eq(scene.live_node_count(), 0)
  assert_eq(scene.duplicate_key_count(), 0)
  assert_true(cold.key_primary.is_empty())
  assert_true(cold.key_dups.is_empty())
  assert_true(cold.focus_scope_flags.is_empty())
  assert_true(cold.focus_group_mode.is_empty())
  assert_true(cold.keymaps.is_empty())
  for (_, id) in live {
    assert_false(scene.is_valid(id))
  }
}

///|
test "P1 keymap owner diagnostics track action changes and slot reuse" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, { ..LayoutStyle::default(), overflow: Clip, })
  assert_true(scene.set_root_node(root))
  let owner = scene.create_box(2UL, LayoutStyle::default())
  assert_true(scene.append_child(root, owner))
  assert_eq(scene.overflow_of(root), Some(Clip))
  assert_eq(scene.overflow_of(owner), Some(Visible))
  let chord = chord_char(0U, 'k')
  assert_true(scene.set_keymap(owner, [chord], [42U]))
  assert_eq(scene.validate_keymap_owners(), [owner])
  assert_true(scene.set_action(owner, 0, 5))
  assert_true(scene.validate_keymap_owners().is_empty())
  assert_true(scene.set_action(owner, -1, -1))
  assert_eq(scene.validate_keymap_owners(), [owner])
  assert_true(scene.remove_subtree(owner))
  let replacement = scene.create_box(3UL, LayoutStyle::default())
  assert_true(scene.append_child(root, replacement))
  assert_eq(replacement.idx, owner.idx)
  assert_eq(scene.overflow_of(owner), None)
  assert_true(scene.validate_keymap_owners().is_empty())
  assert_true(scene.cold.unwrap().keymaps.is_empty())
}
