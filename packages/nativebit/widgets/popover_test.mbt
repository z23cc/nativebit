///|
test "popover rejects a plain root, zero key and duplicate live declaration" {
  fn declare_popover(f : Fx, key : UInt64) -> Bool {
    f.ui.popover(f.scope, key, f.root, () => false, (_, _) => (), _ => ())
  }
  assert_false(declare_popover(fx(), 20UL))
  let f = layered_fx()
  assert_false(declare_popover(f, 0UL))
  assert_true(declare_popover(f, 20UL))
  assert_false(declare_popover(f, 20UL))
}

///|
fn popover_counts(f : Fx) -> (Int32, Int32, Int32) {
  let g = f.scope.graph()
  (f.scene().live_node_count(), g.live_subscriptions(), g.live_scopes())
}

///|
test "popover mounts mixed content, restores focus on signal close and releases its owner" {
  let f = layered_fx()
  let opener = f.ui.button(f.scope, f.root, 10UL, () => "Open", () => ())
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.on(10UL))
  let baseline = popover_counts(f)
  let owner = f.scope.child()
  let open = owner.signal(false)
  let dismissed = []
  assert_true(
    f.ui.popover(
      owner,
      20UL,
      opener,
      () => open.get(),
      (s, panel) => {
        f.ui.text(
          s,
          panel,
          () => "Actions",
          size=14.0,
          color=p => p.text_primary,
          key=21UL,
        )
        |> ignore
        f.ui.button(s, panel, 22UL, () => "Apply", () => ()) |> ignore
        f.ui.button(s, panel, 23UL, () => "Reset", () => ()) |> ignore
      },
      reason => dismissed.push(reason),
    ),
  )
  f.frame()
  let closed = popover_counts(f)
  assert_false(f.scene().find_unique_by_key(20UL).is_present())
  for i in 0..<2 {
    open.set(true)
    f.frame()
    let title = f.scene().find_unique_by_key(21UL)
    assert_true(f.scene().text_of(title) is Some(("Actions", _)))
    assert_true(f.on(22UL))
    assert_true(f.scene().find_unique_by_key(23UL).is_present())
    if i == 0 {
      open.set(false)
      f.frame()
      assert_true(f.on(10UL))
      assert_eq(popover_counts(f), closed)
    } else {
      owner.dispose()
      f.frame()
      assert_eq(popover_counts(f), baseline)
    }
    for key in [20UL, 21UL, 22UL, 23UL] {
      assert_false(f.scene().find_unique_by_key(key).is_present())
    }
  }
  assert_eq(dismissed, [])
}

///|
priv struct PopoverTest {
  f : Fx
  anchor_scope : @signal.Scope
  events : Array[String]
  dismissed : Array[@signal.DismissReason]
}

///|
fn open_popover(
  outside~ : Bool = true,
  autofocus~ : Bool = true,
) -> PopoverTest raise {
  let f = layered_fx()
  let open = f.scope.signal(false)
  let events = []
  let dismissed = []
  let row = f.ui.row(f.scope, f.root)
  let anchor_scope = f.scope.child()
  let anchor = f.ui.button(anchor_scope, row, 10UL, () => "Open", () => {
    open.set(true)
  })
  f.ui.button(f.scope, row, 11UL, () => "Background", () => {
    events.push("background")
  })
  |> ignore
  assert_true(
    f.ui.popover(
      f.scope,
      20UL,
      anchor,
      () => open.get(),
      (s, panel) => {
        f.ui.button(s, panel, 21UL, () => "Inside", () => events.push("inside"))
        |> ignore
      },
      reason => {
        dismissed.push(reason)
        open.set(false)
      },
      dismiss_on_outside=outside,
      autofocus~,
      restore_focus=true,
    ),
  )
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.on(10UL))
  f.step_key(@engine.vk_return)
  assert_true(f.scene().find_unique_by_key(21UL).is_present())
  assert_true(f.on(if autofocus { 21UL } else { 10UL }))
  { f, anchor_scope, events, dismissed, }
}

///|
test "popover accepts inside clicks and swallows the dismissing outside click" {
  let t = open_popover()
  let f = t.f
  f.click_key(21UL)
  f.frame()
  assert_eq(t.events, ["inside"])
  assert_eq(t.dismissed, [])
  f.click_key(11UL)
  f.frame()
  assert_eq(t.dismissed, [OutsideClick])
  assert_eq(t.events, ["inside"])
  assert_false(f.scene().find_unique_by_key(20UL).is_present())
  assert_true(f.on(10UL))
  f.click_key(11UL)
  f.frame()
  assert_eq(t.events, ["inside", "background"])
}

///|
test "popover without outside dismissal stays open while the background is used" {
  let t = open_popover(outside=false)
  t.f.click_key(11UL)
  t.f.frame()
  assert_eq(t.dismissed, [])
  assert_eq(t.events, ["background"])
  assert_true(t.f.scene().find_unique_by_key(21UL).is_present())
}

///|
test "popover Escape cancels with or without autofocus and leaves focus on the opener" {
  for autofocus in [true, false] {
    let t = open_popover(autofocus~)
    t.f.step_key(@engine.vk_escape)
    assert_eq(t.dismissed, [Cancel])
    assert_false(t.f.scene().find_unique_by_key(20UL).is_present())
    assert_true(t.f.on(10UL))
  }
}

///|
test "popover dismisses once when its anchor disappears" {
  let t = open_popover()
  t.anchor_scope.dispose()
  t.f.frame()
  t.f.frame()
  assert_eq(t.dismissed, [AnchorLost])
  assert_false(t.f.scene().find_unique_by_key(20UL).is_present())
}

///|
fn sized_popover(
  f : Fx,
  ui : @widgets.Ui,
  width : () -> Float,
  top~ : Float = 24.0,
  label~ : String = "",
) -> @signal.NodeHandle raise {
  let anchor = f.ui.surface(f.scope, f.root, key=10UL, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(52.0)).with_h(Pt(24.0)),
    margin_l: 28.0,
    margin_t: top,
  })
  let panels = []
  assert_true(
    ui.popover(
      f.scope,
      20UL,
      anchor,
      () => true,
      (s, panel) => {
        panels.push(panel)
        ui.surface(
          s,
          panel,
          key=21UL,
          layout=@engine.LayoutStyle::default()
            .with_w(Pt(60.0))
            .with_h(Pt(24.0)),
        )
        |> ignore
      },
      _ => (),
      placement=BottomStart,
      gap_pt=7.0,
      margin_pt=12.0,
      width~,
      label~,
    ),
  )
  assert_true(
    f.driver.frame(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=320.0,
      viewport_h=240.0,
    )
    is Staged(Accepted),
  )
  panels[0]
}

///|
test "popover BottomStart tracks width and sizes to content for zero and negative widths" {
  let f = layered_fx(w=320.0, h=240.0)
  let width = f.scope.signal(180.0F)
  let panel = sized_popover(f, f.ui, () => width.get())
  let anchor = f.key_rect(10UL)
  let r = f.key_rect(panel.key())
  assert_eq((r.x, r.y, r.w), (anchor.x, anchor.y + anchor.h + 7.0, 180.0))
  let ax = f.ax_of(panel)
  assert_eq((ax.role, ax.label), (10U, ""))
  let natural : Float = 60.0 + 2.0 * (f.ui.theme().metrics.space(Md) + 1.0)
  for w in [0.0F, 152.0F, -1.0F] {
    width.set(w)
    f.frame()
    assert_eq(f.key_rect(panel.key()).w, if w > 0.0 { w } else { natural })
  }
}

///|
test "popover flips above a low anchor and shrinks between viewport margins" {
  let f = layered_fx(w=320.0, h=240.0)
  let panel = sized_popover(f, f.ui, () => 260.0, top=196.0)
  let anchor = f.key_rect(10UL)
  let r = f.key_rect(panel.key())
  assert_eq((r.x, r.y + r.h + 7.0), (anchor.x, anchor.y))
  assert_true(
    f.driver.frame(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=168.0,
      viewport_h=240.0,
    )
    is Staged(Accepted),
  )
  let narrow = f.key_rect(panel.key())
  assert_eq((narrow.x, narrow.w), (12.0, 144.0))
  assert_eq(f.key_rect(21UL).w, 60.0)
}

///|
test "popover publishes a named AX group and follows scoped palette and metrics independently" {
  let f = layered_fx(w=320.0, h=240.0)
  let parent = f.ui.theme()
  let source = f.scope.signal(parent)
  let child = f.ui.with_theme(f.scope.child(), () => source.get())
  let panel = sized_popover(f, child, () => 180.0, label="Options")
  let ax = f.ax_of(panel)
  assert_eq((ax.role, ax.label), (10U, "Options"))
  fn paint() -> @engine.PaintProps {
    f.scene().resolved_paint(panel.id()).unwrap()
  }
  let before = f.key_rect(panel.key())
  assert_eq(paint().bg, parent.palette.bg_elevated)
  assert_eq(paint().border_color, parent.palette.border)
  assert_eq(paint().radius, @nb.Corners::all(parent.metrics.radius(Md)))
  let runs = f.driver.layout_runs()
  let dark = @widgets.Palette::dark()
  source.set(@widgets.Theme::new(dark, parent.metrics))
  f.frame()
  assert_eq(paint().bg, dark.bg_elevated)
  assert_eq(paint().border_color, dark.border)
  assert_eq(f.driver.layout_runs(), runs)
  let touch = @widgets.Metrics::touch()
  source.set(@widgets.Theme::new(dark, touch))
  f.frame()
  let after = f.key_rect(panel.key())
  let content = f.key_rect(21UL)
  let inset = touch.space(Md) + 1.0
  assert_true(after.h > before.h)
  assert_eq(after.h, content.h + inset * 2.0)
  assert_eq((content.x - after.x, content.y - after.y), (inset, inset))
  assert_eq(paint().radius, @nb.Corners::all(touch.radius(Md)))
  assert_eq(f.ui.theme(), parent)
}
