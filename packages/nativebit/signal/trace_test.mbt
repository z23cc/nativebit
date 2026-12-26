///|
fn trace_on(
  driver : @signal.SceneDriver,
  capacity~ : Int32 = 128,
) -> @signal.InputTrace raise {
  let trace = @signal.InputTrace::new(driver, capacity~)
  assert_true(trace.attach())
  trace
}

///|
fn assert_trace_at(
  trace : @signal.InputTrace,
  node : @signal.NodeHandle,
  kinds : Array[@signal.TraceKind],
) -> Unit raise {
  let events = trace.events()
  assert_eq(events.map(e => e.kind), kinds)
  for event in events {
    assert_eq(event.target, Some(node.id()))
  }
}

///|
test "trace starts detached and resolves scene keys only for actions and fields" {
  let (driver, _, field) = field_fixture()
  let root = driver.root().unwrap()
  let label = @signal.NodeHandle::text(
    driver.root_scope(),
    driver.scene(),
    2UL,
    "Label",
  )
  let save = @signal.NodeHandle::text(
    driver.root_scope(),
    driver.scene(),
    3UL,
    "Save",
  )
  assert_true(root.append(label))
  assert_true(root.append(save))
  assert_true(driver.register_action(save, 7))
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  let trace = @signal.InputTrace::new(driver)
  assert_false(trace.is_attached())
  click_node(driver, save)
  assert_eq(trace.events(), [])
  assert_true(trace.attach())
  assert_true(trace.is_attached())
  click_node(driver, save)
  assert_trace_at(trace, save, [PointerDown, PointerUp])
  let click = trace.events()
  assert_eq(click.map(e => e.seq), [1UL, 2UL])
  for event in click {
    assert_eq(event.accepted_frame, driver.scene().accepted_frame_id())
    assert_eq(event.key, Some(save.key()))
  }
  click_node(driver, field)
  click_node(driver, label)
  let events = trace.events()
  assert_eq(events.length(), 6)
  for i in 2..<4 {
    assert_eq(events[i].target, Some(field.id()))
    assert_eq(events[i].key, Some(field.key()))
    assert_eq(events[i + 2].target, Some(label.id()))
    assert_eq(events[i + 2].key, None)
  }
}

///|
test "trace records queued input once against the newly accepted frame" {
  let (driver, _, field, _, _) = two_fields()
  let trace = trace_on(driver)
  let previous = driver.scene().accepted_frame_id()
  driver.scene().mark_dirty(@engine.dirty_paint)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let result = driver.frame(shaper, viewport_w=300, viewport_h=400, submit=_ => {
    click_node(driver, field)
    try! assert_eq(trace.events(), [])
    Accepted
  })
  assert_true(result is Staged(Accepted))
  let current = driver.scene().accepted_frame_id()
  assert_true(current > previous)
  assert_trace_at(trace, field, [PointerDown, PointerUp])
  assert_eq(trace.events().map(e => e.accepted_frame), [current, current])
}

///|
test "trace folds a captured drag across frames and ignores unmatched pointer input" {
  let (driver, node, _) = native_fixture()
  let log = drag_log(driver, node)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let trace = trace_on(driver)
  let r = driver.scene().abs_rect(node.id()).unwrap()
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Move)
  driver.push_pointer(0.0, 0.0, Cancel)
  assert_eq(trace.events(), [])
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Down, seq_id=1U)
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Up, seq_id=2U)
  driver.push_pointer(250.0, 300.0, Move, seq_id=1U)
  assert_trace_at(trace, node, [PointerDown, PointerMove])
  let revision = trace.revision()
  driver.push_pointer(251.0, 301.0, Move, seq_id=1U)
  driver.scene().mark_dirty(@engine.dirty_paint)
  assert_true(driver.frame(shaper) is Staged(_))
  driver.push_pointer(252.0, 302.0, Move, seq_id=1U)
  assert_eq(trace.revision(), revision)
  driver.push_pointer(252.0, 302.0, Cancel, seq_id=1U)
  assert_true(drag_phases(log) == [Down, Move, Move, Move, Cancel])
  assert_trace_at(trace, node, [PointerDown, PointerMove, PointerCancel])
}

///|
test "trace folds wheel events across frames only over the same node" {
  let (driver, _, a, _, b) = two_fields()
  let trace = trace_on(driver)
  let wheel = (node : @signal.NodeHandle) => {
    let r = driver.scene().abs_rect(node.id()).unwrap()
    driver.push_scroll(r.x + 2.0, r.y + 2.0, 0.0, 5.0) |> ignore
  }
  wheel(a)
  assert_trace_at(trace, a, [Wheel])
  let revision = trace.revision()
  wheel(a)
  driver.scene().mark_dirty(@engine.dirty_paint)
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  wheel(a)
  assert_eq(trace.revision(), revision)
  wheel(b)
  assert_true(trace.revision() > revision)
  let events = trace.events()
  assert_eq(events.map(e => e.kind), [Wheel, Wheel])
  assert_eq(events.map(e => e.target), [Some(a.id()), Some(b.id())])
  assert_eq(events[1].seq, 2UL)
}

///|
test "trace names the focus before Tab and orders a clipboard paste after its key" {
  let (driver, _, a, buf, b) = two_fields()
  let trace = trace_on(driver)
  assert_false(driver.push_paste("ignored"))
  assert_eq(trace.events(), [])
  click_node(driver, a)
  trace.clear()
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_eq(driver.scene().focused_id(), b.id())
  assert_trace_at(trace, a, [Key])
  trace.clear()
  driver.set_clipboard_reader(Some(() => "clip"))
  assert_eq(
    driver.push_key(@signal.KeyInput::chord(driver.primary_mod(), 'v')),
    L2,
  )
  assert_eq(buf.text(), "clip")
  assert_trace_at(trace, b, [Key, Paste])
}

///|
test "trace follows text and IME interpretations within host keys" {
  let (driver, buf, field, _, _) = two_fields()
  click_node(driver, field)
  let trace = trace_on(driver)
  let session = driver.ime_session()
  driver.push_host_key(Window, 0U, 0U, session~, seq=1UL, interps=[
    InsertText(-1, 0, "x"),
  ])
  driver.push_host_key(Window, 0U, 0U, session~, seq=2UL, ime=true, interps=[
    SetMarkedText(-1, 0, 1, 0, "a", []),
    InsertText(-1, 0, "A"),
  ])
  assert_eq(buf.text(), "xA")
  assert_trace_at(trace, field, [Key, ImeMarked, ImeCommit])
}

///|
test "trace names the IME owner and drops input from the previous session" {
  let (driver, _, a, _, b) = two_fields()
  click_node(driver, a)
  let stale = driver.ime_session()
  click_node(driver, b)
  let session = driver.ime_session()
  let trace = trace_on(driver)
  assert_false(driver.push_ime_marked("x", session=stale))
  assert_false(driver.push_ime_commit("x", session=stale))
  assert_false(driver.push_ime_unmark(session=stale))
  assert_eq(trace.events(), [])
  assert_true(driver.push_ime_marked("y", session~))
  assert_true(driver.push_ime_commit("Y", session~))
  assert_true(driver.push_ime_marked("z", session~))
  assert_true(driver.push_ime_unmark(session~))
  assert_trace_at(trace, b, [ImeMarked, ImeCommit, ImeMarked, ImeUnmark])
}

///|
test "trace accepts only published live AX ids" {
  let (driver, node, _) = native_fixture()
  assert_true(driver.register_action(node, 7))
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  let trace = trace_on(driver)
  let (nodes, _) = ax_view(
    driver.encode_ax_publish_packet_v7(1U).unwrap().bytes,
  )
  let packed = nodes[ax_find(nodes, node.id())].packed
  assert_false(driver.push_ax_action_packed(1, packed))
  driver.ax_published()
  assert_false(driver.push_ax_action_packed(1, packed + (1UL << 32)))
  assert_eq(trace.events(), [])
  assert_true(driver.push_ax_action_packed(1, packed))
  assert_trace_at(trace, node, [Ax])
}

///|
test "trace ring wraps oldest first and returns an independent array" {
  let (driver, _, node, _, _) = two_fields()
  let trace = trace_on(driver, capacity=3)
  for _ in 0..<5 {
    click_node(driver, node)
  }
  let copy = trace.events()
  assert_eq(copy.map(e => e.seq), [8UL, 9UL, 10UL])
  copy[0] = copy[1]
  copy.clear()
  assert_eq(trace.events().map(e => e.seq), [8UL, 9UL, 10UL])
  trace.detach()
  let single = trace_on(driver, capacity=0)
  click_node(driver, node)
  assert_trace_at(single, node, [PointerUp])
  assert_eq(single.events()[0].seq, 2UL)
}

///|
test "trace clear and detach advance revision without resetting sequence" {
  let (driver, _, node, _, _) = two_fields()
  let r = driver.scene().abs_rect(node.id()).unwrap()
  let wheel = () => driver.push_scroll(r.x + 2.0, r.y + 2.0, 0.0, 5.0) |> ignore
  let trace = trace_on(driver)
  let start = trace.revision()
  wheel()
  let recorded = trace.revision()
  assert_true(recorded > start)
  assert_eq(trace.events().map(e => e.seq), [1UL])
  trace.clear()
  let cleared = trace.revision()
  assert_true(cleared > recorded)
  assert_eq(trace.events(), [])
  wheel()
  assert_eq(trace.events().map(e => e.seq), [2UL])
  let before_detach = trace.revision()
  assert_true(before_detach > cleared)
  trace.detach()
  let detached = trace.revision()
  assert_true(detached > before_detach)
  assert_false(trace.is_attached())
  assert_eq(trace.events(), [])
  wheel()
  assert_eq(trace.events(), [])
  assert_eq(trace.revision(), detached)
  assert_true(trace.attach())
  wheel()
  assert_true(trace.revision() > detached)
  assert_eq(trace.events().map(e => e.seq), [3UL])
}

///|
test "one trace owns the hook until detach or root disposal" {
  let (driver, _, node, _, _) = two_fields()
  let scope = driver.root_scope()
  let baseline = scope.child_count()
  let first = @signal.InputTrace::new(driver)
  let second = @signal.InputTrace::new(driver)
  for _ in 0..<5 {
    assert_true(first.attach())
    assert_false(second.attach())
    assert_false(second.is_attached())
    first.detach()
    assert_eq(scope.child_count(), baseline)
  }
  assert_true(second.attach())
  click_node(driver, node)
  assert_trace_at(second, node, [PointerDown, PointerUp])
  scope.dispose()
  assert_false(second.is_attached())
  assert_eq(second.events(), [])
  assert_false(second.attach())
}

///|
test "trace leaves idle scheduling alone and adds no work to a click" {
  let (driver, node, _) = native_fixture()
  let (plain, other, _) = native_fixture()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.register_action(node, 7))
  assert_true(plain.register_action(other, 7))
  assert_true(driver.frame(shaper) is Staged(_))
  assert_true(plain.frame(shaper) is Staged(_))
  assert_false(driver.needs_frame())
  let pending = driver.graph().pending_effects()
  let trace = trace_on(driver)
  assert_false(driver.needs_frame())
  assert_eq(driver.graph().pending_effects(), pending)
  let key = @signal.KeyInput::chord(@engine.mod_meta, 'k')
  assert_eq(driver.push_key(key), plain.push_key(key))
  assert_false(driver.needs_frame())
  assert_eq(driver.graph().pending_effects(), pending)
  assert_eq(trace.events().map(e => e.kind), [Key])
  assert_false(driver.needs_frame())
  assert_eq(driver.graph().pending_effects(), pending)
  click_node(driver, node)
  click_node(plain, other)
  assert_true(plain.needs_frame())
  assert_eq(driver.needs_frame(), plain.needs_frame())
  assert_eq(driver.graph().pending_effects(), plain.graph().pending_effects())
  assert_eq(driver.take_actions(), plain.take_actions())
}

///|
test "trace kind names match every constructor" {
  let names : Array[(@signal.TraceKind, String)] = [
    (PointerDown, "PointerDown"),
    (PointerMove, "PointerMove"),
    (PointerUp, "PointerUp"),
    (PointerCancel, "PointerCancel"),
    (Wheel, "Wheel"),
    (Key, "Key"),
    (ImeMarked, "ImeMarked"),
    (ImeCommit, "ImeCommit"),
    (ImeUnmark, "ImeUnmark"),
    (Paste, "Paste"),
    (Ax, "Ax"),
  ]
  for pair in names {
    assert_eq(pair.0.name(), pair.1)
  }
}
