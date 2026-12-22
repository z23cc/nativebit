///|
/// D1b3 review R13 (rules B, C): an AX Press on a control in layer A that closes A and opens B.
/// The opener belongs to a layer this commit takes away or starts exiting, so B restores along
/// the handoff chain: past A to the main button that opened A, with or without an exit phase.
test "R13 a layer opened from a layer it closes restores to that layer's opener" {
  for exiting in [false, true] {
    let (d, main) = layered()
    let sc = d.root_scope()
    let opener = lbtn(d, sc, main, 10UL, 10)
    let (a, b) = (sc.signal(false), sc.signal(false))
    popover(
      d,
      100UL,
      a,
      [],
      modal=true,
      autofocus=true,
      restore_focus=true,
      exit_phase=exiting,
      (s, mount) => {
        lbtn(d, s, mount, 101UL, 101) |> ignore
        let second = @signal.NodeHandle::box(
          s,
          d.scene(),
          102UL,
          layout=@engine.LayoutStyle::default()
            .with_w(Pt(100.0))
            .with_h(Pt(24.0)),
        )
        mount.append(second) |> ignore
        second.bind_control_flags(() => @engine.ctrl_focusable)
        d.on_action(second, () => {
          a.set(false)
          b.set(true)
        })
        |> ignore
      },
    )
    popover(d, 200UL, b, [], modal=true, autofocus=true, restore_focus=true, (
      s,
      mount,
    ) => lbtn(d, s, mount, 201UL, 201) |> ignore)
    lframe(d) |> ignore
    lclick(d, opener)
    assert_eq(d.scene().focused_id(), opener.id())
    a.set(true)
    lframe(d) |> ignore
    assert_eq(d.scene().focused_id(), d.scene().find_by_key(101UL))
    assert_true(d.encode_ax_packet_v5(1U) is Some(_))
    assert_true(d.push_ax_action(1, 102UL))
    assert_true(!a.peek() && b.peek())
    lframe(d) |> ignore
    lframe(d) |> ignore
    assert_eq(d.scene().focused_id(), d.scene().find_by_key(201UL))
    d.push_key(esc()) |> ignore
    for _ in 0..<4 {
      lframe(d) |> ignore
    }
    assert_false(b.peek())
    assert_eq(d.scene().focused_id(), opener.id())
  }
}

///|
/// A palette closes before dispatching the selected action. The next dialog
/// opens in a second commit, before layout has restored the opener.
test "queued dialog replacement inherits focus unless the action chooses another opener" {
  for redirect in [false, true] {
    let (d, main) = layered()
    let sc = d.root_scope()
    let first = lbtn(d, sc, main, 10UL, 10)
    let other = lbtn(d, sc, main, 20UL, 20)
    let (a, b) = (sc.signal(false), sc.signal(false))
    popover(d, 100UL, a, [], modal=true, autofocus=true, restore_focus=true, (
      s,
      mount,
    ) => lbtn(d, s, mount, 101UL, 101) |> ignore)
    popover(d, 200UL, b, [], modal=true, autofocus=true, restore_focus=true, (
      s,
      mount,
    ) => lbtn(d, s, mount, 201UL, 201) |> ignore)
    lframe(d) |> ignore
    assert_true(d.focus_id(first.id()))
    a.set(true)
    lframe(d) |> ignore
    assert_eq(d.scene().focused_id(), d.scene().find_by_key(101UL))
    d.invoke_app(() => {
      a.set(false)
      d.push_app_input(sc, () => {
        if redirect {
          d.focus_id(other.id()) |> ignore
        }
        b.set(true)
      })
      |> ignore
    })
    lframe(d) |> ignore
    assert_eq(d.scene().focused_id(), d.scene().find_by_key(201UL))
    d.push_key(esc()) |> ignore
    lframe(d) |> ignore
    assert_false(b.peek())
    assert_eq(
      d.scene().focused_id(),
      if redirect {
        other.id()
      } else {
        first.id()
      },
    )
    sc.dispose()
  }
}
