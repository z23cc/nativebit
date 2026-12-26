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
  // AX may only name a node of a packet the window took: main's button is in this one.
  d.encode_ax_publish_packet_v7(1U) |> ignore
  d.ax_published()
  f.open.set(true)
  assert_true(lframe(d) is Staged(_))
  f.open.set(false)
  let id = f.main_btn.id()
  let pk = (id.gen.to_uint64() << 32) | id.idx.reinterpret_as_uint().to_uint64()
  assert_false(d.push_ax_action_packed(1, pk))
  assert_eq(invoked(d), [])
  assert_true(lframe(d) is Staged(_))
  d.encode_ax_publish_packet_v7(2U) |> ignore
  d.ax_published()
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
}

///|
test "R1S23 replay: background paste and IME queued during a modal opening are refused" {
  for answer in [@engine.SubmitResult::Accepted, Retry, NeedFull] {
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
    let session = d.ime_session()
    d.scene().mark_dirty(@engine.dirty_paint)
    let result = lframe(d, submit=_ => {
      open.set(true)
      try! assert_true(d.push_paste("p"))
      ignore(d.push_ime_commit("q", session~))
      try! assert_eq(buf.text(), "")
      answer
    })
    assert_eq(result, Staged(answer))
    assert_eq(buf.text(), "")
    assert_eq(d.scene().focused_id(), field.id())
    assert_eq(d.pending_input(), 0)
  }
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
test "a wheel over a row rebuilt since the last frame scrolls, and a modal still blocks it" {
  let (d, main) = layered()
  let scope = d.root_scope()
  let scroller = @signal.NodeHandle::box(scope, d.scene(), 0x20UL, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(100.0)),
    overflow: Clip,
  })
  assert_true(main.append(scroller))
  let row = (key : UInt64) => {
    let s = scope.child()
    let btn = lbtn(d, s, scroller, key, 10)
    btn.write_layout(
      @engine.LayoutStyle::default()
      .with_w(Pt(180.0))
      .with_h(Pt(400.0))
      .with_min_h(Pt(400.0)),
    )
    |> ignore
    s
  }
  let first = row(0x21UL)
  let open = scope.signal(false)
  popover(d, 0xC00UL, open, [], modal=true, (s, m) => {
    lbtn(d, s, m, 0xC01UL, 50) |> ignore
  })
  assert_true(lframe(d) is Staged(_))
  first.dispose()
  let second = row(0x22UL)
  assert_true(d.push_scroll(20.0, 20.0, 0.0, 30.0))
  assert_true(lframe(d) is Staged(_))
  assert_eq(d.scene().scroll_offset(scroller.id()), Some((0.0, 30.0)))
  second.dispose()
  row(0x23UL) |> ignore
  open.set(true)
  assert_false(d.push_scroll(20.0, 20.0, 0.0, 30.0))
  assert_true(lframe(d) is Staged(_))
  assert_eq(d.scene().scroll_offset(scroller.id()), Some((0.0, 30.0)))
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

///|
fn focus_visible(d : @signal.SceneDriver, n : @signal.NodeHandle) -> Bool {
  let @engine.StateMask(m) = d.scene().node_state_mask(n.id())
  (m & @engine.state_focus_visible) != 0U
}

///|
test "R1E44/E49: A leaves while B opens; closing B returns focus to the main opener" {
  for exiting in [true, false] {
    let (d, main) = layered()
    let scope = d.root_scope()
    let opener = lbtn(d, scope, main, 0x10UL, 10)
    let (a_open, b_open) = (scope.signal(false), scope.signal(false))
    let dismissed = []
    let a_btn : Ref[@signal.NodeHandle?] = Ref(None)
    let b_btn : Ref[@signal.NodeHandle?] = Ref(None)
    popover(
      d,
      0xA00UL,
      a_open,
      dismissed,
      modal=true,
      autofocus=true,
      restore_focus=true,
      exit_phase=exiting,
      (s, m) => a_btn.val = Some(lbtn(d, s, m, 0xA01UL, 30)),
    )
    popover(
      d,
      0xB00UL,
      b_open,
      dismissed,
      modal=true,
      autofocus=true,
      restore_focus=true,
      (s, m) => b_btn.val = Some(lbtn(d, s, m, 0xB01UL, 40)),
    )
    assert_true(lframe(d) is Staged(_))
    lclick(d, opener)
    assert_eq(d.scene().focused_id(), opener.id())
    a_open.set(true)
    assert_true(lframe(d) is Staged(_))
    let a1 = a_btn.val.unwrap()
    assert_eq(d.scene().focused_id(), a1.id())
    d.invoke_app(() => {
      a_open.set(false)
      b_open.set(true)
    })
    assert_true(lframe(d) is Staged(_))
    assert_eq(d.scene().focused_id(), b_btn.val.unwrap().id())
    if a1.is_alive() {
      assert_false(focus_visible(d, a1))
    }
    b_open.set(false)
    for _ in 0..<4 {
      if d.needs_frame() {
        ignore(lframe(d))
      }
    }
    assert_eq(d.scene().focused_id(), opener.id())
    assert_false(a1.is_alive())
  }
}

///|
test "E49 nested: B opened from A, which stays, returns focus to A" {
  let (d, main) = layered()
  let scope = d.root_scope()
  lbtn(d, scope, main, 0x10UL, 10) |> ignore
  let (a_open, b_open) = (scope.signal(true), scope.signal(false))
  let dismissed = []
  let a_btn : Ref[@signal.NodeHandle?] = Ref(None)
  popover(
    d,
    0xA00UL,
    a_open,
    dismissed,
    modal=true,
    autofocus=true,
    restore_focus=true,
    (s, m) => a_btn.val = Some(lbtn(d, s, m, 0xA01UL, 30)),
  )
  popover(
    d,
    0xB00UL,
    b_open,
    dismissed,
    modal=true,
    autofocus=true,
    restore_focus=true,
    (s, m) => lbtn(d, s, m, 0xB01UL, 40) |> ignore,
  )
  assert_true(lframe(d) is Staged(_))
  assert_eq(d.scene().focused_id(), a_btn.val.unwrap().id())
  b_open.set(true)
  assert_true(lframe(d) is Staged(_))
  b_open.set(false)
  assert_true(lframe(d) is Staged(_))
  assert_eq(d.scene().focused_id(), a_btn.val.unwrap().id())
}

///|
test "R1E66/E144: an exit stays auditable when the submit returns and is released once at the next boundary" {
  let (d, main) = layered()
  let scope = d.root_scope()
  lbtn(d, scope, main, 0x10UL, 10) |> ignore
  let open = scope.signal(true)
  let dismissed = []
  let mut done = 0
  popover(
    d,
    0xA00UL,
    open,
    dismissed,
    anchor_key=0x10UL,
    exit_phase=true,
    on_exit_done=() => done = done + 1,
    (s, m) => lbtn(d, s, m, 0xA01UL, 30) |> ignore,
  )
  assert_true(lframe(d) is Staged(_))
  let wrapper = d.scene().find_by_key(0xA00UL)
  open.set(false)
  let result = lframe(d, submit=_ => {
    // Replay must leave exit completion to the next external input.
    d.push_pointer(1.0, 290.0, Move)
    Accepted
  })
  assert_true(result is Staged(Accepted))
  let bytes = d.staged_packet().unwrap().copy()
  assert_eq(done, 0)
  assert_true(d.scene().is_valid(wrapper))
  let report = @engine.audit_scene(d.scene(), bytes)
  assert_false(report.stale)
  assert_true(report.overlay_status is Pass)
  assert_eq(report.hard_count(), 0)
  assert_true(d.needs_frame())
  d.push_pointer(2.0, 290.0, Move)
  assert_eq(done, 1)
  assert_false(d.scene().is_valid(wrapper))
  ignore(lframe(d))
  d.push_pointer(3.0, 290.0, Move)
  ignore(lframe(d))
  assert_eq(done, 1)
  assert_false(d.needs_frame())
}

///|
test "S104: an exit callback reopening itself or a sibling keeps the new layer" {
  for reopen_self in [true, false] {
    let (d, main) = layered()
    let scope = d.root_scope()
    lbtn(d, scope, main, 0x10UL, 10) |> ignore
    let (a_open, b_open) = (scope.signal(true), scope.signal(false))
    let dismissed = []
    popover(
      d,
      0xA00UL,
      a_open,
      dismissed,
      anchor_key=0x10UL,
      exit_phase=true,
      on_exit_done=() => {
        if reopen_self {
          a_open.set(true)
        } else {
          b_open.set(true)
        }
      },
      (s, m) => lbtn(d, s, m, 0xA01UL, 30) |> ignore,
    )
    popover(d, 0xB00UL, b_open, dismissed, exit_phase=true, (s, m) => {
      lbtn(d, s, m, 0xB01UL, 40) |> ignore
    })
    assert_true(lframe(d) is Staged(_))
    let old = d.scene().find_by_key(0xA00UL)
    a_open.set(false)
    assert_true(lframe(d) is Staged(_))
    assert_true(lframe(d) is Staged(_))
    let key = if reopen_self { 0xA00UL } else { 0xB00UL }
    let now = d.scene().find_by_key(key)
    assert_true(now.is_present())
    assert_false(now == old)
    for _ in 0..<3 {
      ignore(lframe(d))
    }
    assert_eq(d.scene().find_by_key(key), now)
    assert_eq(d.scene().layer_index_of(now) > 0, true)
  }
}

///|
test "E117 (Signal): reopening an exiting layer builds a new instance with its own AnchorLost" {
  let (d, main) = layered()
  let scope = d.root_scope()
  lbtn(d, scope, main, 0x10UL, 10) |> ignore
  let open = scope.signal(true)
  let reasons : Array[@signal.DismissReason] = []
  assert_true(
    d.show_layer(
      scope,
      () => open.get(),
      @signal.LayerSpec::new(0xA00UL, anchor_key=0x99UL, exit_phase=true),
      (s, m) => lbtn(d, s, m, 0xA01UL, 30) |> ignore,
      on_dismiss=r => reasons.push(r),
    ),
  )
  assert_true(lframe(d) is Staged(_))
  assert_eq(reasons, [AnchorLost])
  let old = d.scene().find_by_key(0xA00UL)
  d.invoke_app(() => open.set(false))
  d.invoke_app(() => open.set(true))
  let now = d.scene().find_by_key(0xA00UL)
  assert_false(now == old)
  assert_true(lframe(d) is Staged(_))
  assert_eq(reasons, [AnchorLost, AnchorLost])
  assert_eq(d.push_key(esc()), L3)
  assert_eq(reasons, [AnchorLost, AnchorLost, Cancel])
}

///|
test "R1S105: a composition is committed once when a centered modal takes focus; late IME is refused" {
  let (d, main) = layered()
  let scope = d.root_scope()
  let (buf, field) = field_in(d, main, 0xF1UL)
  let open = scope.signal(false)
  let dismissed = []
  popover(d, 0xC00UL, open, dismissed, modal=true, autofocus=true, (s, m) => {
    lbtn(d, s, m, 0xC01UL, 50, w=120.0, h=40.0) |> ignore
  })
  assert_true(lframe(d) is Staged(_))
  lclick(d, field)
  let session = d.ime_session()
  assert_true(d.push_ime_marked("中", session~))
  ignore(d.take_actions())
  d.invoke_app(() => open.set(true))
  assert_true(lframe(d) is Staged(_))
  assert_eq(buf.text(), "中")
  let actions = d.take_actions()
  assert_eq(actions.filter(a => a is DiscardIme(_)).length(), 1)
  assert_false(d.push_ime_marked("x", session~))
  assert_false(d.push_ime_commit("y", session~))
  assert_false(d.push_paste("z"))
  assert_eq(buf.text(), "中")
  let r = d.scene().abs_rect(d.scene().find_by_key(0xC00UL)).unwrap()
  assert_eq(r.x + r.w / 2.0, 200.0)
  assert_eq(r.y + r.h / 2.0, 150.0)
}

///|
test "帧内换层: an AnchorLost callback that opens B lays out and places B in the same frame" {
  let (d, main) = layered()
  let scope = d.root_scope()
  let y = lbtn(d, scope, main, 0x31UL, 11)
  assert_true(
    y.write_layout({
      ..@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(24.0)),
      margin_l: 170.0,
    }),
  )
  let xs = scope.child()
  lbtn(d, xs, main, 0x30UL, 10) |> ignore
  let (a_open, b_open) = (scope.signal(true), scope.signal(false))
  let mut lost = 0
  assert_true(
    d.show_layer(
      scope,
      () => a_open.get(),
      @signal.LayerSpec::new(0xA00UL, anchor_key=0x30UL, placement=BottomStart),
      (s, m) => lbtn(d, s, m, 0xA01UL, 30) |> ignore,
      on_dismiss=_ => {
        lost = lost + 1
        a_open.set(false)
        b_open.set(true)
      },
    ),
  )
  let dismissed = []
  let b_btn : Ref[@signal.NodeHandle?] = Ref(None)
  popover(
    d,
    0xB00UL,
    b_open,
    dismissed,
    anchor_key=0x31UL,
    placement=BottomStart,
    autofocus=true,
    (s, m) => b_btn.val = Some(lbtn(d, s, m, 0xB01UL, 40)),
  )
  assert_true(lframe(d) is Staged(_))
  xs.dispose()
  assert_true(lframe(d) is Staged(_))
  assert_eq(lost, 1)
  let b = d.scene().find_by_key(0xB00UL)
  assert_true(b.is_present())
  assert_eq(d.scene().abs_rect(b).unwrap().x, 170.0)
  assert_eq(d.scene().focused_id(), b_btn.val.unwrap().id())
  assert_false(d.scene().find_by_key(0xA00UL).is_present())
}

///|
test "跨帧放置: a ten-layer anchor chain losing its first anchor closes over a few frames and stops" {
  let (d, main) = layered()
  let scope = d.root_scope()
  let xs = scope.child()
  lbtn(d, xs, main, 0x30UL, 10) |> ignore
  let opens = []
  let lost = []
  for i in 0..<10 {
    let open = scope.signal(true)
    opens.push(open)
    let key = 0x1000UL + i.to_uint64() * 0x10UL
    let anchor = if i == 0 { 0x30UL } else { key - 0x10UL + 1UL }
    assert_true(
      d.show_layer(
        scope,
        () => open.get(),
        @signal.LayerSpec::new(
          key,
          anchor_key=anchor,
          placement=RightStart,
          gap_pt=0.0,
        ),
        (s, m) => lbtn(d, s, m, key + 1UL, 100 + i, w=10.0, h=10.0) |> ignore,
        on_dismiss=_ => {
          lost.push(i)
          open.set(false)
        },
      ),
    )
  }
  assert_true(lframe(d) is Staged(_))
  assert_eq(lost, [])
  xs.dispose()
  assert_true(lframe(d) is Staged(_))
  assert_true(d.needs_frame())
  let mut frames = 1
  while d.needs_frame() && frames < 10 {
    ignore(lframe(d))
    frames = frames + 1
  }
  assert_eq(lost, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9])
  assert_true(opens.iter().all(o => !o.peek()))
  assert_false(d.needs_frame())
  assert_true(lframe(d) is Unchanged)
}

///|
test "a modal opened during submit blocks the replayed wheel and outside click" {
  for answer in [@engine.SubmitResult::Accepted, Retry, NeedFull] {
    let (d, main) = layered()
    let scope = d.root_scope()
    let scroller = @signal.NodeHandle::box(scope, d.scene(), 0x20UL, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(100.0)),
      overflow: Clip,
    })
    assert_true(main.append(scroller))
    let tall = @signal.NodeHandle::box(
      scope,
      d.scene(),
      0x21UL,
      layout=@engine.LayoutStyle::default()
        .with_w(Pt(180.0))
        .with_h(Pt(400.0))
        .with_min_h(Pt(400.0)),
    )
    assert_true(scroller.append(tall))
    lbtn(d, scope, main, 0x10UL, 10) |> ignore
    let (a_open, b_open, m_open) = (
      scope.signal(true),
      scope.signal(true),
      scope.signal(false),
    )
    let dismissed = []
    popover(d, 0xA00UL, a_open, dismissed, dismiss_on_outside=false, (s, m) => {
      lbtn(d, s, m, 0xA01UL, 30) |> ignore
    })
    popover(d, 0xB00UL, b_open, dismissed, anchor_key=0x10UL, (s, m) => {
      lbtn(d, s, m, 0xB01UL, 40) |> ignore
    })
    popover(
      d,
      0xC00UL,
      m_open,
      dismissed,
      modal=true,
      dismiss_on_outside=false,
      (s, m) => lbtn(d, s, m, 0xC01UL, 50) |> ignore,
    )
    assert_true(lframe(d) is Staged(_))
    d.scene().mark_dirty(@engine.dirty_paint)
    let b_before = d.scene().layer_index_of(d.scene().find_by_key(0xB00UL))
    let result = lframe(d, submit=_ => {
      // Closing A and opening the modal shifts B down a slot.
      a_open.set(false)
      m_open.set(true)
      ignore(d.push_scroll(20.0, 20.0, 0.0, 30.0))
      lclick_at(d, 20.0, 50.0)
      answer
    })
    assert_eq(result, Staged(answer))
    assert_eq(d.scene().scroll_offset(scroller.id()), Some((0.0, 0.0)))
    assert_eq(dismissed, [])
    let b_after = d.scene().layer_index_of(d.scene().find_by_key(0xB00UL))
    assert_eq((b_before, b_after), (2, 1))
    assert_true(lframe(d) is Staged(_))
    assert_eq(dismissed, [])
  }
}

///|
test "R1F1/F2: the dialog port is fixed by the first request; late completions deliver nothing" {
  let (d, _) = layered()
  let scope = d.root_scope()
  let p1 = @host.DeterministicDialogPort::new()
  let p2 = @host.DeterministicDialogPort::new()
  assert_true(d.set_dialog_port(p1))
  assert_true(d.set_dialog_port(p2))
  assert_true(d.set_dialog_port(p1))
  let got : Array[@host.DialogResult] = []
  let id = d
    .begin_file_dialog(scope, 1U, OpenOne, @host.FileDialogSpec::new(), r => {
      got.push(r)
    })
    .unwrap()
  assert_false(d.set_dialog_port(p2))
  assert_true(p1.complete_selected(id, ["/a"]))
  for c in p1.drain_commands() {
    if c is DialogCompleted(rid, r) {
      assert_true(d.push_dialog_completed(rid, r))
    }
  }
  assert_eq(got, [Selected(["/a"])])
  // F2: cancel through the owner, then the stale Cancelled arrives.
  let owner = scope.child()
  let id2 = d
    .begin_file_dialog(owner, 1U, OpenOne, @host.FileDialogSpec::new(), r => {
      got.push(r)
    })
    .unwrap()
  owner.dispose()
  assert_false(p1.is_pending(id2))
  assert_false(d.set_dialog_port(p2))
  for c in p1.drain_commands() {
    if c is DialogCompleted(rid, r) {
      assert_false(d.push_dialog_completed(rid, r))
      assert_false(d.push_dialog_completed(rid, r))
    }
  }
  assert_eq(got.length(), 1)
}

///|
test "R1E66 variant: app code run by a replayed Esc leaves the exit alone" {
  let (d, main) = layered()
  let scope = d.root_scope()
  lbtn(d, scope, main, 0x10UL, 10) |> ignore
  lbtn(d, scope, main, 0x11UL, 11) |> ignore
  let (a_open, p_open) = (scope.signal(true), scope.signal(true))
  let dismissed = []
  let mut done = 0
  popover(
    d,
    0xA00UL,
    a_open,
    dismissed,
    anchor_key=0x10UL,
    exit_phase=true,
    on_exit_done=() => done = done + 1,
    (s, m) => lbtn(d, s, m, 0xA01UL, 30) |> ignore,
  )
  popover(d, 0xB00UL, p_open, dismissed, anchor_key=0x11UL, (s, m) => {
    lbtn(d, s, m, 0xB01UL, 40) |> ignore
  })
  assert_true(lframe(d) is Staged(_))
  let wrapper = d.scene().find_by_key(0xA00UL)
  a_open.set(false)
  let result = lframe(d, submit=_ => {
    try! assert_eq(d.push_key(esc()), Queued)
    try! assert_eq(dismissed, [])
    try! assert_eq(done, 0)
    Accepted
  })
  assert_true(result is Staged(Accepted))
  assert_eq(dismissed, [0xB00UL])
  assert_eq(done, 0)
  assert_true(d.scene().is_valid(wrapper))
  d.push_pointer(2.0, 290.0, Move)
  assert_eq(done, 1)
  assert_false(d.scene().is_valid(wrapper))
}

///|
test "Retry 层序 re-expand: a scroll-only frame re-places a constrained popover from its intrinsic height" {
  let (d, main) = layered()
  let scope = d.root_scope()
  let scroller = @signal.NodeHandle::box(scope, d.scene(), 0x20UL, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(200.0)),
    overflow: Clip,
    direction: Column,
  })
  assert_true(main.append(scroller))
  for spec in [(0x21UL, 112.0), (0x22UL, 24.0), (0x23UL, 400.0)] {
    let (key, h) = spec
    let n = @signal.NodeHandle::box(
      scope,
      d.scene(),
      key,
      layout=@engine.LayoutStyle::default()
        .with_w(Pt(60.0))
        .with_h(Pt(Float::from_double(h)))
        .with_min_h(Pt(Float::from_double(h))),
    )
    assert_true(scroller.append(n))
  }
  let open = scope.signal(true)
  let dismissed = []
  popover(
    d,
    0xA00UL,
    open,
    dismissed,
    anchor_key=0x22UL,
    placement=BottomStart,
    (s, m) => {
      let tall = @signal.NodeHandle::box(
        s,
        d.scene(),
        0xA01UL,
        layout=@engine.LayoutStyle::default()
          .with_w(Pt(60.0))
          .with_h(Pt(400.0))
          .with_min_h(Pt(400.0)),
      )
      m.append(tall) |> ignore
    },
  )
  assert_true(lframe(d) is Staged(_))
  let layer = d.scene().find_by_key(0xA00UL)
  let before = d.scene().abs_rect(layer).unwrap()
  let runs = d.layout_runs()
  assert_true(d.push_scroll(150.0, 20.0, 0.0, 20.0))
  assert_true(lframe(d) is Staged(_))
  let after = d.scene().abs_rect(layer).unwrap()
  println("re-expand: y \{before.y}->\{after.y} h \{before.h}->\{after.h}")
  assert_eq(d.layout_runs(), runs)
  assert_eq(after.y, before.y - 20.0)
  assert_eq(after.h, before.h + 20.0)
}
