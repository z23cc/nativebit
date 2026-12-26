///|
priv struct DialogTest {
  f : Fx
  events : Array[String]
  dismissed : Array[@signal.DismissReason]
}

///|
fn dialog_test(outside~ : Bool = true) -> DialogTest raise {
  let f = layered_fx(w=320.0, h=240.0)
  let open = f.scope.signal(false)
  let events = []
  let dismissed = []
  f.ui.button(f.scope, f.root, 10UL, () => "Open dialog", () => {
    events.push("Open")
    open.set(true)
  })
  |> ignore
  assert_true(
    f.ui.dialog(
      f.scope,
      20UL,
      () => open.get(),
      "Discard changes?",
      (s, panel) => {
        let col = f.ui.column(s, panel, gap=4.0)
        f.ui.button(s, col, 21UL, () => "Cancel", () => events.push("Cancel"))
        |> ignore
        f.ui.button(s, col, 22UL, () => "Discard", () => events.push("Discard"))
        |> ignore
        let group = @signal.NodeHandle::box(
          s,
          f.scene(),
          23UL,
          layout=@engine.LayoutStyle::default().with_h(Pt(16.0)),
        )
        group.bind_control_flags(() => @engine.ctrl_focusable)
        col.append(group) |> ignore
      },
      reason => {
        dismissed.push(reason)
        open.set(false)
      },
      dismiss_on_outside=outside,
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
  f.step_key(@engine.vk_tab)
  assert_true(f.on(10UL))
  { f, events, dismissed, }
}

///|
test "D1b3 5.1B4 dialog names the modal and hides duplicate title and background from AX" {
  let t = dialog_test()
  let f = t.f
  let opener = f.ax_by_key(10UL)
  f.click_key(10UL)
  let nodes = f.ax()
  assert_false(nodes.any(n => n.packed == opener.packed))
  assert_false(f.driver.push_ax_action_packed(1, opener.packed))
  assert_eq(nodes.filter(n => n.label == "Discard changes?").map(n => n.role), [
    23U, 34U,
  ])
  for label in ["Cancel", "Discard"] {
    let i = nodes.search_by(n => n.role == 2U && n.label == label).unwrap()
    let mut parent = nodes[i].parent_idx
    while parent >= 0 && nodes[parent].role != 23U {
      parent = nodes[parent].parent_idx
    }
    assert_true(parent >= 0)
  }
}

///|
test "D1b3 5.1B4 dialog traps focus, has no default Enter and restores focus after Escape" {
  let t = dialog_test()
  let f = t.f
  f.click_key(10UL)
  f.frame()
  assert_true(f.on(21UL))
  for k in [22UL, 23UL, 21UL] {
    f.step_key(@engine.vk_tab)
    assert_true(f.on(k))
  }
  f.press(@engine.vk_tab, mods=@engine.mod_shift) |> ignore
  f.frame()
  assert_true(f.on(23UL))
  f.step_key(@engine.vk_return)
  assert_eq(t.events, ["Open"])
  assert_eq(t.dismissed, [])
  f.step_key(@engine.vk_escape)
  assert_eq(t.dismissed, [Cancel])
  assert_false(f.scene().find_unique_by_key(20UL).is_present())
  assert_true(f.on(10UL))
}

///|
test "D1b3 5.1B4 Space opening a dialog does not press its focused Cancel" {
  let t = dialog_test()
  t.f.step_key(@engine.vk_space)
  for _ in 0..<2 {
    assert_eq(t.events, ["Open"])
    assert_true(t.f.on(21UL))
    t.f.frame()
  }
}

///|
test "D1b3 5.1B4 Escape in the opening batch dismisses the dialog and restores its opener" {
  for code in [@engine.vk_space, @engine.vk_return] {
    let t = dialog_test()
    t.f.press(code) |> ignore
    t.f.press(@engine.vk_escape) |> ignore
    t.f.frame()
    assert_eq(t.events, ["Open"])
    assert_eq(t.dismissed, [Cancel])
    assert_false(t.f.scene().find_unique_by_key(20UL).is_present())
    assert_true(t.f.on(10UL))
  }
}

///|
test "D1b3 5.1B4 dialog outside click dismisses only when enabled" {
  for outside in [false, true] {
    let t = dialog_test(outside~)
    t.f.step_key(@engine.vk_return)
    t.f.driver.push_pointer(1.0, 1.0, Down)
    t.f.driver.push_pointer(1.0, 1.0, Up)
    t.f.frame()
    assert_eq(t.events, ["Open"])
    assert_eq(t.dismissed, if outside { [OutsideClick] } else { [] })
    assert_true(t.f.on(if outside { 10UL } else { 21UL }))
  }
}

///|
test "D1b3 5.1B4 default dialog panel stays within the viewport margins at 320pt" {
  let t = dialog_test()
  t.f.step_key(@engine.vk_return)
  let panel = t.f.ax().filter(n => n.role == 23U)[0]
  let r = t.f
    .scene()
    .abs_rect({
      idx: panel.packed.to_uint().reinterpret_as_int(),
      gen: (panel.packed >> 32).to_uint(),
    })
    .unwrap()
  assert_true(r.w > 0.0 && r.h > 0.0)
  assert_true(
    r.x >= 12.0 && r.x + r.w <= 308.0,
    msg="panel x=\{r.x}, width=\{r.w}",
  )
  assert_true(r.y >= 12.0 && r.y + r.h <= 228.0)
}

///|
test "D1b3 5.1B4 tooltip is named, passive, and follows its anchor above or below" {
  for y in [72.0F, 0.0F] {
    let f = layered_fx()
    let clicks = Ref(0)
    let col = f.ui.column(f.scope, f.root, gap=48.0)
    let trigger = f.ui.button(
      f.scope,
      col,
      10UL,
      () => "Trigger",
      () => clicks.val += 1,
      layout=l => { ..l, margin_t: y, margin_l: 24.0, },
    )
    f.ui.button(f.scope, col, 11UL, () => "Next", () => clicks.val += 1)
    |> ignore
    f.ui.tooltip(f.scope, 20UL, trigger, () => "Open help")
    assert_false(f.ax().any(n => n.role == 21U))
    f.step_key(@engine.vk_tab)
    let owner = f.ax_of(trigger)
    let nodes = f.ax()
    let tip = nodes.filter(n => n.role == 21U)[0]
    assert_eq(tip.label, "Open help")
    assert_true(tip.row_index >= 0 && tip.row_index < nodes.length())
    assert_eq(nodes[tip.row_index].packed, owner.packed)
    assert_false(has_any(tip.flags, ax_focusable | ax_press | ax_settable))
    let a = f.key_rect(10UL)
    let r = f.key_rect(20UL)
    assert_eq(r.x, a.x)
    if y > 0.0 {
      assert_true(r.y + r.h < a.y)
    } else {
      assert_true(r.y > a.y + a.h)
    }
    f.step_key(@engine.vk_tab)
    assert_true(f.on(11UL))
    assert_false(f.ax().any(n => n.role == 21U))
    f.step_key(@engine.vk_tab)
    assert_true(f.on(10UL))
    assert_true(f.ax().any(n => n.role == 21U))
    f.step_key(@engine.vk_escape)
    assert_false(f.ax().any(n => n.role == 21U))
    f.step_key(@engine.vk_tab)
    f.step_key(@engine.vk_tab)
    f.click_key(20UL)
    assert_eq(clicks.val, 0)
  }
}

///|
test "D1b3 5.1B4 Escape suppresses hovered and focused tooltips without cycling" {
  let f = layered_fx()
  let col = f.ui.column(f.scope, f.root, gap=60.0)
  let a = f.ui.button(f.scope, col, 10UL, () => "A", () => ())
  let b = f.ui.button(f.scope, col, 11UL, () => "B", () => ())
  f.ui.tooltip(f.scope, 20UL, a, () => "A tip")
  f.ui.tooltip(f.scope, 21UL, b, () => "B tip")
  let shown = fn() raise { f.ax().filter(n => n.role == 21U).map(n => n.label) }
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_eq(shown(), ["A tip"])
  let r = f.key_rect(11UL)
  let hover = () => f.driver.push_pointer(r.x + 3.0, r.y + 3.0, Move)
  let away = () => f.driver.push_pointer(300.0, 230.0, Move)
  hover()
  assert_eq(shown(), ["B tip"])
  assert_true(f.is_focused(a))
  f.step_key(@engine.vk_escape)
  assert_false(shown().contains("B tip"))
  for _ in 0..<3 {
    f.step_key(@engine.vk_escape)
    assert_eq(shown(), [])
  }
  away()
  assert_eq(shown(), [])
  hover()
  assert_eq(shown(), ["B tip"])
  away()
  assert_eq(shown(), [])
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(b))
  assert_eq(shown(), ["B tip"])
  f.press(@engine.vk_tab, mods=@engine.mod_shift) |> ignore
  assert_eq(shown(), ["A tip"])
  assert_true(f.is_focused(a))
}

///|
test "D1b3 5.1B4 toast is a passive status and fits the bottom-right at both widths" {
  for width in [256.0F, 280.0F] {
    let f = layered_fx(w=320.0, h=240.0)
    let mut presses = 0
    let trigger = f.ui.button(f.scope, f.root, 10UL, () => "Repeat", () => {
      presses += 1
    })
    f.ui.toast(f.scope, () => 20UL, () => "Saved", width~)
    assert_true(
      f.driver.frame(
        @engine.DeterministicMetricsShaper::new(),
        viewport_w=320.0,
        viewport_h=240.0,
      )
      is Staged(Accepted),
    )
    let nodes = f.ax()
    assert_eq(nodes.filter(n => n.label == "Saved").map(n => n.role), [22U])
    let status = nodes.search_by(n => n.role == 22U).unwrap()
    assert_false(nodes.any(n => n.parent_idx == status))
    let r = f.key_rect(20UL)
    assert_eq(r.w, width)
    assert_true(r.x >= 16.0 && r.y >= 16.0 && r.h > 0.0)
    assert_eq((r.x + r.w, r.y + r.h), (304.0, 224.0))
    for _ in 0..<2 {
      f.step_key(@engine.vk_tab)
      assert_true(f.is_focused(trigger))
    }
    f.click_key(20UL)
    f.step_key(@engine.vk_escape)
    assert_eq(presses, 0)
    assert_true(f.ax().any(n => n.role == 22U))
  }
}

///|
test "D1b3 5.1B4 repeating toast text with a different key changes the announcement" {
  let f = layered_fx()
  let key = f.scope.signal(0UL)
  let repeat_button = f.ui.button(f.scope, f.root, 10UL, () => "Repeat", () => {
    key.set(21UL)
  })
  f.ui.toast(f.scope, () => key.get(), () => "Saved")
  f.frame()
  f.step_key(@engine.vk_tab)
  key.set(20UL)
  let first = f.ax().filter(n => n.role == 22U)[0]
  assert_eq(first.label, "Saved")
  assert_true(f.is_focused(repeat_button))
  f.click(repeat_button)
  let second = f.ax().filter(n => n.role == 22U)
  assert_eq(second.map(n => n.label), ["Saved"])
  assert_true(first.packed != second[0].packed)
  assert_false(f.scene().find_unique_by_key(20UL).is_present())
  assert_true(f.scene().find_unique_by_key(21UL).is_present())
  assert_true(f.is_focused(repeat_button))
  key.set(0UL)
  assert_false(f.ax().any(n => n.role == 22U))
}

///|
test "D1b3 5.1B4 modal handoff commits composition once and rejects late input" {
  let f = layered_fx()
  let buf = @signal.TextBuffer::new(f.scope)
  let field = f.ui.text_input(f.scope, f.root, 10UL, buf, label="Name")
  let open = f.scope.signal(false)
  f.ui.tooltip(f.scope, 20UL, field, () => "Help", when=() => !open.get())
  assert_true(
    f.ui.dialog(
      f.scope,
      21UL,
      () => open.get(),
      "Dialog",
      (s, panel) => {
        f.ui.button(s, panel, 22UL, () => "Cancel", () => open.set(false))
        |> ignore
      },
      _ => open.set(false),
    ),
  )
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(field))
  let session = f.driver.ime_session()
  assert_true(f.driver.push_ime_marked("中", session~))
  assert_true(buf.is_composing())
  f.step_key(@engine.vk_escape)
  assert_true(f.ax().any(n => n.role == 21U))
  open.set(true)
  assert_false(f.driver.push_ime_commit("late", session~))
  f.frame()
  assert_true(f.driver.ime_session() > session)
  assert_false(buf.is_composing())
  assert_eq(buf.text(), "中")
  assert_true(f.on(22UL))
  f.step_key(@engine.vk_escape)
  assert_true(f.is_focused(field))
  assert_eq(buf.text(), "中")
}

///|
fn overlay_luminance(color : @nb.Color) -> Double {
  let linear = (channel : Int32) => {
    let v = channel.to_double() / 255.0
    if v <= 0.04045 {
      v / 12.92
    } else {
      @math.pow((v + 0.055) / 1.055, 2.4)
    }
  }
  0.2126 * linear(color.r()) +
  0.7152 * linear(color.g()) +
  0.0722 * linear(color.b())
}

///|
/// Use the actual text and its containing surface, including content hidden from AX.
fn Fx::check_contrast(self : Fx, key : UInt64, label : String) -> Unit raise {
  let scene = self.scene()
  let layer = scene.find_unique_by_key(key)
  assert_true(layer.is_present())
  let colors = []
  fn visit(parent : @engine.StableId) -> Unit {
    for id in scene.children_ids(parent) {
      match scene.text_of(id) {
        Some((text, style)) if text == label =>
          colors.push((style.color, scene.resolved_paint(parent).unwrap().bg))
        _ => visit(id)
      }
    }
  }
  visit(layer)
  assert_eq(colors.length(), 1)
  let (fg, bg) = colors[0]
  assert_eq((fg.a(), bg.a()), (255, 255))
  let a = overlay_luminance(fg)
  let b = overlay_luminance(bg)
  let ratio = (a.max(b) + 0.05) / (a.min(b) + 0.05)
  assert_true(ratio >= 4.5, msg="\{label} contrast = \{ratio}:1")
}

///|
test "D1b3 5.1B4 overlay keys stay unique and text meets 4.5:1 contrast in both themes" {
  let t = dialog_test()
  let f = t.f
  let anchor = f.ui.button(f.scope, f.root, 30UL, () => "Help", () => ())
  f.ui.tooltip(f.scope, 31UL, anchor, () => "Open help")
  f.ui.toast(f.scope, () => 32UL, () => "Saved")
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(anchor))
  for p in [@widgets.Palette::dark(), @widgets.Palette::light()] {
    f.ui.set_palette(p)
    f.frame()
    f.check_contrast(31UL, "Open help")
    f.check_contrast(32UL, "Saved")
    f.click_key(10UL)
    f.frame()
    f.check_contrast(20UL, "Discard changes?")
    f.step_key(@engine.vk_escape)
    f.step_key(@engine.vk_tab)
    assert_true(f.is_focused(anchor))
  }
}
