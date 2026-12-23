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
  let axis = channel.map(c => space.axis(c))
  let show = () => {
    match axis {
      Some(ch) => color_decimal(picker.channels(space).get(ch))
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
  )
  let reset = () => buffer.set_text(graph.untrack(show)) |> ignore
  let last : Ref[(String, ColorChannels)?] = Ref(None)
  let preview = () => {
    let text = buffer.text()
    if last.val is Some((prior, _)) && prior == text {
      return
    }
    if axis is Some(ch) && color_number(text[:]) is Some(n) {
      let v = picker.channels(space).put(ch, n)
      last.val = Some((text, v))
      picker.apply(v, false)
    }
  }
  let finish = () => {
    guard enabled() && buffer.is_dirty() && !buffer.is_composing() else {
      return
    }
    if axis is Some(_) {
      preview()
      if last.val is Some((_, v)) {
        (picker.commit)(v.to_color())
      }
    } else if parse_channels(buffer.text()) is Some(v) {
      picker.apply(v, true)
    }
    last.val = None
    reset()
  }
  let shown = sc.memo(show)
  sc.effect(() => {
    let text = shown.get()
    buffer.display() |> ignore
    if !buffer.is_composing() {
      if !buffer.is_dirty() {
        if text != buffer.text() {
          graph.untrack(reset)
        }
      } else if enabled() {
        graph.untrack(preview)
      }
    }
  })
  self.on_leave(sc, field, enabled, finish)
  self.driver.on_keys(
    field,
    () => {
      guard enabled() else { return [] }
      let keys = [(return_chord(), finish)]
      if axis is Some(ch) {
        let adjust = (delta : Double) => {
          if !buffer.is_composing() {
            let v = picker.channels(space)
            picker.apply(v.at(ch, v.fraction(ch) + delta), true)
            last.val = None
            reset()
          }
        }
        for pair in color_keys(adjust, adjust) {
          keys.push(pair)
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
  swatches~ : Array[@nb.Color] = [],
  pick? : ((@nb.Color?) -> Unit) -> Unit,
  width~ : Float = 240,
) -> @signal.NodeHandle {
  let group = self.add_box(sc, parent, key)
  group.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(width)),
    direction: Column,
    gap: 10,
    flex_shrink: 0,
  })
  self.driver.set_ax_role(group, Some(Group)) |> ignore
  self.driver.set_ax_label(group, label) |> ignore
  self.color_area(sc, group, part_key(key, 1UL), "Color", picker, width~)
  |> ignore
  self.color_slider(
    sc,
    group,
    part_key(key, 2UL),
    "Hue",
    picker,
    Hue,
    length=width,
  )
  |> ignore
  self.color_slider(
    sc,
    group,
    part_key(key, 3UL),
    "Alpha",
    picker,
    Alpha,
    length=width,
  )
  |> ignore
  let row = self.row(sc, group, gap=8)
  self.color_swatch(sc, row, part_key(key, 4UL), () => picker.value()) |> ignore
  self.color_field(
    sc,
    row,
    part_key(key, 5UL),
    "CSS color",
    picker,
    width=width - 40,
    show_label=false,
  )
  |> ignore
  if !swatches.is_empty() {
    self.color_swatches(
      sc,
      group,
      part_key(key, 6UL),
      "Presets",
      picker,
      swatches,
    )
    |> ignore
  }
  if pick is Some(sample) {
    self.button(
      sc,
      group,
      part_key(key, 7UL),
      () => "Pick from screen",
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
  swatches~ : Array[@nb.Color] = [],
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
  )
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
