///|
/// Phase 1 revision regressions that need the private columns: the `checked_runs` invariant
/// the incremental text writers share with `FrameArena::reconcile`, and the three `dirty_hit` /
/// shape-reuse / keymap-gate behaviours that had production reasoning but no test.

///|
fn p1w_pt(w : Float, h : Float) -> LayoutStyle {
  LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h))
}

///|
fn p1w_text_scene(text : String) -> (Scene, StableId) {
  let scene = Scene::new()
  let root = scene.create_box(1UL, p1w_pt(300.0, 400.0))
  let leaf = scene.create_text(
    2UL,
    LayoutStyle::default(),
    text,
    TextStyle::default(),
  )
  let _ = scene.set_root_node(root)
  let _ = scene.append_child(root, leaf)
  (scene, leaf)
}

///|
/// The same `(text, runs)` pair as `FrameArena::reconcile` would clip it, for comparison.
fn p1w_reconciled_runs(text : String, runs : Array[TextRun]) -> Array[TextRun] {
  let scene = Scene::new()
  scene.reconcile(p1w_run_arena(text, runs))
  scene.text_runs(scene.find_unique_by_key(2UL))
}

///|
/// P1-5: shortening the text must re-clip the runs exactly as `reconcile` does, including
/// refusing to split the surrogate pair the shortened text no longer contains.
test "P1 set_text re-clips text runs like reconcile" {
  // "ab" + U+1F600 (a surrogate pair at UTF-16 offsets 2..4) + "cd".
  let (scene, leaf) = p1w_text_scene("ab\u{1F600}cd")
  let runs = [
    TextRun::new(0, 2, color=@nb.Color::rgb(255, 0, 0)),
    TextRun::new(2, 4, color=@nb.Color::rgb(0, 255, 0)),
    TextRun::new(4, 6, color=@nb.Color::rgb(0, 0, 255)),
  ]
  assert_true(scene.set_text_runs(leaf, Some(runs)))
  assert_eq(scene.text_runs(leaf), runs)
  // Drop everything from the emoji on: runs 2 and 3 now reach past the end.
  assert_true(scene.set_text(leaf, "ab"))
  assert_eq(scene.text_runs(leaf), p1w_reconciled_runs("ab", runs))

  // Splitting the pair is refused the same way a whole-tree diff refuses it.
  assert_true(scene.set_text(leaf, "ab\u{1F600}cd"))
  assert_eq(scene.text_runs(leaf), runs)
  assert_true(scene.set_text(leaf, "ab\u{1F600}"))
  assert_eq(scene.text_runs(leaf), p1w_reconciled_runs("ab\u{1F600}", runs))
}

///|
/// P1-5: a reactive frontend may push runs for text that has not landed yet. Clipping only
/// at `set_text_runs` time threw those runs away for good, so the result depended on which
/// of the two calls the frontend happened to make first.
test "P1 text runs and text are order independent" {
  let runs = [TextRun::new(0, 5, color=@nb.Color::rgb(255, 0, 0))]
  // Runs first, against the empty text: every run is out of range for now.
  let (a, a_leaf) = p1w_text_scene("")
  let _ = a.set_text_runs(a_leaf, Some(runs))
  assert_eq(a.text_runs(a_leaf), [])
  assert_true(a.set_text(a_leaf, "hello"))

  // Text first, then runs.
  let (b, b_leaf) = p1w_text_scene("")
  assert_true(b.set_text(b_leaf, "hello"))
  let _ = b.set_text_runs(b_leaf, Some(runs))
  assert_eq(a.text_runs(a_leaf), b.text_runs(b_leaf))
  assert_eq(a.text_runs(a_leaf), p1w_reconciled_runs("hello", runs))
  assert_eq(a.text_runs(a_leaf), runs)

  // Clearing drops the retained raw entry, so a later text change cannot resurrect it.
  assert_true(a.set_text_runs(a_leaf, None))
  assert_true(a.set_text(a_leaf, "hello world"))
  assert_eq(a.text_runs(a_leaf), [])
}

///|
/// Disclosed gap 1: wheel and inertia scrolling move `scroll_x` / `scroll_y`, which
/// `AcceptedHitEntry` freezes, so they must raise `dirty_hit`.
test "P1 wheel scrolling marks the hit snapshot stale" {
  let shaper = DeterministicMetricsShaper::new()
  let scene = Scene::new()
  let root = scene.create_box(1UL, {
    ..p1w_pt(300.0, 100.0),
    overflow: Clip,
    direction: Column,
  })
  // `min_h` keeps the child from being shrunk to the line, which is what makes the container
  // genuinely scrollable.
  let tall = scene.create_box(2UL, p1w_pt(300.0, 900.0).with_min_h(Pt(900.0)))
  let _ = scene.set_root_node(root)
  let _ = scene.append_child(root, tall)
  scene.layout(300.0, 400.0, shaper)
  scene.clear_dirty(dirty_layout | dirty_paint | dirty_hit | dirty_scroll)
  assert_eq(scene.dirty & dirty_hit, 0U)
  // The shared sink every wheel delta and every inertia tick funnels through.
  let moved = scene.scroll_slot_by(root.idx, 0.0, 40.0)
  assert_true(moved)
  assert_not_eq(scene.scroll_y[root.idx], 0.0)
  assert_not_eq(scene.dirty & dirty_hit, 0U)
}

///|
/// Disclosed gap 2: a colour-only `set_text_style` must keep the shaped run. Retiring it
/// would leave `shaped[slot] = None` with nothing scheduled to re-shape it.
test "P1 colour only text style keeps the shaped run" {
  let shaper = DeterministicMetricsShaper::new()
  let (scene, leaf) = p1w_text_scene("hello")
  scene.layout(300.0, 400.0, shaper)
  scene.clear_dirty(dirty_layout)
  guard scene.shaped[leaf.idx] is Some(first) else {
    fail("the leaf must be shaped after the first layout")
  }
  let before = first.shape_id
  let hits_before = scene.accepted_hits_rebuilds
  assert_true(
    scene.set_text_style(leaf, {
      ..TextStyle::default(),
      color: @nb.Color::rgb(10, 20, 30),
    }),
  )
  // Same shape handle, still present, and no layout work owed. Asserted rather than
  // unwrapped so a regression reports the retired run instead of aborting the executable.
  guard scene.shaped[leaf.idx] is Some(kept) else {
    fail("a colour-only change must not retire the shaped run")
  }
  assert_eq(kept.shape_id, before)
  assert_false(scene.needs_layout())
  assert_eq(scene.accepted_hits_rebuilds, hits_before)

  // A font-size change is a layout input and must retire the run instead.
  assert_true(
    scene.set_text_style(leaf, { ..TextStyle::default(), font_size_pt: 30.0, }),
  )
  assert_true(scene.needs_layout())
  scene.layout(300.0, 400.0, shaper)
  guard scene.shaped[leaf.idx] is Some(reshaped) else {
    fail("a font-size change must re-shape, not drop the run")
  }
  assert_not_eq(reshaped.shape_id, before)
}

///|
/// Disclosed gap 3: `publish_accepted_keymap` flattens the whole tree, so it must run only
/// when something it captures actually moved.
test "P1 keymap snapshot is rebuilt only when a binding moved" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, p1w_pt(300.0, 400.0))
  let btn = scene.create_box(2UL, p1w_pt(300.0, 20.0))
  let _ = scene.set_root_node(root)
  let _ = scene.append_child(root, btn)
  let _ = scene.set_keymap(btn, [7U], [11U])
  scene.publish_accepted_keymap()
  let first = scene.accepted_keymap_rebuilds
  assert_eq(first, 1U)

  // Nothing the snapshot captures changed: republishing must be free.
  scene.publish_accepted_keymap()
  scene.publish_accepted_keymap()
  assert_eq(scene.accepted_keymap_rebuilds, first)

  // A pure-paint change still captures nothing.
  let _ = scene.set_paint(
    btn,
    Some({ ..PaintStyle::default(), bg: @nb.Color::rgb(1, 2, 3), }),
  )
  scene.publish_accepted_keymap()
  assert_eq(scene.accepted_keymap_rebuilds, first)

  // An action, a disabled toggle and a new binding each do.
  assert_true(scene.set_action(btn, 3, 4))
  scene.publish_accepted_keymap()
  assert_eq(scene.accepted_keymap_rebuilds, first + 1U)
  assert_true(scene.set_control_flags(btn, ctrl_disabled))
  scene.publish_accepted_keymap()
  assert_eq(scene.accepted_keymap_rebuilds, first + 2U)
  let _ = scene.set_keymap(btn, [9U], [13U])
  scene.publish_accepted_keymap()
  assert_eq(scene.accepted_keymap_rebuilds, first + 3U)
}

///|
/// Build a one-text-leaf arena carrying `runs`, keyed so `reconcile` reuses the same slot.
fn p1w_run_arena(text : String, runs : Array[TextRun]) -> FrameArena {
  let arena = FrameArena::new()
  arena.clear()
  let root = arena.push_box(-1, 1UL, p1w_pt(300.0, 400.0), None, -1, -1)
  let _ = arena.push_text(
    root,
    2UL,
    LayoutStyle::default(),
    None,
    text,
    TextStyle::default().with_runs(runs),
    -1,
    -1,
  )
  arena.set_root(root)
  arena
}

///|
/// P1-5 / P1-3: an earlier `set_text_runs` must not outlive the `reconcile` that replaced it
/// and come back on the next `set_text`.
test "P1 reconcile supersedes retained raw text runs" {
  let r1 = [TextRun::new(0, 2, color=@nb.Color::rgb(255, 0, 0))]
  let r2 = [TextRun::new(0, 4, color=@nb.Color::rgb(0, 255, 0))]
  let scene = Scene::new()
  scene.reconcile(p1w_run_arena("abcd", r1))
  let leaf = scene.find_unique_by_key(2UL)
  assert_true(leaf.is_present())
  // Record raw runs incrementally (the slot already shows them, so this reports no change),
  // then let a whole-tree diff replace them.
  let _ = scene.set_text_runs(leaf, Some(r1))
  scene.reconcile(p1w_run_arena("abcd", r2))
  assert_eq(scene.find_unique_by_key(2UL), leaf)
  // The arena's runs are the authority now, so re-clipping must start from them.
  assert_true(scene.set_text(leaf, "abcde"))
  assert_eq(scene.text_runs(leaf), p1w_reconciled_runs("abcde", r2))
  assert_eq(scene.text_runs(leaf), r2)
}

///|
/// P1-5 / P1-3: the mirror case — runs recorded AFTER an unsynced `reconcile` must survive
/// the lazy rebuild that the next cold key read triggers.
test "P1 raw text runs recorded after a bare reconcile survive the rebuild" {
  let runs = [TextRun::new(0, 5, color=@nb.Color::rgb(0, 0, 255))]
  let scene = Scene::new()
  scene.reconcile(p1w_run_arena("ab", []))
  let leaf = scene.find_unique_by_key(2UL)
  assert_true(leaf.is_present())
  // Out of range for "ab", so only the raw entry carries them for now.
  let _ = scene.set_text_runs(leaf, Some(runs))
  assert_eq(scene.text_runs(leaf), [])
  // Any cold key read may trigger the pending rebuild.
  let _ = scene.find_unique_by_key(1UL)
  assert_true(scene.set_text(leaf, "hello"))
  assert_eq(scene.text_runs(leaf), p1w_reconciled_runs("hello", runs))
  assert_eq(scene.text_runs(leaf), runs)
}
