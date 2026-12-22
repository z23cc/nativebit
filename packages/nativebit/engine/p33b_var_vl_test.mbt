///|
test "p33b_var_height_index_fenwick_adaptive_push_splice_and_anchors" {
  // 1. Dual Int64 1/64-pt Fenwick adaptive mean (k=10 O(1) est_q update)
  let idx = @engine.VarHeightIndex::new(100_000, initial_est_pt=10.0)
  assert_eq(idx.len(), 100_000)
  assert_eq(idx.est_pt(), 10.0)
  assert_eq(idx.total_h_pt(), 1_000_000.0)
  assert_eq(idx.row_at_y(500_000.0), 50_000)

  // Measure first 10 rows at 100.0 pt -> est_pt jumps immediately to 100.0 in O(1)!
  for r = 0; r < 10; r = r + 1 {
    assert_true(idx.set_measured(r, 100.0))
  }
  assert_eq(idx.measured_count(), 10)
  assert_eq(idx.est_pt(), 100.0)
  assert_eq(idx.total_h_pt(), 10_000_000.0)
  assert_eq(idx.prefix_pt(50_000), 5_000_000.0)
  assert_eq(idx.row_at_y(5_000_000.0), 50_000)
  // Idempotent set_measured returns false
  assert_true(!idx.set_measured(0, 100.0))

  // 2. Tail append fast-path push() matches brute-force across power-of-two boundaries
  let idx2 = @engine.VarHeightIndex::new(5, initial_est_pt=24.0)
  let _ = idx2.set_measured(0, 30.25)
  let _ = idx2.set_measured(2, 60.5)
  let _ = idx2.set_measured(4, 12.75)
  idx2.push(512)
  assert_eq(idx2.len(), 517)
  // Measure a few appended rows spanning power-of-two boundaries
  let _ = idx2.set_measured(5, 48.0)
  let _ = idx2.set_measured(63, 72.5)
  let _ = idx2.set_measured(64, 18.25)
  let _ = idx2.set_measured(255, 96.0)
  let _ = idx2.set_measured(256, 36.0)
  let _ = idx2.set_measured(516, 84.0)
  // Brute-force verify EVERY prefix_q and row_at_y_q across all 517 rows!
  let mut brute_q = 0L
  for r = 0; r < idx2.len(); r = r + 1 {
    assert_eq(idx2.prefix_q(r), brute_q)
    let rh_q = idx2.row_h_q(r)
    if rh_q > 0L {
      assert_eq(idx2.row_at_y_q(brute_q), r)
      assert_eq(idx2.row_at_y_q(brute_q + rh_q - 1L), r)
    }
    brute_q = brute_q + rh_q
  }
  assert_eq(idx2.total_h_q(), brute_q)

  // 3. Mid-list splice(pos, del, ins) preserves untouched measured heights and exact sums
  let idx3 = @engine.VarHeightIndex::new(6, initial_est_pt=40.0)
  let _ = idx3.set_measured(0, 20.0)
  let _ = idx3.set_measured(1, 30.0)
  let _ = idx3.set_measured(2, 50.0)
  let _ = idx3.set_measured(3, 70.0)
  let _ = idx3.set_measured(4, 90.0)
  let _ = idx3.set_measured(5, 110.0)
  // Delete [1, 3) (rows 1 & 2) and insert 3 unmeasured rows at pos 1 -> len = 7
  idx3.splice(1, 2, 3)
  assert_eq(idx3.len(), 7)
  assert_eq(idx3.measured_count(), 4) // rows 0(20), 4(70), 5(90), 6(110)
  assert_eq(idx3.row_h_pt(0), 20.0)
  assert_true(!idx3.is_measured(1))
  assert_true(!idx3.is_measured(2))
  assert_true(!idx3.is_measured(3))
  assert_eq(idx3.row_h_pt(4), 70.0)
  assert_eq(idx3.row_h_pt(5), 90.0)
  assert_eq(idx3.row_h_pt(6), 110.0)
  // Mean of {20, 70, 90, 110} = 72.5 pt
  assert_eq(idx3.est_pt(), 72.5)
  let mut bq3 = 0L
  for r = 0; r < idx3.len(); r = r + 1 {
    assert_eq(idx3.prefix_q(r), bq3)
    bq3 = bq3 + idx3.row_h_q(r)
  }
  assert_eq(idx3.total_h_q(), bq3)

  // 4. encode_vl_anchor_var / decode_vl_anchor_var exact round-trip + fixed-VL 1_999_000.1 invariance
  let test_sy = idx3.prefix_pt(5) + 17.5
  let (ar, aoff) = @engine.encode_vl_anchor_var(test_sy, idx3)
  assert_eq(ar, 5)
  assert_eq(aoff, 17.5)
  let restored_sy = @engine.decode_vl_anchor_var(
    ar,
    aoff.reinterpret_as_uint64(),
    idx3,
  )
  assert_eq(restored_sy, test_sy)

  // Fixed-height 1_999_000.1 bitwise invariance check
  let fixed_sy = 1_999_000.1
  let (ffr, foff) = @engine.encode_vl_anchor(fixed_sy, 20.0)
  let fixed_rt = @engine.decode_vl_anchor(
    ffr,
    foff.reinterpret_as_uint64(),
    (20.0 : Double).reinterpret_as_uint64(),
    20.0,
  )
  assert_eq(fixed_rt.reinterpret_as_uint64(), fixed_sy.reinterpret_as_uint64())

  // 5. VarListEditLog sliding window trims head while advancing rev monotonically
  let mut log = @engine.VarListEditLog::empty()
  for i = 0; i < 5; i = i + 1 {
    log = log.push(Append(i + 1), max_keep=3)
  }
  assert_eq(log.rev, 5U)
  assert_eq(log.edits.length(), 3)
  assert_eq(log.edits[0], @engine.VarListEdit::Append(3))
  assert_eq(log.edits[2], @engine.VarListEdit::Append(5))
}

///|
test "p33b_round2_implicit_tail_1m_and_raw_set_virtual_list_flags" {
  // Codex P1 #8: O(1) implicit unmeasured tail handles Append(1_000_000) without materializing 1M slots.
  let idx = @engine.VarHeightIndex::new(10, initial_est_pt=20.0)
  idx.push(1_000_000)
  assert_eq(idx.len(), 1_000_010)
  assert_true(idx.set_measured(0, 50.0))
  assert_eq(idx.est_pt(), 50.0)
  assert_eq(idx.prefix_pt(1_000_000), 50_000_000.0)
  assert_eq(idx.row_at_y(50_000_000.0), 1_000_000)
  assert_eq(idx.total_h_pt(), 50_000_500.0)
  // Tail splice strictly beyond measured cap stays O(1)
  idx.splice(900_000, 100_000, 50_000)
  assert_eq(idx.len(), 950_010)
  assert_eq(idx.row_h_pt(0), 50.0)
  // Prepend 5 unmeasured rows before measured prefix shifts row 0 -> row 5 cleanly
  idx.splice(0, 0, 5)
  assert_eq(idx.len(), 950_015)
  assert_true(!idx.is_measured(0))
  assert_true(idx.is_measured(5))
  assert_eq(idx.row_h_pt(5), 50.0)
  assert_eq(idx.prefix_pt(6), 300.0)

  // Codex P1 #7: Raw FrameArena::push_box (default control_flags=0U) + set_virtual_list MUST set ctrl_virtual_list.
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let root = arena.push_box(
    -1,
    1UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(200.0)),
      overflow: Clip,
    },
    None,
    0,
    -1,
  )
  arena.set_root(root)
  arena.set_virtual_list(root, 50.0, 1000, 0, 200.0, 0)
  scene.reconcile(arena)
  scene.sync_cold_after_reconcile(arena, @engine.StableId::invalid())
  let shaper = @engine.DeterministicMetricsShaper::new()
  scene.layout(400.0, 200.0, shaper)
  let id = scene.find_unique_by_key(1UL)
  assert_true(id.is_present())
  scene.set_scroll_offset_d(id, 0.0, 500.0)
  let (sx, sy) = scene.scroll_offset_d(id).unwrap()
  assert_eq(sx, 0.0)
  assert_eq(sy, 500.0)

  // Codex P1 #4: Setting positive fixed VL metadata then clearing with 0.0 MUST clear ctrl_virtual_list
  // so the Clip box reverts to ordinary child-extent scrolling (1000pt child in 100pt viewport -> 500.0).
  let scene2 = @engine.Scene::new()
  let arena2 = @engine.FrameArena::new()
  let box2 = arena2.push_box(
    -1,
    2UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(100.0)),
      overflow: Clip,
    },
    None,
    0,
    -1,
  )
  let _ = arena2.push_box(
    box2,
    3UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(1000.0)),
      flex_shrink: 0.0,
    },
    None,
    0,
    -1,
  )
  arena2.set_root(box2)
  arena2.set_virtual_list(box2, 50.0, 1000, 0, 200.0, 0)
  arena2.set_virtual_list(box2, 0.0, 0, 0, 0.0, 0)
  scene2.reconcile(arena2)
  scene2.sync_cold_after_reconcile(arena2, @engine.StableId::invalid())
  scene2.layout(200.0, 100.0, shaper)
  let id2 = scene2.find_unique_by_key(2UL)
  assert_true(id2.is_present())
  scene2.set_scroll_offset_d(id2, 0.0, 500.0)
  let (sx2, sy2) = scene2.scroll_offset_d(id2).unwrap()
  assert_eq(sx2, 0.0)
  assert_eq(sy2, 500.0)
}
