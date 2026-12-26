///|
fn check_queued_drag(remove~ : Bool) -> Unit raise {
  let (d, node, sc) = native_fixture()
  let off = sc.signal(false)
  node.bind_control_flags(() => {
    if off.get() {
      @engine.ctrl_disabled
    } else {
      @engine.ctrl_focusable
    }
  })
  let log = drag_log(d, node)
  assert_true(lframe(d) is Staged(_))
  let r = d.scene().abs_rect(node.id()).unwrap()
  d.scene().mark_dirty(@engine.dirty_paint)
  let result = lframe(d, submit=_ => {
    d.invoke_app(() => if remove { sc.dispose() } else { off.set(true) })
    d.push_pointer(r.x + 3, r.y + 3, Down)
    d.push_pointer(r.x + 3, r.y + 3, Up)
    Retry
  })
  assert_true(result is Staged(Retry))
  if remove {
    assert_eq(lframe(d), NoRoot)
  } else {
    assert_true(lframe(d) is Staged(Accepted))
  }
  assert_eq(log.val.length(), 0)
}

///|
test "rev1 D05: queued Down skips a disabled drag target" {
  check_queued_drag(remove=false)
}

///|
test "rev1 D05: queued Down skips a disposed drag owner" {
  check_queued_drag(remove=true)
}

///|
fn check_canceled_click(disable~ : Bool) -> Unit raise {
  let (d, node, sc) = native_fixture()
  let off = sc.signal(false)
  node.bind_control_flags(() => {
    if off.get() {
      @engine.ctrl_disabled
    } else {
      @engine.ctrl_focusable
    }
  })
  let mut clicks = 0
  let log : Ref[Array[@signal.DragEvent]] = Ref([])
  assert_true(d.on_action(node, () => clicks += 1))
  assert_true(
    d.on_drag(node, e => {
      log.val.push(e)
      if e.phase is Down {
        if disable {
          off.set(true)
        } else {
          d.cancel_drag() |> ignore
        }
      }
    }),
  )
  assert_true(lframe(d) is Staged(_))
  let r = d.scene().abs_rect(node.id()).unwrap()
  d.push_pointer(r.x + 3, r.y + 3, Down)
  assert_eq(drag_phases(log), [Down, Cancel])
  if disable {
    d.invoke_app(() => off.set(false))
  }
  d.push_pointer(r.x + 3, r.y + 3, Up)
  assert_eq(clicks, 0)
}

///|
test "rev1 D07: cancel_drag in Down suppresses the click" {
  check_canceled_click(disable=false)
}

///|
test "rev1 D07: disabling in Down suppresses the click after reenable" {
  check_canceled_click(disable=true)
}

///|
test "rev1 D08: outside handler consumes Down after canceling capture" {
  let (d, node, _) = native_fixture()
  let log = drag_log(d, node)
  let mut consumed = 0
  assert_true(
    d.on_press_outside(node, () => {
      consumed += 1
      true
    }),
  )
  assert_true(lframe(d) is Staged(_))
  let r = d.scene().abs_rect(node.id()).unwrap()
  d.push_pointer(r.x + 3, r.y + 3, Down)
  assert_true(d.dragging())
  d.push_pointer(r.x + 100, r.y + 90, Down)
  assert_eq(consumed, 1)
  assert_eq(drag_phases(log), [Down, Cancel])
  d.push_pointer(r.x + 120, r.y + 90, Move)
  d.push_pointer(r.x + 120, r.y + 90, Up)
  assert_eq(drag_phases(log), [Down, Cancel])
}

///|
test "rev1 D08: modal barrier ends capture before a late Move" {
  let f = modal_fixture()
  let d = f.d
  f.open.set(true)
  lframe(d) |> ignore
  let node = f.inner.val.unwrap()
  let log = drag_log(d, node)
  let r = d.scene().abs_rect(node.id()).unwrap()
  d.push_pointer(r.x + 3, r.y + 3, Down)
  assert_true(d.dragging())
  d.push_pointer(1, 1, Down)
  d.push_pointer(1, 1, Up)
  assert_false(d.dragging())
  d.push_pointer(9, 9, Move)
  assert_eq(drag_phases(log), [Down, Cancel])
}

///|
test "rev1 D09: scope disposal ends capture without another Move" {
  let (d, node, sc) = native_fixture()
  let log = drag_log(d, node)
  assert_true(lframe(d) is Staged(_))
  let r = d.scene().abs_rect(node.id()).unwrap()
  d.push_pointer(r.x + 3, r.y + 3, Down)
  assert_true(d.dragging())
  sc.dispose()
  assert_false(d.dragging())
  assert_eq(drag_phases(log), [Down])
}

///|
test "rev1 D10: stale synthetic IME Escape leaves capture active" {
  let (d, _, old_node, _, node) = two_fields()
  click_node(d, old_node)
  let prior = d.ime_session()
  let log = drag_log(d, node)
  let r = d.scene().abs_rect(node.id()).unwrap()
  d.push_pointer(r.x + 3, r.y + 3, Down)
  assert_true(d.ime_session() != prior)
  let ev = {
    ..@signal.KeyInput::key(@engine.vk_escape),
    synthetic_ime: true,
    ime_session: prior,
    selector: @engine.sel_cancel_operation,
  }
  assert_false(d.push_key(ev) is L1)
  assert_true(d.dragging())
  assert_eq(drag_phases(log), [Down])
}

///|
test "rev1 D12: captured Move skips another button's tooltip" {
  let (d, main) = layered()
  let scope = d.root_scope()
  let anchor = lbtn(d, scope, main, 0x10UL, 10)
  let source = lbtn(d, scope, main, 0x11UL, 11)
  let log = drag_log(d, source)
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
          layout=@engine.LayoutStyle::default().with_w(Pt(120)).with_h(Pt(60)),
        )
        m.append(tip) |> ignore
      },
      placement=BottomStart,
      gap_pt=0,
    ),
  )
  lframe(d) |> ignore
  let ar = d.scene().abs_rect(anchor.id()).unwrap()
  let sr = d.scene().abs_rect(source.id()).unwrap()
  d.push_pointer(sr.x + 2, sr.y + 2, Down)
  assert_false(d.scene().find_by_key(0x7101UL).is_present())
  d.push_pointer(ar.x + 2, ar.y + 2, Move)
  lframe(d) |> ignore
  assert_true(d.dragging())
  assert_eq(drag_phases(log), [Down, Move])
  assert_false(d.scene().find_by_key(0x7101UL).is_present())
}
