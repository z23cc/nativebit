///|
test "a holder tracks the selected box without taking room or catching clicks when cut" {
  let box = i => @engine.TextRun::inline_box(i, 16, 10, 4)
  let (d, label) = query_label(
    "a\u{FFFC}b\u{FFFC}",
    100,
    @engine.TextFormat::new(align=Center, max_lines=1),
    runs=[box(1), box(3)],
  )
  let s = d.scene()
  let root = d.root().unwrap()
  let sc = root.scope()
  let at = sc.signal(1)
  s.set_layout(root.id(), {
    ..canvas_box(100, 100),
    direction: Column,
    overflow: Clip,
    gap: 3,
  })
  |> ignore
  let holder = d.inline_box_place(sc, label, () => at.get())
  assert_true(label.append(holder))
  let add = fn(parent : @signal.NodeHandle, key, h, flex_shrink) raise {
    let layout = { ..canvas_box(16, h), flex_shrink, }
    let node = @signal.NodeHandle::box(sc, s, key, layout~)
    assert_true(parent.append(node))
    node
  }
  // As large as its box, so there is nothing to shrink.
  let content = add(holder, 3UL, 14, 1)
  let tail = add(root, 4UL, 160, 0)
  let clicks = Ref(0)
  assert_true(d.on_action(content, () => clicks.val += 1))
  let shaper = @engine.DeterministicMetricsShaper::new()
  let frame = fn() raise {
    assert_true(d.frame(shaper) is (Staged(_) | Unchanged))
    let text = s.abs_rect(label.id()).unwrap()
    assert_eq(s.abs_rect(tail.id()).unwrap().y, text.y + text.h + 3)
    let rect = s.inline_box_rect(shaper, label.id(), at.peek())
    assert_eq(d.is_hidden(content.id()), rect is None)
    assert_eq(s.in_view(content.id(), 100, 100), rect is Some(_))
    if rect is Some(r) {
      assert_eq(s.abs_rect(content.id()), Some(r))
    }
    rect
  }
  let first = frame().unwrap()
  frame() |> ignore
  assert_false(d.needs_frame())
  at.set(3)
  assert_true(d.needs_frame())
  let second = frame().unwrap()
  assert_true(second.x > first.x)
  let width = w => s.set_layout(label.id(), canvas_box(w, 16)) |> ignore
  width(80)
  let next = frame().unwrap()
  assert_eq(next.x, second.x - 10)
  s.set_text(label.id(), "a\u{FFFC}b\u{FFFC}cd") |> ignore
  let moved = frame().unwrap()
  assert_true(moved.x < next.x)
  s.set_scroll_offset(root.id(), 0, 4)
  let here = frame().unwrap()
  assert_eq(here.y, moved.y - 4)
  let click = (here : @nb.Rect) => {
    d.push_pointer(here.x + 3, here.y + 7, Down)
    d.push_pointer(here.x + 3, here.y + 7, Up)
  }
  click(here)
  assert_eq(clicks.val, 1)
  width(26)
  assert_true(frame() is None)
  click(here)
  assert_eq(clicks.val, 1)
  click(s.abs_rect(content.id()).unwrap())
  assert_eq(clicks.val, 1)
  width(80)
  assert_eq(frame(), Some(here))
  click(here)
  assert_eq(clicks.val, 2)
}

///|
test "a button on a text comes after it for readers, and is in the names around it" {
  let run = @engine.TextRun::inline_box(4, 20, 10, 4)
  let format = @engine.TextFormat::plain()
  let (d, label) = query_label("see \u{FFFC}", 100, format, runs=[run])
  let sc = label.scope()
  let holder = d.inline_box_place(sc, label, () => 4)
  let button = @signal.NodeHandle::box(sc, d.scene(), 3UL)
  let name = @signal.NodeHandle::text(sc, d.scene(), 4UL, "me")
  assert_true(label.append(holder) && holder.append(button))
  assert_true(button.append(name))
  for node in [d.root().unwrap(), button] {
    assert_true(d.on_action(node, () => ()))
  }
  d.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  let nodes = ax_view(d.encode_ax_packet_v7(1U).unwrap()).0
  assert_eq(nodes.map(n => (n.parent, n.label)), [
    (-1, ""),
    (0, "see \u{FFFC} me"),
    (1, "see \u{FFFC}"),
    (1, "me"),
    (3, "me"),
  ])
}

///|
test "a keyed holder scrolls with its text and goes away with its key" {
  let (d, label) = query_label(
    "(\u{FFFC}),\nb\nc",
    100,
    @engine.TextFormat::plain(),
    runs=[@engine.TextRun::inline_box(1, 20, 10, 4)],
  )
  let root = d.root().unwrap()
  let keys = root.scope().signal([1UL])
  @signal.for_each_in(root.scope(), label, () => keys.get(), (sc, _) => {
    d.inline_box_place(sc, label, () => 1)
  })
  let shaper = @engine.DeterministicMetricsShaper::new()
  let s = d.scene()
  s.set_layout(label.id(), { ..canvas_box(100, 20), overflow: Clip, }) |> ignore
  assert_true(d.frame(shaper) is Staged(_))
  assert_eq(label.text_word_at(1), Some((1, 2)))
  let holder = s.children_ids(label.id())[0]
  for y in [(0 : Float), 5, 12] {
    s.set_scroll_offset(label.id(), 0, y)
    d.frame(shaper) |> ignore
    let here = s.inline_box_rect(shaper, label.id(), 1).unwrap()
    assert_eq((here.y, s.abs_rect(holder)), (-y, Some(here)))
  }
  keys.set([])
  d.frame(shaper) |> ignore
  assert_false(s.is_valid(holder))
  assert_eq(s.children_ids(root.id()), [label.id()])
}
