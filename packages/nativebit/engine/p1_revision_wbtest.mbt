///|
/// Phase 1 revision regressions that need the private columns: the `checked_spans` invariant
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
/// The same `(text, spans)` pair as `FrameArena::reconcile` would clip it, for comparison.
fn p1w_reconciled_spans(
  text : String,
  spans : Array[TextSpan],
) -> Array[TextSpan]? {
  let scene = Scene::new()
  let arena = FrameArena::new()
  arena.clear()
  let root = arena.push_box(-1, 1UL, p1w_pt(300.0, 400.0), None, -1, -1)
  let _ = arena.push_text(
    root,
    2UL,
    LayoutStyle::default(),
    None,
    text,
    TextStyle::default(),
    -1,
    -1,
    code=spans,
  )
  arena.set_root(root)
  scene.reconcile(arena)
  scene.code_spans[scene.first_child[scene.root.idx]]
}

///|
/// P1-5: shortening the text must re-clip the spans exactly as `reconcile` does, including
/// refusing to split the surrogate pair the shortened text no longer contains.
test "P1 set_text re-clips code spans like reconcile" {
  // "ab" + U+1F600 (a surrogate pair at UTF-16 offsets 2..4) + "cd".
  let (scene, leaf) = p1w_text_scene("ab\u{1F600}cd")
  let spans : Array[TextSpan] = [
    { start: 0, end: 2, color: @nb.Color::rgb(255, 0, 0), },
    { start: 2, end: 4, color: @nb.Color::rgb(0, 255, 0), },
    { start: 4, end: 6, color: @nb.Color::rgb(0, 0, 255), },
  ]
  assert_true(scene.set_code_spans(leaf, Some(spans)))
  assert_eq(scene.code_spans[leaf.idx], Some(spans))
  // Drop everything from the emoji on: spans 2 and 3 now reach past the end.
  assert_true(scene.set_text(leaf, "ab"))
  assert_eq(scene.code_spans[leaf.idx], p1w_reconciled_spans("ab", spans))

  // Splitting the pair is refused the same way a whole-tree diff refuses it.
  assert_true(scene.set_text(leaf, "ab\u{1F600}cd"))
  assert_eq(scene.code_spans[leaf.idx], Some(spans))
  assert_true(scene.set_text(leaf, "ab\u{1F600}"))
  assert_eq(
    scene.code_spans[leaf.idx],
    p1w_reconciled_spans("ab\u{1F600}", spans),
  )
}

///|
/// P1-5: a reactive frontend may push spans for text that has not landed yet. Clipping only
/// at `set_code_spans` time threw those spans away for good, so the result depended on which
/// of the two calls the frontend happened to make first.
test "P1 code spans and text are order independent" {
  let spans : Array[TextSpan] = [
    { start: 0, end: 5, color: @nb.Color::rgb(255, 0, 0), },
  ]
  // Spans first, against the empty text: every span is out of range for now.
  let (a, a_leaf) = p1w_text_scene("")
  let _ = a.set_code_spans(a_leaf, Some(spans))
  assert_eq(a.code_spans[a_leaf.idx], Some([]))
  assert_true(a.set_text(a_leaf, "hello"))

  // Text first, then spans.
  let (b, b_leaf) = p1w_text_scene("")
  assert_true(b.set_text(b_leaf, "hello"))
  let _ = b.set_code_spans(b_leaf, Some(spans))
  assert_eq(a.code_spans[a_leaf.idx], b.code_spans[b_leaf.idx])
  assert_eq(a.code_spans[a_leaf.idx], p1w_reconciled_spans("hello", spans))

  // Clearing drops the retained raw entry, so a later text change cannot resurrect it.
  assert_true(a.set_code_spans(a_leaf, None))
  assert_true(a.set_text(a_leaf, "hello world"))
  assert_eq(a.code_spans[a_leaf.idx], None)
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
/// Build a one-text-leaf arena carrying `spans`, keyed so `reconcile` reuses the same slot.
fn p1w_span_arena(text : String, spans : Array[TextSpan]) -> FrameArena {
  let arena = FrameArena::new()
  arena.clear()
  let root = arena.push_box(-1, 1UL, p1w_pt(300.0, 400.0), None, -1, -1)
  let _ = arena.push_text(
    root,
    2UL,
    LayoutStyle::default(),
    None,
    text,
    TextStyle::default(),
    -1,
    -1,
    code=spans,
  )
  arena.set_root(root)
  arena
}

///|
/// P1-5 / P1-3: the retained raw spans are themselves a cold table, so they must pass through
/// the same `reconcile` gate. Without it an earlier `set_code_spans` outlived the `reconcile`
/// that replaced it and came back on the next `set_text`.
test "P1 reconcile supersedes retained raw code spans" {
  let s1 : Array[TextSpan] = [
    { start: 0, end: 2, color: @nb.Color::rgb(255, 0, 0), },
  ]
  let s2 : Array[TextSpan] = [
    { start: 0, end: 4, color: @nb.Color::rgb(0, 255, 0), },
  ]
  let scene = Scene::new()
  scene.reconcile(p1w_span_arena("abcd", s1))
  let leaf = scene.find_unique_by_key(2UL)
  assert_true(leaf.is_present())
  // Record raw spans incrementally (the clipped column already holds them, so this reports
  // no change), then let a whole-tree diff replace them.
  let _ = scene.set_code_spans(leaf, Some(s1))
  scene.reconcile(p1w_span_arena("abcd", s2))
  assert_eq(scene.find_unique_by_key(2UL), leaf)
  // The arena's spans are the authority now, so re-clipping must start from them.
  assert_true(scene.set_text(leaf, "abcde"))
  assert_eq(scene.code_spans[leaf.idx], p1w_reconciled_spans("abcde", s2))
}

///|
/// P1-5 / P1-3: the mirror case — spans recorded AFTER an unsynced `reconcile` must survive
/// the lazy rebuild that the next cold key read triggers.
test "P1 raw code spans recorded after a bare reconcile survive the rebuild" {
  let spans : Array[TextSpan] = [
    { start: 0, end: 5, color: @nb.Color::rgb(0, 0, 255), },
  ]
  let scene = Scene::new()
  scene.reconcile(p1w_span_arena("ab", []))
  let leaf = scene.find_unique_by_key(2UL)
  assert_true(leaf.is_present())
  // Out of range for "ab", so only the raw entry carries them for now.
  let _ = scene.set_code_spans(leaf, Some(spans))
  assert_eq(scene.code_spans[leaf.idx], Some([]))
  // Any cold key read may trigger the pending rebuild.
  let _ = scene.find_unique_by_key(1UL)
  assert_true(scene.set_text(leaf, "hello"))
  assert_eq(scene.code_spans[leaf.idx], p1w_reconciled_spans("hello", spans))
}
