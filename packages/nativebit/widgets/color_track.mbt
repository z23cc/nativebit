///|
fn color_keys(
  adjust : (Double) -> Unit,
  vertical : (Double) -> Unit,
  edge~ : (Double) -> Unit = adjust,
) -> Array[(UInt32, () -> Unit)] {
  let keys = [
    (@engine.chord_key(0U, @engine.vk_home), () => edge(-1)),
    (@engine.chord_key(0U, @engine.vk_end), () => edge(1)),
    (@engine.chord_key(0U, @engine.vk_page_up), () => vertical(0.1)),
    (@engine.chord_key(0U, @engine.vk_page_down), () => vertical(-0.1)),
  ]
  for mod in [0U, @engine.mod_shift] {
    let step = if mod == 0U { 0.01 } else { 0.1 }
    keys.push((@engine.chord_key(mod, @engine.vk_left), () => adjust(-step)))
    keys.push((@engine.chord_key(mod, @engine.vk_right), () => adjust(step)))
    keys.push((@engine.chord_key(mod, @engine.vk_down), () => vertical(-step)))
    keys.push((@engine.chord_key(mod, @engine.vk_up), () => vertical(step)))
  }
  keys
}

///|
fn color_description(ui : Ui, ch : ColorChannel, v : Double) -> String {
  let unit = match ch {
    Hue => "°"
    Saturation | Lightness | Brightness | Alpha => "%"
    _ => ""
  }
  ch.name(ui) + " " + slider_default_format(v) + unit
}

///|
fn Ui::color_space_before(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  grow : () -> Float,
) -> Unit {
  let node = self.add_box(sc, parent, 0UL)
  node.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    flex_grow: grow(),
  })
}

///|
fn Ui::color_track(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  picker : ColorPicker,
  space : ColorSpace,
  ch : ColorChannel,
  second : ColorChannel?,
  vertical : Bool,
  width : Float,
  height : Float,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key)
  let enabled = picker.enabled
  let read = () => picker.channels(space)
  let area = second is Some(_)
  let y = second.unwrap_or(ch)
  let id = node.id()
  sc.on_cleanup(() => picker.end_for(id, false))
  node.bind_layout(() => {
    ..@engine.LayoutStyle::default()
    .with_w(Pt(width))
    .with_max_w(Pct(100))
    .with_h(Pt(height)),
    direction: Row,
    flex_shrink: 0,
  })
  // Remove moving coordinates from the canvas dependency.
  let fixed = sc.memo(() => {
    if !area && ch == Hue && (space == Hsl || space == Hsb) {
      return ColorChannels::{
        space,
        x: 0,
        y: 100,
        z: if space == Hsl {
          50
        } else {
          100
        },
        alpha: 100,
      }
    }
    let v = read().put(ch, 0)
    let v = if area { v.put(y, 0) } else { v }
    if ch == Alpha || y == Alpha {
      v
    } else {
      { ..v, alpha: 100, }
    }
  })
  node.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      opacity: if enabled() {
        1
      } else {
        0.45
      },
      bg: if enabled() {
        let c = picker.value()
        @nb.Color::rgb(c.r(), c.g(), c.b())
      } else {
        self.palette.get().bg_input
      },
    })
  })
  self.driver.bind_canvas(node, size => {
    let base = fixed.get()
    color_pixels(size, slider?=if area { None } else { Some(vertical) }, (
      fx,
      fy,
    ) => {
      let v = base.at(ch, if vertical { fy } else { fx })
      (if area { v.at(y, fy) } else { v }).to_color()
    })
  })
  let fx = () => {
    if vertical {
      0.5F
    } else {
      Float::from_double(read().fraction(ch))
    }
  }
  let fy = () => {
    if vertical || area {
      1.0F - Float::from_double(read().fraction(y))
    } else {
      0.5F
    }
  }
  self.color_space_before(sc, node, fx)
  let strip = self.add_box(sc, node, 0UL)
  strip.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(16)),
    direction: Column,
  })
  self.color_space_before(sc, node, () => 1.0F - fx())
  self.color_space_before(sc, strip, fy)
  let thumb = self.add_box(sc, strip, part_key(key, 0x5448554DUL))
  thumb.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(16)).with_h(Pt(16)),
    border_width: 2,
  })
  thumb.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(255, 255, 255),
      border_color: @nb.Color::rgb(32, 32, 32),
      radius: @nb.Corners::all(8),
    })
  })
  let dot = self.add_box(sc, thumb, 0UL)
  dot.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    flex_grow: 1,
    border_width: 2,
  })
  dot.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      opacity: if enabled() {
        1
      } else {
        0.45
      },
      bg: if enabled() {
        picker.value()
      } else {
        self.palette.get().text_disabled
      },
      border_color: @nb.Color::rgb(255, 255, 255),
      radius: @nb.Corners::all(6),
    })
  })
  self.color_space_before(sc, strip, () => 1.0F - fy())
  let step = (axis : ColorChannel, d : Double) => {
    picker.step(() => {
      let v = read()
      v.at(axis, v.fraction(axis) + d)
    })
  }
  let bind = (target : @signal.NodeHandle, axis : ColorChannel) => {
    target.bind_control_flags(() => control_flags(enabled(), 0U))
    self.color_focus(target, enabled)
    self.bind_ax_label(sc, target, () => {
      if area {
        label() + " " + axis.name(self)
      } else {
        label()
      }
    })
    sc.effect(() => {
      let v = read()
      self.driver.set_ax_role(
        target,
        Some(Slider(Float::from_double(v.fraction(axis)))),
      )
      |> ignore
      self.driver.set_ax_value(
        target,
        color_description(self, axis, v.get(axis)),
      )
      |> ignore
    })
    self.driver.on_ax_step(
      target,
      n => step(axis, n.to_double() / 100),
      small=0.01,
      large=0.1,
    )
    |> ignore
    self.driver.on_ax_set_range(target, f => {
      picker.step(() => read().at(axis, f.to_double()))
    })
    |> ignore
    self.driver.on_keys(
      target,
      () => {
        guard enabled() else { return [] }
        color_keys(d => step(ch, d), d => step(y, d), edge=d => step(axis, d))
      },
      repeat=arrow_repeats,
    )
    |> ignore
  }
  bind(node, ch)
  if area {
    bind(thumb, y)
  }
  self.driver.on_drag(
    node,
    touch_x=area || !vertical,
    touch_y=area || vertical,
    ev => {
      match ev.phase {
        Cancel => {
          picker.end_for(id, false)
          return
        }
        Down => if !picker.begin(Some(id), Drag) { return }
        Move | Up => if !picker.owns(id) { return }
      }
      if !enabled() {
        picker.end_for(id, false)
        return
      }
      let fx = slider_fraction(ev, false)
      let fy = slider_fraction(ev, true)
      let v = read().at(ch, if vertical { fy } else { fx })
      picker.preview(if area { v.at(y, fy) } else { v })
      if ev.phase is Up {
        picker.end_for(id, true)
      }
    },
  )
  |> ignore
  node
}

///|
/// The first channel increases rightwards, the second upwards.
pub fn Ui::color_area(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  picker : ColorPicker,
  space~ : ColorSpace = Hsb,
  x~ : ColorChannel = Saturation,
  y~ : ColorChannel = Brightness,
  width~ : Float = 240,
  height~ : Float = 144,
) -> @signal.NodeHandle {
  guard x != y && color_space(space, x, b=y) is Some(actual) else {
    let node = self.add_box(sc, parent, key)
    node.bind_control_flags(() => @engine.ctrl_disabled)
    self.driver.set_ax_role(node, Some(Group)) |> ignore
    self.bind_ax_label(sc, node, () => {
      self.word(Incompatible(label), label + " (incompatible channels)")
    })
    return node
  }
  self.color_track(
    sc,
    parent,
    key,
    () => label,
    picker,
    actual,
    x,
    Some(y),
    false,
    width,
    height,
  )
}

///|
/// A vertical track starts at the bottom.
pub fn Ui::color_slider(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  picker : ColorPicker,
  channel : ColorChannel,
  space~ : ColorSpace = Hsb,
  vertical~ : Bool = false,
  length~ : Float = 240,
) -> @signal.NodeHandle {
  self.color_track(
    sc,
    parent,
    key,
    () => label,
    picker,
    color_space(space, channel).unwrap(),
    channel,
    None,
    vertical,
    if vertical {
      22
    } else {
      length
    },
    if vertical {
      length
    } else {
      22
    },
  )
}
