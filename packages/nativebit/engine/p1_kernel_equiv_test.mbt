///|
fn p1_rng_step(state : UInt32) -> UInt32 {
  state * 1_664_525U + 1_013_904_223U
}

///|
fn p1_rect_bits(rect : @engine.LayoutRect) -> Array[UInt32] {
  [
    rect.x.reinterpret_as_uint(),
    rect.y.reinterpret_as_uint(),
    rect.w.reinterpret_as_uint(),
    rect.h.reinterpret_as_uint(),
    rect.content_w.reinterpret_as_uint(),
    rect.content_h.reinterpret_as_uint(),
  ]
}

///|
fn p1_assert_geometry(
  actual : @engine.Scene,
  actual_id : @engine.StableId,
  reference : @engine.Scene,
  reference_id : @engine.StableId,
  context~ : String = "",
) -> Unit raise {
  let got = actual.layout_rect(actual_id).unwrap()
  let want = reference.layout_rect(reference_id).unwrap()
  let got_bits = p1_rect_bits(got)
  let want_bits = p1_rect_bits(want)
  if got_bits != want_bits {
    let actual_rect = "\{got.x}, \{got.y}, \{got.w}, \{got.h}, \{got.content_w}, \{got.content_h}"
    let expected_rect = "\{want.x}, \{want.y}, \{want.w}, \{want.h}, \{want.content_w}, \{want.content_h}"
    assert_eq(
      got_bits,
      want_bits,
      msg="\{context} actual=(\{actual_rect}), expected=(\{expected_rect})",
    )
  }
  let actual_children = actual.children_ids(actual_id)
  let reference_children = reference.children_ids(reference_id)
  assert_eq(actual_children.length(), reference_children.length())
  for i, child in actual_children {
    p1_assert_geometry(
      actual,
      child,
      reference,
      reference_children[i],
      context~,
    )
  }
}

///|
fn p1_tree_without_slots(scene : @engine.Scene) -> String {
  // Reconcile frees unmatched siblings before allocating, so equivalent trees
  // can acquire different slot numbers and generations.
  let buf = StringBuilder()
  for line in scene.dump_tree().split("\n") {
    let line = line.to_owned()
    if line.split_once(" key=") is Some((prefix, fields)) &&
      prefix.to_owned().split_once("#") is Some((kind, _)) {
      buf.write_string(kind.to_owned())
      buf.write_string(" key=")
      buf.write_string(fields.to_owned())
      buf.write_char('\n')
    }
  }
  buf.to_string()
}

///|
struct P1KernelRow {
  id : @engine.StableId
  key : UInt64
  mut layout : @engine.LayoutStyle
  mut text : String
  mut paint : @engine.PaintStyle?
  mut style : @engine.TextStyle
  mut action : Int32
  mut flags : UInt32
}

///|
fn p1_kernel_row(scene : @engine.Scene, key : UInt64) -> P1KernelRow {
  let layout = @engine.LayoutStyle::default().with_w(Pt(150.0)).with_h(Pt(24.0))
  let text = "row \{key}"
  let style = @engine.TextStyle::default()
  let id = scene.create_text(key, layout, text, style)
  { id, key, layout, text, paint: None, style, action: -1, flags: 0U, }
}

///|
test "P1 seeded incremental edits match retained FrameArena reconcile every frame" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = @engine.Scene::new()
  let reference = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let layout = @engine.LayoutStyle::default()
    .with_w(Pt(300.0))
    .with_h(Pt(400.0))
  let root = scene.create_box(1UL, layout)
  assert_true(scene.set_root_node(root))
  let rows : Array[P1KernelRow] = []
  let edits = Array::make(10, 0)
  let mut seed = 0x6B217A43U
  for step = 0; step < 128; step = step + 1 {
    seed = p1_rng_step(seed)
    let op = if rows.is_empty() {
      0
    } else {
      ((seed >> 16) % 10U).reinterpret_as_int()
    }
    let index = if rows.is_empty() {
      0
    } else {
      ((seed >> 5) % rows.length().reinterpret_as_uint()).reinterpret_as_int()
    }
    let key = (step + 2).to_uint64()
    edits[op] += 1
    match op {
      0 => {
        let row = p1_kernel_row(scene, key)
        assert_true(scene.append_child(root, row.id))
        rows.push(row)
      }
      1 => {
        let row = p1_kernel_row(scene, key)
        assert_true(scene.insert_child_before(root, row.id, rows[index].id))
        rows.insert(index, row)
      }
      2 => {
        let removed = rows.remove(index)
        assert_true(scene.remove_subtree(removed.id))
        assert_false(scene.is_valid(removed.id))
      }
      3 => {
        let removed = rows.remove(index)
        rows.rev_in_place()
        let row = p1_kernel_row(scene, key)
        rows.push(row)
        assert_true(scene.replace_children(root, rows.map(row => row.id)))
        assert_false(scene.is_valid(removed.id))
      }
      4 => {
        let row = rows[index]
        row.text = "edited row \{step}"
        assert_true(scene.set_text(row.id, row.text))
      }
      5 => {
        let row = rows[index]
        row.paint = Some({
          ..@engine.PaintStyle::default(),
          bg: @nb.Color::rgb(step, 20, 30),
        })
        assert_true(scene.set_paint(row.id, row.paint))
      }
      6 => {
        let row = rows[index]
        row.layout = row.layout.with_h(Pt(25.0 + Float::from_int(step) / 8.0))
        assert_true(scene.set_layout(row.id, row.layout))
      }
      7 => {
        let row = rows[index]
        row.style = {
          ..row.style,
          font_size_pt: 10.0 + Float::from_int(step) / 8.0,
          wrap: step % 2 == 0,
        }
        assert_true(scene.set_text_style(row.id, row.style))
      }
      8 => {
        let row = rows[index]
        row.action = step
        assert_true(scene.set_action(row.id, 0, row.action))
      }
      _ => {
        let row = rows[index]
        row.flags = row.flags ^ (@engine.ctrl_disabled | @engine.ctrl_focusable)
        assert_true(scene.set_control_flags(row.id, row.flags))
      }
    }

    arena.clear()
    let arena_root = arena.push_box(-1, 1UL, layout, None, -1, -1)
    for row in rows {
      let _ = arena.push_text(
        arena_root,
        row.key,
        row.layout,
        row.paint,
        row.text,
        row.style,
        if row.action < 0 {
          -1
        } else {
          0
        },
        row.action,
        control_flags=row.flags,
      )
    }
    arena.set_root(arena_root)
    reference.reconcile(arena)
    reference.sync_cold_after_reconcile(arena, reference.root_id())
    p1_settle(reference, shaper)
    p1_settle(scene, shaper)

    assert_eq(p1_tree_without_slots(scene), p1_tree_without_slots(reference))
    p1_assert_geometry(
      scene,
      root,
      reference,
      reference.root_id(),
      context="step \{step}, op \{op}, row \{index}:",
    )
    assert_eq(scene.live_node_count(), rows.length() + 1)
    let expected_children = reference.children_ids(reference.root_id())
    for i, row in rows {
      let ref_id = expected_children[i]
      assert_eq(
        scene.control_flags_of(row.id),
        reference.control_flags_of(ref_id),
      )
      assert_eq(scene.text_of(row.id), reference.text_of(ref_id))
      assert_eq(scene.resolved_paint(row.id), reference.resolved_paint(ref_id))
    }
  }
  for count in edits {
    assert_true(count > 0)
  }
}
