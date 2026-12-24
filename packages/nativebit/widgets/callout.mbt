///|
/// A note in the page: a bar and a tint in `tone`, a title and the text. `build` adds what goes
/// below the text, a link or a button say. With `on_dismiss` a × button asks the caller to take
/// the note away. It is part of the page and announces nothing; for news use `Ui::toast`.
pub fn Ui::callout(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  title : () -> String,
  text~ : () -> String = () => "",
  tone~ : Tone = Info,
  build? : (@signal.NodeHandle) -> Unit,
  on_dismiss? : () -> Unit,
  key~ : UInt64 = 0UL,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key)
  node.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default(),
      direction: Row,
      flex_shrink: 0.0,
      gap: m.space(Md),
      pad_l: m.space(Md),
      pad_r: m.space(Md),
      pad_t: m.space(Md),
      pad_b: m.space(Md),
    }
  })
  node.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: self.palette.get().tone_soft(tone),
      radius: @nb.Corners::all(self.metrics.get().radius(Md)),
    })
  })
  self.driver.set_ax_role(node, Some(Group)) |> ignore
  self.bind_ax_label(sc, node, title)
  let bar = self.add_box(sc, node, 0UL, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(3.0)),
    flex_shrink: 0.0,
  })
  bar.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: self.palette.get().tone(tone),
      radius: @nb.Corners::all(1.5),
    })
  })
  let body = self.add_box(sc, node, 0UL)
  body.bind_layout(() => {
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_grow: 1.0,
    flex_shrink: 1.0,
    gap: self.metrics.get().space(Sm),
  })
  self.heading_block(sc, body, title, text, color=p => p.tone_text(tone), body_color=p => {
    p.text_primary
  })
  if build is Some(build) {
    build(body)
  }
  if on_dismiss is Some(dismiss) {
    let close = self.button(
      sc,
      node,
      self.next_key(),
      () => "×",
      dismiss,
      variant=Ghost,
      layout=l => {
        ..l.with_w(Pt(24.0)).with_h(Pt(24.0)),
        pad_l: 0.0,
        pad_r: 0.0,
        border_width: 0.0,
      },
    )
    self.bind_ax_label(sc, close, () => {
      let name = title()
      self.word(Dismiss(name), "Dismiss \{name}")
    })
  }
  node
}

///|
/// What an empty list or page shows: a title, a line of help and, through `build`, the action
/// that fills it. Centred in its parent's width.
pub fn Ui::empty_state(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  title : () -> String,
  text~ : () -> String = () => "",
  build? : (@signal.NodeHandle) -> Unit,
  key~ : UInt64 = 0UL,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key)
  node.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default(),
      direction: Column,
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0.0,
      gap: m.space(Sm),
      pad_l: m.space(Xl),
      pad_r: m.space(Xl),
      pad_t: m.space(Xl),
      pad_b: m.space(Xl),
    }
  })
  let heading = self.add_text(
    sc,
    node,
    0UL,
    title,
    size=m => m.font_size_pt + 2.0,
    color=p => p.text_primary,
  )
  self.driver.set_ax_role(heading, Some(Heading(2))) |> ignore
  sc.effect(() => {
    self.driver.set_ax_hidden(heading, title().is_empty()) |> ignore
  })
  @signal.show_in(sc, node, () => !text().is_empty(), child => {
    self.new_text(
      child,
      0UL,
      text,
      size=m => m.font_size_pt,
      color=p => p.text_muted,
      wrap=true,
    )
  })
  if build is Some(build) {
    build(node)
  }
  node
}

///|
/// The light that crosses a skeleton from left to right: out of the block at phase 0, past it at
/// `skeleton_light_end`.
fn skeleton_light(under : @nb.Color) -> @engine.BoxFill {
  // The same step in lightness needs far less white over a dark block than over a light one.
  let bright = under.r() + under.g() + under.b() > 384
  let clear = @nb.Color::rgba(255, 255, 255, 0)
  let light = @nb.Color::rgba(255, 255, 255, if bright { 150 } else { 28 })
  @engine.BoxFill::gradient(
    Linear(100.0, [
      { offset: -0.5, color: clear, },
      { offset: -0.25, color: light, },
      { offset: 0.0, color: clear, },
    ]),
  )
}

///|
let skeleton_light_end : Double = 1.5

///|
/// A placeholder block the size of content that is still loading. AX does not see it: say what is
/// loading on the region around it.
///
/// With `motion` a light crosses it, on every skeleton of the window in step, and the window draws
/// frames while one is in view. Without it, or under reduced motion, the block is still and an
/// idle window stays idle.
pub fn Ui::skeleton(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  height_pt~ : Float,
  width_pt? : Float,
  round~ : Bool = false,
  key~ : UInt64 = 0UL,
  motion? : @signal.WorkbenchExt,
) -> @signal.NodeHandle {
  let base = @engine.LayoutStyle::default().with_h(Pt(height_pt))
  let node = self.add_box(sc, parent, key, layout={
    ..(match width_pt {
      Some(w) => base.with_w(Pt(w))
      None => base
    }),
    flex_shrink: 0.0,
  })
  node.bind_paint(() => {
    let bg = self.palette.get().bg_hover
    Some({
      ..@engine.PaintStyle::default(),
      bg,
      fill: if motion is Some(_) {
        skeleton_light(bg)
      } else {
        @engine.BoxFill::none()
      },
      radius: @nb.Corners::all(
        if round {
          height_pt * 0.5
        } else {
          self.metrics.get().radius(Sm)
        },
      ),
    })
  })
  if motion is Some(ext) {
    ext.loop_fill_phase(node, from=0.0, to=skeleton_light_end, period_ms=1800UL)
    |> ignore
  }
  self.driver.set_ax_hidden(node, true) |> ignore
  node
}
