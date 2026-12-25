///|
/// Composite straight bytes onto opaque checks before storing BGRA.
fn color_pixels(
  size : @signal.CanvasSize,
  slider? : Bool,
  sample : (Double, Double) -> @nb.Color,
) -> @engine.PixelBuffer {
  paint_colors(size.buffer(), size.scale(), slider?, sample)
}

///|
fn paint_colors(
  out : @engine.PixelBuffer,
  scale : Float,
  slider? : Bool,
  sample : (Double, Double) -> @nb.Color,
) -> @engine.PixelBuffer {
  let w = out.width_px
  let h = out.height_px
  let tile = (scale * 5).round().to_int().max(1)
  // Cache straight colours only. The checks still depend on both coordinates.
  let line = match slider {
    Some(true) =>
      Array::makei(h, y => {
        sample(0, 1.0 - y.to_double() / (h - 1).max(1).to_double())
      })
    Some(false) =>
      Array::makei(w, x => sample(x.to_double() / (w - 1).max(1).to_double(), 1))
    None => []
  }
  for y = 0; y < h; y = y + 1 {
    let fy = 1.0 - y.to_double() / (h - 1).max(1).to_double()
    for x = 0; x < w; x = x + 1 {
      let c = match slider {
        Some(vertical) => line[if vertical { y } else { x }]
        None => sample(x.to_double() / (w - 1).max(1).to_double(), fy)
      }
      let a = c.a()
      let base = if (x / tile + y / tile) % 2 == 0 { 246 } else { 185 }
      let bg = base * (255 - a) + 127
      let k = y * out.stride + x * 4
      out.pixels[k] = ((c.b() * a + bg) / 255).to_byte()
      out.pixels[k + 1] = ((c.g() * a + bg) / 255).to_byte()
      out.pixels[k + 2] = ((c.r() * a + bg) / 255).to_byte()
      out.pixels[k + 3] = 255
    }
  }
  out
}

///|
fn Ui::color_focus(
  self : Ui,
  node : @signal.NodeHandle,
  enabled : () -> Bool,
) -> Unit {
  node.bind_style_deltas(() => {
    if enabled() {
      [
        {
          mask: @engine.StateMask::focus_visible(),
          patch: @engine.patch().outline(
            2,
            self.palette.get().focus_ring,
            offset_pt=1,
          ),
        },
      ]
    } else {
      []
    }
  })
}

///|
fn Ui::color_chip(
  self : Ui,
  node : @signal.NodeHandle,
  value : () -> @nb.Color,
) -> Unit {
  node.bind_paint(() => Some({ ..@engine.PaintStyle::default(), bg: value(), }))
  self.driver.bind_canvas(node, size => {
    let c = value()
    color_pixels(size, (_, _) => c)
  })
}

///|
/// Display a non-interactive preview.
pub fn Ui::color_swatch(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  value : () -> @nb.Color,
  size~ : Float = 32,
  label? : String,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key)
  node.bind_layout(() => {
    @engine.LayoutStyle::default().with_w(Pt(size)).with_h(Pt(size))
  })
  self.color_chip(node, value)
  self.driver.set_ax_role(node, Some(Image)) |> ignore
  self.bind_ax_label(sc, node, () => label.unwrap_or(format_color(value())))
  node
}

///|
/// A palette with one roving tab stop and selection by arrow key.
pub fn Ui::color_swatches(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  picker : ColorPicker,
  colors : () -> Array[@nb.Color],
  size~ : Float = 28,
) -> @signal.NodeHandle {
  let group = self.add_box(sc, parent, key)
  group.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Row,
    flex_wrap: true,
    gap: 6,
  })
  self.scene().set_focus_group(group.id(), @engine.focus_group_roving_both)
  |> ignore
  let on = picker.enabled
  group.bind_control_flags(() => if on() { 0U } else { @engine.ctrl_disabled })
  self.driver.set_ax_role(group, Some(RadioGroup)) |> ignore
  self.driver.set_ax_label(group, label) |> ignore
  let source = sc.memo(() => {
    // An app may append to the same recent array in on_commit.
    picker.value() |> ignore
    colors().copy()
  })
  @signal.for_each_in(
    sc,
    group,
    () => source.get().mapi((i, _) => i.to_uint64() + 1UL),
    (child, k) => {
      let index = k.to_int() - 1
      let row = self.new_box(child, part_key(key, k))
      let displayed = Ref(source.peek()[index])
      let active = () => source.get().search(picker.value()) == Some(index)
      child.effect(() => {
        if source.get().get(index) is Some(c) {
          displayed.val = c
          self.driver.set_ax_label(row, format_color(c)) |> ignore
          self.driver.set_ax_role(row, Some(RadioButton(active()))) |> ignore
        }
      })
      row.bind_control_flags(() => {
        control_flags(
          on(),
          @engine.ctrl_roving_choice |
          (if active() { @engine.ctrl_roving_selected } else { 0U }),
        )
      })
      self.driver.on_action(row, () => picker.choose(displayed.val)) |> ignore
      row.bind_layout(() => {
        ..@engine.LayoutStyle::default().with_w(Pt(size)).with_h(Pt(size)),
        border_width: 2,
        pad_t: 2,
        pad_b: 2,
        pad_l: 2,
        pad_r: 2,
      })
      row.bind_paint(() => {
        let p = self.palette.get()
        Some({
          ..@engine.PaintStyle::default(),
          border_color: if active() {
            p.text_primary
          } else {
            p.border
          },
          radius: @nb.Corners::all(4),
        })
      })
      self.color_focus(row, on)
      let chip = self.add_box(child, row, 0UL)
      chip.bind_layout(() => { ..@engine.LayoutStyle::default(), flex_grow: 1, })
      self.color_chip(chip, () => {
        let c = source.get().get(index).unwrap_or(displayed.val)
        if on() {
          c
        } else {
          c.with_opacity(0.4)
        }
      })
      row
    },
  )
  group
}
