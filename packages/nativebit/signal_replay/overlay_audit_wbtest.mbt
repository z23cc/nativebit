///|
/// A layered root whose main holds a text field (key 0x30), and a modal
/// (autofocus, exit phase) holding one button.
priv struct OverlayFixture {
  d : @signal.SceneDriver
  field : @signal.NodeHandle
  open : @signal.Signal[Bool]
}

///|
fn overlay_fixture() -> OverlayFixture {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let main = d
    .mount_root(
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
  guard d.frame(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=400.0,
      viewport_h=300.0,
    )
    is Staged(Accepted) else {
    abort("frame not staged")
  }
  d.staged_packet().unwrap().copy()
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
  // A raw engine scene can still have no layer stack.
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let root = arena.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(300.0)),
    None,
    -1,
    -1,
  )
  ignore(
    arena.push_box(
      root,
      0x30UL,
      @engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(30.0)),
      None,
      0,
      0,
      control_flags=@engine.ctrl_focusable,
    ),
  )
  arena.set_root(root)
  scene.reconcile(arena)
  scene.layout(400.0, 300.0, @engine.DeterministicMetricsShaper::new())
  let pkt = scene.encode(400.0, 300.0, 1.0, @nb.Color::rgb(0, 0, 0))
  scene.on_submit_result(Accepted, 400.0, 300.0)
  let field = scene.find_unique_by_key(0x30UL)
  assert_true(field.is_present())
  assert_false(scene.has_layer_stack())
  let rep = audit_ime_owner(@engine.audit_scene(scene, pkt), scene, Some(field))
  assert_false(rep.stale)
  assert_true(rep.overlay_status is NotApplicable(_))
  assert_eq(rep.hard_count(), 0)
}
