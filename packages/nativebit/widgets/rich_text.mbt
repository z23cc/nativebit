///|
/// One piece of a `Ui::rich_text` paragraph: its text, how it looks, and what pressing it does.
pub struct RichRun {
  text : String
  on_press : (() -> Unit)?
  /// What the text is in the name of a link.
  priv said : String
  priv key : UInt64?
  priv joined : Bool
  priv enabled : () -> Bool
  /// The style over `[start, end)`, given whether the run is enabled.
  priv style : (Int32, Int32, Palette, Bool) -> @engine.TextRun
}

///|
/// A piece of text with the options of `TextRun::new`. With `on_press` it is an inline link, in the
/// accent color and underlined unless told otherwise. While `enabled` is false it takes no input
/// and has the color of disabled text.
///
/// `key` tells one link of the paragraph from another. A link with a key keeps its focus, and a
/// press that has begun, when its text or place changes. One without is another link as soon as
/// its text or range is different.
///
/// A link in several styles is one run for each of them. With `joined` a run with `on_press` goes
/// on with the link of the same key that ends where it begins: they are one link, with the action
/// and `enabled` of its first run.
pub fn RichRun::new(
  text : String,
  color? : @nb.Color,
  background~ : @nb.Color = @nb.Color::transparent(),
  weight? : @engine.FontWeight,
  italic? : Bool,
  family? : @engine.FontFamily,
  scale~ : Float = 1.0,
  letter_spacing? : Float,
  underline? : Bool,
  strikethrough~ : Bool = false,
  on_press? : () -> Unit,
  enabled~ : () -> Bool = always,
  key? : UInt64,
  joined~ : Bool = false,
) -> RichRun {
  let link = on_press is Some(_)
  {
    text,
    on_press,
    said: text,
    key,
    joined,
    enabled,
    style: (start, end, palette, on) => {
      let color = if !on {
        Some(palette.text_disabled)
      } else if link && color is None {
        Some(palette.accent)
      } else {
        color
      }
      @engine.TextRun::new(
        start,
        end,
        color?,
        background~,
        weight?,
        italic?,
        family?,
        scale~,
        letter_spacing?,
        underline=underline.unwrap_or(link),
        strikethrough~,
      )
    },
  }
}

///|
/// The paragraph `runs` make, and which ranges of it are links.
priv struct RichContent {
  text : String
  runs : Array[@engine.TextRun]
  links : Array[RichLink]
  /// Above every link id of this paragraph so far.
  next_id : UInt64
}

///|
priv struct RichLink {
  /// The same for as long as this is the same link.
  id : UInt64
  key : UInt64?
  start : Int32
  end : Int32
  text : String
  enabled : Bool
  press : () -> Unit
}

///|
fn RichLink::is_same(self : RichLink, now : RichLink) -> Bool {
  self.key == now.key &&
  (
    self.key is Some(_) ||
    (self.start == now.start && self.end == now.end && self.text == now.text)
  )
}

///|
/// What `runs` make now. A link that `old` has too keeps its id. When several share a key, they
/// are told apart by their order.
fn RichContent::new(
  runs : Array[RichRun],
  palette : Palette,
  old : RichContent?,
) -> RichContent {
  let text = StringBuilder()
  let styles = []
  let links : Array[RichLink] = []
  let mut next_id = old.map_or(1UL, c => c.next_id)
  let mut at = 0
  for run in runs {
    let start = at
    let end = start + run.text.length()
    guard end > start else { continue }
    at = end
    text.write_string(run.text)
    guard run.on_press is Some(press) else {
      styles.push((run.style)(start, end, palette, true))
      continue
    }
    if run.joined &&
      links.last() is Some(link) &&
      link.end == start &&
      link.key == run.key {
      styles.push((run.style)(start, end, palette, link.enabled))
      links[links.length() - 1] = { ..link, end, text: link.text + run.said, }
      continue
    }
    let enabled = (run.enabled)()
    styles.push((run.style)(start, end, palette, enabled))
    links.push({
      id: 0UL,
      key: run.key,
      start,
      end,
      text: run.said,
      enabled,
      press,
    })
  }
  let left = old.map_or([], c => c.links.copy())
  for i, link in links {
    let id = match left.search_by(l => l.is_same(link)) {
      Some(i) => left.remove(i).id
      None => {
        next_id += 1
        next_id - 1
      }
    }
    links[i] = { ..link, id, }
  }
  { text: text.to_string(), runs: styles, links, next_id, }
}

///|
/// One wrapping paragraph of differently styled runs, some of them links. `runs` is a reactive
/// read, and colors it takes from `palette` follow the theme.
///
/// A link is pressed with the pointer, or with Space or Return while it has keyboard focus, and it
/// is a stop in the Tab order. Assistive technology finds the whole text and each link.
/// A link that `max_lines` hides completely takes no input, and neither does any link while the
/// returned box or one around it is disabled. That box answers text queries
/// (`SceneDriver::text_position_at` and the others) for the paragraph.
pub fn Ui::rich_text(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  runs : () -> Array[RichRun],
  size~ : Float,
  color~ : (Palette) -> @nb.Color,
  wrap~ : Bool = true,
  format~ : @engine.TextFormat = @engine.TextFormat::plain(),
  key~ : UInt64 = 0UL,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  self.rich_paragraph(
    sc,
    parent,
    runs,
    size~,
    color~,
    wrap~,
    format~,
    key~,
    layout~,
  ).0
}

///|
/// The box of `Ui::rich_text`, and the text in it.
fn Ui::rich_paragraph(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  runs : () -> Array[RichRun],
  size~ : Float,
  color~ : (Palette) -> @nb.Color,
  wrap~ : Bool,
  format~ : @engine.TextFormat,
  key~ : UInt64,
  layout~ : @engine.LayoutStyle,
  menu? : (@signal.Scope, @signal.NodeHandle, UInt64) -> Unit,
) -> (@signal.NodeHandle, @signal.NodeHandle) {
  let node = self.add_box(sc, parent, key, layout={
    ..layout,
    direction: Column,
    gap: 0.0,
  })
  let content = sc.signal(
    RichContent::new([], sc.graph().untrack(() => self.palette.get()), None),
  )
  sc.effect(() => {
    content.set(
      RichContent::new(runs(), self.palette.get(), Some(content.peek())),
    )
  })
  let text = self.add_text(
    sc,
    node,
    part_key(node.key(), 0x52494348UL),
    () => content.get().text,
    size=_ => size,
    color~,
    wrap~,
    format~,
  )
  text.bind_text_runs(() => content.get().runs)
  self.scene().set_text_target(node.id(), text.id()) |> ignore
  @signal.for_each_in(sc, node, () => content.get().links.map(l => l.id), (
    lsc,
    id,
  ) => {
    let read = () => content.get().links.iter().find_first(l => l.id == id)
    let link = self.rich_link(lsc, node, text, read)
    if menu is Some(install) && read() is Some({ key: Some(key), .. }) {
      install(lsc, link, key)
    }
    link
  })
  (node, text)
}

///|
/// Makes `node` a link: for the hosts, for the keyboard and for assistive technology. `ring` is how
/// far around it the focus shows.
fn Ui::make_link(
  self : Ui,
  sc : @signal.Scope,
  node : @signal.NodeHandle,
  press : () -> Unit,
  ring~ : Float,
  label~ : () -> String,
) -> Unit {
  let driver = self.driver
  driver.mark_link(node) |> ignore
  driver.on_action(node, press, keys=() => [(return_chord(), press)]) |> ignore
  driver.set_ax_role(node, Some(Link)) |> ignore
  self.bind_ax_label(sc, node, label)
  node.bind_style_deltas(() => {
    let color = self.palette.get().focus_ring
    [
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(2.0, color, offset_pt=ring),
      },
    ]
  })
}

///|
/// The boxes of one link: a focusable one over its first stretch, and one inside it for every
/// further stretch. They paint nothing but the focus ring, and follow the range of the link.
fn Ui::rich_link(
  self : Ui,
  sc : @signal.Scope,
  paragraph : @signal.NodeHandle,
  text : @signal.NodeHandle,
  link : () -> RichLink?,
) -> @signal.NodeHandle {
  let scene = self.scene()
  let driver = self.driver
  let graph = sc.graph()
  let press = () => {
    if graph.untrack(link) is Some(l) &&
      l.enabled &&
      !driver.is_disabled_within(paragraph) {
      (l.press)()
    }
  }
  let stretch = () => {
    let layout = @engine.LayoutStyle::default().with_w(Pt(0.0)).with_h(Pt(0.0))
    self.new_box(sc, 0UL, layout~)
  }
  let first = stretch()
  self.make_link(sc, first, press, ring=1.0, label=() => {
    link().map_or("", l => l.text)
  })
  first.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), radius: @nb.Corners::all(3.0), })
  })
  let more : Array[@signal.NodeHandle] = []
  let place = (box : @signal.NodeHandle, r : @nb.Rect, x : Float, y : Float) => {
    scene.set_layout_rect(box.id(), {
      x: r.x - x,
      y: r.y - y,
      w: r.w,
      h: r.h,
      content_w: r.w,
      content_h: r.h,
    })
  }
  let mut placed : (Int32, Int32)? = None
  let mut shown = false
  let place_all = (l : RichLink, x : Float, y : Float) => {
    let rects = driver.text_range_rects(text, l.start, l.end)
    placed = Some((l.start, l.end))
    shown = !rects.is_empty()
    driver.set_ax_hidden(first, !shown) |> ignore
    let head = if shown { rects[0] } else { @nb.Rect::zero() }
    place(first, head, x, y)
    let mut grew = false
    for i in 1..<rects.length() {
      if more.length() < i && !graph.is_write_gate_closed() {
        let box = stretch()
        first.append(box) |> ignore
        driver.mark_link(box) |> ignore
        driver.on_action(box, press) |> ignore
        driver.set_ax_hidden(box, true) |> ignore
        more.push(box)
        grew = true
      }
    }
    for i, box in more {
      let r = match rects.get(i + 1) {
        Some(r) => r
        None => { ..head, w: 0.0, h: 0.0, }
      }
      place(box, r, head.x, head.y)
    }
    grew
  }
  driver.on_layout(first, laid_out => {
    // The text is a sibling, so it tells where their box starts under any scroll offset.
    guard scene.abs_rect(text.id()) is Some(at) &&
      scene.layout_rect(text.id()) is Some(own) &&
      graph.untrack(link) is Some(l) else {
      return false
    }
    let grew = (laid_out || placed != Some((l.start, l.end))) &&
      place_all(l, at.x - own.x, at.y - own.y)
    let on = shown && l.enabled && !driver.is_disabled_within(paragraph)
    scene.set_control_flags(first.id(), control_flags(on, 0U)) |> ignore
    for box in more {
      scene.set_control_flags(box.id(), control_flags(on, 0U, focusable=false))
      |> ignore
    }
    grew
  })
  |> ignore
  first
}
