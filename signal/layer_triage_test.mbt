// Ports of the D1a rows of triage.md ("D1a 层栈、浮层与对话框"), with the table's
// expectations. Row ids are in the test names.

///|
fn popover(
  d : @signal.SceneDriver,
  key : UInt64,
  open : @signal.Signal[Bool],
  dismissed : Array[UInt64],
  build : (@signal.Scope, @signal.NodeHandle) -> Unit,
  modal~ : Bool = false,
  autofocus~ : Bool = false,
  restore_focus~ : Bool = false,
  dismiss_on_outside~ : Bool = true,
  logical_parent~ : UInt64 = 0UL,
  anchor_key~ : UInt64 = 0UL,
  placement~ : @engine.Placement = BottomStart,
  exit_phase~ : Bool = false,
  on_exit_done? : () -> Unit,
) -> Unit {
  let ok = d.show_layer(
    d.root_scope(),
    () => open.get(),
    @signal.LayerSpec::new(
      key,
      modal~,
      autofocus~,
      restore_focus~,
      dismiss_on_outside~,
      logical_parent~,
      anchor_key~,
      placement~,
      exit_phase~,
    ),
    build,
    on_dismiss=_ => {
      dismissed.push(key)
      open.set(false)
    },
    on_exit_done?,
  )
  assert_true(ok) catch {
    _ => ()
  }
}

///|
test "R1E35/S4b: Esc with focus in the parent closes only the non-autofocus child" {
  let (d, main) = layered()
  let scope = d.root_scope()
  let opener = lbtn(d, scope, main, 0x10UL, 10)
  let (a_open, b_open) = (scope.signal(true), scope.signal(false))
  let dismissed = []
  let a_btn : Ref[@signal.NodeHandle?] = Ref(None)
  popover(d, 0xA00UL, a_open, dismissed, autofocus=true, anchor_key=0x10UL, (
    s,
    m,
  ) => a_btn.val = Some(lbtn(d, s, m, 0xA01UL, 30)))
  popover(
    d,
    0xB00UL,
    b_open,
    dismissed,
    logical_parent=0xA00UL,
    anchor_key=0xA01UL,
    placement=RightStart,
    (s, m) => lbtn(d, s, m, 0xB01UL, 40) |> ignore,
  )
  ignore(opener)
  assert_true(lframe(d) is Staged(_))
  assert_eq(d.scene().focused_id(), a_btn.val.unwrap().id())
  b_open.set(true)
  assert_true(lframe(d) is Staged(_))
  assert_eq(d.scene().focused_id(), a_btn.val.unwrap().id())
  assert_eq(d.push_key(esc()), L3)
  assert_eq(dismissed, [0xB00UL])
  assert_true(a_open.peek())
}

///|
test "R1E83/S4c: after a published modal closes, Esc before the next Accepted spares the layer below" {
  let (d, main) = layered()
  let scope = d.root_scope()
  lbtn(d, scope, main, 0x10UL, 10) |> ignore
  let (a_open, m_open) = (scope.signal(true), scope.signal(false))
  let dismissed = []
  popover(d, 0xA00UL, a_open, dismissed, anchor_key=0x10UL, (s, m) => {
    lbtn(d, s, m, 0xA01UL, 30) |> ignore
  })
  popover(d, 0xC00UL, m_open, dismissed, modal=true, autofocus=true, (s, m) => {
    lbtn(d, s, m, 0xC01UL, 50) |> ignore
  })
  assert_true(lframe(d) is Staged(_))
  m_open.set(true)
  assert_true(lframe(d) is Staged(_))
  assert_eq(d.push_key(esc()), L3)
  assert_eq(dismissed, [0xC00UL])
  // Not yet re-published: the next Esc must not reach A.
  assert_eq(d.push_key(esc()), L3)
  assert_eq(dismissed, [0xC00UL])
  assert_true(lframe(d) is Staged(_))
  assert_eq(d.push_key(esc()), L3)
  assert_eq(dismissed, [0xC00UL, 0xA00UL])
}

///|
test "R1S133: a stale AX Press on main right after the published modal closed is refused" {
  let f = modal_fixture()
  let d = f.d
  assert_true(lframe(d) is Staged(_))
  f.open.set(true)
  assert_true(lframe(d) is Staged(_))
  f.open.set(false)
  let id = f.main_btn.id()
  let pk = (id.gen.to_uint64() << 32) | id.idx.reinterpret_as_uint().to_uint64()
  assert_false(d.push_ax_action_packed(1, pk))
  assert_eq(invoked(d), [])
  assert_true(lframe(d) is Staged(_))
  assert_true(d.push_ax_action_packed(1, pk))
  assert_eq(invoked(d), [10])
}

///|
fn field_in(
  d : @signal.SceneDriver,
  parent : @signal.NodeHandle,
  key : UInt64,
) -> (@signal.TextBuffer, @signal.NodeHandle) {
  let buf = @signal.TextBuffer::new(d.root_scope())
  let node = d
    .mount_text_field(
      d.root_scope(),
      parent,
      key,
      buf,
      layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(24.0)),
    )
    .unwrap()
  (buf, node)
}

///|
test "R1S23: Esc reaches a modal not yet published; background IME and paste are refused, replayed too" {
  let (d, main) = layered()
  let scope = d.root_scope()
  let (buf, field) = field_in(d, main, 0xF1UL)
  let open = scope.signal(false)
  let dismissed = []
  popover(d, 0xC00UL, open, dismissed, modal=true, autofocus=true, (s, m) => {
    lbtn(d, s, m, 0xC01UL, 50) |> ignore
  })
  assert_true(lframe(d) is Staged(_))
  lclick(d, field)
  assert_eq(d.scene().focused_id(), field.id())
  let session = d.ime_session()
  d.invoke_app(() => open.set(true))
  assert_false(d.push_paste("x"))
  assert_false(d.push_ime_commit("y", session~))
  assert_eq(d.push_key(@signal.KeyInput::text("z")), L0)
  assert_eq(buf.text(), "")
  assert_eq(d.push_key(esc()), L3)
  assert_eq(dismissed, [0xC00UL])
  // Replay: queued behind a frame in flight, the modal committed first on reopen.
  open.set(true)
  assert_true(lstage(d) is Staged(_))
  d.on_submit_result(Retry)
  open.set(false)
  ignore(d.push_paste("p"))
  d.on_submit_result(Accepted)
  assert_eq(buf.text(), "")
}

///|
test "R1S42: a panel's blank area is a barrier; its inner button fires once" {
  let (d, main) = layered()
  let scope = d.root_scope()
  let under = lbtn(d, scope, main, 0x10UL, 10, w=200.0, h=200.0)
  let open = scope.signal(true)
  let dismissed = []
  let inner : Ref[@signal.NodeHandle?] = Ref(None)
  popover(
    d,
    0xA00UL,
    open,
    dismissed,
    dismiss_on_outside=false,
    placement=ViewportOffset(0.0, 0.0),
    (s, m) => {
      let pad = @signal.NodeHandle::box(
        s,
        d.scene(),
        0xA02UL,
        layout=@engine.LayoutStyle::default()
          .with_w(Pt(150.0))
          .with_h(Pt(150.0)),
      )
      m.append(pad) |> ignore
      inner.val = Some(lbtn(d, s, pad, 0xA01UL, 30, w=40.0, h=20.0))
    },
  )
  assert_true(lframe(d) is Staged(_))
  let under_r = d.scene().abs_rect(under.id()).unwrap()
  let inner_r = d.scene().abs_rect(inner.val.unwrap().id()).unwrap()
  // A blank point of the panel, over the main button.
  let (bx, by) = (inner_r.x + 60.0, inner_r.y + 60.0)
  assert_true(bx < under_r.x + under_r.w && by < under_r.y + under_r.h)
  lclick_at(d, bx, by)
  assert_eq(invoked(d), [])
  assert_eq(dismissed, [])
  d.push_pointer(bx, by, Move)
  assert_false(d.scene().hovered_id() == under.id())
  lclick(d, inner.val.unwrap())
  assert_eq(invoked(d), [30])
}

///|
test "R1S66: an external batch opening a modal blocks the very next click and wheel" {
  let (d, main) = layered()
  let scope = d.root_scope()
  let scroller = @signal.NodeHandle::box(scope, d.scene(), 0x20UL, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(100.0)),
    overflow: Clip,
  })
  assert_true(main.append(scroller))
  let btn = lbtn(d, scope, scroller, 0x21UL, 10, w=180.0, h=400.0)
  assert_true(
    btn.write_layout(
      @engine.LayoutStyle::default()
      .with_w(Pt(180.0))
      .with_h(Pt(400.0))
      .with_min_h(Pt(400.0)),
    ),
  )
  let open = scope.signal(false)
  let dismissed = []
  popover(d, 0xC00UL, open, dismissed, modal=true, (s, m) => {
    lbtn(d, s, m, 0xC01UL, 50) |> ignore
  })
  assert_true(lframe(d) is Staged(_))
  // Control: the wheel scrolls main before the modal.
  assert_true(d.push_scroll(20.0, 20.0, 0.0, 30.0))
  d.scene().set_scroll_offset(scroller.id(), 0.0, 0.0)
  assert_true(lframe(d) is Staged(_))
  d.graph().batch(() => open.set(true))
  assert_eq(d.graph().pending_effects(), 0)
  assert_true(d.needs_frame())
  lclick(d, btn)
  assert_eq(invoked(d), [])
  assert_false(d.push_scroll(20.0, 20.0, 0.0, 30.0))
  assert_true(lframe(d) is Staged(_))
  assert_eq(d.scene().scroll_offset(scroller.id()), Some((0.0, 0.0)))
}

///|
test "R1S80: with the pointer resting on main, an open modal settles to Unchanged and stops waking" {
  let f = modal_fixture()
  let d = f.d
  assert_true(lframe(d) is Staged(_))
  let r = d.scene().abs_rect(f.main_btn.id()).unwrap()
  d.push_pointer(r.x + 2.0, r.y + 2.0, Move)
  assert_eq(d.scene().hovered_id(), f.main_btn.id())
  f.open.set(true)
  assert_true(lframe(d) is Staged(_))
  assert_false(d.scene().hovered_id() == f.main_btn.id())
  ignore(d.take_actions())
  assert_true(lframe(d) is Unchanged)
  assert_false(d.needs_frame())
}

///|
test "E95: a tooltip over an actionable node lets it be clicked, focused and hovered" {
  let (d, main) = layered()
  let scope = d.root_scope()
  let anchor = lbtn(d, scope, main, 0x10UL, 10)
  let under = lbtn(d, scope, main, 0x11UL, 11)
  assert_true(
    d.tooltip(
      scope,
      0x7100UL,
      0x10UL,
      (s, m) => {
        let tip = @signal.NodeHandle::box(
          s,
          d.scene(),
          0x7101UL,
          layout=@engine.LayoutStyle::default()
            .with_w(Pt(120.0))
            .with_h(Pt(60.0)),
        )
        m.append(tip) |> ignore
      },
      placement=BottomStart,
      gap_pt=0.0,
    ),
  )
  assert_true(lframe(d) is Staged(_))
  let ar = d.scene().abs_rect(anchor.id()).unwrap()
  d.push_pointer(ar.x + 2.0, ar.y + 2.0, Move)
  assert_true(lframe(d) is Staged(_))
  let tip = d.scene().find_by_key(0x7101UL)
  assert_true(tip.is_present())
  let tr = d.scene().abs_rect(tip).unwrap()
  let ur = d.scene().abs_rect(under.id()).unwrap()
  assert_true(ur.y < tr.y + tr.h)
  // The tooltip covers `under`; pointer input still reaches it.
  d.push_pointer(ur.x + 2.0, ur.y + 2.0, Move)
  assert_eq(d.scene().hovered_id(), under.id())
  lclick(d, under)
  assert_eq(d.scene().focused_id(), under.id())
  assert_eq(invoked(d), [11])
}

///|
test "E35 (record): Esc releases a popover, then a click on main in the same batch" {
  let (d, main) = layered()
  let scope = d.root_scope()
  let btn = lbtn(d, scope, main, 0x10UL, 10)
  let open = scope.signal(true)
  let dismissed = []
  popover(d, 0xA00UL, open, dismissed, anchor_key=0x10UL, (s, m) => {
    lbtn(d, s, m, 0xA01UL, 30) |> ignore
  })
  assert_true(lframe(d) is Staged(_))
  assert_eq(d.push_key(esc()), L3)
  lclick(d, btn)
  let main_clicks = invoked(d).length()
  assert_eq(dismissed.length(), 1)
  println(
    "E35 Signal: dismissed=\{dismissed.length()} main_clicks=\{main_clicks}",
  )
}
