///|
/// Phase 1 revision regressions.
///
/// Each test here failed before the fix it names. They pin the one invariant `Scene::layout`
/// is allowed to answer from the in-place boundary queue, the exactness of the cold key index
/// across a `reconcile` that was never followed by `sync_cold_after_reconcile`, the D2 window
/// contract, and the `checked_spans` invariant the incremental text writers share with
/// `FrameArena::reconcile`.

///|
fn p1r_pt(w : Float, h : Float) -> @engine.LayoutStyle {
  @engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h))
}

///|
fn p1r_clip(w : Float, h : Float) -> @engine.LayoutStyle {
  { ..p1r_pt(w, h), overflow: Clip, }
}

///|
fn p1r_auto() -> @engine.LayoutStyle {
  @engine.LayoutStyle::default()
}

///|
/// Full geometry dump, `content_w` / `content_h` included — a boundary pins `w` / `h`, so a
/// lost re-placement is only visible in the content extents.
fn p1r_dump(scene : @engine.Scene, id : @engine.StableId) -> String {
  let buf = StringBuilder()
  p1r_dump_node(scene, id, buf)
  buf.to_string()
}

///|
fn p1r_dump_node(
  scene : @engine.Scene,
  id : @engine.StableId,
  buf : StringBuilder,
) -> Unit {
  match scene.layout_rect(id) {
    Some(r) =>
      buf.write_string(
        "\{r.x},\{r.y},\{r.w},\{r.h},\{r.content_w},\{r.content_h};",
      )
    None => buf.write_string("<dead>;")
  }
  for c in scene.children_ids(id) {
    p1r_dump_node(scene, c, buf)
  }
}

///|
/// Same shape, but with a viewport-relative root, so the viewport genuinely drives geometry.
fn p1r_build_pct_split(arena : @engine.FrameArena, left : String) -> Unit {
  arena.clear()
  let root = arena.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
    None,
    -1,
    -1,
  )
  let bl = arena.push_box(root, 2UL, p1r_clip(300.0, 40.0), None, -1, -1)
  let _ = arena.push_text(
    bl,
    3UL,
    p1r_pt(300.0, 20.0),
    None,
    left,
    @engine.TextStyle::default(),
    -1,
    -1,
  )
  arena.set_root(root)
}

///|
/// root -> (Clip Pt box -> Pt text) + (Auto box -> Auto text). The left text is a strict
/// Relayout Boundary at depth 2; the right one can only be settled by a full pass.
fn p1r_build_split(
  arena : @engine.FrameArena,
  left : String,
  right : String,
) -> Unit {
  arena.clear()
  let root = arena.push_box(-1, 1UL, p1r_pt(300.0, 400.0), None, -1, -1)
  let bl = arena.push_box(root, 2UL, p1r_clip(300.0, 40.0), None, -1, -1)
  let _ = arena.push_text(
    bl,
    3UL,
    p1r_pt(300.0, 20.0),
    None,
    left,
    @engine.TextStyle::default(),
    -1,
    -1,
  )
  let br = arena.push_box(root, 4UL, p1r_auto(), None, -1, -1)
  let _ = arena.push_text(
    br,
    5UL,
    p1r_auto(),
    None,
    right,
    @engine.TextStyle::default(),
    -1,
    -1,
  )
  arena.set_root(root)
}

///|
/// P0-1: a queued boundary in one branch plus a non-boundary invalidation in another, in the
/// SAME frame. The full pass used to drain the queue without invalidating the boundary's
/// ancestors, so `layout_box` reused the ancestor placement and the boundary kept its old
/// content extents forever.
test "P1 mixed cross-branch frame keeps every boundary change" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  p1r_build_split(arena, "L", "R")
  scene.reconcile(arena)
  scene.layout(300.0, 400.0, shaper)
  scene.clear_dirty(@engine.dirty_layout)
  let left_id = scene.find_unique_by_key(3UL)
  let right_id = scene.find_unique_by_key(5UL)
  assert_true(left_id.is_present())
  assert_true(right_id.is_present())
  // Boundary edit first, so its queue entry predates the non-boundary invalidation.
  assert_true(scene.set_text(left_id, "LLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLL"))
  assert_true(scene.set_text(right_id, "RRRRRRRRRRRRRRRRRRRRRRRR"))
  scene.layout(300.0, 400.0, shaper)

  // Reference: the same final tree reached by a whole-tree diff.
  let ref_scene = @engine.Scene::new()
  let ref_arena = @engine.FrameArena::new()
  p1r_build_split(
    ref_arena, "LLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLL", "RRRRRRRRRRRRRRRRRRRRRRRR",
  )
  ref_scene.reconcile(ref_arena)
  ref_scene.layout(300.0, 400.0, shaper)
  assert_eq(
    p1r_dump(scene, scene.root_id()),
    p1r_dump(ref_scene, ref_scene.root_id()),
  )
}

///|
/// P1-1: `sync_font_epoch` empties every `measure_cache` without raising `dirty_layout`.
/// With an empty boundary queue the fast path used to report "absorbed" and return, so the
/// whole scene kept geometry measured against the retired font tables.
test "P1 font epoch bump always forces a full layout pass" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  p1r_build_split(arena, "L", "R")
  scene.reconcile(arena)
  scene.layout(300.0, 400.0, shaper)
  scene.clear_dirty(@engine.dirty_layout)
  let before = scene.layout_count()
  // Nothing is dirty: this call must be the no-op the fast path exists for.
  scene.layout(300.0, 400.0, shaper)
  assert_eq(scene.layout_count(), before)
  let _ = shaper.bump_font_epoch()
  scene.layout(300.0, 400.0, shaper)
  assert_eq(scene.layout_count(), before + 1)
}

///|
/// P1-1: a viewport change carries no dirty bit of its own, so the fast path used to swallow
/// it whenever the frontend had already consumed `dirty_layout` — the whole scene then stayed
/// laid out for the previous window size.
test "P1 new viewport always relayouts after dirty_layout was consumed" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  p1r_build_pct_split(arena, "L")
  scene.reconcile(arena)
  scene.layout(300.0, 400.0, shaper)
  scene.clear_dirty(@engine.dirty_layout)
  assert_eq(scene.layout_rect(scene.root_id()).unwrap().w, 300.0)
  scene.layout(80.0, 200.0, shaper)
  let r = scene.layout_rect(scene.root_id()).unwrap()
  assert_eq(r.w, 80.0)
  assert_eq(r.h, 200.0)
  // Settled again: re-asking for the same viewport must stay a no-op.
  let settled = scene.layout_count()
  scene.layout(80.0, 200.0, shaper)
  assert_eq(scene.layout_count(), settled)
}

///|
/// P1-3: `reconcile` may hand a live slot to a different key. Without a following
/// `sync_cold_after_reconcile` the index used to answer the OLD key with that slot, and miss
/// the new one entirely.
test "P1 cold key index stays exact across a bare reconcile" {
  let scene = @engine.Scene::new()
  // Build incrementally so the cold tables are live and the index is maintained per node.
  let root = scene.create_box(10UL, p1r_pt(300.0, 400.0))
  let a = scene.create_box(11UL, p1r_pt(300.0, 20.0))
  let b = scene.create_box(11UL, p1r_pt(300.0, 20.0))
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, a))
  assert_true(scene.append_child(root, b))
  assert_true(scene.is_key_duplicated(11UL))
  assert_eq(scene.duplicate_key_count(), 1)

  // A whole-tree diff with entirely different keys, and no cold sync afterwards.
  let arena = @engine.FrameArena::new()
  arena.clear()
  let r2 = arena.push_box(-1, 20UL, p1r_pt(300.0, 400.0), None, -1, -1)
  let _ = arena.push_box(r2, 21UL, p1r_pt(300.0, 20.0), None, -1, -1)
  let _ = arena.push_box(r2, 22UL, p1r_pt(300.0, 20.0), None, -1, -1)
  arena.set_root(r2)
  scene.reconcile(arena)
  assert_false(scene.find_unique_by_key(10UL).is_present())
  assert_false(scene.find_unique_by_key(11UL).is_present())
  assert_false(scene.is_key_duplicated(11UL))
  assert_eq(scene.duplicate_key_count(), 0)
  assert_eq(scene.find_unique_by_key(20UL), scene.root_id())
  assert_true(scene.find_unique_by_key(21UL).is_present())
  assert_true(scene.find_unique_by_key(22UL).is_present())
  assert_not_eq(scene.find_unique_by_key(21UL), scene.find_unique_by_key(22UL))
}

///|
fn p1r_vl_scene() -> (@engine.Scene, @engine.StableId) {
  let scene = @engine.Scene::new()
  let root = scene.create_box(1UL, p1r_pt(300.0, 400.0))
  let list = scene.create_box(2UL, p1r_clip(300.0, 200.0))
  let _ = scene.set_root_node(root)
  let _ = scene.append_child(root, list)
  (scene, list)
}

///|
/// P1-4: a bucket is many rows tall, so an overscan window legally starts mid bucket. The
/// point-containment check used to reject every such window.
test "P1 D2 accepts a window overlapping its rendered bucket" {
  let (scene, list) = p1r_vl_scene()
  let rows : Array[@engine.StableId] = []
  for i = 0; i < 5; i = i + 1 {
    rows.push(scene.create_box((100 + i).to_uint64(), p1r_pt(300.0, 20.0)))
  }
  // bucket 0 covers rows [0, 10); the mounted window is rows [2, 7) — a legal subrange.
  let spec : @engine.VirtualListWindowSpec = {
    row_h_pt: 20.0,
    total_rows: 100,
    first_row: 2,
    bucket_h_pt: 200.0,
    rendered_bucket: 0,
  }
  assert_true(scene.set_virtual_list_window(list, spec, rows) is Ok(_))
  assert_true(scene.validate_virtual_list(list).is_empty())
}

///|
/// P1-4: a genuinely disjoint bucket is still a contract violation, and a rejected window
/// commits nothing.
test "P1 D2 rejects a window its rendered bucket does not reach" {
  let (scene, list) = p1r_vl_scene()
  let rows : Array[@engine.StableId] = []
  for i = 0; i < 5; i = i + 1 {
    rows.push(scene.create_box((100 + i).to_uint64(), p1r_pt(300.0, 20.0)))
  }
  // bucket 0 covers rows [0, 10); the window claims rows [40, 45).
  let spec : @engine.VirtualListWindowSpec = {
    row_h_pt: 20.0,
    total_rows: 100,
    first_row: 40,
    bucket_h_pt: 200.0,
    rendered_bucket: 0,
  }
  assert_eq(
    scene.set_virtual_list_window(list, spec, rows),
    Err(BucketWindowMismatch(0, 40)),
  )
  assert_true(scene.children_ids(list).is_empty())
}

///|
/// P1-4: a `Text` node has no children to mount rows into, so it can never be a list.
test "P1 D2 rejects a non-Box VirtualList container" {
  let scene = @engine.Scene::new()
  let root = scene.create_box(1UL, p1r_pt(300.0, 400.0))
  let leaf = scene.create_text(
    2UL,
    p1r_pt(300.0, 20.0),
    "not a list",
    @engine.TextStyle::default(),
  )
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, leaf))
  let spec : @engine.VirtualListWindowSpec = {
    row_h_pt: 20.0,
    total_rows: 10,
    first_row: 0,
    bucket_h_pt: 200.0,
    rendered_bucket: 0,
  }
  assert_eq(scene.set_virtual_list_window(leaf, spec, []), Err(InvalidListNode))
  assert_eq(scene.validate_virtual_list(leaf), [InvalidListNode])
}

///|
/// P1-1: `set_layout_rect` writes geometry directly and raises only `dirty_hit`. The fast path
/// used to answer the following `layout` from the stale "already placed" verdict, leaving the
/// hand-written rect in the tree with no descendant ever re-placed under it.
test "P1 set_layout_rect is reconciled by the next layout" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  p1r_build_split(arena, "L", "R")
  scene.reconcile(arena)
  scene.layout(300.0, 400.0, shaper)
  scene.clear_dirty(@engine.dirty_layout)
  let bl = scene.find_unique_by_key(2UL)
  let settled = scene.layout_rect(bl).unwrap()
  // A direct write that disagrees with the declared `Pt(300) x Pt(40)` box.
  scene.set_layout_rect(bl, { ..settled, w: 111.0, h: 222.0, })
  assert_eq(scene.layout_rect(bl).unwrap().w, 111.0)
  scene.layout(300.0, 400.0, shaper)
  // The pass owns geometry again, so the declared box wins.
  let r = scene.layout_rect(bl).unwrap()
  assert_eq(r.w, settled.w)
  assert_eq(r.h, settled.h)
}
