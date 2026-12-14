///|
test "ModuleSet starts nonempty and opens in stable ID order" {
  let first = @element.ModuleSet::new("first")
  let first_id = first.active_id()
  let pair = first.open("second")
  let second_id = pair.active_id()
  let trio = pair.open("third")
  let third_id = trio.active_id()

  assert_eq(first.length(), 1)
  assert_eq(first.ids(), [first_id])
  assert_eq(first.active(), "first")
  assert_eq(pair.ids(), [first_id, second_id])
  assert_eq(pair.active(), "second")
  assert_eq(trio.length(), 3)
  assert_eq(trio.ids(), [first_id, second_id, third_id])
  assert_eq(trio.active(), "third")
  assert_true(
    first_id != second_id && first_id != third_id && second_id != third_id,
  )
  assert_eq(trio.get(first_id), Some("first"))
  assert_eq(trio.get(second_id), Some("second"))
  assert_eq(trio.get(third_id), Some("third"))

  let ids = trio.ids()
  ids[0] = third_id
  assert_eq(trio.ids(), [first_id, second_id, third_id])
  assert_eq(trio.get(first_id), Some("first"))
}

///|
test "ModuleSet closes the active child to the right, then to the left" {
  let trio = @element.ModuleSet::new("left").open("middle").open("right")
  let ids = trio.ids()
  let left_id = ids[0]
  let middle_id = ids[1]
  let right_id = ids[2]
  let middle = trio.activate(middle_id)
  assert_eq(middle.ids(), [left_id, middle_id, right_id])
  assert_eq(middle.active_id(), middle_id)
  assert_eq(middle.active(), "middle")

  let right = middle.close(middle_id)
  assert_eq(right.ids(), [left_id, right_id])
  assert_eq(right.active_id(), right_id)
  assert_eq(right.active(), "right")
  assert_eq(right.get(middle_id), None)

  let left = right.close(right_id)
  assert_eq(left.ids(), [left_id])
  assert_eq(left.active_id(), left_id)
  assert_eq(left.active(), "left")
  assert_eq(left.get(right_id), None)

  let reopened = left.open("new")
  let new_id = reopened.active_id()
  assert_true(new_id != left_id && new_id != middle_id && new_id != right_id)
  assert_eq(reopened.ids(), [left_id, new_id])
  assert_eq(reopened.active(), "new")

  assert_eq(trio.active_id(), right_id)
  assert_eq(middle.ids(), [left_id, middle_id, right_id])
  assert_eq(middle.active_id(), middle_id)
  assert_eq(right.ids(), [left_id, right_id])
  assert_eq(right.active_id(), right_id)
}

///|
test "ModuleSet keeps its active child on inactive closes and ignores invalid or final closes" {
  let trio = @element.ModuleSet::new("left").open("middle").open("right")
  let ids = trio.ids()
  let left_id = ids[0]
  let middle_id = ids[1]
  let right_id = ids[2]
  let middle = trio.activate(middle_id)

  let without_left = middle.close(left_id)
  assert_eq(without_left.ids(), [middle_id, right_id])
  assert_eq(without_left.active_id(), middle_id)
  let without_right = middle.close(right_id)
  assert_eq(without_right.ids(), [left_id, middle_id])
  assert_eq(without_right.active_id(), middle_id)

  for unchanged in [without_left.activate(left_id), without_left.close(left_id)] {
    assert_eq(unchanged.ids(), [middle_id, right_id])
    assert_eq(unchanged.active_id(), middle_id)
    assert_eq(unchanged.active(), "middle")
    assert_eq(unchanged.get(right_id), Some("right"))
  }

  let final_child = without_left.close(right_id).close(middle_id)
  assert_eq(final_child.length(), 1)
  assert_eq(final_child.ids(), [middle_id])
  assert_eq(final_child.active_id(), middle_id)
  assert_eq(final_child.active(), "middle")
}

///|
test "ModuleSet updates and replaces by ID and skips stale reducers" {
  let trio = @element.ModuleSet::new(10).open(20).open(30)
  let ids = trio.ids()
  let first_id = ids[0]
  let stale_id = ids[1]
  let target_id = ids[2]
  let pair = trio.close(stale_id).activate(first_id)
  let mut calls = 0
  let add = fn(value : Int32, delta : Int32) {
    calls += 1
    value + delta
  }

  let updated = pair.update(target_id, 7, add)
  assert_eq(calls, 1)
  assert_eq(updated.get(target_id), Some(37))
  let replaced = updated.replace(target_id, 45)
  assert_eq(replaced.get(target_id), Some(45))

  for
    unchanged in [
      replaced.update(stale_id, 100, add),
      replaced.replace(stale_id, 99),
    ] {
    assert_eq(unchanged.ids(), [first_id, target_id])
    assert_eq(unchanged.active_id(), first_id)
    assert_eq(unchanged.active(), 10)
    assert_eq(unchanged.get(target_id), Some(45))
    assert_eq(unchanged.get(stale_id), None)
  }
  assert_eq(calls, 1)
  assert_eq(pair.get(target_id), Some(30))
  assert_eq(updated.get(target_id), Some(37))
}

///|
test "ModuleSet view renders only the active child and lifts its keyed root action" {
  let first = @element.ModuleSet::new(101UL)
  let second = first.open(202UL)
  let rendered : Array[UInt64] = []
  let render = fn(key : UInt64) {
    rendered.push(key)
    @element.div().key(key).on_click("clicked")
  }
  let lift = fn(id : UInt64, msg : String) { (id, msg) }
  let second_view = second.view(render, lift)
  assert_eq(rendered, [202UL])
  let first_view = second.activate(first.active_id()).view(render, lift)
  assert_eq(rendered, [202UL, 101UL])

  for
    rendered_child in [
      (second_view, 202UL, second.active_id()),
      (first_view, 101UL, first.active_id()),
    ] {
    let (view, key, expected_id) = rendered_child
    let arena = @engine.FrameArena::new()
    let actions = @element.lower(view, arena)
    assert_eq(arena.node_count(), 1)
    assert_eq(actions.length(), 1)
    let scene = @engine.Scene::new()
    scene.reconcile(arena)
    let root = scene.root_id()
    assert_eq(scene.find_unique_by_key(key), root)
    guard scene.action_ref(root) is Some((scope, slot)) else {
      abort("expected a click action on the child root")
    }
    assert_eq(
      actions.dispatch_click(scope, slot),
      Some((expected_id, "clicked")),
    )
  }
}
