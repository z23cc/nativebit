///|
/// Encodes and stages the frame as the encoder in use would, the way a driver does.
fn StackFixture::stage(
  self : StackFixture,
  ext : Bool,
  w~ : Float = 200.0,
  h~ : Float = 100.0,
) -> StagedFrame raise {
  self.settle(w, h)
  self.scene.settle_focus_scopes(w, h) |> ignore
  let clear = @nb.Color::rgb(0, 0, 0)
  if ext {
    self.scene.encode_ext(w, h, 1.0, clear, host_cap_all) |> ignore
    let frame = self.scene.stage_frame_presented(w, h)
    self.scene.stage_keymap(frame)
    frame
  } else {
    self.scene.encode(w, h, 1.0, clear) |> ignore
    let frame = self.scene.stage_layer_frame(w, h)
    self.scene.stage_keymap(frame)
    frame
  }
}

///|
fn StackFixture::accept(self : StackFixture, ext : Bool) -> Unit raise {
  self.scene.accept_frame(self.stage(ext))
}

///|
/// The nodes that had their hit entries made in the next accepted frame.
fn StackFixture::hits_made(self : StackFixture, ext : Bool) -> UInt64 raise {
  let before = self.scene.tree_work().0
  self.accept(ext)
  self.scene.tree_work().0 - before
}

///|
test "a local change with main alone walks the tree for nothing" {
  for ext in [false, true] {
    let f = stack_fixture()
    f.accept(ext)
    // The keymap of the first frame came after its look for a trap, so the second looks once more.
    f.scene.set_text(f.label, "two") |> ignore
    f.accept(ext)
    let passes = f.scene.layout_count()
    let work = f.scene.tree_work()
    let rebuilds = f.scene.accepted_hits_rebuilds()
    let id = f.scene.accepted_frame_id()
    for text in ["three", "four"] {
      assert_true(f.scene.set_text(f.label, text))
      f.accept(ext)
    }
    assert_eq(f.scene.accepted_frame_id(), id + 2U)
    assert_eq(f.scene.layout_count(), passes)
    assert_eq(f.scene.tree_work(), work)
    assert_eq(f.scene.accepted_hits_rebuilds(), rebuilds)
    // What was taken over still answers.
    assert_eq(f.scene.hit_test_accepted(5.0, 5.0), f.label)
    assert_eq(f.scene.layer_eligibility(f.label), (true, true))
    assert_eq(f.scene.accepted_layer_view().0.map(l => l.0), [f.main])
  }
}

///|
test "entries are made again for what they hold, each for its own cause" {
  for ext in [false, true] {
    let f = stack_fixture()
    // main, label and the text below it.
    assert_eq(f.hits_made(ext), 3UL)
    assert_eq(f.hits_made(ext), 0UL)
    assert_true(f.scene.set_action(f.label, 0, 5))
    assert_eq(f.hits_made(ext), 3UL)
    assert_eq(f.scene.accepted_hit(f.label).unwrap().1.action_slot, 5)
    // A binding is no hit entry.
    assert_true(f.scene.set_keymap(f.label, [chord_char(0U, 'k')], [4U]))
    let keymaps = f.scene.accepted_keymap_rebuilds()
    assert_eq(f.hits_made(ext), 0UL)
    assert_eq(f.scene.accepted_keymap_rebuilds(), keymaps + 1U)
    // An overlay publishes on every frame, for its anchor can move with a scroll alone.
    f.open(9UL, stack_box(Pt(60.0), Pt(40.0)), flags=layer_flag_modal) |> ignore
    assert_eq(f.hits_made(ext), 1UL)
    assert_eq(f.hits_made(ext), 1UL)
    assert_false(f.scene.hit_test_accepted(5.0, 5.0).is_present())
    f.close()
    assert_eq(f.hits_made(ext), 3UL)
    assert_eq(f.scene.hit_test_accepted(5.0, 5.0), f.label)
    assert_eq(f.hits_made(ext), 0UL)
  }
}

///|
test "a scroll makes entries again" {
  for ext in [false, true] {
    let f = stack_fixture()
    let tall = f.scene.create_box(8UL, stack_box(Pt(10.0), Pt(500.0)))
    assert_true(f.scene.append_child(f.main, tall))
    assert_eq(f.hits_made(ext), 4UL)
    f.scene.set_scroll_offset(f.main, 0.0, 10.0)
    assert_true(f.hits_made(ext) > 0UL)
    assert_eq(f.scene.accepted_hit(f.label).unwrap().1.rect.y, -10.0)
    assert_eq(f.hits_made(ext), 0UL)
  }
}

///|
test "a refused frame counts what it made, and what it made waits for the next" {
  for ext in [false, true] {
    let f = stack_fixture()
    f.accept(ext)
    assert_true(f.scene.set_action(f.label, 0, 5))
    let before = f.scene.tree_work().0
    let shown = f.scene.accepted_hits
    let frame = f.stage(ext)
    assert_eq(f.scene.tree_work().0 - before, 3UL)
    f.scene.drop_frame(frame)
    f.scene.on_submit_result(Retry, 200.0, 100.0)
    assert_true(physical_equal(f.scene.accepted_hits, shown))
    assert_eq(f.scene.accepted_hit(f.label).unwrap().1.action_slot, -1)
    f.accept(ext)
    assert_eq(f.scene.accepted_hit(f.label).unwrap().1.action_slot, 5)
  }
}

///|
/// The frame staged from unchanged entries shares them with the accepted one. A modal that opens
/// before the answer takes the entries of `main` away from input, not from that frame.
test "a modal opened while a frame is out leaves the staged entries whole" {
  for ext in [false, true] {
    let f = stack_fixture()
    f.accept(ext)
    let shared = f.scene.accepted_hits
    let frame = f.stage(ext)
    assert_true(physical_equal(frame.shown.accepted_hits, shared))
    f.open(9UL, stack_box(Pt(60.0), Pt(40.0)), flags=layer_flag_modal) |> ignore
    assert_true(f.scene.accepted_hits.is_empty())
    assert_eq(frame.shown.accepted_hits.length(), 3)
    f.scene.accept_frame(frame)
    // The frame is on screen, the modal is not, and nothing behind it takes input.
    assert_true(f.scene.accepted_hits.is_empty())
    assert_eq(f.scene.accepted_layer_view().0.length(), 1)
    f.close()
    assert_eq(f.hits_made(ext), 3UL)
    assert_eq(f.scene.hit_test_accepted(5.0, 5.0), f.label)
  }
}

///|
test "a frame that moved or rounded a node is not taken over, nor is the one after it" {
  let f = stack_fixture()
  f.accept(true)
  assert_eq(f.hits_made(true), 0UL)
  let moved = { ..TransformStyle::default(), translate_x_pt: 40.0, }
  assert_true(f.scene.set_node_transform(f.label, moved, []))
  let clear = @nb.Color::rgb(0, 0, 0)
  // The candidates of the springs are made where a driver makes them, before the encoder.
  let show = () => {
    f.settle(200.0, 100.0)
    f.scene.evaluate_springs_and_xforms(0UL) |> ignore
    f.scene.encode_ext(200.0, 100.0, 1.0, clear, host_cap_all) |> ignore
    let before = f.scene.tree_work().0
    f.scene.accept_frame(f.scene.stage_frame_presented(200.0, 100.0))
    f.scene.tree_work().0 - before
  }
  assert_eq(show(), 3UL)
  assert_eq(f.scene.hit_test_accepted(85.0, 5.0), f.label)
  assert_eq(show(), 3UL)
  assert_true(
    f.scene.set_node_transform(f.label, TransformStyle::default(), []),
  )
  f.scene.clear_dirty(dirty_hit)
  assert_eq(show(), 3UL)
  assert_eq(f.scene.hit_test_accepted(85.0, 5.0), f.main)
  // The spring tables are still there, and empty.
  assert_true(f.scene.cold.unwrap().springs is Some(_))
  assert_eq(show(), 0UL)
  let radius = (r : Float) => {
    assert_true(
      f.scene.set_paint(
        f.main,
        Some({
          ..PaintStyle::default(),
          bg: clear,
          radius: @nb.Corners::all(r),
        }),
      ),
    )
  }
  assert_true(f.scene.set_control_flags(f.main, ctrl_clip_rounded))
  assert_true(show() > 0UL)
  assert_eq(f.scene.hit_test_accepted(1.0, 1.0), f.label)
  // Corners are paint alone.
  radius(16.0)
  assert_eq(f.scene.dirty_flags() & dirty_hit, 0U)
  assert_eq(show(), 3UL)
  assert_false(f.scene.hit_test_accepted(1.0, 1.0).is_present())
  radius(0.0)
  assert_eq(show(), 3UL)
  assert_eq(f.scene.hit_test_accepted(1.0, 1.0), f.label)
  assert_true(f.scene.set_control_flags(f.main, 0U))
  // With its own mark gone, the clip that the accepted frame had is cause enough.
  f.scene.clear_dirty(dirty_hit)
  assert_eq(show(), 3UL)
  assert_eq(show(), 0UL)
}

///|
/// Layers take their entries from the walk over each of them. The walk over the root that the plain
/// submit path makes is not that, so nothing is taken over from it.
test "entries of the bare root are not taken for those of main" {
  let f = stack_fixture()
  f.accept(false)
  f.settle(200.0, 100.0)
  assert_true(f.scene.set_action(f.label, 0, 5))
  f.scene.next_frame_id() |> ignore
  f.scene.on_submit_result(Accepted, 200.0, 100.0)
  assert_eq(f.scene.accepted_hits[0].id, f.root)
  f.scene.republish_layer_hits(200.0, 100.0)
  assert_eq(f.scene.accepted_hits[0].id, f.main)
}

///|
test "the look for a focus trap comes back for each thing that can move it" {
  let f = stack_fixture()
  let button = f.scene.create_box(8UL, stack_box(Pt(10.0), Pt(10.0)))
  let other = f.scene.create_box(9UL, stack_box(Pt(10.0), Pt(10.0)))
  for id in [button, other] {
    assert_true(f.scene.set_control_flags(id, ctrl_focusable))
    assert_true(f.scene.append_child(f.main, id))
  }
  let walks = () => {
    let before = f.scene.tree_work().1
    f.settle(200.0, 100.0)
    f.scene.settle_focus_scopes(200.0, 100.0) |> ignore
    f.scene.tree_work().1 - before
  }
  let quiet = (cause : String) => {
    f.accept(false)
    walks() |> ignore
    assert_eq(walks(), 0U, msg=cause)
  }
  quiet("start")
  // Focus that moved since.
  f.scene.set_focused(other, true) |> ignore
  assert_eq(walks(), 1U)
  assert_eq(walks(), 0U)
  // A scope that became a trap around another node pulls it in, with no geometry touched.
  assert_true(f.scene.set_focus_scope(button, scope_trap))
  assert_eq(f.scene.dirty_flags() & (dirty_hit | dirty_layout), 0U)
  assert_true(walks() > 0U)
  assert_eq(f.scene.focused_id(), button)
  quiet("trap")
  // A press outside of the trap.
  f.scene.set_focused(other, false) |> ignore
  assert_true(walks() > 0U)
  assert_eq(f.scene.focused_id(), button)
  quiet("press")
  // A scope written after the last look, in the frame that publishes its keymap.
  assert_true(f.scene.set_focus_scope(button, 0U))
  f.scene.set_focused(other, false) |> ignore
  walks() |> ignore
  assert_true(f.scene.set_focus_scope(button, scope_trap))
  f.scene.publish_accepted_keymap()
  f.scene.clear_dirty(dirty_hit | dirty_layout)
  assert_true(walks() > 0U)
  assert_eq(f.scene.focused_id(), button)
  quiet("late scope")
  // A request.
  assert_true(f.scene.set_focus_scope(button, 0U))
  quiet("no trap")
  f.scene.mark_dirty(dirty_layout)
  let added = f.scene.create_box(10UL, stack_box(Pt(10.0), Pt(10.0)))
  assert_true(f.scene.set_control_flags(added, ctrl_focusable))
  assert_true(f.scene.append_child(f.main, added))
  assert_true(f.scene.focus_id(added, 200.0, 100.0))
  assert_true(walks() > 0U)
  assert_eq(f.scene.focused_id(), added)
  quiet("request")
}
