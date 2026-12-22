///|
/// A layered root whose main holds a text field (key 0x30), and a modal
/// (autofocus, exit phase) holding one button. Replay apps mount through
/// `RuntimeHost`, which has no layered root yet, so these run on the driver.
priv struct OverlayFixture {
  d : @signal.SceneDriver
  field : @signal.NodeHandle
  open : @signal.Signal[Bool]
}

///|
fn overlay_fixture() -> OverlayFixture {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let main = d
    .mount_layered_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(300.0)),
    )
    .unwrap()
  let scope = d.root_scope()
  let field = d
    .mount_text_field(
      scope,
      main,
      0x30UL,
      @signal.TextBuffer::new(scope),
      layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(30.0)),
    )
    .unwrap()
  let open = scope.signal(false)
  let ok = d.show_layer(
    scope,
    () => open.get(),
    @signal.LayerSpec::new(
      0x500UL,
      modal=true,
      autofocus=true,
      restore_focus=true,
      exit_phase=true,
    ),
    (s, mount) => {
      let b = @signal.NodeHandle::box(
        s,
        d.scene(),
        0x501UL,
        layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(24.0)),
      )
      if mount.append(b) {
        d.scene().set_control_flags(b.id(), @engine.ctrl_focusable) |> ignore
        d.register_action(b, 20) |> ignore
      }
    },
    on_dismiss=_ => open.set(false),
  )
  guard ok else { abort("show_layer refused") }
  { d, field, open, }
}

///|
/// Stages and accepts one frame; returns the accepted packet.
fn accept_frame(d : @signal.SceneDriver) -> FixedArray[Byte] {
  guard d.begin_frame(
      400.0,
      300.0,
      1.0,
      @nb.Color::rgb(0, 0, 0),
      @engine.DeterministicMetricsShaper::new(),
    )
    is Staged(_) else {
    abort("frame not staged")
  }
  let bytes = d.staged_packet().unwrap().copy()
  d.on_submit_result(Accepted)
  bytes
}

///|
fn overlay_audit(
  f : OverlayFixture,
  pkt : FixedArray[Byte],
  owner : @engine.StableId?,
) -> @engine.AuditReport {
  audit_ime_owner(@engine.audit_scene(f.d.scene(), pkt), f.d.scene(), owner)
}

///|
test "a layered scene is audited for overlay penetration, not na" {
  let f = overlay_fixture()
  ignore(accept_frame(f.d))
  let r = f.d.scene().abs_rect(f.field.id()).unwrap()
  f.d.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  f.d.push_pointer(r.x + 2.0, r.y + 2.0, Up)
  let pkt = accept_frame(f.d)
  assert_eq(f.d.ime_owner_id(), Some(f.field.id()))
  let rep = overlay_audit(f, pkt, f.d.ime_owner_id())
  assert_false(rep.stale)
  assert_true(rep.overlay_status is Pass)
  assert_eq(rep.hard_count(), 0)
}

///|
test "an open modal and its exit phase audit clean, as Elm p28" {
  let f = overlay_fixture()
  ignore(accept_frame(f.d))
  let r = f.d.scene().abs_rect(f.field.id()).unwrap()
  f.d.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  f.d.push_pointer(r.x + 2.0, r.y + 2.0, Up)
  ignore(accept_frame(f.d))
  f.open.set(true)
  let pkt = accept_frame(f.d)
  // Autofocus moved focus into the modal; the owner left the inert field.
  assert_true(f.d.ime_owner_id() != Some(f.field.id()))
  let rep = overlay_audit(f, pkt, f.d.ime_owner_id())
  assert_false(rep.stale)
  assert_true(rep.overlay_status is Pass)
  assert_eq(rep.hard_count(), 0)
  f.open.set(false)
  let pkt = accept_frame(f.d)
  let rep = overlay_audit(f, pkt, f.d.ime_owner_id())
  assert_false(rep.stale)
  assert_true(rep.overlay_status is Pass)
  assert_eq(rep.hard_count(), 0)
}

///|
test "an IME owner below the modal's inert floor is a hard overlay issue" {
  let f = overlay_fixture()
  ignore(accept_frame(f.d))
  f.open.set(true)
  let pkt = accept_frame(f.d)
  let rep = overlay_audit(f, pkt, Some(f.field.id()))
  assert_false(rep.stale)
  assert_true(rep.overlay_status is Hard)
  assert_eq(rep.hard_count(), 1)
  assert_true(
    rep.issues.last() is Some({ check: OverlayPenetration, severity: Hard, .. }),
  )
}

///|
test "without a layer stack the owner check adds nothing and overlay stays na" {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let main = d
    .mount_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(300.0)),
    )
    .unwrap()
  let field = d
    .mount_text_field(
      d.root_scope(),
      main,
      0x30UL,
      @signal.TextBuffer::new(d.root_scope()),
      layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(30.0)),
    )
    .unwrap()
  let pkt = accept_frame(d)
  let rep = audit_ime_owner(
    @engine.audit_scene(d.scene(), pkt),
    d.scene(),
    Some(field.id()),
  )
  assert_true(rep.overlay_status is NotApplicable(_))
  assert_eq(rep.hard_count(), 0)
}
