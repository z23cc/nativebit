///|
/// D1a review rev-1 regressions.

///|
test "R07: Cmd+. without a selector closes a modal, published or not" {
  for published in [true, false] {
    let f = modal_fixture()
    let d = f.d
    lframe(d) |> ignore
    d.invoke_app(() => f.open.set(true))
    if published {
      lframe(d) |> ignore
    }
    let ev = @signal.KeyInput::chord(@engine.mod_meta, '.', key_code=47U)
    assert_true(
      @engine.is_cancel_chord(
        @engine.normalize_chord(ev.key_code, ev.mods, ev.chars),
      ),
    )
    assert_true(d.push_key(ev) is L3)
    assert_eq(f.dismissed, [Cancel])
    assert_false(f.open.peek())
    d.push_key(esc()) |> ignore
    assert_eq(f.dismissed, [Cancel])
  }
}

///|
test "R11: a layer whose logical parent and anchor are different layers follows both" {
  let (d, main) = layered()
  let s = d.root_scope()
  lbtn(d, s, main, 1_000UL, 10) |> ignore
  let lost : Array[UInt64] = []
  for key in [20UL, 30UL, 40UL] {
    let open = s.signal(true)
    let spec = @signal.LayerSpec::new(
      key,
      topmost=key == 40UL,
      logical_parent=if key == 30UL { 20UL } else { 0UL },
      anchor_key=if key == 30UL { 40UL } else { 0UL },
      placement=BottomStart,
    )
    assert_true(
      d.show_layer(
        s,
        () => open.get(),
        spec,
        (sc, m) => lbtn(d, sc, m, key + 1UL, 10) |> ignore,
        on_dismiss=_ => {
          lost.push(key)
          open.set(false)
        },
      ),
    )
  }
  lframe(d) |> ignore
  assert_eq(lost, [])
  let scene = d.scene()
  let at = (k : UInt64) => scene.layer_index_of(scene.find_by_key(k))
  assert_true(at(30UL) > 0)
  assert_true(at(20UL) < at(40UL))
  assert_true(at(40UL) < at(30UL))
}

///|
test "R01: a passive logical child of a dismissible panel does not turn an outside click inside" {
  for child in [false, true] {
    let (d, main) = layered()
    let s = d.root_scope()
    lbtn(d, s, main, 10UL, 10, w=100.0, h=80.0) |> ignore
    let open = s.signal(true)
    let log : Array[UInt64] = []
    popover(d, 20UL, open, log, (sc, p) => lbtn(d, sc, p, 21UL, 21) |> ignore)
    let spec = @signal.LayerSpec::new(
      30UL,
      passive=true,
      topmost=true,
      logical_parent=if child { 20UL } else { 0UL },
      placement=ViewportOffset(10.0, 10.0),
    )
    assert_true(
      d.show_layer(s, () => open.get(), spec, (sc, m) => {
        let tip = @signal.NodeHandle::box(
          sc,
          d.scene(),
          31UL,
          layout=@engine.LayoutStyle::default()
            .with_w(Pt(60.0))
            .with_h(Pt(30.0)),
        )
        m.append(tip) |> ignore
      }),
    )
    lframe(d) |> ignore
    let tip = d.scene().abs_rect(d.scene().find_by_key(30UL)).unwrap()
    let panel = d.scene().abs_rect(d.scene().find_by_key(20UL)).unwrap()
    let x = tip.x + 2.0
    let y = tip.y + 2.0
    assert_true(x < panel.x && y < panel.y)
    assert_true(
      d.scene().check_outside_click_accepted(x, y) is DismissOutside(_),
    )
    lclick_at(d, x, y)
    assert_eq(log, [20UL])
    assert_false(invoked(d).contains(10))
  }
}

///|
test "R05: a passive exiting layer is released once its exit completes" {
  let (d, main) = layered()
  let s = d.root_scope()
  lbtn(d, s, main, 10UL, 10) |> ignore
  let open = s.signal(true)
  let exits = Ref(0)
  assert_true(
    d.show_layer(
      s,
      () => open.get(),
      @signal.LayerSpec::new(20UL, passive=true, exit_phase=true),
      (sc, m) => {
        m.append(@signal.NodeHandle::text(sc, d.scene(), 21UL, "Saved"))
        |> ignore
      },
      on_exit_done=() => exits.val += 1,
    ),
  )
  lframe(d) |> ignore
  let id = d.scene().find_by_key(20UL)
  assert_true(id.is_present())
  open.set(false)
  lframe(d) |> ignore
  assert_true(d.needs_frame())
  for _ in 0..<3 {
    lframe(d) |> ignore
  }
  assert_eq(exits.val, 1)
  assert_false(d.scene().is_valid(id))
  assert_false(d.needs_frame())
}

///|
test "R05: a passive anchored layer is told when its anchor goes" {
  let (d, main) = layered()
  let s = d.root_scope()
  let anchor = s.child()
  lbtn(d, anchor, main, 10UL, 10) |> ignore
  let lost = Ref(0)
  let open = s.signal(true)
  assert_true(
    d.show_layer(
      s,
      () => open.get(),
      @signal.LayerSpec::new(
        20UL,
        passive=true,
        anchor_key=10UL,
        placement=BottomStart,
      ),
      (sc, m) => {
        m.append(@signal.NodeHandle::text(sc, d.scene(), 21UL, "Saved"))
        |> ignore
      },
      on_dismiss=r => {
        if r is AnchorLost {
          lost.val += 1
          open.set(false)
        }
      },
    ),
  )
  lframe(d) |> ignore
  anchor.dispose()
  lframe(d) |> ignore
  lframe(d) |> ignore
  assert_eq(lost.val, 1)
  assert_false(d.scene().find_by_key(20UL).is_present())
  assert_false(d.needs_frame())
}

///|
test "R06: disposing A's owner while opening B still restores focus to the opener" {
  let (d, main) = layered()
  let s = d.root_scope()
  let owner = s.child()
  let opener = lbtn(d, s, main, 10UL, 10)
  let a = s.signal(false)
  let b = s.signal(false)
  assert_true(
    d.show_layer(
      owner,
      () => a.get(),
      @signal.LayerSpec::new(
        20UL,
        modal=true,
        autofocus=true,
        restore_focus=true,
      ),
      (sc, p) => lbtn(d, sc, p, 21UL, 1) |> ignore,
    ),
  )
  popover(d, 30UL, b, [], modal=true, autofocus=true, restore_focus=true, (
    sc,
    par,
  ) => lbtn(d, sc, par, 31UL, 1) |> ignore)
  lframe(d) |> ignore
  lclick(d, opener)
  a.set(true)
  lframe(d) |> ignore
  assert_eq(d.scene().focused_id(), d.scene().find_by_key(21UL))
  d.invoke_app(() => {
    owner.dispose()
    b.set(true)
  })
  lframe(d) |> ignore
  assert_eq(d.scene().focused_id(), d.scene().find_by_key(31UL))
  b.set(false)
  lframe(d) |> ignore
  assert_eq(d.scene().focused_id(), opener.id())
}

///|
test "R10: replacing the root takes its layers down, and the new root has layers of its own" {
  let (d, main) = layered()
  let s = d.root_scope()
  lbtn(d, s, main, 10UL, 10) |> ignore
  let open = s.signal(true)
  assert_true(
    d.show_layer(s, () => open.get(), @signal.LayerSpec::new(40UL), (sc, m) => {
      lbtn(d, sc, m, 41UL, 41) |> ignore
    }),
  )
  lframe(d) |> ignore
  assert_true(d.scene().find_by_key(40UL).is_present())
  let r = d.mount_root_in(s.child(), 2UL).unwrap()
  let btn = lbtn(d, s, r, 20UL, 20)
  let modal = s.signal(false)
  let ok = d.show_layer(
    s,
    () => modal.get(),
    @signal.LayerSpec::new(30UL, modal=true),
    (sc, m) => lbtn(d, sc, m, 31UL, 31) |> ignore,
  )
  assert_true(ok)
  assert_true(
    d.tooltip(s, 50UL, 20UL, (sc, m) => {
      m.append(@signal.NodeHandle::text(sc, d.scene(), 51UL, "tip")) |> ignore
    }),
  )
  assert_true(lframe(d) is Staged(_))
  assert_false(d.scene().find_by_key(40UL).is_present())
  assert_false(d.needs_frame())
  lclick(d, btn)
  assert_eq(invoked(d), [20])
  modal.set(true)
  assert_true(lframe(d) is Staged(_))
  lclick(d, btn)
  assert_eq(invoked(d), [])
  lclick_at(d, 200.0, 150.0)
  assert_eq(invoked(d), [31])
}

///|
test "R02: Tab right after a modal closes does not take the restore away" {
  for exiting in [true, false] {
    let (d, main) = layered()
    let s = d.root_scope()
    lbtn(d, s, main, 10UL, 10) |> ignore
    let second = lbtn(d, s, main, 20UL, 20)
    let open = s.signal(false)
    popover(
      d,
      30UL,
      open,
      [],
      modal=true,
      autofocus=true,
      restore_focus=true,
      exit_phase=exiting,
      (sc, par) => lbtn(d, sc, par, 31UL, 1) |> ignore,
    )
    lframe(d) |> ignore
    lclick(d, second)
    open.set(true)
    lframe(d) |> ignore
    assert_eq(d.scene().focused_id(), d.scene().find_by_key(31UL))
    d.push_key(esc()) |> ignore
    assert_true(d.push_key(@signal.KeyInput::key(@engine.vk_tab)) is L4)
    let focus = d.scene().focused_id()
    assert_true(!focus.is_present() || d.scene().layer_eligibility(focus).0)
    lframe(d) |> ignore
    assert_eq(d.scene().focused_id(), second.id())
  }
}

///|
test "R02: Tab does not enter a layer that is not published yet" {
  let (d, main) = layered()
  let s = d.root_scope()
  let a = lbtn(d, s, main, 10UL, 10)
  let open = s.signal(false)
  popover(d, 20UL, open, [], (sc, p) => lbtn(d, sc, p, 21UL, 21) |> ignore)
  lframe(d) |> ignore
  lclick(d, a)
  d.invoke_app(() => open.set(true))
  d.push_key(@signal.KeyInput::key(@engine.vk_tab)) |> ignore
  assert_eq(d.scene().focused_id(), a.id())
  lframe(d) |> ignore
  // Published now: Tab may enter it.
  d.push_key(@signal.KeyInput::key(@engine.vk_tab)) |> ignore
  assert_eq(d.scene().focused_id(), d.scene().find_by_key(21UL))
}

///|
test "R03: an IME commit that changes the layer decision is staged in the same frame" {
  let (d, main) = layered()
  let s = d.root_scope()
  let (buf, field) = field_in(d, main, 2UL)
  let submit = s.signal(false)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let frame = () => d.frame(shaper, viewport_w=400.0, viewport_h=300.0)
  for key in [10UL, 20UL] {
    assert_true(
      d.show_layer(
        s,
        () => {
          ignore(buf.display())
          submit.get() && buf.text().is_empty() == (key == 10UL)
        },
        @signal.LayerSpec::new(
          key,
          modal=true,
          autofocus=true,
          restore_focus=true,
        ),
        (sc, m) => lbtn(d, sc, m, key + 1UL, key.to_int()) |> ignore,
      ),
    )
  }
  frame() |> ignore
  lclick(d, field)
  assert_true(d.push_ime_marked("中", session=d.ime_session()))
  submit.set(true)
  let result = d.frame(shaper, viewport_w=400, viewport_h=300, submit=_ => {
    try! assert_eq(buf.text(), "中")
    try! assert_false(d.scene().find_by_key(10UL).is_present())
    try! assert_true(d.scene().find_by_key(20UL).is_present())
    try! assert_eq(d.scene().focused_id(), d.scene().find_by_key(21UL))
    Accepted
  })
  assert_true(result is Staged(Accepted))
  assert_false(d.scene().is_stale_since_accept())
}

///|
test "R04: entering or leaving a modal field paints the caret in the same frame" {
  let (d, main) = layered()
  let s = d.root_scope()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let run = () => d.frame(shaper, viewport_w=400.0, viewport_h=300.0)
  let (_, field) = field_in(d, main, 10UL)
  let open = s.signal(false)
  popover(d, 30UL, open, [], modal=true, autofocus=true, restore_focus=true, (
    sc,
    m,
  ) => {
    let b = @signal.TextBuffer::new(sc, initial="abc")
    d
    .mount_text_field(
      sc,
      m,
      31UL,
      b,
      layout=@engine.LayoutStyle::default().with_w(Pt(160.0)).with_h(Pt(24.0)),
    )
    .unwrap()
    |> ignore
  })
  run() |> ignore
  lclick(d, field)
  assert_true(d.push_paste("abc"))
  run() |> ignore
  assert_true(d.ime_caret_rect() is Some(_))
  let caret_color = @engine.TextOverlayStyle::default().caret_color
  for show in [true, false] {
    open.set(show)
    assert_true(run() is Staged(_))
    let id = if show { d.scene().find_by_key(31UL) } else { field.id() }
    assert_eq(d.scene().focused_id(), id)
    d.take_actions() |> ignore
    let quads = field_packet_quads(d).filter(q => q.fill == caret_color)
    assert_eq(quads.length(), 1)
    assert_true(d.ime_caret_rect() is Some(_))
  }
}

///|
test "R08: keyboard focus shows a tooltip in the next frame" {
  let (d, main) = layered()
  let s = d.root_scope()
  let btn = lbtn(d, s, main, 10UL, 10)
  assert_true(
    d.tooltip(s, 11UL, 10UL, (sc, m) => {
      m.append(@signal.NodeHandle::text(sc, d.scene(), 12UL, "Help")) |> ignore
    }),
  )
  lframe(d) |> ignore
  d.push_key(@signal.KeyInput::key(@engine.vk_tab)) |> ignore
  assert_eq(d.scene().focused_id(), btn.id())
  lframe(d) |> ignore
  assert_true(d.scene().find_by_key(11UL).is_present())
  assert_false(d.needs_frame())
}

///|
test "R08: an unmounted anchor takes its tooltip down; Esc goes past it" {
  let (d, main) = layered()
  let s = d.root_scope()
  let a = s.child()
  lbtn(d, a, main, 10UL, 10) |> ignore
  assert_true(
    d.tooltip(s, 11UL, 10UL, (sc, m) => {
      m.append(@signal.NodeHandle::text(sc, d.scene(), 12UL, "Help")) |> ignore
    }),
  )
  lframe(d) |> ignore
  d.push_pointer(2.0, 2.0, Move)
  lframe(d) |> ignore
  assert_true(d.scene().find_by_key(11UL).is_present())
  a.dispose()
  // Before any frame: the next input settles, and the tooltip no longer takes Esc.
  assert_false(d.push_key(esc()) is L3)
  lframe(d) |> ignore
  assert_false(d.scene().find_by_key(11UL).is_present())
  assert_false(d.needs_frame())
}

///|
test "R08: the hover an Accepted frame restores after a modal closes shows the tooltip" {
  let f = modal_fixture()
  let d = f.d
  assert_true(
    d.tooltip(d.root_scope(), 0x11UL, 0x10UL, (sc, m) => {
      m.append(@signal.NodeHandle::text(sc, d.scene(), 0x12UL, "Help"))
      |> ignore
    }),
  )
  lframe(d) |> ignore
  d.invoke_app(() => f.open.set(true))
  lframe(d) |> ignore
  // The pointer comes to rest on the anchor while the modal blocks it.
  d.push_pointer(2.0, 2.0, Move)
  lframe(d) |> ignore
  assert_false(d.scene().find_by_key(0x11UL).is_present())
  d.push_key(esc()) |> ignore
  assert_eq(f.dismissed, [Cancel])
  // This frame's Accepted republishes main and refreshes the hover onto the anchor.
  lframe(d) |> ignore
  assert_true(d.needs_frame())
  lframe(d) |> ignore
  assert_true(d.scene().find_by_key(0x11UL).is_present())
}

///|
test "N01: switching between a driver root and app roots keeps the graph flat" {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let s = d.root_scope()
  let show = s.signal(true)
  let reads = Ref(0)
  let mut first = (-1, -1)
  for i in 1..<=100 {
    assert_true(d.mount_root(1UL) is Some(_))
    assert_true(
      d.show_layer(
        s,
        () => {
          reads.val += 1
          show.get()
        },
        @signal.LayerSpec::new(20UL, modal=true),
        (sc, p) => lbtn(d, sc, p, 21UL, 1) |> ignore,
      ),
    )
    lframe(d) |> ignore
    let app = s.child()
    assert_true(d.mount_root_in(app, 2UL) is Some(_))
    lframe(d) |> ignore
    app.dispose()
    assert_true(d.root() is None)
    let now = (s.graph().live_subscriptions(), s.graph().live_scopes())
    if i == 1 {
      first = now
    }
    assert_eq(now, first)
  }
  reads.val = 0
  d.invoke_app(() => show.set(false))
  assert_eq(reads.val, 0)
}

///|
test "N02: a new root owned inside the layer stack is refused and the stack stays" {
  let (d, main) = layered()
  let s = d.root_scope()
  let page : Ref[@signal.Scope?] = Ref(None)
  assert_true(
    d.dialog(
      s,
      () => true,
      11UL,
      "Open page",
      (sc, _) => page.val = Some(sc.child()),
      (_, _) => (),
      _ => (),
    ),
  )
  lframe(d) |> ignore
  let owner = page.val.unwrap()
  assert_true(d.owns_scope(owner))
  let dialog = d.scene().find_by_key(11UL)
  assert_true(d.mount_root_in(owner, 12UL) is None)
  assert_false(owner.is_disposed())
  assert_true(main.is_alive())
  assert_true(d.root() is Some(r) && physical_equal(r, main))
  assert_eq(d.scene().find_by_key(11UL), dialog)
  lframe(d) |> ignore
  assert_true(d.scene().find_by_key(11UL).is_present())
  assert_true(d.scene().has_layer_stack())
  // A root owned outside the stack still replaces it.
  let next = d.mount_root_in(s.child(), 13UL).unwrap()
  assert_eq(d.scene().children_ids(d.scene().root_id()), [next.id()])
  assert_false(d.scene().find_by_key(11UL).is_present())
}

///|
test "N03: a focused anchor hidden and collapsed takes its tooltip down; Esc closes the modal" {
  let (d, main) = layered()
  let s = d.root_scope()
  lbtn(d, s, main, 10UL, 10) |> ignore
  let open = s.signal(false)
  let closed : Array[UInt64] = []
  let btn : Ref[@signal.NodeHandle?] = Ref(None)
  popover(
    d,
    20UL,
    open,
    closed,
    modal=true,
    autofocus=true,
    restore_focus=true,
    (sc, p) => {
      lbtn(d, sc, p, 21UL, 1) |> ignore
      btn.val = Some(lbtn(d, sc, p, 22UL, 2))
    },
  )
  assert_true(
    d.tooltip(s, 31UL, 22UL, (sc, m) => {
      m.append(@signal.NodeHandle::text(sc, d.scene(), 32UL, "Help")) |> ignore
    }),
  )
  lframe(d) |> ignore
  open.set(true)
  lframe(d) |> ignore
  let b = btn.val.unwrap()
  d.push_key(@signal.KeyInput::key(@engine.vk_tab)) |> ignore
  assert_eq(d.scene().focused_id(), b.id())
  lframe(d) |> ignore
  assert_true(d.scene().find_by_key(31UL).is_present())
  assert_true(d.set_hidden(b, true))
  assert_true(
    b.write_layout({
      ..@engine.LayoutStyle::default()
      .with_w(Pt(0.0))
      .with_h(Pt(0.0))
      .with_max_w(Pt(0.0))
      .with_max_h(Pt(0.0)),
      overflow: Clip,
    }),
  )
  lframe(d) |> ignore
  assert_false(d.scene().find_by_key(31UL).is_present())
  d.push_key(esc()) |> ignore
  assert_eq(closed, [20UL])
  assert_false(open.peek())
}

///|
test "N03: an anchor hidden right after Tab never shows its tooltip" {
  let (d, main) = layered()
  let s = d.root_scope()
  let btn = lbtn(d, s, main, 10UL, 10)
  assert_true(
    d.tooltip(s, 11UL, 10UL, (sc, m) => {
      m.append(@signal.NodeHandle::text(sc, d.scene(), 12UL, "Help")) |> ignore
    }),
  )
  lframe(d) |> ignore
  d.push_key(@signal.KeyInput::key(@engine.vk_tab)) |> ignore
  assert_eq(d.scene().focused_id(), btn.id())
  assert_true(d.set_hidden(btn, true))
  lframe(d) |> ignore
  assert_false(d.scene().find_by_key(11UL).is_present())
  assert_false(d.push_key(esc()) is L3)
}

///|
test "rev-2 IME: focus stops on the way to the final dialog open no session of their own" {
  for tempfield in [true, false] {
    let (d, main) = layered()
    let s = d.root_scope()
    let (buf, field) = field_in(d, main, 2UL)
    let submit = s.signal(false)
    for key in [10UL, 20UL] {
      assert_true(
        d.show_layer(
          s,
          () => {
            ignore(buf.display())
            submit.get() && buf.text().is_empty() == (key == 10UL)
          },
          @signal.LayerSpec::new(
            key,
            modal=true,
            autofocus=true,
            restore_focus=true,
          ),
          (sc, m) => {
            if key == 10UL && !tempfield {
              lbtn(d, sc, m, key + 1UL, key.to_int()) |> ignore
            } else {
              let b = @signal.TextBuffer::new(sc, initial="abc")
              d
              .mount_text_field(
                sc,
                m,
                key + 1UL,
                b,
                layout=@engine.LayoutStyle::default()
                  .with_w(Pt(160.0))
                  .with_h(Pt(24.0)),
              )
              .unwrap()
              |> ignore
            }
          },
        ),
      )
    }
    lframe(d) |> ignore
    lclick(d, field)
    d.take_actions() |> ignore
    let ss = d.ime_session()
    assert_true(d.push_ime_marked("中", session=ss))
    submit.set(true)
    let result = lframe(d, submit=_ => {
      try! assert_eq(buf.text(), "中")
      try! assert_eq(d.scene().focused_id(), d.scene().find_by_key(21UL))
      Accepted
    })
    assert_true(result is Staged(Accepted))
    let discards = d.take_actions().filter(x => x is DiscardIme(_))
    assert_eq(discards.length(), 1)
    assert_eq(d.ime_session(), ss + 1U)
    assert_true(d.ime_caret_rect() is Some(_))
    lframe(d) |> ignore
    assert_eq(d.ime_session(), ss + 1U)
    assert_false(d.push_ime_commit("late", session=ss))
  }
}
