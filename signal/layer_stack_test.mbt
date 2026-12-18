///|
fn layered() -> (@signal.SceneDriver, @signal.NodeHandle) {
  let (_, d) = sig_driver()
  let main = d
    .mount_layered_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(300.0)),
    )
    .unwrap()
  (d, main)
}

///|
/// A focusable 80×24 button firing host action `action`.
fn lbtn(
  d : @signal.SceneDriver,
  scope : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  action : Int32,
  w~ : Float = 80.0,
  h~ : Float = 24.0,
) -> @signal.NodeHandle {
  let b = @signal.NodeHandle::box(
    scope,
    d.scene(),
    key,
    layout=@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
  )
  assert_true(parent.append(b)) catch {
    _ => ()
  }
  d.scene().set_control_flags(b.id(), @engine.ctrl_focusable) |> ignore
  d.register_action(b, action) |> ignore
  b
}

///|
fn lframe(d : @signal.SceneDriver) -> @signal.FrameOutcome {
  d.frame(
    @engine.DeterministicMetricsShaper::new(),
    viewport_w=400.0,
    viewport_h=300.0,
  )
}

///|
fn lstage(d : @signal.SceneDriver) -> @signal.FrameOutcome {
  d.begin_frame(
    400.0,
    300.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.DeterministicMetricsShaper::new(),
  )
}

///|
fn lclick(d : @signal.SceneDriver, n : @signal.NodeHandle) -> Unit {
  let r = d.scene().abs_rect(n.id()).unwrap()
  d.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  d.push_pointer(r.x + 2.0, r.y + 2.0, Up)
}

///|
fn lclick_at(d : @signal.SceneDriver, x : Float, y : Float) -> Unit {
  d.push_pointer(x, y, Down)
  d.push_pointer(x, y, Up)
}

///|
fn invoked(d : @signal.SceneDriver) -> Array[Int32] {
  d
  .take_actions()
  .filter_map(a => {
    match a {
      Invoke(id, _, _) => Some(id)
      _ => None
    }
  })
}

///|
fn esc() -> @signal.KeyInput {
  @signal.KeyInput::key(@engine.vk_escape)
}

///|
/// Main button, and a modal (autofocus, restore) holding one button.
priv struct ModalFixture {
  d : @signal.SceneDriver
  main_btn : @signal.NodeHandle
  open : @signal.Signal[Bool]
  inner : Ref[@signal.NodeHandle?]
  dismissed : Array[@signal.DismissReason]
}

///|
fn modal_fixture(
  dismiss_on_outside~ : Bool = false,
  exit_phase~ : Bool = false,
) -> ModalFixture {
  let (d, main) = layered()
  let scope = d.root_scope()
  let main_btn = lbtn(d, scope, main, 0x10UL, 10)
  let open = scope.signal(false)
  let inner : Ref[@signal.NodeHandle?] = Ref(None)
  let dismissed : Array[@signal.DismissReason] = []
  let ok = d.show_layer(
    scope,
    () => open.get(),
    @signal.LayerSpec::new(
      0x500UL,
      modal=true,
      autofocus=true,
      restore_focus=true,
      dismiss_on_outside~,
      exit_phase~,
      margin_pt=12.0,
    ),
    (s, mount) => inner.val = Some(lbtn(d, s, mount, 0x501UL, 20)),
    on_dismiss=r => {
      dismissed.push(r)
      open.set(false)
    },
  )
  assert_true(ok) catch {
    _ => ()
  }
  { d, main_btn, open, inner, dismissed, }
}

///|
test "S1: a modal autofocuses, blocks main, closes on Esc and restores focus" {
  let f = modal_fixture()
  let d = f.d
  assert_true(lframe(d) is Staged(_))
  lclick(d, f.main_btn)
  assert_eq(d.scene().focused_id(), f.main_btn.id())
  assert_eq(invoked(d), [10])
  f.open.set(true)
  assert_true(d.needs_frame())
  assert_true(lframe(d) is Staged(_))
  let inner = f.inner.val.unwrap()
  assert_eq(d.scene().focused_id(), inner.id())
  lclick(d, f.main_btn)
  assert_eq(invoked(d), [])
  lclick(d, inner)
  assert_eq(invoked(d), [20])
  assert_eq(d.push_key(esc()), L3)
  assert_eq(f.dismissed, [Cancel])
  assert_true(lframe(d) is Staged(_))
  assert_false(inner.is_alive())
  assert_eq(d.scene().focused_id(), f.main_btn.id())
  lclick(d, f.main_btn)
  assert_eq(invoked(d), [10])
  // Settled: nothing left to do.
  assert_true(lframe(d) is Unchanged)
  assert_false(d.needs_frame())
}

///|
test "FIFO: input an effect pushes while queued input replays lands after it (ABC)" {
  for accepted in [true, false] {
    let (d, main) = layered()
    let scope = d.root_scope()
    let buf = @signal.TextBuffer::new(scope)
    let field = d
      .mount_text_field(
        scope,
        main,
        0xF1E1DUL,
        buf,
        layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(24.0)),
      )
      .unwrap()
    let mut pushes = 0
    scope.effect(() => {
      if buf.display() == "a" {
        pushes = pushes + 1
        d.push_key(@signal.KeyInput::text("c")) |> ignore
      }
    })
    assert_true(lframe(d) is Staged(_))
    lclick(d, field)
    assert_eq(d.scene().focused_id(), field.id())
    d.scene().mark_dirty(@engine.dirty_paint)
    assert_true(lstage(d) is Staged(_))
    let bytes = d.staged_packet().unwrap().copy()
    d.on_submit_result(Retry)
    assert_eq(d.push_key(@signal.KeyInput::text("a")), Queued)
    assert_eq(d.push_key(@signal.KeyInput::text("b")), Queued)
    d.on_submit_result(Retry)
    assert_eq(d.staged_packet().unwrap(), bytes)
    assert_eq(buf.text(), "")
    d.on_submit_result(if accepted { Accepted } else { NeedFull })
    assert_eq(buf.text(), "abc")
    assert_eq(pushes, 1)
    assert_eq(d.pending_input(), 0)
  }
}
