///|
/// The AX flags of the record for `node` in the driver's current packet.
fn ax_flags_of(
  host : @runtime_abi.RuntimeHost,
  node : @engine.StableId,
) -> UInt32 {
  let packet = host.driver().encode_ax_packet_v7(1U).unwrap()
  let read = (off : Int32) => {
    packet[off].to_uint() |
    (packet[off + 1].to_uint() << 8) |
    (packet[off + 2].to_uint() << 16) |
    (packet[off + 3].to_uint() << 24)
  }
  let packed = (node.gen.to_uint64() << 32) |
    node.idx.reinterpret_as_uint().to_uint64()
  for i in 0..<read(16).reinterpret_as_int() {
    let base = 32 + i * 72
    if (read(base).to_uint64() | (read(base + 4).to_uint64() << 32)) == packed {
      return read(base + 56)
    }
  }
  abort("node not in the AX packet")
}

///|
test "form AX: field errors present at bind time are in the first accepted frame" {
  let forms = RecordingForms::new()
  let (host, bundle) = fixture(forms~)
  defer host.close() |> ignore
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let form = host.nb_rt_open_form("update", "rev", "")
  assert_true(
    host.nb_rt_bind_field(
      host.root_scope(),
      host.root_node(),
      form,
      "/title",
      @runtime_abi.WIDGET_TEXT,
    ) >
    0,
  )
  // No sync between bind and the first frame: the frame itself brings the
  // backend's verdict.
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(only_form_field_ax_flags(host) & 2048U, 2048U)
}

///|
test "closing a form wipes its secrets and clears its fields' AX errors" {
  let forms = RecordingForms::new()
  let (host, bundle) = fixture(forms~)
  defer host.close() |> ignore
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let scope = host.root_scope()
  let root = host.root_node()
  let form = host.nb_rt_open_form("update", "rev", "")
  assert_true(
    host.nb_rt_bind_field(scope, root, form, "/title", @runtime_abi.WIDGET_TEXT) >
    0,
  )
  assert_true(
    host.nb_rt_bind_secret_field(scope, root, form, "/audit_note") > 0,
  )
  let driver = host.driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let title = scene.children_ids(scene.root_id())[0]
  let secret = scene.children_ids(scene.root_id())[1]
  host.sync_forms()
  assert_eq(ax_flags_of(host, title) & 2048U, 2048U)
  let r = scene.abs_rect(secret).unwrap()
  click_at(driver, r.x + 1.0, r.y + 1.0)
  assert_eq(driver.push_key(@signal.KeyInput::text("hunter2")), L1)
  assert_eq(host.dispatch_pending(), 0)
  let buffer = forms.secret.unwrap()
  assert_true(buffer.has_value())
  assert_eq(host.nb_rt_close_form(form), 0)
  assert_false(buffer.has_value())
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(scene.text_of(secret).unwrap().0, "")
  assert_eq(ax_flags_of(host, title) & 2048U, 0U)
}

///|
test "a check box of a closed form keeps its AX checked state in step" {
  let forms = RecordingForms::new()
  forms.dirty = false
  let (host, bundle) = fixture(forms~)
  defer host.close() |> ignore
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let form = host.nb_rt_open_form("update", "rev", "")
  assert_true(
    host.nb_rt_bind_field(
      host.root_scope(),
      host.root_node(),
      form,
      "/done",
      @runtime_abi.WIDGET_CHECKBOX,
    ) >
    0,
  )
  let driver = host.driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let check = scene.children_ids(scene.root_id())[0]
  assert_eq(ax_flags_of(host, check) & 64U, 0U)
  assert_eq(host.nb_rt_close_form(form), 0)
  let r = scene.abs_rect(check).unwrap()
  click_at(driver, r.x + 1.0, r.y + 1.0)
  assert_eq(host.dispatch_pending(), 0)
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(scene.text_of(check).unwrap().0, "[x]")
  assert_eq(ax_flags_of(host, check) & 64U, 64U)
}
