///|
/// A video with a caller-sized viewport. The player owns the clock; read
/// `state()` for reports and call `seek` for a single position change.
pub fn Ui::video(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  port : @signal.MediaPort,
  wish : () -> @signal.MediaWish,
  alt~ : String,
  layout~ : @engine.LayoutStyle,
  key~ : UInt64 = 0UL,
  fit~ : ImageFit = Contain,
  radius~ : Float = 0.0,
  poster? : () -> @signal.ImageSource,
) -> (@signal.NodeHandle, @signal.Media) {
  let frame = self.add_box(sc, parent, key, layout={
    ..layout,
    overflow: Clip,
    direction: Column,
    align_items: Start,
    justify_content: Start,
    pad_t: 0.0,
    pad_r: 0.0,
    pad_b: 0.0,
    pad_l: 0.0,
    gap: 0.0,
  })
  let pic = self.add_box(sc, frame, 0UL)
  let player = self.driver.bind_video(pic, frame, port, wish)
  let box = self.driver.watch_node_size(frame)
  let dims = sc.memo(() => {
    let state = player.state()
    (Float::from_int(state.width), Float::from_int(state.height))
  })
  pic.bind_layout(() => {
    let (bw, bh) = box()
    let (w, h) = fit.size((bw, bh), dims.get())
    let base = @engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h))
    if w <= 0.0 || h <= 0.0 {
      return base
    }
    {
      ..base,
      flex_shrink: 0.0,
      margin_l: (bw - w) * 0.5,
      margin_t: (bh - h) * 0.5,
    }
  })
  let r = @nb.sanitize_float(radius).max(0.0)
  if r > 0.0 {
    self.scene().set_control_flags(frame.id(), @engine.ctrl_clip_rounded)
    |> ignore
  }
  frame.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: self.palette.get().bg_input,
      radius: @nb.Corners::all(r),
    })
  })
  self.driver.set_ax_role(frame, Some(Image)) |> ignore
  sc.effect(() => {
    let label = match player.state().error {
      Some(e) => alt + " — " + e.message()
      None => alt
    }
    self.driver.set_ax_label(frame, label) |> ignore
  })
  @signal.for_each_in(
    sc,
    frame,
    () => {
      let state = player.state()
      if state.error is Some(_) {
        [2UL]
      } else if state.width == 0 {
        [1UL]
      } else {
        []
      }
    },
    (s, key) => {
      let wrap = self.new_box(s, 0UL)
      wrap.bind_layout(() => {
        let (w, h) = box()
        @engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h))
      })
      if key == 1UL && poster is Some(source) {
        self.image(
          s,
          wrap,
          source,
          alt="",
          fit~,
          layout=@engine.LayoutStyle::default()
            .with_w(Pct(100.0))
            .with_h(Pct(100.0)),
        )
        |> ignore
        wrap
      } else {
        wrap.append(
          self.image_failed(
            s,
            player.state().error.map(e => e.message()).unwrap_or(alt),
          ),
        )
        |> ignore
        wrap
      }
    },
  )
  (frame, player)
}
