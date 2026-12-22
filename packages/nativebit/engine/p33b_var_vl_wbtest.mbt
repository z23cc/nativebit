///|
test "p33b_round2_var_vl_indexed_heights_pruned_on_unmount" {
  // Codex P1 #6: Mounting/unmounting var-VL across 64 cycles MUST prune SceneColdState.var_vl_indexed_heights to 0.
  let scene = Scene::new()
  for cycle = 0; cycle < 64; cycle = cycle + 1 {
    let arena = FrameArena::new()
    let root = arena.push_box(
      -1,
      1UL,
      LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(300.0)),
      None,
      0,
      -1,
    )
    arena.set_root(root)
    let vl_key = (1000 + cycle).to_uint64()
    let _ = arena.push_box(
      root,
      vl_key,
      {
        ..LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(200.0)),
        overflow: Clip,
      },
      None,
      0,
      -1,
      control_flags=ctrl_virtual_list,
    )
    scene.reconcile(arena)
    scene.sync_cold_after_reconcile(arena, StableId::invalid())
    let vl_id = scene.find_unique_by_key(vl_key)
    assert_true(vl_id.is_present())
    scene.set_var_vl_indexed_heights(vl_id, [40.0, 60.0])
    assert_eq(scene.cold.unwrap().var_vl_indexed_heights.length(), 1)
  }
  // Unmount final var-VL
  let arena_empty = FrameArena::new()
  let root_empty = arena_empty.push_box(
    -1,
    1UL,
    LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(300.0)),
    None,
    0,
    -1,
  )
  arena_empty.set_root(root_empty)
  scene.reconcile(arena_empty)
  scene.sync_cold_after_reconcile(arena_empty, StableId::invalid())
  assert_eq(scene.cold.unwrap().var_vl_indexed_heights.length(), 0)
}

///|
test "p33b_round3_sparse_avl_tail_1m_and_brute_force_parity" {
  // Codex P1 #2: push(1M) + set_measured(999_999, 60.0) MUST allocate strictly 1 node (zero prefix fill).
  let idx = VarHeightIndex::new(0, initial_est_pt=20.0)
  idx.push(1_000_000)
  assert_eq(idx.n_row.length(), 0)
  assert_true(idx.set_measured(999_999, 60.0))
  assert_eq(idx.n_row.length(), 1)
  assert_eq(idx.measured_count(), 1)
  assert_eq(idx.est_pt(), 60.0)
  assert_eq(idx.prefix_pt(999_999), 999_999.0 * 60.0)
  assert_eq(idx.row_at_y(999_999.0 * 60.0), 999_999)
  assert_eq(idx.row_at_y(999_999.0 * 60.0 - 1.0), 999_998)
  assert_eq(idx.total_h_pt(), 1_000_000.0 * 60.0)
  // Also measure row 0 and splice at pos 0 -> still only 2 nodes total!
  assert_true(idx.set_measured(0, 40.0))
  assert_eq(idx.n_row.length(), 2)
  assert_eq(idx.est_pt(), 50.0)
  idx.splice(0, 0, 3)
  assert_eq(idx.len(), 1_000_003)
  assert_eq(idx.n_row.length(), 2)
  assert_eq(idx.row_h_pt(3), 40.0)
  assert_eq(idx.row_h_pt(1_000_002), 60.0)

  // Brute-force parity with sparse measurements, 0-height rows, updates, and splices.
  let n = 80
  let sp = VarHeightIndex::new(n, initial_est_pt=24.0)
  let oracle : Array[Int64] = Array::make(n, -1L)
  let ops : Array[(Int32, Double)] = [
    (79, 50.0),
    (0, 12.5),
    (40, 0.0),
    (41, 0.0),
    (17, 88.25),
    (63, 31.75),
    (17, 19.5),
    (5, 100.0),
    (78, 0.0),
    (39, 44.0),
  ]
  for op in ops {
    let (r, h) = op
    let _ = sp.set_measured(r, h)
    oracle[r] = vl_quantize_pt(h)
  }
  assert_eq(sp.n_row.length(), 9)
  let eq = sp.est_q()
  let mut pref = 0L
  for r = 0; r < n; r = r + 1 {
    let rh = if oracle[r] >= 0L { oracle[r] } else { eq }
    assert_eq(sp.row_h_q(r), rh)
    assert_eq(sp.prefix_q(r), pref)
    if rh > 0L {
      assert_eq(sp.row_at_y_q(pref), r)
      assert_eq(sp.row_at_y_q(pref + rh - 1L), r)
    }
    pref = pref + rh
  }
  assert_eq(sp.total_h_q(), pref)
  // At 0-height rows 40 & 41, row_at_y_q(prefix_q(40)) MUST return largest r with prefix_q(r) <= y_q -> 42!
  assert_eq(sp.row_at_y_q(sp.prefix_q(40)), 42)
}
