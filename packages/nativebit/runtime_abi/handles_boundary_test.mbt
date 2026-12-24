///|
fn forged_generation(handle : Int32) -> Int32 {
  let index = handle & 0xFFFFF
  let wrong_generation = if handle >> 20 == 1 { 2 } else { 1 }
  (wrong_generation << 20) | index
}

///|
fn status_intent(host : @runtime_abi.RuntimeHost, form : Int32) -> Int32 raise {
  guard @json.parse(host.nb_rt_form_status_json(form)) is Object(status) &&
    status.get("frozen_intent_h") is Some(Number(id, ..)) else {
    fail("expected a frozen intent handle")
  }
  id.to_int()
}

///|
test "the handle ABI rejects stale, wrong-kind, zero, negative and wrong-generation inputs" {
  let forms = RecordingForms::new()
  let (host, bundle) = fixture(forms~)
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let scope = host.root_scope()
  let root = host.root_node()
  let dead_scope = host.nb_rt_scope_child(scope)
  let dead_node = host.nb_rt_create_text(dead_scope, root, 3, 0, "stale", 0)
  let dead_list = host.nb_rt_mount_vlist(
    dead_scope, root, 4, 0, "task_row", 200.0,
  )
  let dead_form = host.nb_rt_open_form("update", "rev", "{}")
  let dead_intent = status_intent(host, dead_form)
  assert_eq(host.nb_rt_scope_dispose(dead_scope), 0)
  assert_eq(host.nb_rt_close_form(dead_form), 0)
  let live_scope = host.nb_rt_scope_child(scope)
  let live_node = host.nb_rt_create_text(live_scope, root, 3, 0, "live", 0)
  let live_list = host.nb_rt_mount_vlist(
    live_scope, root, 4, 0, "task_row", 200.0,
  )
  let live_form = host.nb_rt_open_form("update", "rev", "{}")
  let live_intent = status_intent(host, live_form)
  let live_action = host.nb_rt_register_action(live_scope, live_node, "go")
  for
    h in [live_scope, live_node, live_list, live_form, live_intent, live_action] {
    assert_true(h > 0)
  }
  let bad_scopes = [dead_scope, live_node, 0, -1, forged_generation(live_scope)]
  for h in bad_scopes {
    assert_eq(host.nb_rt_scope_child(h), -1)
    assert_eq(host.nb_rt_scope_dispose(h), -1)
    assert_eq(host.nb_rt_create_box(h, root, 9, 0, 0), -1)
    assert_eq(host.nb_rt_create_text(h, root, 9, 0, "new", 0), -1)
    assert_eq(host.nb_rt_register_action(h, live_node, "new"), -1)
    assert_eq(host.nb_rt_mount_vlist(h, root, 9, 0, "task_row", 200.0), -1)
    assert_eq(host.nb_rt_bind_field(h, root, live_form, "/title", 1), -1)
    assert_eq(
      host.nb_rt_bind_secret_field(h, root, live_form, "/audit_note"),
      -1,
    )
  }
  let bad_nodes = [dead_node, live_action, 0, -1, forged_generation(live_node)]
  for h in bad_nodes {
    assert_eq(host.nb_rt_set_text(h, "no"), -1)
    assert_eq(host.nb_rt_set_style(h, 0), -1)
    assert_eq(host.nb_rt_set_visible(h, 1), -1)
    assert_eq(host.nb_rt_create_box(scope, h, 9, 0, 0), -1)
    assert_eq(host.nb_rt_create_text(scope, h, 9, 0, "new", 0), -1)
    assert_eq(host.nb_rt_mount_vlist(scope, h, 9, 0, "task_row", 200.0), -1)
    assert_eq(host.nb_rt_register_action(scope, h, "new"), -1)
    assert_eq(host.nb_rt_bind_field(scope, h, live_form, "/title", 1), -1)
    assert_eq(
      host.nb_rt_bind_secret_field(scope, h, live_form, "/audit_note"),
      -1,
    )
  }
  for h in [dead_list, live_scope, 0, -1, forged_generation(live_list)] {
    assert_eq(host.nb_rt_vlist_set_rows_json(h, "[]"), -1)
    assert_eq(host.nb_rt_vlist_set_synthetic_count(h, 1), -1)
    assert_eq(host.nb_rt_vlist_set_selected(h, "syn-0"), -1)
  }
  for h in [dead_form, live_intent, 0, -1, forged_generation(live_form)] {
    assert_eq(host.nb_rt_bind_field(scope, root, h, "/title", 1), -1)
    assert_eq(host.nb_rt_bind_secret_field(scope, root, h, "/audit_note"), -1)
    assert_eq(host.nb_rt_close_form(h), -1)
    assert_eq(host.nb_rt_submit_form(h), -1)
    assert_eq(host.nb_rt_resolve_conflict(h, 1), -1)
    assert_eq(host.nb_rt_form_status_json(h), "{\"error\":-1}")
  }
  for h in [dead_intent, live_form, 0, -1, forged_generation(live_intent)] {
    assert_eq(host.nb_rt_resolve_frozen(h, 1), -1)
  }
  let sibling = host.nb_rt_scope_child(scope)
  let sibling_node = host.nb_rt_create_box(sibling, root, 13, 0, 0)
  assert_true(sibling_node > 0)
  assert_eq(host.nb_rt_create_box(live_scope, sibling_node, 9, 0, 0), -1)
  assert_eq(
    host.nb_rt_create_text(live_scope, sibling_node, 9, 0, "new", 0),
    -1,
  )
  assert_eq(
    host.nb_rt_mount_vlist(live_scope, sibling_node, 9, 0, "task_row", 200.0),
    -1,
  )
  assert_eq(host.nb_rt_register_action(live_scope, sibling_node, "new"), -1)
  assert_eq(
    host.nb_rt_bind_field(live_scope, sibling_node, live_form, "/title", 1),
    -1,
  )
  assert_eq(
    host.nb_rt_bind_secret_field(
      live_scope, sibling_node, live_form, "/audit_note",
    ),
    -1,
  )
  let nested = host.nb_rt_scope_child(sibling)
  assert_true(host.nb_rt_create_box(nested, sibling_node, 9, 0, 0) > 0)
  assert_eq(host.close(), 0)
  assert_eq(host.live_handles(), 0)
}

///|
test "retiring an exhausted slot keeps its first and latest handles stale" {
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let root = host.root_scope()
  let first = host.nb_rt_scope_child(root)
  assert_true(first > 0)
  let mut current = first
  for _ in 0..<2050 {
    assert_eq(host.nb_rt_scope_dispose(current), 0)
    let next = host.nb_rt_scope_child(root)
    assert_true(next > 0)
    assert_true(next != first)
    assert_eq(host.nb_rt_scope_dispose(first), -1)
    assert_eq(host.nb_rt_scope_dispose(current), -1)
    current = next
  }
  assert_eq(host.nb_rt_scope_dispose(current), 0)
  assert_eq(host.close(), 0)
  assert_eq(host.live_handles(), 0)
}

///|
test "list discovery follows owning scope, slot reuse and host close" {
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  assert_eq(host.vlist_handles(), [])
  assert_eq(host.vlist_handle_by_template("task_row"), None)
  let root_scope = host.root_scope()
  let root_node = host.root_node()
  let first_scope = host.nb_rt_scope_child(root_scope)
  let first = host.nb_rt_mount_vlist(
    first_scope, root_node, 9, 0, "task_row", 200.0,
  )
  assert_true(first > 0)
  assert_eq(host.vlist_handle_by_template("task_row"), Some(first))
  assert_eq(host.vlist_handle_by_template("unknown"), None)
  assert_eq(host.vlist_handles(), [first])

  let second_scope = host.nb_rt_scope_child(root_scope)
  let second = host.nb_rt_mount_vlist(
    second_scope, root_node, 10, 0, "task_row", 200.0,
  )
  assert_true(second > 0)
  assert_eq(host.vlist_handles(), [first, second])
  assert_eq(host.vlist_handle_by_template("task_row"), Some(first))

  assert_eq(host.nb_rt_scope_dispose(first_scope), 0)
  assert_eq(host.vlist_handles(), [second])
  assert_eq(host.vlist_handle_by_template("task_row"), Some(second))
  let reused_scope = host.nb_rt_scope_child(root_scope)
  let reused = host.nb_rt_mount_vlist(
    reused_scope, root_node, 11, 0, "task_row", 200.0,
  )
  assert_true(reused > 0)
  assert_eq(reused & 0xFFFFF, first & 0xFFFFF)
  assert_not_eq(reused, first)
  assert_eq(host.vlist_handles(), [reused, second])
  assert_eq(host.vlist_handle_by_template("task_row"), Some(reused))
  assert_eq(host.nb_rt_vlist_set_selected(first, "syn-0"), -1)

  assert_eq(host.nb_rt_scope_dispose(reused_scope), 0)
  assert_eq(host.nb_rt_scope_dispose(second_scope), 0)
  assert_eq(host.vlist_handles(), [])
  assert_eq(host.vlist_handle_by_template("task_row"), None)
  let closing = host.nb_rt_mount_vlist(
    root_scope, root_node, 12, 0, "task_row", 200.0,
  )
  assert_true(closing > 0)
  assert_eq(host.vlist_handles(), [closing])
  assert_eq(host.vlist_handle_by_template("task_row"), Some(closing))
  assert_eq(host.close(), 0)
  assert_eq(host.vlist_handles(), [])
  assert_eq(host.vlist_handle_by_template("task_row"), None)
}

///|
test "text discovery excludes fields and follows live slots through disposal" {
  let (host, bundle) = fixture(forms=RecordingForms::new())
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let scope = host.root_scope()
  let root = host.root_node()
  let form = host.nb_rt_open_form("update", "rev", "{}")
  assert_true(form > 0)
  let field = host.nb_rt_bind_field(scope, root, form, "/title", 1)
  assert_true(field > 0)
  assert_true(host.nb_rt_create_box(scope, root, 9, 0, 0) > 0)
  assert_eq(host.text_handle_by_style(0), None)
  assert_eq(host.text_handle_by_style(999), None)

  let first_scope = host.nb_rt_scope_child(scope)
  let first = host.nb_rt_create_text(first_scope, root, 10, 0, "first", 0)
  let second_scope = host.nb_rt_scope_child(scope)
  let second = host.nb_rt_create_text(second_scope, root, 11, 0, "second", 0)
  assert_true(first > 0)
  assert_true(second > 0)
  assert_eq(host.text_handle_by_style(0), Some(first))
  assert_eq(host.nb_rt_scope_dispose(first_scope), 0)
  assert_eq(host.text_handle_by_style(0), Some(second))
  assert_eq(host.nb_rt_scope_dispose(second_scope), 0)
  assert_eq(host.text_handle_by_style(0), None)

  let closing = host.nb_rt_create_text(scope, root, 12, 0, "closing", 0)
  assert_true(closing > 0)
  assert_eq(host.text_handle_by_style(0), Some(closing))
  assert_eq(host.close(), 0)
  assert_eq(host.text_handle_by_style(0), None)
}

///|
test "host box discovery can hide and restore a form without replacing it" {
  let forms = ScriptedForms::new()
  let (host, bundle) = fixture(forms~)
  defer host.close() |> ignore
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let scope = host.root_scope()
  let root = host.root_node()
  let first_scope = host.nb_rt_scope_child(scope)
  let first = host.nb_rt_create_box(first_scope, root, 20, 0, 0)
  let pane = host.nb_rt_create_box(scope, root, 21, 0, 0)
  assert_eq(host.box_handle_by_style(0), Some(first))
  assert_eq(host.box_handle_by_style(999), None)
  assert_eq(host.nb_rt_scope_dispose(first_scope), 0)
  assert_eq(host.box_handle_by_style(0), Some(pane))
  let form = host.nb_rt_open_form("update", "rev", "{}")
  assert_true(host.nb_rt_bind_field(scope, pane, form, "/title", 1) > 0)
  let driver = host.driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let box = scene.find_by_key(21UL)
  let field = scene.children_ids(box)[0]
  let bounds = scene.abs_rect(field).unwrap()
  click_at(driver, bounds.x + bounds.w - 1.0, bounds.y + 2.0)
  assert_eq(scene.focused_id(), field)
  assert_true(driver.push_key(@signal.KeyInput::text("draft")) is L1)
  assert_eq(host.dispatch_pending(), 0)
  let draft = forms.backend.get("/title")
  assert_true(draft.unwrap().contains("draft"))
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let shown_ax = driver.encode_ax_packet_v7(1U).unwrap()[16].to_int()
  assert_eq(host.nb_rt_set_visible(pane, 0), 0)
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(scene.abs_rect(box).unwrap().h, 0.0)
  let hidden_ax = driver
    .encode_ax_packet_v7(2U)
    .map(packet => packet[16].to_int())
    .unwrap_or(0)
  assert_true(hidden_ax < shown_ax)
  assert_true(driver.ime_model() is None)
  assert_true(driver.push_key(@signal.KeyInput::text("hidden")) is Unhandled)
  assert_eq(host.nb_rt_set_visible(pane, 1), 0)
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(scene.children_ids(box)[0], field)
  assert_eq(scene.abs_rect(field).unwrap(), bounds)
  assert_eq(driver.encode_ax_packet_v7(3U).unwrap()[16].to_int(), shown_ax)
  assert_eq(scene.focused_id(), field)
  assert_true(driver.ime_model() is Some({ active: true, .. }))
  assert_eq(forms.backend.get("/title"), draft)
}
