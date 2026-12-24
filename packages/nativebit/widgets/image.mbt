///|
/// How a picture fills its box. Its shape is kept except by `Fill`.
#derive(Eq, Debug)
pub(all) enum ImageFit {
  /// All of the picture, as large as fits.
  Contain
  /// All of the box; what sticks out is cut off, equally on both sides.
  Cover
  /// Stretched to the box.
  Fill
  /// Not scaled: one image pixel per point, centred and cut off. CSS calls it
  /// `none`; a case of that name would hide `Option`'s in this package.
  Natural
}

///|
fn ImageFit::size(
  self : ImageFit,
  box : (Float, Float),
  image : (Float, Float),
) -> (Float, Float) {
  let (bw, bh) = box
  let (iw, ih) = image
  guard bw > 0.0 && bh > 0.0 && iw > 0.0 && ih > 0.0 else { return (0.0, 0.0) }
  let scaled = fn(k : Float) { (iw * k, ih * k) }
  match self {
    Contain => scaled((bw / iw).min(bh / ih))
    Cover => scaled((bw / iw).max(bh / ih))
    Fill => box
    Natural => image
  }
}

///|
/// A picture from a file. `source` is a tracked read: bytes
/// (`ImageSource::bytes` or `Data`), a key of the cache, or a loader. See
/// `@signal.SceneDriver::bind_image` for decoding, `cache` and `max_side`.
///
/// `layout` sizes the box. A side it leaves `Auto` follows the picture: from
/// the other side by the picture's shape, or from its own size when both are,
/// one image pixel per point. With a greatest width it keeps its shape when it
/// has to be narrower. The box has that size as soon as the file is
/// there, before the picture is decoded. `radius` rounds the box and what is in
/// it.
///
/// An SVG file is drawn as sharp as the box needs it, once the window can draw them
/// (`docs/images.md`).
///
/// `matrix` adjusts only the image, leaving its placeholder and the cached pixels untouched.
/// Web entries enable it with the boxEffects option.
/// `alt` says what the picture shows, for assistive technology; `""` marks one
/// that only decorates. While it loads, and when it cannot be shown, the box is
/// filled in the input colour, with the `alt` text after a failure;
/// `placeholder` draws something else instead. It is built once while loading
/// and once per error, and never called with `Shown`.
pub fn Ui::image(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  source : () -> @signal.ImageSource,
  alt~ : String,
  matrix? : () -> @engine.PictureMatrix,
  pixelated~ : Bool = false,
  fit~ : ImageFit = Contain,
  radius~ : Float = 0.0,
  placeholder? : (@signal.Scope, @signal.ImageStatus) -> @signal.NodeHandle,
  cache? : @signal.ImageCache,
  max_side? : Int32,
  key~ : UInt64 = 0UL,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  let driver = self.driver
  let frame = self.add_box(sc, parent, key, layout~)
  let picture = self.add_box(sc, frame, 0UL)
  if matrix is Some(compute) {
    picture
    .scope()
    .effect(() => {
      picture.scene().set_picture_matrix(picture.id(), compute()) |> ignore
    })
  }
  let box = driver.watch_node_size(frame)
  let mut fitted = () => (0.0F, 0.0F)
  let status = driver.bind_image(
    picture,
    source,
    cache?,
    max_side?,
    pixelated~,
    frame~,
    auto_size=layout.w() is Auto || layout.h() is Auto,
    size=() => fitted(),
  )
  let natural = sc.memo(() => {
    match status() {
      Shown(info) | Loading(Some(info)) =>
        (Float::from_int(info.width_px), Float::from_int(info.height_px))
      _ => (0.0, 0.0)
    }
  })
  fitted = () => fit.size(box(), natural.get())
  let waiting = sc.memo(() => !(status() is Shown(_)))
  bind_picture_layout(frame, layout, box, () => natural.get())
  picture.bind_layout(() => {
    let (bw, bh) = box()
    let (w, h) = fitted()
    // Out of the placeholder's way until there is something to show.
    guard !waiting.get() && w > 0.0 && h > 0.0 else {
      return @engine.LayoutStyle::default().with_w(Pt(0.0)).with_h(Pt(0.0))
    }
    {
      ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
      flex_shrink: 0.0,
      margin_l: (bw - w) * 0.5,
      margin_t: (bh - h) * 0.5,
    }
  })
  let radius = @nb.sanitize_float(radius).max(0.0)
  if radius > 0.0 {
    self.scene().set_control_flags(frame.id(), @engine.ctrl_clip_rounded)
    |> ignore
  }
  let plain = placeholder is None
  frame.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: if plain && waiting.get() {
        self.palette.get().bg_input
      } else {
        @nb.Color::transparent()
      },
      radius: @nb.Corners::all(radius),
    })
  })
  self.picture_placeholder(sc, frame, status, alt, placeholder)
  if alt != "" {
    driver.set_ax_role(frame, Some(Image)) |> ignore
    driver.set_ax_label(frame, alt) |> ignore
  }
  frame
}

///|
/// The `alt` text of a picture that cannot be shown, for the eye only: the box
/// already carries it as its label.
fn Ui::image_failed(
  self : Ui,
  sc : @signal.Scope,
  alt : String,
) -> @signal.NodeHandle {
  let node = self.new_box(sc, 0UL, layout={
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
    align_items: Center,
    justify_content: Center,
  })
  if alt != "" {
    self.add_text(
      sc,
      node,
      0UL,
      () => alt,
      size=m => m.label_size_pt,
      color=p => p.text_muted,
      wrap=true,
    )
    |> ignore
  }
  self.driver.set_hidden(node, true) |> ignore
  node
}

///|
/// A box the app draws pixel by pixel: `draw` fills and returns the buffer it is
/// given (`@signal.SceneDriver::bind_canvas`). It runs again when a signal it
/// reads changes, or the box's size in device pixels, while the box can be seen.
///
/// `alt` says what the drawing shows, for assistive technology. `keep=false`
/// holds no pixels while the box is out of sight.
pub fn Ui::canvas(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  draw : (@signal.CanvasSize) -> @engine.PixelBuffer,
  alt~ : String = "",
  key~ : UInt64 = 0UL,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
  keep~ : Bool = true,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key, layout~)
  self.driver.bind_canvas(node, draw, keep~)
  self.name_picture(node, alt)
  node
}

///|
fn Ui::name_picture(self : Ui, node : @signal.NodeHandle, alt : String) -> Unit {
  if alt != "" {
    self.driver.set_ax_role(node, Some(Image)) |> ignore
    self.driver.set_ax_label(node, alt) |> ignore
  }
}

///|
/// A box the GPU draws from `effect` (`@signal.SceneDriver::bind_effect`), behind its children.
/// `inputs` is a tracked read of the values the effect asks for, `fps` and `detail` say how often
/// and how finely it is drawn.
///
/// `paint` is what the box shows until the effect is ready and wherever it cannot be drawn, so give
/// it colours, or a gradient, that look intended. Its `radius` cuts the effect too. `alt` is that of
/// `Ui::canvas`.
pub fn Ui::effect(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  effect : @effect.Effect,
  inputs? : () -> Array[@effect.EffectInput],
  fps? : Double,
  detail? : Double,
  paint? : (Palette) -> @engine.PaintStyle,
  alt~ : String = "",
  key~ : UInt64 = 0UL,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  let node = self.surface(sc, parent, layout~, paint?, key~)
  self.driver.bind_effect(node, effect, inputs?, fps?, detail?)
  self.name_picture(node, alt)
  node
}

///|
fn bind_picture_layout(
  frame : @signal.NodeHandle,
  layout : @engine.LayoutStyle,
  box : () -> (Float, Float),
  natural : () -> (Float, Float),
) -> Unit {
  frame.bind_layout(() => {
    let base = {
      ..layout,
      direction: @engine.FlexDirection::Column,
      align_items: @engine.AlignItems::Start,
      justify_content: @engine.JustifyContent::Start,
      overflow: @engine.Overflow::Clip,
      gap: 0.0,
      pad_t: 0.0,
      pad_r: 0.0,
      pad_b: 0.0,
      pad_l: 0.0,
    }
    let (iw, ih) = natural()
    guard iw > 0.0 && ih > 0.0 else { return base }
    match (layout.w(), layout.h()) {
      (Auto, Auto) => {
        // A greatest width that holds the picture in makes it lower too.
        let w = if layout.max_w() is Auto || box().0 <= 0.0 {
          iw
        } else {
          box().0.min(iw)
        }
        base.with_w(Pt(iw)).with_h(Pt(w * ih / iw))
      }
      (_, Auto) => base.with_h(Pt(box().0 * ih / iw))
      (Auto, _) => base.with_w(Pt(box().1 * iw / ih))
      _ => base
    }
  })
}

///|
fn Ui::picture_placeholder(
  self : Ui,
  sc : @signal.Scope,
  frame : @signal.NodeHandle,
  status : () -> @signal.ImageStatus,
  alt : String,
  placeholder : ((@signal.Scope, @signal.ImageStatus) -> @signal.NodeHandle)?,
) -> Unit {
  // A placeholder belongs to the state it was built for: loading is one, and
  // each error another. The key is new each time that changes.
  let state = sc.memo(() => {
    match status() {
      Shown(_) => None
      Loading(_) => Some(None)
      Failed(error) => Some(Some(error))
    }
  })
  let mut built = 0UL
  @signal.for_each_in(
    sc,
    frame,
    () => {
      guard state.get() is Some(_) else { return [] }
      built = built + 1UL
      [built]
    },
    (s, _) => {
      match placeholder {
        Some(build) => build(s, status())
        None =>
          self.image_failed(s, if status() is Failed(_) { alt } else { "" })
      }
    },
  )
}
