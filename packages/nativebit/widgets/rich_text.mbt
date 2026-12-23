///|
/// One piece of a `Ui::rich_text` paragraph: its text, how it looks, and what pressing it does.
pub struct RichRun {
  text : String
  on_press : (() -> Unit)?
  /// The style over `[start, end)`, given the color of links.
  priv style : (Int32, Int32, @nb.Color) -> @engine.TextRun
}

///|
/// A piece of text with the options of `TextRun::new`. With `on_press` it is an inline link, in the
/// accent color and underlined unless told otherwise.
pub fn RichRun::new(
  text : String,
  color? : @nb.Color,
  background~ : @nb.Color = @nb.Color::transparent(),
  weight? : @engine.FontWeight,
  italic? : Bool,
  family? : @engine.FontFamily,
  scale~ : Float = 1.0,
  underline? : Bool,
  strikethrough~ : Bool = false,
  on_press? : () -> Unit,
) -> RichRun {
  let link = on_press is Some(_)
  {
    text,
    on_press,
    style: (start, end, accent) => {
      let color = if color is None && link { Some(accent) } else { color }
      @engine.TextRun::new(
        start,
        end,
        color?,
        background~,
        weight?,
        italic?,
        family?,
        scale~,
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
}

///|
priv struct RichLink {
  start : Int32
  end : Int32
  text : String
  press : () -> Unit
}

///|
fn RichContent::new(runs : Array[RichRun], accent : @nb.Color) -> RichContent {
  let text = StringBuilder()
  let styles = []
  let links = []
  let mut at = 0
  for run in runs {
    let end = at + run.text.length()
    guard end > at else { continue }
    text.write_string(run.text)
    styles.push((run.style)(at, end, accent))
    if run.on_press is Some(press) {
      links.push({ start: at, end, text: run.text, press, })
    }
    at = end
  }
  { text: text.to_string(), runs: styles, links, }
}

///|
/// One wrapping paragraph of differently styled runs, some of them links. `runs` is a reactive
/// read, and colors it takes from `palette` follow the theme.
///
/// A link is pressed with the pointer, or with Space or Return while it has keyboard focus, and it
/// is a stop in the Tab order. Assistive technology finds the whole text and a button for each link.
/// A link that `max_lines` hides completely takes no input. The returned box answers text queries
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
  let node = self.add_box(sc, parent, key, layout={
    ..layout,
    direction: Column,
    gap: 0.0,
  })
  let content = sc.signal(RichContent::new([], @nb.Color::transparent()))
  sc.effect(() => {
    content.set(RichContent::new(runs(), self.palette.get().accent))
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
  @signal.for_each_in(
    sc,
    node,
    () => Array::makei(content.get().links.length(), i => i.to_uint64() + 1UL),
    (lsc, k) => {
      self.rich_link(lsc, node, text, () => {
        content.get().links.get(k.to_int() - 1)
      })
    },
  )
  node
}

///|
/// The boxes of one link: a focusable one over its first stretch, and one inside it for every
/// further stretch. They paint nothing but the focus ring, and move after every layout.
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
  let press = () => if graph.untrack(link) is Some(l) { (l.press)() }
  let stretch = () => {
    let layout = @engine.LayoutStyle::default().with_w(Pt(0.0)).with_h(Pt(0.0))
    let box = self.new_box(sc, 0UL, layout~)
    driver.mark_link(box) |> ignore
    box
  }
  let first = stretch()
  driver.on_action(first, press, keys=() => [(return_chord(), press)]) |> ignore
  driver.set_ax_role(first, Some(Button)) |> ignore
  self.bind_ax_label(sc, first, () => link().map_or("", l => l.text))
  first.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), radius: @nb.Corners::all(3.0), })
  })
  first.bind_style_deltas(() => {
    let ring = self.palette.get().focus_ring
    [
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(2.0, ring, offset_pt=1.0),
      },
    ]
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
  driver.on_layout(first, () => {
    guard scene.abs_rect(paragraph.id()) is Some(origin) &&
      graph.untrack(link) is Some(l) else {
      return false
    }
    let rects = driver.text_range_rects(text, l.start, l.end)
    let shown = !rects.is_empty()
    scene.set_control_flags(first.id(), control_flags(shown, 0U)) |> ignore
    driver.set_ax_hidden(first, !shown) |> ignore
    let head = if shown { rects[0] } else { @nb.Rect::zero() }
    place(first, head, origin.x, origin.y)
    let mut grew = false
    for i in 1..<rects.length() {
      if more.length() < i && !graph.is_write_gate_closed() {
        let box = stretch()
        first.append(box) |> ignore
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
  })
  |> ignore
  first
}
