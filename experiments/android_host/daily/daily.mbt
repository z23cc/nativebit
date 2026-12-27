///|
fn fill(bg : @nb.Color) -> @engine.PaintStyle {
  { ..@engine.PaintStyle::default(), bg, }
}

///|
priv struct Mounted {
  page : @signal.NodeHandle
  viewport : @signal.NodeHandle
  count : @signal.Signal[Int32]
}

///|
fn mount_page(
  driver : @signal.SceneDriver,
  layout : @engine.LayoutStyle,
) -> Mounted? {
  guard driver.root() is Some(root) else { return None }
  let scope = root.scope()
  let scene = root.scene()
  let teal = @nb.Color::rgb(12, 72, 68)
  let ink = @nb.Color::rgb(24, 53, 50)
  let mint = @nb.Color::rgb(176, 240, 209)
  let white = @nb.Color::rgb(255, 255, 255)
  let base = @engine.LayoutStyle::default()
  let mut valid = true
  fn panel(
    parent : @signal.NodeHandle,
    key : UInt64,
    layout : @engine.LayoutStyle,
    color : @nb.Color,
  ) -> @signal.NodeHandle {
    let node = @signal.NodeHandle::box(
      scope,
      scene,
      key,
      layout~,
      paint=fill(color),
    )
    if !parent.append(node) {
      valid = false
    }
    node
  }
  fn label(
    parent : @signal.NodeHandle,
    key : UInt64,
    value : String,
    size : Float,
    weight : @engine.FontWeight,
    color : @nb.Color,
    fixed : Bool,
  ) -> @signal.NodeHandle {
    let style = {
      ..@engine.TextStyle::default().with_format(weight~),
      font_size_pt: size,
      color,
      wrap: !fixed,
    }
    let node = @signal.NodeHandle::text(scope, scene, key, value, style~, layout={
      ..base.with_min_h(Pt(size * 1.5)),
      flex_shrink: if fixed {
        0.0
      } else {
        1.0
      },
    })
    if !parent.append(node) {
      valid = false
    }
    node
  }
  let page = panel(root, 100UL, layout, @nb.Color::rgb(248, 247, 239))
  let gutter = 8.0F
  // Flex packs panels using their preferred widths, then shares spare space.
  // Editable text only contributes height once its line width is known.
  let hero_width = 224.0F
  let tasks_width = 280.0F
  let viewport = panel(
    page,
    108UL,
    {
      ..base.with_h(Pt(0.0)),
      flex_grow: 1.0,
      direction: Row,
      flex_wrap: true,
      align_items: Start,
      overflow: Clip,
      gap: gutter,
    },
    @nb.Color::rgb(248, 247, 239),
  )
  let hero = panel(
    viewport,
    101UL,
    {
      ..base.with_w(Pt(hero_width)),
      flex_grow: 1.0,
      pad_l: gutter,
      pad_r: gutter,
      pad_t: 10.0,
      pad_b: 10.0,
      gap: 8.0,
    },
    teal,
  )
  label(hero, 102UL, "拾光 / NativeBit", 14.0, Semibold, mint, false)
  |> ignore
  let heading = label(hero, 103UL, "今日清单", 26.0, Bold, white, false)
  guard driver.set_ax_role(heading, Some(Heading(1))) else { return None }
  let mut size = 26.0
  let mut saved = size
  guard driver.on_pinch(viewport, e => {
    match e.phase {
      Began => saved = size
      Changed => size = (size * e.factor).clamp(min=18.0, max=42.0)
      Cancelled => size = saved
      Ended => return true
      Smart => size = 26.0
    }
    if !(e.phase is Began) {
      scene.set_text_style(heading.id(), {
        ..@engine.TextStyle::default().with_format(weight=Bold),
        font_size_pt: Float::from_double(size),
        color: white,
        wrap: true,
      })
      |> ignore
    }
    true
  }) else {
    return None
  }
  panel(hero, 104UL, base.with_h(Pt(6.0)), @nb.Color::rgba(176, 240, 209, 128))
  |> ignore
  let button = panel(
    hero,
    105UL,
    {
      ..base.with_min_h(Pt(46.0)),
      align_items: Center,
      justify_content: Center,
    },
    mint,
  )
  let counter = scope.signal(0)
  let title = label(button, 106UL, "", 16.0, Semibold, ink, false)
  title.bind_text(() => "专注 \{counter.get()} 次  ＋")
  guard driver.on_action(button, () => counter.set(counter.get() + 1)) else {
    return None
  }
  let tasks = panel(
    viewport,
    107UL,
    { ..base.with_w(Pt(tasks_width)), flex_grow: 2.0, gap: 6.0, },
    @nb.Color::rgb(248, 247, 239),
  )
  fn editor_layout(preferred : Float) -> @engine.LayoutStyle {
    {
      ..base.with_w(Pt(preferred)).with_min_h(Pt(44.0)).with_min_w(Pt(44.0)),
      flex_grow: 1.0,
      pad_t: 4.0,
      pad_b: 4.0,
    }
  }
  for
    i, task in [
      "晨间散步   🌿", "整理 Design 笔记", "去 café 读书",
    ] {
    let key = 110UL + i.to_uint64() * 3UL
    let row = panel(
      tasks,
      key,
      {
        ..base.with_min_h(Pt(48.0)),
        direction: Row,
        align_items: Center,
        pad_l: 10.0,
        gap: 10.0,
      },
      white,
    )
    label(row, key + 1UL, "0\{i+1}", 13.0, Bold, teal, true) |> ignore
    guard driver.mount_text_field(
        scope,
        row,
        key + 2UL,
        @signal.TextBuffer::new(scope, initial=task),
        style={
          ..@engine.TextStyle::default().with_format(weight=Medium),
          font_size_pt: 16.0,
          color: ink,
          wrap: true,
        },
        layout=editor_layout(44.0),
      )
      is Some(field) &&
      driver.set_ax_label(field, "任务 \{i+1}") else {
      return None
    }
  }
  // Wrap the label and editor only if the label leaves too little typing room.
  let note = panel(
    tasks,
    119UL,
    {
      ..base,
      direction: Row,
      flex_wrap: true,
      align_items: Center,
      pad_l: gutter,
      pad_r: gutter,
      gap: 6.0,
    },
    @nb.Color::rgb(226, 238, 230),
  )
  label(note, 120UL, "随手记", 14.0, Semibold, teal, false) |> ignore
  let buffer = @signal.TextBuffer::new(
    scope,
    initial="给今天留一点空白",
  )
  guard driver.mount_text_field(
      scope,
      note,
      121UL,
      buffer,
      style={ ..@engine.TextStyle::default(), font_size_pt: 16.0, color: ink, },
      layout=editor_layout(112.0),
    )
    is Some(field) &&
    driver.set_ax_label(field, "随手记") &&
    valid else {
    return None
  }
  Some({ page, viewport, count: counter, })
}
