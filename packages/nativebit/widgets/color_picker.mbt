///|
/// A CSS field submits on Return or blur. Numeric fields also preview valid input.
pub fn Ui::color_field(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  picker : ColorPicker,
  channel? : ColorChannel,
  space~ : ColorSpace = Hsb,
  format~ : ColorFormat = Hex,
  width~ : Float = 180,
  show_label~ : Bool = true,
) -> @signal.NodeHandle {
  let enabled = picker.enabled
  let axis = channel
  let space = if axis is Some(ch) {
    color_space(space, ch).unwrap()
  } else {
    space
  }
  let show = () => {
    match axis {
      // The picker keeps the exact coordinate. A field rounds what it shows.
      Some(ch) =>
        color_decimal(
          picker.channels(space).get(ch),
          scale=if ch is (Chroma | LabA | LabB) { 10000 } else { 100 },
        )
      None =>
        match format {
          Hex | ShortHex => format_color(picker.value(), format~)
          _ => channel_text(picker.channels(format.space()), format, false)
        }
    }
  }
  let graph = sc.graph()
  let buffer = @signal.TextBuffer::new(sc, initial=graph.untrack(show))
  let field = self.text_input(
    sc,
    parent,
    key,
    buffer,
    label~,
    enabled~,
    show_label~,
    width~,
    show_clear=false,
    layout=l => { ..l, flex_shrink: 1, },
  )
  let id = field.id()
  let reset = () => {
    if !sc.is_disposed() {
      buffer.set_text(graph.untrack(show)) |> ignore
    }
  }
  let sync = () => {
    if enabled() && buffer.is_dirty() && !buffer.is_composing() {
      picker.draft(id, buffer.text(), space, axis, reset)
    }
  }
  let finish = () => {
    if !buffer.is_composing() {
      sync()
      picker.end_for(id, true)
    }
  }
  sc.on_cleanup(() => picker.end_for(id, true))
  let shown = sc.memo(show)
  sc.effect(() => {
    let text = shown.get()
    buffer.display() |> ignore
    if !enabled() {
      graph.untrack(() => {
        picker.end_for(id, false)
        if buffer.is_dirty() || buffer.text() != text {
          reset()
        }
      })
    } else if !buffer.is_composing() {
      if buffer.is_dirty() {
        graph.untrack(sync)
      } else if text != buffer.text() {
        graph.untrack(reset)
      }
    }
  })
  self.on_leave(sc, field, enabled, finish)
  self.driver.on_keys(
    field,
    () => {
      guard enabled() else { return [] }
      let keys = [(return_chord(), finish)]
      buffer.display() |> ignore
      if buffer.is_dirty() {
        keys.push(
          (
            @engine.chord_key(0U, @engine.vk_escape),
            () => {
              picker.end_for(id, false)
              reset()
            },
          ),
        )
      }
      if axis is Some(ch) {
        let adjust = (delta : Double) => {
          if !buffer.is_composing() {
            picker.step(() => {
              let v = picker.channels(space)
              v.at(ch, v.fraction(ch) + delta)
            })
            reset()
          }
        }
        for pair in color_keys(adjust, adjust) {
          if !buffer.is_dirty() ||
            (
              pair.0 != @engine.chord_key(0U, @engine.vk_home) &&
              pair.0 != @engine.chord_key(0U, @engine.vk_end)
            ) {
            keys.push(pair)
          }
        }
      }
      keys
    },
    repeat=arrow_repeats,
  )
  |> ignore
  field
}

///|
/// A compact editor with optional presets and host sampling.
pub fn Ui::color_picker(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  picker : ColorPicker,
  swatches~ : () -> Array[@nb.Color] = () => [],
  alpha~ : Bool = true,
  pick? : ((@nb.Color?) -> Unit) -> Unit,
  width~ : Float = 240,
) -> @signal.NodeHandle {
  let group = self.add_box(sc, parent, key)
  group.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(width)).with_max_w(Pct(100)),
    direction: Column,
    gap: 10,
    flex_shrink: 0,
  })
  self.driver.set_ax_role(group, Some(Group)) |> ignore
  self.driver.set_ax_label(group, label) |> ignore
  let area = () => self.word(Color, "Color")
  self.color_track(
    sc,
    group,
    part_key(key, 1UL),
    area,
    picker,
    Hsb,
    Saturation,
    Some(Brightness),
    false,
    width,
    144,
  )
  |> ignore
  let channels : Array[ColorChannel] = if alpha { [Hue, Alpha] } else { [Hue] }
  for i, axis in channels {
    let track = part_key(key, 2UL + i.to_uint64())
    self.color_track(
      sc,
      group,
      track,
      () => axis.name(self),
      picker,
      Hsb,
      axis,
      None,
      false,
      width,
      22,
    )
    |> ignore
  }
  let row = self.row(sc, group, gap=8)
  self.color_swatch(sc, row, part_key(key, 4UL), () => picker.value()) |> ignore
  let field = self.color_field(
    sc,
    row,
    part_key(key, 5UL),
    "",
    picker,
    width=width - 40,
    show_label=false,
  )
  self.bind_ax_label(sc, field, () => self.word(CssColor, "CSS color"))
  @signal.show_in(
    sc,
    group,
    () => {
      // As in `color_swatches`: the app may grow the same array in on_commit.
      picker.value() |> ignore
      !swatches().is_empty()
    },
    child => {
      let holder = self.new_box(child, part_key(key, 8UL))
      let presets = self.color_swatches(
        child,
        holder,
        part_key(key, 6UL),
        "",
        picker,
        swatches,
      )
      self.bind_ax_label(child, presets, () => self.word(Presets, "Presets"))
      holder
    },
  )
  if pick is Some(sample) {
    self.button(
      sc,
      group,
      part_key(key, 7UL),
      () => self.word(PickFromScreen, "Pick from screen"),
      () => {
        sample(result => {
          if !sc.is_disposed() && result is Some(c) {
            picker.choose(c)
          }
        })
      },
      enabled=picker.enabled,
    )
    |> ignore
  }
  group
}

///|
/// Open a picker anchored to a button.
pub fn Ui::color_button(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  picker : ColorPicker,
  swatches~ : () -> Array[@nb.Color] = () => [],
  alpha~ : Bool = true,
  pick? : ((@nb.Color?) -> Unit) -> Unit,
) -> @signal.NodeHandle {
  let opened = sc.signal(false)
  let button = self.button(
    sc,
    parent,
    key,
    () => label + "  " + format_color(picker.value()),
    () => opened.set(!opened.peek()),
    enabled=picker.enabled,
    layout=l => { ..l, gap: 8, },
  )
  let chip = self.color_swatch(
    sc,
    button,
    part_key(key, 10UL),
    () => picker.value(),
    size=16,
  )
  self.driver.set_ax_hidden(chip, true) |> ignore
  sc.effect(() => if !(picker.enabled)() && opened.get() { opened.set(false) })
  self.popover(
    sc,
    part_key(key, 8UL),
    button,
    () => opened.get() && (picker.enabled)(),
    (owner, panel) => {
      self.color_picker(
        owner,
        panel,
        part_key(key, 9UL),
        label,
        picker,
        swatches~,
        alpha~,
        pick?,
      )
      |> ignore
    },
    _ => opened.set(false),
    width=() => 272,
    autofocus=true,
    label~,
  )
  |> ignore
  button
}
