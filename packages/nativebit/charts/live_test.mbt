///|
fn live_window() -> (@widgets.Ui, @signal.NodeHandle, @engine.MockPixelPort) {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let root = d
    .mount_root(1UL, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(300)).with_h(Pt(200)),
      direction: Column,
    })
    .unwrap()
  let port = @engine.MockPixelPort::new()
  d.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  (
    @widgets.Ui::new(d, root.scope(), palette=@widgets.Palette::light()),
    root,
    port,
  )
}

///|
fn live_key(d : @signal.SceneDriver, k : UInt32) -> Unit raise {
  d.push_key(@signal.KeyInput::key(k)) |> ignore
  settle(d)
}

///|
test "shrinking data never calls the tooltip with an invalid row" {
  let (ui, root, _) = live_window()
  let d = ui.driver
  let sc = root.scope()
  let data : @signal.Signal[Array[Double]] = sc.signal([1, 2, 3, 4])
  let invalid = []
  let events = []
  let node = @charts.chart(
    ui,
    sc,
    root,
    () => {
      let values = data.get()
      @charts.line_chart(values.length(), i => values.get(i)).describe(selection => {
        let i = selection.row
        let now = data.get()
        if i >= now.length() {
          invalid.push(i)
          ""
        } else {
          now[i].to_string()
        }
      })
    },
    alt="Sales",
    on_hover=i => events.push(i),
  )
  settle(d)
  assert_true(d.focus_id(node.id()))
  settle(d)
  live_key(d, @engine.vk_end)
  data.set([1, 2])
  settle(d)
  assert_eq(invalid, [])
  assert_eq(events, [pick(1, 3), None])
  d.push_pointer(294, 100, Move)
  settle(d)
  data.set([])
  settle(d)
  assert_eq(invalid, [])
  assert_eq(events, [pick(1, 3), None, pick(1, 1), None])
  assert_chart_ax(d, node, "", selectable=false)
}

///|
fn live_frames(keyboard : Bool) -> Unit raise {
  let (ui, root, port) = live_window()
  let d = ui.driver
  let sc = root.scope()
  let tick = sc.signal(0)
  let events = []
  let calls = Ref(0)
  let reads = Ref(0)
  let node = @charts.chart(
    ui,
    sc,
    root,
    () => {
      reads.val += 1
      let t = tick.get()
      @charts.bar_chart(4, i => Some((i + 5 + t % 2).to_double())).describe(selection => {
        calls.val += 1
        "row " + selection.row.to_string() + "/" + t.to_string()
      })
    },
    alt="Sales",
    on_hover=i => events.push(i),
  )
  settle(d)
  d.push_pointer(110, 150, Move)
  settle(d)
  d.push_pointer(111, 150, Move)
  settle(d)
  if keyboard {
    assert_true(d.focus_id(node.id()))
    settle(d)
    live_key(d, @engine.vk_right)
  }
  let row = if keyboard { 2 } else { 1 }
  let expected = if keyboard { [pick(1, 1), pick(1, 2)] } else { [pick(1, 1)] }
  assert_eq(events, expected)
  let before = port.upload_count()
  let start = calls.val
  let initial_reads = reads.val
  for t in 1..<9 {
    tick.set(t)
    let out = d.frame_ext(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=300,
      viewport_h=200,
    )
    assert_true(out is Staged(Accepted))
    let text = "row " + row.to_string() + "/" + t.to_string()
    let shown = d
      .scene()
      .children_ids(node.id())
      .any(id => {
        d.scene().text_of(id) is Some((s, _)) &&
        s == text &&
        d.scene().layout_rect(id) is Some(r) &&
        r.w > 0
      })
    assert_true(shown)
    assert_eq(events, expected)
    assert_eq(reads.val, initial_reads + t)
    assert_eq(calls.val, start + t)
    assert_eq(port.upload_count(), before + t)
  }
}

///|
test "updates every frame keep the pointer tooltip visible without repeated callbacks" {
  live_frames(false)
}

///|
test "updates every frame preserve keyboard selection over a resting pointer" {
  live_frames(true)
}

///|
test "selection-dependent plot color allows consecutive arrow presses" {
  let (ui, root, _) = live_window()
  let d = ui.driver
  let sc = root.scope()
  let selected : @signal.Signal[@charts.Selection?] = sc.signal(None)
  let events = []
  let node = @charts.chart(
    ui,
    sc,
    root,
    () => {
      let s = selected.get()
      @charts.plot(
        4,
        [
          @charts.bar(i => Some(i.to_double() + 1), color=i => {
            @charts.categorical(if s == pick(0, i) { 1 } else { 0 })
          }),
        ],
        x=@charts.band(),
      )
    },
    alt="Sales",
    on_hover=i => {
      events.push(i)
      selected.set(i)
    },
  )
  settle(d)
  assert_true(d.focus_id(node.id()))
  settle(d)
  for _ in 0..<4 {
    live_key(d, @engine.vk_right)
  }
  assert_eq(events, [pick(0, 0), pick(0, 1), pick(0, 2), pick(0, 3)])
}

///|
test "AX steps move the focused chart and noninteractive charts stay Images" {
  let events = []
  let (d, node, _, _) = chart_window(events, Ref(0))
  settle(d)
  assert_true(d.focus_id(node.id()))
  settle(d)
  live_key(d, @engine.vk_home)
  assert_chart_ax(d, node, "Sales #0", focused=true)
  let id = node.id()
  let packed = (id.gen.to_uint64() << 32) | id.idx.to_uint64()
  assert_true(d.push_ax_action_packed(6, packed))
  settle(d)
  assert_chart_ax(d, node, "Sales #1", focused=true)
  assert_true(d.push_ax_action_packed(7, packed))
  settle(d)
  assert_eq(events, [pick(0, 0), pick(0, 1), pick(0, 0)])
  let (ui, root, _) = live_window()
  let image = @charts.chart(
    ui,
    root.scope(),
    root,
    () => @charts.line_chart(3, i => Some(i.to_double())),
    alt="Sales",
    interactive=false,
  )
  settle(ui.driver)
  assert_chart_ax(ui.driver, image, "", selectable=false)
}

///|
test "Home and End use data row order across forecast and actual marks" {
  let (ui, root, _) = live_window()
  let d = ui.driver
  let events = []
  let node = @charts.chart(
    ui,
    root.scope(),
    root,
    () => {
      @charts.plot(10, [
        @charts.area(i => if i >= 5 { Some(i.to_double()) } else { None }),
        @charts.line(i => if i < 6 { Some(i.to_double()) } else { None }),
      ])
    },
    alt="Sales",
    on_hover=i => events.push(i),
  )
  settle(d)
  assert_true(d.focus_id(node.id()))
  settle(d)
  live_key(d, @engine.vk_home)
  live_key(d, @engine.vk_end)
  assert_eq(events, [pick(1, 0), pick(0, 9)])
}

///|
test "a keyboard choice survives theme change and relayout without a pointer" {
  let (ui, root, port) = live_window()
  let d = ui.driver
  let events = []
  let node = @charts.chart(
    ui,
    root.scope(),
    root,
    () => {
      @charts.line_chart(4, i => Some(i.to_double())).describe(s => {
        "row " + s.row.to_string()
      })
    },
    alt="Sales",
    on_hover=s => events.push(s),
  )
  settle(d)
  assert_true(d.focus_id(node.id()))
  settle(d)
  live_key(d, @engine.vk_end)
  let uploads = port.upload_count()
  ui.palette.set(@widgets.Palette::dark())
  settle(d)
  assert_eq(events, [pick(1, 3)])
  assert_eq(port.upload_count(), uploads + 1)
  assert_chart_ax(d, node, "row 3", focused=true)
  assert_true(
    root.write_layout({
      ..@engine.LayoutStyle::default().with_w(Pt(240)).with_h(Pt(200)),
      direction: Column,
    }),
  )
  settle(d)
  assert_eq(d.scene().abs_rect(node.id()).unwrap().w, 240.0F)
  assert_eq(events, [pick(1, 3)])
  assert_chart_ax(d, node, "row 3", focused=true)
  live_key(d, @engine.vk_left)
  assert_eq(events, [pick(1, 3), pick(1, 2)])
}

///|
test "disposing a selected chart clears once and releases scopes, subscriptions and pixels" {
  let (ui, root, port) = live_window()
  let d = ui.driver
  let g = root.scope().graph()
  settle(d)
  let baseline = (g.live_scopes(), g.live_subscriptions(), port.live_count())
  for _ in 0..<3 {
    let sc = root.scope().child()
    let events = []
    @charts.chart(
      ui,
      sc,
      root,
      () => @charts.line_chart(4, i => Some(i.to_double())),
      alt="Sales",
      on_hover=s => events.push(s),
    )
    |> ignore
    settle(d)
    d.push_pointer(100, 100, Move)
    settle(d)
    assert_eq(events, [pick(1, 1)])
    sc.dispose()
    settle(d)
    assert_eq(events, [pick(1, 1), None])
    d.push_pointer(0, 0, Cancel)
    settle(d)
    assert_eq(events, [pick(1, 1), None])
    assert_eq(
      (g.live_scopes(), g.live_subscriptions(), port.live_count()),
      baseline,
    )
  }
}

///|
test "moving a selected dot in response to hover does not cause a feedback loop" {
  let (ui, root, _) = live_window()
  let d = ui.driver
  let sc = root.scope()
  let selected : @signal.Signal[@charts.Selection?] = sc.signal(None)
  let reads = Ref(0)
  let events = []
  @charts.chart(
    ui,
    sc,
    root,
    () => {
      reads.val += 1
      let s = selected.get()
      @charts.plot(
        4,
        [@charts.dot(i => Some(if s == pick(0, i) { 0 } else { 10 }))],
        x=@charts.linear(),
        y=@charts.linear(domain=(0, 10)),
      )
    },
    alt="Sales",
    on_hover=s => {
      events.push(s)
      selected.set(s)
    },
  )
  |> ignore
  settle(d)
  let before = reads.val
  d.push_pointer(100, 20, Move)
  settle(d)
  // The first dot moves away. Allow one correction for the changed geometry.
  assert_eq(events[0], pick(0, 1))
  assert_true(events.length() <= 2 && events.all(s => s is Some(_)))
  assert_eq(reads.val, before + events.length())
  let after = reads.val
  settle(d)
  assert_eq(reads.val, after)
}

///|
test "CJK tooltip fits at the last point with room to its left" {
  let (ui, root, _) = live_window()
  let d = ui.driver
  let tip = "周四，本周访问量一共一百二十次"
  let node = @charts.chart(
    ui,
    root.scope(),
    root,
    () => @charts.line_chart(4, i => Some(i.to_double())).describe(_ => tip),
    alt="Sales",
  )
  settle(d)
  d.push_pointer(292, 80, Move)
  settle(d)
  let chart = d.scene().abs_rect(node.id()).unwrap()
  let visible = d
    .scene()
    .children_ids(node.id())
    .any(id => {
      d.scene().text_of(id) is Some((s, _)) &&
      s == tip &&
      d.scene().abs_rect(id) is Some(r) &&
      r.w >= Float::from_int(tip.length()) * 12 &&
      r.x >= chart.x &&
      r.x + r.w <= chart.x + chart.w
    })
  assert_true(visible)
}

///|
test "scatter hover describes the selected series and anchors its tooltip at that point" {
  let (ui, root, _) = live_window()
  let d = ui.driver
  let events = []
  let node = @charts.chart(
    ui,
    root.scope(),
    root,
    () => {
      @charts.plot(
        2,
        [
          @charts.grid(),
          @charts.dot(i => Some([10.0, 20][i]), x=_ => Some(0)),
          @charts.dot(i => Some([90.0, 80][i]), x=_ => Some(100)),
        ],
        x=@charts.linear(),
        tooltip=s => s.mark.to_string() + "/" + s.row.to_string(),
      )
    },
    alt="Sales",
    on_hover=s => events.push(s),
  )
  settle(d)
  d.push_pointer(290, 12, Move)
  settle(d)
  assert_eq(events, [pick(2, 0)])
  assert_chart_ax(d, node, "2/0")
  assert_true(
    d
    .scene()
    .children_ids(node.id())
    .any(id => {
      d.scene().text_of(id) is Some(("2/0", _)) &&
      d.scene().abs_rect(id) is Some(r) &&
      r.x > 150
    }),
  )
  d.push_pointer(10, 165, Move)
  settle(d)
  assert_eq(events, [pick(2, 0), pick(1, 0)])
  assert_chart_ax(d, node, "1/0")
}

///|
test "Home and End use leaf row order across treemap groups" {
  let (ui, root, _) = live_window()
  let d = ui.driver
  let events = []
  let node = @charts.chart(
    ui,
    root.scope(),
    root,
    () => {
      @charts.treemap(7, i => [34.0, 17, 13, 28, 8].get(i), parent=i => {
        if i >= 5 {
          None
        } else if i < 3 {
          Some(5)
        } else {
          Some(6)
        }
      })
    },
    alt="Sales",
    on_hover=s => events.push(s),
  )
  settle(d)
  assert_true(d.focus_id(node.id()))
  settle(d)
  live_key(d, @engine.vk_home)
  live_key(d, @engine.vk_end)
  assert_eq(events, [pick(0, 0), pick(0, 4)])
}
