///|
test "stock and custom popover surfaces block background button clicks" {
  for stock in [true, false] {
    let app : @element.App[Array[String], String] = {
      update: (messages, msg) => messages + [msg],
      view: _ => {
        let main = @element.div()
          .col()
          .children([
            @element.div()
            .key(501UL)
            .w_pt(130.0)
            .h_pt(30.0)
            .focusable()
            .on_click("open"),
            @element.div()
            .key(502UL)
            .w_pt(180.0)
            .h_pt(90.0)
            .focusable()
            .on_click("underlay"),
          ])
        let body = @element.div()
          .h_pt(30.0)
          .w_pt(80.0)
          .on_click("inside")
          .focusable()
        let popup = if stock {
          @base.popover(
            "Settings",
            body,
            _ => "dismiss",
            @base.Theme::resolve(Light),
            503UL,
            501UL,
          )
        } else {
          @headless.popover(
            "Settings",
            @element.div().w_pt(240.0).padding(24.0).child(body),
            _ => "dismiss",
            503UL,
            501UL,
          )
        }
        @element.layer_stack(main, [popup])
      },
      on_host: _ => None,
    }
    let rt = @element.Runtime::new(app, [], 900.0, 600.0, 1.0)
    rt.set_host_caps(@engine.host_cap_all)
    rt.set_ax_capture(true)
    let s = @engine.DeterministicMetricsShaper::new()
    let icons = @engine.DeterministicIconPort::new()
    let host = @element.RecordingHostOutbound::new()
    let clip = @element.MemoryClipboard::new()
    let mut time = 0UL
    let frame = fn(events : Array[@engine.HostEvent]) raise {
      time += 1000000UL
      ignore(
        rt.frame_with_host_ext(events, time, s, icons, host, clip, (_, _) => {
          Accepted
        }),
      )
    }
    frame([])
    let rect = fn(id) {
      rt.scene().abs_rect(rt.scene().find_unique_by_key(id)).unwrap()
    }
    let r = rect(503UL)
    let b = rect(502UL)
    let x = r.x + 40.0
    let y = r.y + 16.0
    frame([
      Pointer(1U, time, 1U, Down, Primary, 0U, x, y),
      Pointer(1U, time, 1U, Up, Primary, 0U, x, y),
    ])
    assert_true(x >= b.x && x < b.x + b.w && y >= b.y && y < b.y + b.h)
    assert_true(rt.state().is_empty())
  }
}

///|
test "paging preserves editing and navigation across a disabled page" {
  let opts = [
    @base.SelectOption::new(1UL, "A"),
    @base.SelectOption::new(2UL, "B"),
    @base.SelectOption::new(3UL, "C", disabled=true),
    @base.SelectOption::new(4UL, "D", disabled=true),
    @base.SelectOption::new(5UL, "E"),
  ]
  let app : @element.App[@base.ComboBoxModel, @base.ComboBoxEvent] = {
    update: (m, e) => @base.combo_box_update(m, e, opts, 1UL, visible_rows=2).0,
    view: m => {
      let (trigger, popup) = @base.combo_box_view(
        m,
        e => e,
        "Trigger",
        opts,
        1UL,
        @base.Theme::resolve(Light),
        101UL,
        visible_rows=2,
      )
      @element.layer_stack(
        @element.div().col().child(trigger),
        match popup {
          Some(p) => [p]
          _ => []
        },
      )
    },
    on_host: _ => None,
  }
  let rt = @element.Runtime::new(
    app,
    @base.ComboBoxModel::closed(),
    900.0,
    600.0,
    1.0,
  )
  rt.set_host_caps(@engine.host_cap_all)
  rt.set_ax_capture(true)
  let s = @engine.DeterministicMetricsShaper::new()
  let icons = @engine.DeterministicIconPort::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let mut time = 0UL
  let frame = fn(events : Array[@engine.HostEvent]) raise {
    time += 1000000UL
    ignore(
      rt.frame_with_host_ext(events, time, s, icons, host, clip, (_, _) => {
        Accepted
      }),
    )
  }
  let node = fn(label) {
    rt.capture_ax_snapshot().unwrap().nodes.filter(n => n.label == label)[0]
  }
  let click = fn(name) raise {
    let r = node(name).rect
    let x = r.x + r.w / 2.0
    let y = r.y + r.h / 2.0
    frame([
      Pointer(1U, time, 1U, Down, Primary, 0U, x, y),
      Pointer(1U, time, 1U, Up, Primary, 0U, x, y),
    ])
  }

  frame([])
  click("Trigger")
  click("Next options")
  assert_true(node("Filter options").focused)
  assert_eq(rt.state().top, 2)
  assert_true(rt.state().active_key is None)
  frame([
    Key(1U, time, @engine.vk_down, 0U, Down, false, false, 0U, 0UL, "", [
      Selector(@engine.sel_move_down),
    ]),
  ])
  assert_eq(rt.state().active_key, Some(5UL))
  click("Previous options")
  assert_true(node("Filter options").focused)
  frame([
    Key(1U, time, 0U, 0U, Down, false, false, 0U, 0UL, "a", [
      InsertText(-1, 0, "a"),
    ]),
  ])
  assert_eq(rt.state().query.committed_text(), "a")
}
