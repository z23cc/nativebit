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
  enabled : () -> Bool,
  extra~ : () -> UInt32 = () => 0U,
) -> Unit {
  node.bind_control_flags(() => {
    if enabled() {
      @engine.ctrl_focusable | extra()
    } else {
      @engine.ctrl_disabled
    }
  })
  node.bind_style_deltas(() => {
    ui.palette.get().control_style(Ghost, disabled=!enabled()).deltas(0.0)
  })
}

///|
fn button(
  ui : @widgets.Ui,
  sc : @sg.Scope,
  parent : @sg.NodeHandle,
  layout : () -> @engine.LayoutStyle,
  glyph : () -> String,
  label : () -> String,
  enabled : () -> Bool,
  action : () -> Unit,
  expanded? : () -> Bool,
) -> Unit {
  let node = box(ui, sc, parent, layout)
  interactive(ui, node, enabled)
  sc.effect(() => {
    let role : @sg.AxRole = if expanded is Some(read) {
      Disclosure(read())
    } else {
      Button
    }
    ui.driver.set_ax_role(node, Some(role)) |> ignore
    ui.driver.set_ax_label(node, label()) |> ignore
  })
  ui.driver.on_action(node, action, keys=() => {
    [(@engine.chord_key(0U, @engine.vk_return), action)]
  })
  |> ignore
  let text = ui.text(sc, node, glyph, size=12.0, wrap=false, color=p => {
    if enabled() {
      p.text_primary
    } else {
      p.text_disabled
    }
  })
  ui.driver.set_ax_hidden(text, true) |> ignore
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
  let handle = box(ui, sc, root, () => {
    let r = rects().1
    fixed(r.w, r.h, row=!horizontal)
  })
  let part = (middle : Bool) => {
    let r = rects().1
    let length = if horizontal { r.h } else { r.w }
    let edge = (length / 4.0).min(24.0)
    let size = if middle { length - 2.0 * edge } else { edge }
    if horizontal {
      fixed(r.w, size, center=true)
    } else {
      fixed(size, r.h, center=true)
    }
  }
  let nudge = (step : Double, glyph : String, direction : String) => {
    let next = () => clamp(value() + step)
    button(
      ui,
      sc,
      handle,
      () => part(false),
      () => glyph,
      () => "\{direction} first pane, \{label}",
      () => next() != value(),
      () => on_resize(next()),
    )
  }
  nudge(-0.05, "−", "Shrink")
  let grip = box(ui, sc, handle, () => part(true))
  nudge(0.05, "+", "Grow")
  let line = box(ui, sc, grip, () => {
    let r = rects().1
    if horizontal {
      fixed(2.0, r.h.min(28.0))
    } else {
      fixed(r.w.min(28.0), 2.0)
    }
  })
  line.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: ui.palette.get().text_muted, })
  })
  ui.driver.set_ax_hidden(line, true) |> ignore
  interactive(ui, grip, () => true)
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
  ui.driver.on_drag(grip, ev => {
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
