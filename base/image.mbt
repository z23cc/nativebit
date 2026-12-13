///|
/// The caller reports load state and owns the lifetime of any ready surface.
pub(all) enum ImageSource {
  Loading
  Failed
  Ready(@engine.SurfaceRef)
}

///|
/// Render an externally managed image at a fixed size in points. A loading,
/// failed, or invalid source paints a `theme.bg_input` placeholder at that size.
/// The same background backs a ready surface if it cannot be drawn or leaves
/// some of the image box uncovered.
///
/// Fit defaults to `Stretch` and also supports `TopLeft1to1`. Intrinsic sizing,
/// contain/cover, custom alignment, image decoding, and texture upload are
/// unsupported. A ready surface uses the surface renderer without a border or
/// shadow. Source alpha defaults to premultiplied.
/// Supply meaningful `alt` for the existing AX `StaticText` role. Set
/// `decorative=true` to hide the image from accessibility.
pub fn[Msg] image(
  source : ImageSource,
  w_pt : Float,
  h_pt : Float,
  theme : Theme,
  alt~ : String,
  fit~ : @engine.SurfaceFit = Stretch,
  straight_alpha~ : Bool = false,
  decorative~ : Bool = false,
) -> @element.Element[Msg] {
  let node = match source {
    Ready(ref_) if ref_.is_valid() =>
      @element.surface(
        ref_,
        w_pt,
        h_pt,
        fit~,
        straight_alpha~,
        bg=theme.bg_input,
      )
    Loading | Failed | Ready(_) =>
      @element.div()
      .w_pt(@nb.sanitize_float(w_pt).max(0.0))
      .h_pt(@nb.sanitize_float(h_pt).max(0.0))
      .flex_shrink(0.0)
      .bg(theme.bg_input)
  }
  if decorative {
    node.ax_hidden()
  } else {
    node.ax(role=StaticText, label=alt)
  }
}
