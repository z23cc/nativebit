///|
test "automatic linear axes round out their extent and respect explicit bounds" {
  let axis = linear().resolve(6, 170, extent=(0, 96))
  assert_eq((axis.lo, axis.hi), (0.0, 100.0))
  let n = axis.ticks.length()
  assert_true(n >= 4 && n <= 6)
  assert_eq((axis.ticks[0], axis.ticks[n - 1]), (0.0, 100.0))
  let small = linear().resolve(6, 32, extent=(3, 96))
  assert_true(small.ticks.length() >= 2)
  let fixed = linear(domain=(3, 96)).resolve(6, 170)
  assert_eq((fixed.lo, fixed.hi), (3.0, 96.0))
}

///|
test "treemap omits a name that would clip inside its leaf" {
  let names = ["East", "A name much wider than this narrow leaf"]
  let f = plot(
    2,
    treemap(2, i => if i == 0 { Some(3) } else { Some(1) }).marks,
    label=i => names[i],
  ).frame(250, 120)
  assert_eq(f.labels.map(c => c.text), ["East"])
  let c = f.labels[0]
  assert_true(c.ink is Some(ink) && ink == @nb.Color::rgb(255, 255, 255))
  let bright = treemap(1, _ => Some(1))
    .describe(_ => "East", label=_ => "East")
    .frame(250, 120, dark=true)
  assert_true(
    bright.labels[0].ink is Some(ink) && ink == @nb.Color::rgb(0, 0, 0),
  )
  let leaf = f.hits[0]
  assert_true(c.x >= leaf.x - leaf.w / 2 && c.x + c.w <= leaf.x + leaf.w / 2)
  assert_true(c.y >= leaf.y - leaf.h / 2 && c.y + 16 <= leaf.y + leaf.h / 2)
}

///|
test "radar and Sankey name the rows with room and skip overlapping labels" {
  let names = ["North", "East", "South", "West"]
  let radar = plot(4, radar_chart(4, _ => Some(0.6)).marks, label=i => names[i]).frame(
    440, 320,
  )
  let flow = plot(2, sankey(2, [{ source: 0, target: 1, value: 5, }]).marks, label=i => {
    names[i]
  }).frame(440, 320)
  assert_eq((radar.labels.length(), flow.labels.length()), (4, 2))
  for (f, count) in [(radar, 4), (flow, 2)] {
    for i in 0..<count {
      assert_true(f.labels.any(c => c.text == names[i]))
    }
  }
  let crowded = plot(36, radar_chart(36, _ => Some(0.6)).marks, label=i => {
    "Axis " + i.to_string()
  }).frame(180, 120)
  assert_true(crowded.labels.length() < 36)
  for i, a in crowded.labels {
    for j in 0..<i {
      let b = crowded.labels[j]
      assert_true(
        (a.y - b.y).abs() >= 16 || a.x + a.w <= b.x || b.x + b.w <= a.x,
      )
    }
  }
}

///|
test "toggle legend focuses the row and keeps the static swatch and text as direct children" {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let root = d.mount_root(1UL).unwrap()
  let sc = root.scope()
  let ui = @widgets.Ui::new(d, sc)
  let ink = () => @nb.Color::rgb(20, 70, 130)
  let fixed = legend(ui, sc, root, 2UL, "East", ink)
  let visible = sc.signal(true)
  let toggle = legend(
    ui,
    sc,
    root,
    3UL,
    "East",
    ink,
    visible=() => visible.get(),
    toggle=v => visible.set(v),
  )
  assert_true(
    d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(Accepted),
  )
  let scene = d.scene()
  for (row, focusable) in [(fixed, false), (toggle, true)] {
    let flags = scene.control_flags_of(row.id())
    assert_eq((flags & @engine.ctrl_focusable) != 0U, focusable)
    let children = scene.children_ids(row.id())
    assert_eq(children.length(), 2)
    assert_true(scene.resolved_paint(children[0]).unwrap().bg == ink())
    assert_true(scene.text_of(children[1]) is Some(("East", _)))
  }

  assert_true(d.focus_id(toggle.id()))
  d.push_key(@signal.KeyInput::key(@engine.vk_return)) |> ignore
  d.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  assert_false(visible.peek())
  let parts = scene.children_ids(toggle.id())
  assert_true(
    scene.resolved_paint(parts[0]).unwrap().bg == ui.palette.peek().border,
  )
  assert_true(
    scene.text_of(parts[1]).unwrap().1.color == ui.palette.peek().text_muted,
  )
}
