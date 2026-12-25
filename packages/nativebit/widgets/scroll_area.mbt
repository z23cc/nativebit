///|
pub struct ScrollArea {
  root : @signal.NodeHandle
  viewport : @signal.NodeHandle
  scroll : @signal.Scroll
}

///|
fn scroll_keys(
  s : @signal.Scroll,
  horizontal : Bool,
) -> Array[(UInt32, () -> Unit)] {
  let right = () => if s.direction() is Rtl { -36.0 } else { 36.0 }
  let page = () => if horizontal { s.viewport().0 } else { s.viewport().1 }
  let advance = (n : Double) => {
    if horizontal {
      s.scroll_by(n, 0.0)
    } else {
      s.scroll_by(0.0, n)
    }
  }
  [
    (@engine.chord_key(0U, @engine.vk_up), () => s.scroll_by(0.0, -36.0)),
    (@engine.chord_key(0U, @engine.vk_down), () => s.scroll_by(0.0, 36.0)),
    (@engine.chord_key(0U, @engine.vk_left), () => s.scroll_by(-right(), 0.0)),
    (@engine.chord_key(0U, @engine.vk_right), () => s.scroll_by(right(), 0.0)),
    (@engine.chord_key(0U, @engine.vk_page_up), () => advance(-page())),
    (@engine.chord_key(0U, @engine.vk_page_down), () => advance(page())),
    (@engine.chord_key(0U, @engine.vk_space), () => advance(page())),
    (
      @engine.chord_key(@engine.mod_shift, @engine.vk_space),
      () => advance(-page()),
    ),
    (@engine.chord_key(0U, @engine.vk_home), () => advance(-1.0e15)),
    (@engine.chord_key(0U, @engine.vk_end), () => advance(1.0e15)),
  ]
}

///|
/// Append directly after the viewport in a gapless Column. Set reserve_height
/// to put a horizontal bar below the viewport only while it overflows.
/// AX exposes the track as a slider with a percentage value.
/// auto_hide may follow the system, see `Window::overlay_scrollbars` in services/settings.
pub fn Ui::scrollbar(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  s : @signal.Scroll,
  horizontal~ : Bool = false,
  enabled~ : () -> Bool = always,
  auto_hide~ : () -> Bool = always,
  min_thumb~ : Float = 22.0,
  reserve_height~ : Bool = false,
) -> @signal.NodeHandle {
  let track = self.add_box(sc, parent, 0UL)
  let thumb = self.add_box(sc, track, 0UL)
  let hover = self.driver.watch_hover(track)
  let focus = self.driver.watch_focus(track)
  let visible = sc.signal(false)
  let drag : @signal.Signal[Double?] = sc.signal(None)
  let hide = self.driver.timer(sc, () => visible.set(false))
  let axis = (v : (Double, Double)) => if horizontal { v.0 } else { v.1 }
  let geometry = () => {
    let page = axis(s.viewport())
    let total = axis(s.content())
    let span = (total - page).max(0.0)
    let length = (page * page / total.max(1.0))
      .max(min_thumb.to_double())
      .min(page)
    let ratio = if span > 0.0 { axis(s.offset()) / span } else { 0.0 }
    (page, length, (page - length) * ratio, span, ratio)
  }
  sc.effect(() => {
    let (_, _, _, span, ratio) = geometry()
    self.driver.set_ax_role(track, Some(Slider(Float::from_double(ratio))))
    |> ignore
    self.driver.set_ax_value(track, (ratio * 100.0).to_int().to_string() + "%")
    |> ignore
    if auto_hide() && span > 0.0 && enabled() {
      visible.set_if_changed(true) |> ignore
      hide.start(900)
    }
  })
  track.bind_layout(() => {
    let (w, h) = s.viewport()
    let t : Float = if geometry().3 <= 0.0 { 0.0 } else { 12.0 }
    let width = Float::from_double(w)
    let height = Float::from_double(h)
    if horizontal {
      {
        ..@engine.LayoutStyle::default().with_w(Pt(width)).with_h(Pt(t)),
        direction: Row,
        margin_t: if reserve_height {
          0.0
        } else {
          -t
        },
        flex_shrink: 0.0,
        align_items: Center,
      }
    } else {
      {
        ..@engine.LayoutStyle::default().with_w(Pt(t)).with_h(Pt(height)),
        direction: Column,
        margin_t: -height,
        flex_shrink: 0.0,
        align_items: Center,
      }.with_inline(s.direction(), margin_start=(width - t).max(0.0))
    }
  })
  thumb.bind_layout(() => {
    let (_, l, o, span, _) = geometry()
    let len = Float::from_double(l)
    let off = Float::from_double(o)
    let thick : Float = if span <= 0.0 {
      0.0
    } else if hover() || focus() || drag.get() is Some(_) {
      6.0
    } else {
      3.0
    }
    if horizontal {
      {
        ..@engine.LayoutStyle::default().with_w(Pt(len)).with_h(Pt(thick)),
        flex_shrink: 0.0,
      }.with_inline(s.direction(), margin_start=off)
    } else {
      {
        ..@engine.LayoutStyle::default().with_w(Pt(thick)).with_h(Pt(len)),
        margin_t: off,
        flex_shrink: 0.0,
      }
    }
  })
  thumb.bind_paint(() => {
    let active = hover() || focus() || drag.get() is Some(_)
    if active || visible.get() || !auto_hide() {
      Some({
        ..@engine.PaintStyle::default(),
        bg: self.palette.get().text_muted,
        radius: @nb.Corners::all(if active { 3.0 } else { 1.5 }),
        opacity: if active {
          0.9
        } else {
          0.55
        },
      })
    } else {
      None
    }
  })
  let live = () => enabled() && geometry().3 > 0.0
  track.bind_control_flags(() => control_flags(live(), 0U))
  let advance = (n : Double) => {
    if horizontal {
      s.scroll_by(n, 0.0)
    } else {
      s.scroll_by(0.0, n)
    }
  }
  self.driver.on_ax_step(track, n => advance(n.to_double() * 36.0)) |> ignore
  self.driver.on_ax_set_range(track, pos => {
    advance(geometry().3 * pos.to_double() - axis(s.offset()))
  })
  |> ignore
  self.bind_ax_label(sc, track, () => {
    if horizontal {
      self.word(HorizontalScroll, "Horizontal scroll")
    } else {
      self.word(VerticalScroll, "Vertical scroll")
    }
  })
  self.driver.on_keys(
    track,
    () => if live() { scroll_keys(s, horizontal) } else { [] },
    repeat=_ => true,
  )
  |> ignore
  self.driver.on_drag(track, touch_x=horizontal, touch_y=!horizontal, e => {
    let p = if horizontal {
      s.direction().offset((e.x - e.rect.x).to_double(), e.rect.w.to_double())
    } else {
      (e.y - e.rect.y).to_double()
    }
    let (page, l, o, span, _) = geometry()
    match e.phase {
      Down =>
        if live() {
          if p < o {
            advance(-page)
          } else if p > o + l {
            advance(page)
          } else {
            drag.set(Some(p - o))
          }
        }
      Move | Up | Cancel => {
        if !(e.phase is Cancel) &&
          live() &&
          drag.peek() is Some(grab) &&
          page > l {
          let n = (p - grab) * span / (page - l)
          let (x, y) = s.offset()
          if horizontal {
            s.set_offset(n, y)
          } else {
            s.set_offset(x, n)
          }
        }
        if !(e.phase is Move) {
          drag.set(None)
        }
      }
    }
  })
  |> ignore
  track
}

///|
pub fn Ui::scroll_area(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  height~ : Float,
  label? : String,
  horizontal~ : Bool = false,
  vertical~ : Bool = true,
  enabled~ : () -> Bool = always,
  auto_hide~ : () -> Bool = always,
  reduced_motion~ : () -> Bool = () => false,
) -> ScrollArea {
  let base = {
    ..@engine.LayoutStyle::default().with_h(Pt(height)),
    direction: Column,
    flex_shrink: 0.0,
  }
  let root = self.surface(sc, parent, key~, layout=base)
  let viewport = self.surface(sc, root, layout={ ..base, overflow: Clip, })
  let scroll = self.driver.watch_scroll(viewport, reduced_motion~)
  viewport.bind_control_flags(() => control_flags(enabled(), 0U))
  self.driver.set_ax_role(viewport, Some(Group)) |> ignore
  self.bind_ax_label(sc, viewport, () => {
    label.unwrap_or_else(() => self.word(ScrollArea, "Scroll area"))
  })
  self.driver.on_keys(
    viewport,
    () => if enabled() { scroll_keys(scroll, !vertical) } else { [] },
    repeat=_ => true,
  )
  |> ignore
  if vertical {
    self.scrollbar(sc, root, scroll, enabled~, auto_hide~) |> ignore
  }
  if horizontal {
    self.scrollbar(sc, root, scroll, horizontal=true, enabled~, auto_hide~)
    |> ignore
  }
  { root, viewport, scroll, }
}
