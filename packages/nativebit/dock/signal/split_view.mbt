///|
fn split_rects(
  bounds : @nb.Rect,
  axis : SplitAxis,
  ratio : Double,
) -> (@nb.Rect, @nb.Rect, @nb.Rect) {
  let ratio = Float::from_double(ratio)
  let { x, y, w, h, } = bounds
  match axis {
    Horizontal => {
      let handle = w.min(14.0)
      let first = (w - handle) * ratio
      (
        @nb.Rect::new(x, y, first, h),
        @nb.Rect::new(x + first, y, handle, h),
        @nb.Rect::new(x + first + handle, y, w - handle - first, h),
      )
    }
    Vertical => {
      let handle = h.min(14.0)
      let first = (h - handle) * ratio
      (
        @nb.Rect::new(x, y, w, first),
        @nb.Rect::new(x, y + first, w, handle),
        @nb.Rect::new(x, y + first + handle, w, h - handle - first),
      )
    }
  }
}

///|
fn box(
  ui : @widgets.Ui,
  sc : @sg.Scope,
  parent : @sg.NodeHandle,
  layout : () -> @engine.LayoutStyle,
  key~ : UInt64 = 0UL,
) -> @sg.NodeHandle {
  let node = ui.new_box(sc, key)
  parent.append(node) |> ignore
  node.bind_layout(layout)
  node
}

///|
fn fixed(
  w : Float,
  h : Float,
  row~ : Bool = false,
  center~ : Bool = false,
) -> @engine.LayoutStyle {
  let style = @engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h))
  {
    ..style,
    direction: if row {
      Row
    } else {
      Column
    },
    flex_shrink: 0.0,
    overflow: Clip,
    align_items: if center {
      Center
    } else {
      Stretch
    },
    justify_content: if center {
      Center
    } else {
      style.justify_content
    },
  }
}

///|
fn interactive(
  ui : @widgets.Ui,
  node : @sg.NodeHandle,
  extra~ : () -> UInt32 = () => 0U,
) -> Unit {
  node.bind_control_flags(() => @engine.ctrl_focusable | extra())
  node.bind_style_deltas(() => ui.palette.get().control_style(Ghost).deltas(0))
}

///|
fn icon(
  ui : @widgets.Ui,
  sc : @sg.Scope,
  parent : @sg.NodeHandle,
  key : UInt64,
  path : String,
  label : String,
  action : () -> Unit,
) -> Unit {
  let node = box(ui, sc, parent, () => fixed(28, 28, center=true), key~)
  interactive(ui, node)
  let d = ui.driver
  d.set_ax_role(node, Some(Button)) |> ignore
  d.set_ax_label(node, label) |> ignore
  d.on_action(node, action, keys=() => {
    [(@engine.chord_key(0U, @engine.vk_return), action)]
  })
  |> ignore
  let hover = d.watch_hover(node)
  let focus = d.watch_focus(node)
  let source = () => {
    let p = ui.palette.get()
    let c = if hover() || focus() { p.text_primary } else { p.text_muted }
    let rgb = "rgb(\{c.r()},\{c.g()},\{c.b()})"
    let svg = "<svg viewBox='0 0 16 16'><path fill='none' stroke='\{rgb}' stroke-width='1.5' stroke-linecap='round' d='\{path}'/></svg>"
    @sg.ImageSource::bytes(
      Bytes::makei(svg.length(), i => svg[i].to_int().to_byte()),
    )
  }
  let image = ui.image(sc, node, source, alt="", layout=fixed(16, 16))
  d.set_ax_hidden(image, true) |> ignore
}

///|
pub struct SplitPane {
  root : @sg.NodeHandle
  start : @sg.NodeHandle
  divider : @sg.NodeHandle
  end : @sg.NodeHandle
}

///|
/// Controlled split. Append pane contents to start and end.
pub fn split_view(
  ui : @widgets.Ui,
  sc : @sg.Scope,
  parent : @sg.NodeHandle,
  key : UInt64,
  axis : SplitAxis,
  ratio : () -> Double,
  bounds : () -> @nb.Rect,
  on_resize : (Double) -> Unit,
  label~ : String = "Pane divider",
) -> SplitPane {
  split(ui, sc, parent, key, axis, ratio, bounds, on_resize, label, false)
}

///|
fn split(
  ui : @widgets.Ui,
  sc : @sg.Scope,
  parent : @sg.NodeHandle,
  key : UInt64,
  axis : SplitAxis,
  ratio : () -> Double,
  bounds : () -> @nb.Rect,
  on_resize : (Double) -> Unit,
  label : String,
  edge : Bool,
) -> SplitPane {
  let horizontal = axis == Horizontal
  let clamp = (v : Double) => {
    if v.is_nan() {
      0.5
    } else if edge {
      v.clamp(min=0.0, max=1.0)
    } else {
      v.clamp(min=min_ratio, max=max_ratio)
    }
  }
  let value = () => clamp(ratio())
  let rects = () => split_rects(bounds().sanitize(), axis, value())
  let root = box(
    ui,
    sc,
    parent,
    () => {
      let r = bounds().sanitize()
      fixed(r.w, r.h, row=horizontal)
    },
    key~,
  )
  let accepted = ui.driver.track_drag_bounds(root)
  let start = box(ui, sc, root, () => {
    let r = rects().0
    fixed(r.w, r.h)
  })
  let grip = box(ui, sc, root, () => {
    let r = rects().1
    fixed(r.w, r.h, center=true)
  })
  let hover = ui.driver.watch_hover(grip)
  let focus = ui.driver.watch_focus(grip)
  let drag = sc.signal(false)
  let hot = () => hover() || focus() || drag.get()
  let line = box(ui, sc, grip, () => {
    let r = rects().1
    let thickness : Float = if hot() { 3 } else { 1 }
    if horizontal {
      fixed(thickness, r.h)
    } else {
      fixed(r.w, thickness)
    }
  })
  line.bind_paint(() => {
    let p = ui.palette.get()
    let bg = if hot() { p.accent } else { p.border }
    Some({ ..@engine.PaintStyle::default(), bg, })
  })
  ui.driver.set_ax_hidden(line, true) |> ignore
  grip.bind_control_flags(() => @engine.ctrl_focusable)
  ui.driver.set_ax_label(grip, label) |> ignore
  ui.driver.on_ax_step(
    grip,
    n => on_resize(clamp(value() + n.to_double() * 0.05)),
    small=0.05,
  )
  |> ignore
  ui.driver.on_ax_set_range(grip, pos => on_resize(clamp(pos.to_double())))
  |> ignore
  sc.effect(() => {
    let percent = (value() * 100.0 + 0.5).to_int()
    ui.driver.set_ax_role(grip, Some(Slider(Float::from_double(value()))))
    |> ignore
    ui.driver.set_ax_value(grip, "\{percent}%") |> ignore
  })
  let (less, more) = if horizontal {
    (@engine.vk_left, @engine.vk_right)
  } else {
    (@engine.vk_up, @engine.vk_down)
  }
  ui.driver.on_keys(grip, () => {
    [
      (@engine.chord_key(0U, less), () => on_resize(clamp(value() - 0.05))),
      (@engine.chord_key(0U, more), () => on_resize(clamp(value() + 0.05))),
      (@engine.chord_key(0U, @engine.vk_home), () => on_resize(min_ratio)),
      (@engine.chord_key(0U, @engine.vk_end), () => on_resize(max_ratio)),
      (@engine.chord_key(0U, @engine.vk_return), () => on_resize(0.5)),
    ]
  })
  |> ignore
  ui.driver.bind_cursor(grip, _ => {
    Some(if horizontal { ResizeColumn } else { ResizeRow })
  })
  |> ignore
  // Freeze the container together with the accepted grip at Down.
  let mut origin = (0.5, 0.0)
  ui.driver.on_drag(grip, touch_x=horizontal, touch_y=!horizontal, ev => {
    drag.set(ev.phase is (Down | Move))
    match ev.phase {
      Down => {
        let r = accepted().unwrap_or(@nb.Rect::zero())
        let (offset, span) = if horizontal {
          (ev.rect.x - r.x, r.w - ev.rect.w)
        } else {
          (ev.rect.y - r.y, r.h - ev.rect.h)
        }
        let current = value()
        let shown = if span <= 0.0 ||
          (offset - span * Float::from_double(current)).abs() < 0.0001 {
          current
        } else {
          clamp((offset / span).to_double())
        }
        origin = (shown, span.to_double())
      }
      Cancel => on_resize(origin.0)
      Move | Up =>
        if origin.1 > 0.0 {
          let delta = if horizontal {
            ev.x - ev.start_x
          } else {
            ev.y - ev.start_y
          }
          on_resize(clamp(origin.0 + delta.to_double() / origin.1))
        }
    }
  })
  |> ignore
  let end = box(ui, sc, root, () => {
    let r = rects().2
    fixed(r.w, r.h)
  })
  { root, start, divider: grip, end, }
}
