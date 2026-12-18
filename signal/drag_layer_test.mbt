///|
/// A modal opened by app code mid-drag leaves main without input on the current side: the
/// settle that commits it ends the drag with Cancel, and Up after it reports nothing.
test "a modal opened over a drag ends it at the settle that commits it" {
  let f = modal_fixture()
  let d = f.d
  let log = drag_log(d, f.main_btn)
  lframe(d) |> ignore
  let r = d.scene().abs_rect(f.main_btn.id()).unwrap()
  d.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  assert_true(d.dragging())
  d.invoke_app(() => f.open.set(true))
  assert_false(d.dragging())
  d.push_pointer(r.x + 30.0, r.y + 2.0, Up)
  assert_true(drag_phases(log) == [Down, Cancel])
}

///|
/// Before the modal's first Accepted, main is not yet input-eligible on the accepted side either:
/// a press on a drag node under a modal closed in the same batch does not start a session.
test "a drag does not start while its layer is eligible on one side only" {
  let f = modal_fixture()
  let d = f.d
  let log = drag_log(d, f.main_btn)
  lframe(d) |> ignore
  f.open.set(true)
  lframe(d) |> ignore
  d.invoke_app(() => f.open.set(false))
  let r = d.scene().abs_rect(f.main_btn.id()).unwrap()
  d.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  assert_false(d.dragging())
  d.push_pointer(r.x + 2.0, r.y + 2.0, Up)
  assert_eq(log.val.length(), 0)
  lframe(d) |> ignore
  d.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  assert_true(d.dragging())
}

///|
/// E95: a tooltip covering a drag node does not stop a press there from starting the drag.
test "E95: a drag starts on a node covered by a tooltip" {
  let (d, main) = layered()
  let scope = d.root_scope()
  let anchor = lbtn(d, scope, main, 0x10UL, 10)
  let under = lbtn(d, scope, main, 0x11UL, 11)
  let log = drag_log(d, under)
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
  assert_true(ur.y < tr.y + tr.h && ur.x < tr.x + tr.w)
  d.push_pointer(ur.x + 2.0, ur.y + 2.0, Down)
  assert_true(d.dragging())
  d.push_pointer(ur.x + 40.0, ur.y + 2.0, Move)
  d.push_pointer(ur.x + 40.0, ur.y + 2.0, Up)
  assert_true(drag_phases(log) == [Down, Move, Up])
}
