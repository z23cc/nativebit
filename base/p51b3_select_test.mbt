///|
fn p51b3_options(count : Int32) -> Array[@base.SelectOption] {
  Array::makei(count, i => {
    @base.SelectOption::new(
      i.to_uint64() + 1UL,
      "Option \{i + 1}",
      disabled=i == 2,
    )
  })
}

///|
test "5.1B3 select_update opens on the selection or the first enabled option" {
  let options = [
    @base.SelectOption::new(1UL, "Disabled first", disabled=true),
    @base.SelectOption::new(2UL, "First enabled"),
    @base.SelectOption::new(3UL, "Selected"),
  ]
  let closed = @base.SelectModel::closed()
  for event in [@base.SelectEvent::Open, Confirm, Step(1)] {
    assert_eq(
      @base.select_update(closed, event, options, 3UL),
      ({ open: true, active: 2, top: 0, }, Idle),
    )
  }
  for selected in [0UL, 1UL, 99UL] {
    assert_eq(
      @base.select_update(closed, Open, options, selected),
      ({ open: true, active: 1, top: 0, }, Idle),
    )
  }
  assert_eq(
    @base.select_update(closed, Edge(true), options, 2UL),
    ({ open: true, active: 2, top: 0, }, Idle),
  )
  assert_eq(
    @base.select_update(closed, Edge(false), options, 3UL),
    ({ open: true, active: 1, top: 0, }, Idle),
  )
}

///|
test "Select opens the same option at the requested page size" {
  let options = p51b3_options(6)
  for (rows, top) in [(1, 5), (2, 4), (4, 2), (6, 0), (8, 0)] {
    for event in [@base.SelectEvent::Open, Confirm, Step(1), Edge(true)] {
      let (model, _) = @base.select_update(
        @base.SelectModel::closed(),
        event,
        options,
        6UL,
        visible_rows=rows,
      )
      assert_eq(model, { open: true, active: 5, top, })
    }
  }
}

///|
test "5.1B3 select_update skips disabled options and keeps stepped options in view" {
  let options = p51b3_options(30)
  let (opened, _) = @base.select_update(
    @base.SelectModel::closed(),
    Open,
    options,
    2UL,
  )
  let mut model = opened
  for
    (event, active, top) in [
      (@base.SelectEvent::Step(1), 3, 1),
      (Step(-1), 1, 1),
      (Step(8), 9, 2),
      (Step(8), 17, 10),
      (Step(-8), 9, 9),
      (Edge(true), 29, 22),
      (Step(1), 29, 22),
      (Edge(false), 0, 0),
      (Step(-1), 0, 0),
    ] {
    let (next, outcome) = @base.select_update(
      model,
      event,
      options,
      2UL,
      visible_rows=8,
    )
    assert_eq(
      (next.open, next.active, next.top, outcome),
      (true, active, top, Idle),
    )
    model = next
  }
}

///|
test "5.1B3 select_update commits enabled choices and closes idempotently" {
  let options = p51b3_options(12)
  let closed = @base.SelectModel::closed()
  let (open_model, _) = @base.select_update(closed, Open, options, 6UL)
  for event in [@base.SelectEvent::Open, Pick(3UL), Pick(999UL)] {
    assert_eq(
      @base.select_update(open_model, event, options, 6UL),
      (open_model, Idle),
    )
  }
  assert_eq(
    @base.select_update(open_model, Confirm, options, 6UL),
    (closed, Picked(6UL)),
  )
  assert_eq(
    @base.select_update(open_model, Pick(10UL), options, 6UL),
    (closed, Picked(10UL)),
  )
  for event in [@base.SelectEvent::Close, Dismiss(OutsideClick)] {
    assert_eq(
      @base.select_update(open_model, event, options, 6UL),
      (closed, Closed),
    )
    assert_eq(@base.select_update(closed, event, options, 6UL), (closed, Idle))
  }
}

///|
test "5.1B3 select_update handles stale active after options change" {
  let options = p51b3_options(30)
  let closed = @base.SelectModel::closed()
  let (tail, _) = @base.select_update(closed, Edge(true), options, 0UL)
  let (third, _) = @base.select_update(
    closed,
    Open,
    [
      @base.SelectOption::new(1UL, "One"),
      @base.SelectOption::new(2UL, "Two"),
      @base.SelectOption::new(3UL, "Three"),
    ],
    3UL,
  )
  let shortened = p51b3_options(5)
  for stale in [tail, third] {
    assert_eq(
      @base.select_update(stale, Step(1), shortened, 0UL),
      ({ open: true, active: 0, top: 0, }, Idle),
    )
    assert_eq(
      @base.select_update(stale, Step(-1), shortened, 0UL),
      ({ open: true, active: 4, top: 0, }, Idle),
    )
    assert_eq(
      @base.select_update(stale, Confirm, shortened, 0UL),
      (stale, Idle),
    )
  }
  assert_eq(
    @base.select_update(tail, Step(1), [], 0UL),
    ({ open: true, active: -1, top: 0, }, Idle),
  )
}

///|
test "5.1B3 select_update Page honors page boundaries and preserves visible active" {
  let options = p51b3_options(30)
  let closed = @base.SelectModel::closed()
  let overlap : @base.SelectModel = { open: true, active: 23, top: 16, }
  assert_eq(@base.select_update(closed, Page(1), options, 0UL), (closed, Idle))
  assert_eq(
    @base.select_update(overlap, Page(0), options, 0UL),
    (overlap, Idle),
  )
  assert_eq(
    @base.select_update(overlap, Page(1), options, 0UL),
    ({ open: true, active: 23, top: 22, }, Idle),
  )
  let blocked_edges = options.mapi((i, option) => {
    ..option,
    disabled: option.disabled || i == 8 || i == 15,
  })
  assert_eq(
    @base.select_update(
      { open: true, active: 0, top: 0, },
      Page(1),
      blocked_edges,
      0UL,
    ),
    ({ open: true, active: 9, top: 8, }, Idle),
  )
  assert_eq(
    @base.select_update(overlap, Page(-1), blocked_edges, 0UL),
    ({ open: true, active: 14, top: 8, }, Idle),
  )
  assert_eq(
    @base.select_update(overlap, Page(-3), options, 0UL),
    ({ open: true, active: 7, top: 0, }, Idle),
  )
}

///|
test "5.1B3 select_update Step resumes from an inactive page in the requested direction" {
  let options = p51b3_options(24).mapi((i, option) => {
    ..option,
    disabled: option.disabled || (i >= 8 && i < 16),
  })
  let (opened, _) = @base.select_update(
    @base.SelectModel::closed(),
    Open,
    options,
    0UL,
  )
  let (paged, _) = @base.select_update(opened, Page(1), options, 0UL)
  assert_eq(paged, { open: true, active: -1, top: 8, })
  assert_eq(
    @base.select_update(paged, Step(1), options, 0UL),
    ({ open: true, active: 16, top: 9, }, Idle),
  )
  assert_eq(
    @base.select_update(paged, Step(-1), options, 0UL),
    ({ open: true, active: 7, top: 7, }, Idle),
  )

  let disabled_tail = options.mapi((i, option) => {
    ..option,
    disabled: option.disabled || i >= 8,
  })
  let disabled_head = options.mapi((i, option) => {
    ..option,
    disabled: option.disabled || i < 8,
  })
  assert_eq(
    @base.select_update(paged, Step(1), disabled_tail, 0UL),
    ({ open: true, active: 7, top: 7, }, Idle),
  )
  assert_eq(
    @base.select_update(paged, Step(-1), disabled_head, 0UL),
    ({ open: true, active: 16, top: 9, }, Idle),
  )
}

///|
let p51b3_select_trigger : UInt64 = @element.hash_key_str(
  "p51b3-select-trigger",
)

///|
let p51b3_select_before : UInt64 = @element.hash_key_str("p51b3-select-before")

///|
let p51b3_select_after : UInt64 = @element.hash_key_str("p51b3-select-after")

///|
#derive(Eq, Debug)
priv enum P51B3SelectMsg {
  Select(@base.SelectEvent)
  AncestorEscape
  UnderlayClick
}

///|
priv struct P51B3SelectState {
  model : @base.SelectModel
  messages : Array[P51B3SelectMsg]
}

///|
fn p51b3_select_tree(
  model : @base.SelectModel,
  options : Array[@base.SelectOption],
  theme : @base.Theme,
  selected~ : UInt64 = 0UL,
  disabled~ : Bool = false,
) -> @element.Element[P51B3SelectMsg] {
  let (trigger, overlay) = @base.select_view(
    model,
    event => Select(event),
    "Choose",
    options,
    selected,
    theme,
    p51b3_select_trigger,
    disabled~,
  )
  let root = @element.div()
    .col()
    .w_pt(320.0)
    .h_pt(380.0)
    .keymap([(@engine.chord_key(0U, @engine.vk_escape), 1U)], _ => {
      AncestorEscape
    })
    .children([
      @element.div().key(p51b3_select_before).h_pt(14.0).focusable(),
      trigger,
      @element.div()
      .key(p51b3_select_after)
      .flex_grow(1.0)
      .focusable()
      .on_click(UnderlayClick),
    ])
  @element.layer_stack(root, if overlay is Some(entry) { [entry] } else { [] })
}

///|
fn p51b3_select_run(
  theme : @base.Theme,
  options : Array[@base.SelectOption],
  selected~ : UInt64 = 0UL,
  model~ : @base.SelectModel = @base.SelectModel::closed(),
  disabled~ : Bool = false,
  apply~ : Bool = true,
  keep_picks~ : Bool = false,
) -> ControlsHarness[P51B3SelectState, P51B3SelectMsg] raise {
  let app : @element.App[P51B3SelectState, P51B3SelectMsg] = {
    update: fn(state, msg) {
      let model = match msg {
        Select(Pick(_)) if keep_picks => state.model
        Select(event) if apply =>
          @base.select_update(state.model, event, options, selected).0
        _ => state.model
      }
      { model, messages: state.messages + [msg], }
    },
    view: fn(state) {
      p51b3_select_tree(state.model, options, theme, selected~, disabled~)
    },
    on_host: fn(_) { None },
  }
  let h = ControlsHarness::new(app, { model, messages: [], })
  assert_true(h.rt.set_viewport(320.0, 380.0, 1.0))
  h.frame([])
  h
}

///|
fn[S, M] p51b3_click_rect(
  h : ControlsHarness[S, M],
  r : @nb.Rect,
) -> Unit raise {
  let x = r.x + r.w / 2.0
  let y = r.y + r.h / 2.0
  h.frame([
    Pointer(1U, h.time, 1U, Down, Primary, 0U, x, y),
    Pointer(1U, h.time, 1U, Up, Primary, 0U, x, y),
  ])
}

///|
fn[S, M] p51b3_option_rows(
  h : ControlsHarness[S, M],
  options : Array[@base.SelectOption],
) -> Array[(String, @nb.Rect)] {
  let scene = h.rt.scene()
  let nodes = scene.collect_ax_scene_nodes()
  nodes.filter_map(n => {
    if scene.layer_index_of(n.id) > 0 &&
      options.any(option => option.label == n.text) {
      let row = nodes[n.parent_idx]
      Some((n.text, row.presented_rect))
    } else {
      None
    }
  })
}

///|
test "5.1B3 Select toggles on trigger clicks and keeps trigger focus when opened" {
  for theme in [@base.Theme::dark(), @base.Theme::light()] {
    let h = p51b3_select_run(theme, p51b3_options(5), selected=2UL)
    h.click(p51b3_select_trigger)
    assert_eq(h.rt.state().messages, [Select(Open)])
    assert_true(h.rt.state().model.open)
    assert_eq(h.rt.scene().focused_id(), h.id(p51b3_select_trigger))
    h.click(p51b3_select_trigger)
    assert_eq(h.rt.state().messages, [Select(Open), Select(Close)])
    assert_false(h.rt.state().model.open)
  }
}

///|
test "5.1B3 Select command chords emit once and closed Escape bubbles" {
  let options = p51b3_options(5)
  for open in [false, true] {
    let model : @base.SelectModel = {
      open,
      active: if open {
        0
      } else {
        -1
      },
      top: 0,
    }
    let h = p51b3_select_run(@base.Theme::light(), options, model~, apply=false)
    h.frame([p51_key(@engine.vk_tab), p51_key(@engine.vk_tab)])
    assert_eq(h.rt.scene().focused_id(), h.id(p51b3_select_trigger))
    assert_eq(h.rt.state().messages, [])
    for
      (key, event) in [
        (@engine.vk_return, @base.SelectEvent::Confirm),
        (@engine.vk_keypad_enter, Confirm),
        (@engine.vk_up, Step(-1)),
        (@engine.vk_down, Step(1)),
        (@engine.vk_home, Edge(false)),
        (@engine.vk_end, Edge(true)),
      ] {
      let before = h.rt.state().messages
      h.frame([p51_key(key)])
      assert_eq(h.rt.state().messages, before + [Select(event)])
      assert_eq(h.rt.scene().focused_id(), h.id(p51b3_select_trigger))
    }
    let before = h.rt.state().messages
    h.frame([p51_key(@engine.vk_escape)])
    assert_eq(
      h.rt.state().messages,
      before + [if open { Select(Close) } else { AncestorEscape }],
    )
    assert_eq(h.rt.scene().focused_id(), h.id(p51b3_select_trigger))
  }
}

///|
fn p51b3_check_select_tab(
  modifiers : UInt32,
  destination : UInt64,
) -> Unit raise {
  for open in [false, true] {
    let h = p51b3_select_run(@base.Theme::light(), p51b3_options(5))
    if open {
      h.click(p51b3_select_trigger)
    } else {
      h.frame([p51_key(@engine.vk_tab), p51_key(@engine.vk_tab)])
    }
    assert_eq(h.rt.scene().focused_id(), h.id(p51b3_select_trigger))
    assert_eq(h.rt.state().model.open, open)
    let before = h.rt.state().messages
    h.frame([p51_key(@engine.vk_tab, modifiers~)])
    assert_eq(
      h.rt.state().messages,
      if open {
        before + [Select(Close)]
      } else {
        before
      },
    )
    assert_false(h.rt.state().model.open)
    assert_eq(h.rt.scene().focused_id(), h.id(destination))
  }
}

///|
test "5.1B3 Select Tab advances focus and emits Close only when expanded" {
  p51b3_check_select_tab(0U, p51b3_select_after)
}

///|
test "5.1B3 Select Shift-Tab reverses focus and emits Close only when expanded" {
  p51b3_check_select_tab(@engine.mod_shift, p51b3_select_before)
}

///|
test "5.1B3 Select Ctrl-Tab advances focus and emits Close only when expanded" {
  p51b3_check_select_tab(@engine.mod_ctrl, p51b3_select_after)
}

///|
test "5.1B3 expanded Select Space emits Confirm once" {
  let h = p51b3_select_run(@base.Theme::dark(), p51b3_options(5))
  h.click(p51b3_select_trigger)
  h.frame([p51_key(@engine.vk_space)])
  assert_eq(h.rt.state().messages, [Select(Open), Select(Confirm)])
}

///|
test "5.1B3 Select picks an option and leaves focus on the trigger" {
  let options = p51b3_options(5)
  let h = p51b3_select_run(@base.Theme::dark(), options)
  h.click(p51b3_select_trigger)
  let rows = p51b3_option_rows(h, options)
  assert_eq(rows[1].0, options[1].label)
  p51b3_click_rect(h, rows[1].1)
  assert_eq(h.rt.state().messages, [Select(Open), Select(Pick(options[1].key))])
  assert_false(h.rt.state().model.open)
  assert_eq(h.rt.scene().focused_id(), h.id(p51b3_select_trigger))
}

///|
test "5.1B3 long Select reaches every enabled row through runtime key dispatch" {
  let options = p51b3_options(30)
  let h = p51b3_select_run(@base.Theme::light(), options, selected=5UL)
  h.click(p51b3_select_trigger)
  h.frame([p51_key(@engine.vk_home)])
  assert_eq(h.rt.state().model.active, 0)
  for i = 1; i < options.length(); i = i + 1 {
    if !options[i].disabled {
      let before = h.rt.state().messages
      h.frame([p51_key(@engine.vk_down)])
      assert_eq(h.rt.state().messages, before + [Select(Step(1))])
      assert_eq(h.rt.state().model.active, i)
      let rows = p51b3_option_rows(h, options)
      assert_eq(rows.length(), 8)
      assert_true(rows.any(row => row.0 == options[i].label))
    }
  }
  h.frame([p51_key(@engine.vk_home)])
  assert_eq(h.rt.state().model.active, 0)
  h.frame([p51_key(@engine.vk_end)])
  assert_eq((h.rt.state().model.active, h.rt.state().model.top), (29, 22))
}

///|
test "5.1B3 long Select paging and picking reach every enabled row by pointer" {
  let options = p51b3_options(30)
  // The app records picks and leaves the controlled list open to exercise the whole window.
  let h = p51b3_select_run(@base.Theme::dark(), options, keep_picks=true)
  h.click(p51b3_select_trigger)
  let previous = h.ax_node("Previous options")
  assert_false(previous.enabled || previous.pressable)
  p51b3_click_rect(h, previous.rect)
  assert_eq(h.rt.state().messages, [Select(Open)])

  let rows = p51b3_option_rows(h, options)
  let first = rows[0].1
  p51b3_click_rect(h, { ..first, x: first.x - 2.0, w: 1.0, })
  assert_eq(h.rt.state().messages, [Select(Open), Select(Open)])

  let visited : Array[String] = []
  for top in [0, 8, 16, 22] {
    assert_eq(h.rt.state().model.top, top)
    assert_eq(h.rt.state().model.active, top)
    let rows = p51b3_option_rows(h, options)
    assert_eq(
      rows.map(row => row.0),
      options[top:top + 8].to_owned().map(option => option.label),
    )
    for i, row in rows {
      let option = options[top + i]
      if !visited.contains(option.label) {
        let before = h.rt.state().messages
        p51b3_click_rect(h, row.1)
        if option.disabled {
          assert_eq(h.rt.state().messages, before)
        } else {
          assert_eq(h.rt.state().messages, before + [Select(Pick(option.key))])
          visited.push(option.label)
        }
      }
    }
    let next = h.ax_node("Next options")
    let before = h.rt.state().messages
    assert_eq(next.enabled, top < 22)
    assert_eq(next.pressable, top < 22)
    p51b3_click_rect(h, next.rect)
    assert_eq(
      h.rt.state().messages,
      if top < 22 {
        before + [Select(Page(1))]
      } else {
        before
      },
    )
  }
  assert_eq(
    visited,
    options.filter(option => !option.disabled).map(option => option.label),
  )
  let previous = h.ax_node("Previous options")
  assert_true(previous.enabled && previous.pressable)
  let before = h.rt.state().messages
  p51b3_click_rect(h, previous.rect)
  assert_eq(h.rt.state().messages, before + [Select(Page(-1))])
  assert_eq((h.rt.state().model.top, h.rt.state().model.active), (14, 21))
}

///|
test "5.1B3 Select layer stack map forwards keymap and overlay option clicks" {
  let options = p51b3_options(5)
  let model : @base.SelectModel = { open: true, active: 0, top: 0, }
  let h = p51b3_run(fn() {
    p51b3_select_tree(model, options, @base.Theme::light()).map(msg => Some(msg))
  })
  h.frame([p51_key(@engine.vk_tab), p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p51b3_select_trigger))
  h.frame([p51_key(@engine.vk_down)])
  assert_eq(h.rt.state(), [Some(Select(Step(1)))])
  let rows = p51b3_option_rows(h, options)
  p51b3_click_rect(h, rows[1].1)
  assert_eq(h.rt.state(), [
    Some(Select(Step(1))),
    Some(Select(Pick(options[1].key))),
  ])
}

///|
test "5.1B3 disabled Select suppresses an open overlay and cannot receive focus or clicks" {
  let options = p51b3_options(5)
  let model : @base.SelectModel = { open: true, active: 0, top: 0, }
  for theme in [@base.Theme::dark(), @base.Theme::light()] {
    let (_, overlay) = @base.select_view(
      model,
      event => event,
      "Choose",
      options,
      1UL,
      theme,
      p51b3_select_trigger,
      disabled=true,
    )
    assert_true(overlay is None)
    let h = p51b3_select_run(theme, options, model~, disabled=true)
    h.frame([p51_key(@engine.vk_tab), p51_key(@engine.vk_tab)])
    assert_eq(h.rt.scene().focused_id(), h.id(p51b3_select_after))
    h.click(p51b3_select_trigger)
    assert_true(h.rt.scene().focused_id() != h.id(p51b3_select_trigger))
    assert_eq(h.rt.state().messages, [])
  }
}
