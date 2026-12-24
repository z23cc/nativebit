///|
pub fn Ui::frames(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  read : () -> @signal.FrameSource?,
  alt~ : String,
  layout~ : @engine.LayoutStyle,
  key~ : UInt64 = 0UL,
  fit~ : ImageFit = Contain,
) -> (@signal.NodeHandle, () -> @signal.FrameState) {
  let frame = self.add_box(sc, parent, key, layout={
    ..layout,
    overflow: Clip,
    direction: Column,
    align_items: Start,
    justify_content: Start,
    pad_t: 0,
    pad_l: 0,
    pad_b: 0,
    pad_r: 0,
  })
  let pic = self.add_box(sc, frame, 0UL)
  let box = self.driver.watch_node_size(frame)
  pic.bind_layout(() => {
    let (bw, bh) = box()
    let (w, h) = match read() {
      Some(f) if f.width > 0 && f.height > 0 =>
        fit.size(
          (bw, bh),
          (Float::from_int(f.width), Float::from_int(f.height)),
        )
      _ => (0.0F, 0.0F)
    }
    {
      ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
      flex_shrink: 0,
      margin_l: (bw - w) * 0.5,
      margin_t: (bh - h) * 0.5,
    }
  })
  self.driver.set_ax_role(frame, Some(Image)) |> ignore
  self.driver.set_ax_label(frame, alt) |> ignore
  (frame, self.driver.bind_frames(pic, read))
}
