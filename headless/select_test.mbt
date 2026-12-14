///|
#derive(Eq, Debug)
priv enum SelectTestMsg {
  Action(@headless.SelectAction)
  AncestorEscape
  UnderlayClick
}

///|
priv struct SelectTestState {
  open : Bool
  messages : Array[SelectTestMsg]
}

///|
priv struct SelectHarness {
  rt : @element.Runtime[SelectTestState, SelectTestMsg]
  shaper : @engine.DeterministicMetricsShaper
  icons : @engine.DeterministicIconPort
  host : @element.RecordingHostOutbound
  clip : @element.MemoryClipboard
  mut now_us : UInt64
}

///|
let select_test_trigger : UInt64 = @element.hash_key_str("select-test-trigger")

///|
let select_test_after : UInt64 = @element.hash_key_str("select-test-after")

///|
fn SelectHarness::new(
  spacious : Bool,
  open~ : Bool = false,
  disabled~ : Bool = false,
  top~ : Int32 = 0,
  active~ : Int32 = 2,
) -> SelectHarness raise {
  let options = [
    @headless.SelectItem::new(11UL, "First"),
    @headless.SelectItem::new(22UL, "Unavailable", disabled=true),
    @headless.SelectItem::new(33UL, "Third"),
    @headless.SelectItem::new(44UL, "Fourth"),
  ]
  let width : Float = if spacious { 152.0 } else { 112.0 }
  let height : Float = if spacious { 30.0 } else { 22.0 }
  let app : @element.App[SelectTestState, SelectTestMsg] = {
    update: (state, msg) => {
      let open = match msg {
        Action(Open) => true
        Action(Close) | Action(Dismiss(_)) => false
        _ => state.open
      }
      { open, messages: state.messages + [msg], }
    },
    view: state => {
      let (trigger, overlay) = @headless.select_view(
        "Choose option",
        select_test_trigger,
        options,
        11UL,
        state.open,
        active,
        top,
        action => Action(action),
        (value, open, disabled) => {
          let status = if disabled {
            "Locked"
          } else if open {
            "Expanded"
          } else {
            "Collapsed"
          }
          let surface = @element.div().w_pt(width).h_pt(height + 10.0)
          let surface = if spacious { surface.col() } else { surface.row() }
          surface.children([
            @element.text(value).ax_hidden(),
            @element.text(status).ax_hidden(),
          ])
        },
        (item, selected, active) => {
          let marker = if active { ">" } else if selected { "*" } else { "" }
          @element.div()
          .row()
          .h_pt(height)
          .child(@element.text(marker + item.label).ax_hidden())
        },
        (previous, enabled) => {
          let glyph = if !enabled { "-" } else if previous { "^" } else { "v" }
          @element.div()
          .row()
          .h_pt(20.0)
          .child(@element.text(glyph).ax_hidden())
        },
        () => {
          @element.div().w_pt(width).padding(if spacious { 8.0 } else { 4.0 })
        },
        disabled~,
        visible_rows=3,
      )
      let root = @element.div()
        .col()
        .keymap([(@engine.chord_key(0U, @engine.vk_escape), 1U)], _ => {
          AncestorEscape
        })
        .children([
          trigger,
          @element.div()
          .key(select_test_after)
          .h_pt(20.0)
          .w_pt(304.0)
          .focusable()
          .on_click(UnderlayClick),
        ])
      @element.layer_stack(
        root,
        if overlay is Some(entry) {
          [entry]
        } else {
          []
        },
      )
    },
    on_host: _ => None,
  }
  let rt = @element.Runtime::new(
    app,
    { open, messages: [], },
    320.0,
    240.0,
    1.0,
  )
  rt.set_host_caps(@engine.host_cap_all)
  rt.set_ax_capture(true)
  let h = {
    rt,
    shaper: @engine.DeterministicMetricsShaper::new(),
    icons: @engine.DeterministicIconPort::new(),
    host: @element.RecordingHostOutbound::new(),
    clip: @element.MemoryClipboard::new(),
    now_us: 1000UL,
  }
  h.frame([])
  h
}

///|
fn SelectHarness::frame(
  self : SelectHarness,
  events : Array[@engine.HostEvent],
) -> Unit raise {
  let result = self.rt.frame_with_host_ext(
    events,
    self.now_us,
    self.shaper,
    self.icons,
    self.host,
    self.clip,
    (_, _) => Accepted,
  )
  assert_true(result is None || result is Some(Accepted))
  self.now_us += 1000UL
}

///|
fn SelectHarness::key(self : SelectHarness, code : UInt32) -> Unit raise {
  self.frame([
    Key(1U, self.now_us, code, 0U, Down, false, false, 0U, 0UL, "", []),
  ])
}

///|
fn SelectHarness::click(
  self : SelectHarness,
  x : Float,
  y : Float,
) -> Unit raise {
  self.frame([
    Pointer(1U, self.now_us, 1U, Down, Primary, 0U, x, y),
    Pointer(1U, self.now_us, 1U, Up, Primary, 0U, x, y),
  ])
}

///|
fn SelectHarness::nodes(self : SelectHarness) -> Array[@element.AxSnapshotNode] {
  self.rt.capture_ax_snapshot().unwrap().nodes
}

///|
fn SelectHarness::node(
  self : SelectHarness,
  label : String,
) -> @element.AxSnapshotNode raise {
  let matches = self
    .nodes()
    .filter(node => node.label == label && !(node.role is ListBox))
  assert_eq(matches.length(), 1)
  matches[0]
}

///|
fn SelectHarness::click_node(
  self : SelectHarness,
  label : String,
) -> Unit raise {
  let rect = self.node(label).rect
  assert_true(rect.w > 0.0 && rect.h > 0.0)
  self.click(rect.x + rect.w / 2.0, rect.y + rect.h / 2.0)
}

///|
fn SelectHarness::assert_focus(
  self : SelectHarness,
  key : UInt64,
) -> Unit raise {
  let scene = self.rt.scene()
  let id = scene.find_unique_by_key(key)
  assert_true(id.is_present())
  assert_eq(scene.focused_id(), id)
}

///|
test "headless select trigger dispatches keyboard, pointer and accessibility actions across skins" {
  for spacious in [false, true] {
    let h = SelectHarness::new(spacious)
    let combo = h.node("Choose option")
    assert_true(combo.role is ComboBox(false))
    assert_eq(combo.value, "First")
    assert_true(combo.enabled && combo.pressable)
    assert_eq(combo.rect.w, if spacious { 152.0 } else { 112.0 })
    h.key(@engine.vk_tab)
    h.assert_focus(select_test_trigger)
    assert_eq(h.rt.state().messages, [])
    h.key(@engine.vk_down)
    h.key(@engine.vk_return)
    h.key(@engine.vk_escape)
    let expected = [Action(Step(1)), Action(Confirm), AncestorEscape]
    assert_eq(h.rt.state().messages, expected)

    h.click_node("Choose option")
    expected.push(Action(Open))
    assert_eq(h.rt.state().messages, expected)
    assert_true(h.node("Choose option").role is ComboBox(true))
    h.assert_focus(select_test_trigger)
    for
      (key, action) in [
        (@engine.vk_return, @headless.SelectAction::Confirm),
        (@engine.vk_keypad_enter, Confirm),
        (@engine.vk_space, Confirm),
        (@engine.vk_up, Step(-1)),
        (@engine.vk_down, Step(1)),
        (@engine.vk_home, Edge(false)),
        (@engine.vk_end, Edge(true)),
        (@engine.vk_escape, Close),
      ] {
      h.key(key)
      expected.push(Action(action))
      assert_eq(h.rt.state().messages, expected)
      h.assert_focus(select_test_trigger)
    }
    assert_true(h.node("Choose option").role is ComboBox(false))
    assert_false(h.nodes().any(node => node.role is ListBox))

    assert_true(h.rt.apply_ax_action(Expand(h.node("Choose option").packed_id)))
    h.frame([])
    expected.push(Action(Open))
    assert_eq(h.rt.state().messages, expected)
    assert_true(h.node("Choose option").role is ComboBox(true))
    h.key(@engine.vk_tab)
    expected.push(Action(Close))
    assert_eq(h.rt.state().messages, expected)
    assert_true(h.node("Choose option").role is ComboBox(false))
    h.assert_focus(select_test_after)
  }
}

///|
test "headless select list owns option semantics, paging and outside dismissal across skins" {
  for spacious in [false, true] {
    let h = SelectHarness::new(spacious)
    h.click_node("Choose option")
    let nodes = h.nodes()
    let combo = nodes.search_by(node => node.role is ComboBox(true)).unwrap()
    let list = nodes.search_by(node => node.role is ListBox).unwrap()
    assert_eq(nodes[list].label, "Choose option")
    assert_eq(nodes[list].row_index, combo)
    let rows = nodes.filter(node => node.parent_idx == list)
    assert_eq(rows.map(row => row.label), ["First", "Unavailable", "Third"])
    assert_eq(rows.map(row => row.role), [
      @element.AxRole::ListOption(true, false),
      ListOption(false, false),
      ListOption(false, true),
    ])
    assert_eq(rows.map(row => (row.enabled, row.pressable)), [
      (true, true),
      (false, false),
      (true, true),
    ])

    let expected = [Action(Open)]
    let first = rows[0].rect
    h.click(first.x - 2.0, first.y + first.h / 2.0)
    expected.push(Action(Open))
    assert_eq(h.rt.state().messages, expected)
    assert_false(h.rt.apply_ax_action(Press(rows[1].packed_id)))
    h.click_node("Unavailable")
    assert_eq(h.rt.state().messages, expected)

    h.click_node("Third")
    assert_true(h.rt.apply_ax_action(Press(h.node("First").packed_id)))
    h.frame([])
    h.assert_focus(select_test_trigger)
    expected.push(Action(Pick(33UL)))
    expected.push(Action(Pick(11UL)))
    assert_eq(h.rt.state().messages, expected)
    let previous = h.node("Previous options")
    assert_false(previous.enabled || previous.pressable)
    h.click_node("Previous options")
    assert_true(h.node("Next options").pressable)
    h.click_node("Next options")
    expected.push(Action(Page(1)))
    assert_eq(h.rt.state().messages, expected)
    let after = h.rt.scene()
    let rect = after
      .abs_rect(after.find_unique_by_key(select_test_after))
      .unwrap()
    h.click(rect.x + rect.w - 10.0, rect.y + rect.h / 2.0)
    expected.push(Action(Dismiss(OutsideClick)))
    assert_eq(h.rt.state().messages, expected)
    assert_true(h.node("Choose option").role is ComboBox(false))

    let tail = SelectHarness::new(spacious, open=true, top=99, active=3)
    let rows = tail.nodes().filter(node => node.role is ListOption(_, _))
    assert_eq(rows.map(row => row.label), ["Unavailable", "Third", "Fourth"])
    assert_true(rows[2].role is ListOption(false, true))
    let next = tail.node("Next options")
    assert_false(next.enabled || next.pressable)
    tail.click_node("Next options")
    assert_eq(tail.rt.state().messages, [])
    assert_true(tail.node("Previous options").pressable)
    tail.click_node("Previous options")
    assert_eq(tail.rt.state().messages, [Action(Page(-1))])
  }
}

///|
test "headless disabled select suppresses its overlay, focus and activation" {
  for spacious in [false, true] {
    let h = SelectHarness::new(spacious, open=true, disabled=true)
    let combo = h.node("Choose option")
    assert_true(combo.role is ComboBox(false))
    assert_eq(combo.value, "First")
    assert_false(combo.enabled || combo.pressable)
    assert_false(h.nodes().any(node => node.role is ListBox))
    assert_false(h.rt.apply_ax_action(Focus(combo.packed_id)))
    assert_false(h.rt.apply_ax_action(Press(combo.packed_id)))
    h.click_node("Choose option")
    h.key(@engine.vk_return)
    h.key(@engine.vk_tab)
    h.assert_focus(select_test_after)
    assert_eq(h.rt.state().messages, [])
  }
}

///|
test "select window resets on resize and clamps stale offsets before revealing a row" {
  for n in 1..<10 {
    for rows in 1..<12 {
      for active in 0..<n {
        let last = (n - rows).max(0)
        assert_eq(
          @headless.select_window_top(active, active, n, rows),
          active.min(last),
        )
        for top in [-1, 0, 3, 2147483647] {
          let start = @headless.select_window_top(top, active, n, rows)
          assert_true(0 <= start && start <= last)
          assert_true(start <= active && active - start < rows)
        }
      }
    }
  }
  assert_eq(@headless.select_window_top(4, -1, 3, 8), 0)
  assert_eq(@headless.select_window_top(1, 2, 5, 2), 1)
  assert_eq(@headless.select_window_top(0, 4, 5, 2), 3)
}
