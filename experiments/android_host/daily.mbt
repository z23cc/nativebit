///|
fn fill(bg : @nb.Color) -> @engine.PaintStyle {
  { ..@engine.PaintStyle::default(), bg, }
}

///|
impl @runtime_abi.BundlePort for App with fn mount(self, _, _) {
  guard self.driver.root() is Some(root) else { return -1 }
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
  let page = panel(root, 100UL, self.layout, @nb.Color::rgb(248, 247, 239))
  self.page = Some(page)
  let hero = panel(
    page,
    101UL,
    {
      ..base.with_min_w(Pt(216.0)),
      pad_l: 14.0,
      pad_r: 14.0,
      pad_t: 12.0,
      pad_b: 12.0,
      gap: 8.0,
    },
    teal,
  )
  label(hero, 102UL, "拾光 / NativeBit", 14.0, Semibold, mint, false)
  |> ignore
  label(hero, 103UL, "今日清单", 26.0, Bold, white, false) |> ignore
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
  self.count = Some(counter)
  let title = label(button, 106UL, "", 16.0, Semibold, ink, false)
  title.bind_text(() => "专注 \{counter.get()} 次  ＋")
  guard self.driver.on_action(button, () => counter.set(counter.get() + 1)) else {
    return -1
  }
  let tasks = panel(
    page,
    107UL,
    { ..base, flex_grow: 1.0, gap: 6.0, },
    @nb.Color::rgb(248, 247, 239),
  )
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
    label(row, key + 2UL, task, 16.0, Medium, ink, false) |> ignore
  }
  let note = panel(
    tasks,
    119UL,
    self.note_layout,
    @nb.Color::rgb(248, 247, 239),
  )
  self.note = Some(note)
  label(note, 120UL, "随手记", 14.0, Semibold, teal, true) |> ignore
  let buffer = @signal.TextBuffer::new(
    scope,
    initial="给今天留一点空白",
  )
  guard self.driver.mount_text_field(
      scope,
      note,
      121UL,
      buffer,
      style={ ..@engine.TextStyle::default(), font_size_pt: 16.0, color: ink, },
      layout={
        ..base.with_min_h(Pt(44.0)),
        pad_l: 12.0,
        pad_t: 6.0,
        pad_b: 6.0,
        flex_grow: 1.0,
      },
      paint=fill(@nb.Color::rgb(226, 238, 230)),
    )
    is Some(_) &&
    valid else {
    return -1
  }
  0
}
