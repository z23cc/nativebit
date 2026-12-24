///|
fn no_error() -> String {
  ""
}

///|
/// A labelled text input on a `TextBuffer`. The field is the driver's managed field, so edits,
/// selection, IME and clipboard are the driver's; this adds the chrome around it:
///
/// - `label` names the field for AX and is drawn above it unless `show_label` is false;
/// - a non-empty `error()` marks the field invalid and shows the message below it as its AX
///   error message; clearing it drops both;
/// - `enabled` false draws the field disabled and takes it out of focus and input;
/// - `on_submit` gets the committed text on Return;
/// - `show_clear` adds a × button that empties the field, a no-op while a composition is live.
///
/// Returns the field node.
pub fn Ui::text_input(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  buffer : @signal.TextBuffer,
  label~ : String = "",
  show_label~ : Bool = true,
  error~ : () -> String = no_error,
  enabled~ : () -> Bool = always,
  on_submit? : (String) -> Unit,
  show_clear~ : Bool = false,
  width~ : Float = 260.0,
  input_h~ : Float = 34.0,
  layout~ : (@engine.LayoutStyle) -> @engine.LayoutStyle = identity_layout,
) -> @signal.NodeHandle {
  buffer.keep_history()
  self.text_input_with(
    sc,
    parent,
    key,
    buffer,
    label,
    show_label,
    error,
    enabled,
    on_submit,
    show_clear,
    width,
    input_h,
    layout,
    _ => (),
  )
}

///|
/// `text_input` with controls beside the field: `beside` adds them to the field's row, so the label
/// and the error message span both.
fn Ui::text_input_with(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  buffer : @signal.TextBuffer,
  label : String,
  show_label : Bool,
  error : () -> String,
  enabled : () -> Bool,
  on_submit : ((String) -> Unit)?,
  show_clear : Bool,
  width : Float,
  input_h : Float,
  layout : (@engine.LayoutStyle) -> @engine.LayoutStyle,
  beside : (@signal.NodeHandle) -> Unit,
  caption~ : () -> String = () => label,
) -> @signal.NodeHandle {
  let outer = self.add_box(
    sc,
    parent,
    part_key(key, 0x4F555445UL),
    layout=layout({
      ..@engine.LayoutStyle::default().with_w(Pt(width)),
      direction: Column,
      gap: 4.0,
    }),
  )
  if show_label && label.length() > 0 {
    self.add_text(
      sc,
      outer,
      part_key(key, 0x4C41424CUL),
      caption,
      size=m => m.label_size_pt,
      color=p => p.text_muted,
      layout={
        ..@engine.LayoutStyle::default(),
        flex_shrink: 0.0,
        overflow: Clip,
      },
    )
    |> ignore
  }
  let row = self.add_box(sc, outer, part_key(key, 0x524F5720UL), layout={
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)),
    direction: Row,
    gap: 6.0,
    align_items: Center,
  })
  let has_error = () => !error().is_empty()
  let text_style = () => {
    let p = self.palette.get()
    let style : @engine.TextStyle = {
      ..@engine.TextStyle::default(),
      font_size_pt: self.metrics.get().font_size_pt,
      color: if enabled() {
        p.text_primary
      } else {
        p.text_disabled
      },
      wrap: buffer.is_multiline(),
    }
    style
  }
  let box = field_box(self.metrics.peek().padding_pt).with_h(Pt(input_h))
  let field = self.driver
    .mount_text_field(sc, row, key, buffer, style=text_style(), layout=box)
    .unwrap()
  self.driver.lookup_title(sc, field, () => self.word(LookUp, "Look Up"))
  field.bind_paint(() => {
    let style = self.palette
      .get()
      .input_style(disabled=!enabled(), invalid=has_error())
    Some(style.paint(self.metrics.get().radius(Md)))
  })
  field.bind_style_deltas(() => {
    if enabled() {
      [
        {
          mask: @engine.StateMask::focus_visible(),
          patch: @engine.patch().outline(
            2.0,
            self.palette.get().focus_ring,
            offset_pt=2.0,
          ),
        },
      ]
    } else {
      []
    }
  })
  let scene = self.scene()
  let field_id = field.id()
  let field_flags = @engine.ctrl_focusable |
    @engine.ctrl_text_input |
    @engine.ctrl_editable_text
  sc.effect(() => {
    let style = text_style()
    if scene.is_valid(field_id) {
      scene.set_text_style(field_id, style) |> ignore
    }
  })
  field.bind_control_flags(() => {
    if enabled() {
      field_flags
    } else {
      @engine.ctrl_disabled
    }
  })
  if label.length() > 0 {
    self.bind_ax_label(sc, field, caption)
  }
  if buffer.is_multiline() {
    self.driver.set_ax_role(field, Some(TextArea)) |> ignore
  }
  sc.effect(() => self.driver.set_ax_invalid(field, has_error()) |> ignore)
  if on_submit is Some(submit) {
    self.driver.on_keys(field, () => {
      [(return_chord(), () => submit(buffer.text()))]
    })
    |> ignore
  }
  // Reads the buffer's display so a change of composition wakes whoever asks.
  let composing = () => {
    buffer.display() |> ignore
    buffer.is_composing()
  }
  if show_clear {
    @signal.show_in(sc, row, () => enabled() && !buffer.display().is_empty(), child => {
      let clear = @signal.NodeHandle::box(
        child,
        scene,
        part_key(key, 0x434C4541UL),
        layout={
          ..@engine.LayoutStyle::default().with_w(Pt(28.0)).with_h(Pt(input_h)),
          direction: Row,
          align_items: Center,
          justify_content: Center,
          flex_shrink: 0.0,
          border_width: 1.0,
        },
      )
      clear.bind_paint(() => {
        let p = self.palette.get()
        Some({
          ..@engine.PaintStyle::default(),
          bg: p.bg_elevated,
          border_color: p.border,
          radius: @nb.Corners::all(self.metrics.get().radius_pt),
        })
      })
      clear.bind_style_deltas(() => {
        [
          {
            mask: @engine.StateMask::hover(),
            patch: @engine.patch().bg(self.palette.get().bg_hover),
          },
        ]
      })
      let glyph = @signal.NodeHandle::text(
        child,
        scene,
        part_key(key, 0x58425554UL),
        "×",
        style={
          ..@engine.TextStyle::default(),
          font_size_pt: self.metrics.peek().font_size_pt,
          color: self.palette.peek().text_muted,
          wrap: false,
        },
      )
      clear.append(glyph) |> ignore
      self.bind_text_style(
        child,
        glyph,
        m => m.font_size_pt,
        p => if composing() { p.text_disabled } else { p.text_muted },
        false,
      )
      // Clear keeps its place while the field composes but cannot be pressed.
      clear.bind_control_flags(() => {
        if composing() {
          @engine.ctrl_disabled
        } else {
          0U
        }
      })
      self.driver.on_action(clear, () => {
        if !buffer.is_composing() {
          buffer.set_text("") |> ignore
        }
      })
      |> ignore
      self.bind_ax_label(child, clear, () => self.word(Clear, "Clear"))
      self.driver.set_ax_hidden(glyph, true) |> ignore
      clear
    })
  }
  beside(row)
  @signal.show_in(sc, outer, has_error, child => {
    let msg = self.new_text(
      child,
      part_key(key, 0x4552524FUL),
      error,
      size=m => m.label_size_pt,
      color=p => p.text_error,
      layout={
        ..@engine.LayoutStyle::default(),
        flex_shrink: 0.0,
        overflow: Clip,
      },
    )
    self.driver.set_ax_error_message(msg, Some(field)) |> ignore
    msg
  })
  field
}

///|
pub fn Ui::placeholder(
  self : Ui,
  sc : @signal.Scope,
  field : @signal.NodeHandle,
  text : () -> String,
  color? : () -> @nb.Color,
) -> Unit {
  let hint = self.new_text(
    sc,
    0UL,
    () => self.driver.field_hint(field, text()),
    size=m => m.font_size_pt,
    color=p => if color is Some(read) { read() } else { p.text_muted },
  )
  self.driver.set_ax_hidden(hint, true) |> ignore
  hint.bind_layout(() => {
    let p = self.metrics.get().padding_pt + 1
    { ..@engine.LayoutStyle::default(), pad_l: p, pad_t: p, }
  })
  field.append(hint) |> ignore
}

///|
pub fn Ui::field_colors(
  self : Ui,
  sc : @signal.Scope,
  field : @signal.NodeHandle,
  caret~ : () -> @nb.Color,
  selection~ : () -> @nb.Color,
) -> Unit {
  sc.effect(() => {
    self.driver.style_field(field, {
      ..@engine.TextOverlayStyle::default(),
      caret_color: caret(),
      selection_bg: selection(),
    })
  })
}

///|
fn field_box(p : Float) -> @engine.LayoutStyle {
  {
    ..@engine.LayoutStyle::default(),
    border_width: 1.0,
    pad_l: p,
    pad_r: p,
    pad_t: p,
    pad_b: p,
    flex_grow: 1.0,
  }
}

///|
/// Grow a multiline field up to the last visible line, then reveal the caret by scrolling.
pub fn Ui::grow_lines(
  self : Ui,
  sc : @signal.Scope,
  field : @signal.NodeHandle,
  min~ : Int32,
  max~ : Int32,
) -> Unit {
  let lo = min.max(1)
  let hi = max.max(lo)
  sc.effect(() => {
    let m = self.metrics.get()
    let p = m.padding_pt
    let height = (n : Int32) => {
      @engine.Dim::Pt((p + 1.0) * 2 + Float::from_int(n) * m.font_size_pt * 1.2)
    }
    field.write_layout({
      ..field_box(p).with_min_h(height(lo)).with_max_h(height(hi)),
      overflow: Clip,
    })
    |> ignore
  })
}
