///|
test "ModuleRef rejects identical children in independent windows" {
  let left = @element.ModuleSet::new("same")
  let right = @element.ModuleSet::new("same")
  let id = left.active_id()
  assert_eq(right.active_id(), id)
  guard left.ref_for(id) is Some(left_ref) &&
    right.ref_for(id) is Some(right_ref) else {
    abort("expected a reference for each initial child")
  }

  assert_eq(left.resolve(left_ref), Some("same"))
  assert_eq(right.resolve(right_ref), Some("same"))
  assert_eq(left.resolve(right_ref), None)
  assert_eq(right.resolve(left_ref), None)
}

///|
test "ModuleRef distinguishes identical openings from the same snapshot" {
  let base = @element.ModuleSet::new("parent")
  let left = base.open("same")
  let right = base.open("same")
  let child_id = left.active_id()
  assert_eq(right.active_id(), child_id)
  guard base.ref_for(base.active_id()) is Some(parent_ref) &&
    left.ref_for(child_id) is Some(left_ref) &&
    right.ref_for(child_id) is Some(right_ref) else {
    abort("expected references for the parent and both openings")
  }

  assert_eq(left.resolve(parent_ref), Some("parent"))
  assert_eq(right.resolve(parent_ref), Some("parent"))
  assert_eq(left.resolve(left_ref), Some("same"))
  assert_eq(right.resolve(right_ref), Some("same"))
  assert_eq(left.resolve(right_ref), None)
  assert_eq(right.resolve(left_ref), None)
  assert_eq(base.resolve(left_ref), None)
  assert_eq(base.resolve(right_ref), None)
  assert_true(base.ref_for(child_id) is None)
}

///|
test "ModuleSet publishes once in module order and derives routes for the next publication" {
  let first = @element.ModuleSet::subscribed(("first", "before"), fn(state) {
    [@element.Topic(state.1), @element.Topic("all"), @element.Topic(state.1)]
  })
  let quiet = first.open(("quiet", "background"))
  let last = quiet.open(("last", "before"))
  let first_id = first.active_id()
  let quiet_id = quiet.active_id()
  let last_id = last.active_id()
  let before = last.activate(quiet_id)

  let ids = before.subscribers("before")
  assert_eq(ids, [first_id, last_id])
  ids[0] = quiet_id
  assert_eq(before.subscribers("before"), [first_id, last_id])

  let delivered : Array[String] = []
  let change_topic = fn(state : (String, String), topic : String) {
    delivered.push(state.0)
    (state.0, topic)
  }
  let after = before.publish("before", "after", change_topic)
  assert_eq(delivered, ["first", "last"])
  assert_eq(after.subscribers("before"), [])
  assert_eq(after.subscribers("after"), [first_id, last_id])
  assert_eq(after.subscribers("all"), [first_id, quiet_id, last_id])
  assert_eq(after.active_id(), quiet_id)
  assert_eq(after.active(), ("quiet", "background"))
  assert_eq(after.get(first_id), Some(("first", "after")))
  assert_eq(after.get(last_id), Some(("last", "after")))
  assert_eq(before.subscribers("before"), [first_id, last_id])
  assert_eq(before.subscribers("after"), [])
  assert_eq(before.get(first_id), Some(("first", "before")))
  assert_eq(before.get(last_id), Some(("last", "before")))

  let next = after
    .publish("before", "unused", change_topic)
    .publish("after", "next", change_topic)
  assert_eq(delivered, ["first", "last", "first", "last"])
  assert_eq(next.subscribers("after"), [])
  assert_eq(next.subscribers("next"), [first_id, last_id])
}

///|
test "ModuleSet update and replace derive routes from the new child state" {
  let original = @element.ModuleSet::subscribed("old", topic => {
    [@element.Topic(topic)]
  })
  let id = original.active_id()
  guard original.ref_for(id) is Some(child) else {
    abort("expected a reference for the initial child")
  }
  let updated = original.update(id, "-updated", (state, suffix) => {
    state + suffix
  })
  let replaced = updated.replace(id, "replacement")

  assert_eq(original.subscribers("old"), [id])
  assert_eq(original.resolve(child), Some("old"))
  assert_eq(updated.subscribers("old"), [])
  assert_eq(updated.subscribers("old-updated"), [id])
  assert_eq(updated.resolve(child), Some("old-updated"))
  assert_eq(replaced.subscribers("old-updated"), [])
  assert_eq(replaced.subscribers("replacement"), [id])
  assert_eq(replaced.resolve(child), Some("replacement"))
}

///|
test "ModuleSet ticket ownership fails closed on ambiguity and recovers after close" {
  let first = @element.ModuleSet::subscribed(("load", 7UL), fn(state) {
    [@element.Ticket(state.0, state.1), @element.Ticket(state.0, state.1)]
  })
  let first_id = first.active_id()
  let separate = first.open(("save", 7UL))
  let save_id = separate.active_id()
  let ambiguous = separate.open(("load", 7UL))
  let second_load_id = ambiguous.active_id()
  guard separate.owner("load", 7UL) is Some(first_owner) &&
    ambiguous.owner("save", 7UL) is Some(save_owner) else {
    abort("expected unique owners in their respective channels")
  }
  assert_eq(first_owner.id, first_id)
  assert_eq(save_owner.id, save_id)
  assert_eq(separate.resolve(first_owner), Some(("load", 7UL)))
  assert_eq(ambiguous.resolve(save_owner), Some(("save", 7UL)))
  assert_true(ambiguous.owner("load", 7UL) is None)
  assert_true(ambiguous.owner("load", 8UL) is None)
  assert_true(ambiguous.owner("missing", 7UL) is None)
  assert_eq(ambiguous.subscribers("load"), [])

  let closed = ambiguous.close(first_id)
  guard closed.owner("load", 7UL) is Some(remaining_owner) &&
    closed.owner("save", 7UL) is Some(remaining_save_owner) else {
    abort("expected unique owners after closing the first child")
  }
  assert_eq(remaining_owner.id, second_load_id)
  assert_eq(remaining_save_owner.id, save_id)
  assert_eq(closed.resolve(remaining_owner), Some(("load", 7UL)))
  assert_eq(closed.resolve(remaining_save_owner), Some(("save", 7UL)))
  assert_eq(closed.resolve(first_owner), None)
  assert_true(closed.ref_for(first_id) is None)
  assert_true(closed.close(second_load_id).owner("load", 7UL) is None)
  assert_true(ambiguous.owner("load", 7UL) is None)
  assert_eq(ambiguous.resolve(first_owner), Some(("load", 7UL)))
}
