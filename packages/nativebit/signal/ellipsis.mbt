///|
#derive(Eq, Debug)
pub(all) enum EllipsisSide {
  Start
  Middle
  End
}

///|
/// Elide a single line at grapheme boundaries. For an odd number of visible
/// clusters the suffix wins, keeping more of a filename extension.
fn fit_label(
  text : String,
  side : EllipsisSide,
  fits : (String) -> Bool,
) -> String {
  if fits(text) {
    return text
  }
  if !fits("…") {
    return ""
  }
  let boundaries = [0]
  let mut i = 0
  while i < text.length() {
    i = @graphemes.next_boundary(text, i)
    boundaries.push(i)
  }
  let n = boundaries.length() - 1
  let candidate = (keep : Int32) => {
    let left = match side {
      Start => 0
      Middle => keep / 2
      End => keep
    }
    text[:boundaries[left]].to_owned() +
    "…" +
    text[boundaries[n - keep + left]:].to_owned()
  }
  let mut lo = 0
  let mut hi = n
  while lo + 1 < hi {
    let mid = lo + (hi - lo) / 2
    if fits(candidate(mid)) {
      lo = mid
    } else {
      hi = mid
    }
  }
  candidate(lo)
}

///|
/// Use on a single line with a width supplied by its layout. The accessible
/// name stays whole. Every trial shape is released before the next one.
pub fn SceneDriver::bind_ellipsis(
  self : SceneDriver,
  node : NodeHandle,
  content : () -> String,
  side : EllipsisSide,
  inset~ : Float = 0,
) -> Unit {
  guard node.is_alive() && physical_equal(node.scene(), self.scene) else {
    return
  }
  let mut original = ""
  let mut last : (Float, UInt32, @engine.TextStyle)? = None
  node
  .scope()
  .effect(() => {
    original = content()
    last = None
    self.set_ax_label(node, original) |> ignore
    self.scene.set_text(node.id(), original) |> ignore
  })
  self.on_layout(node, _ => {
    guard self.text_shaper is Some(shaper) &&
      self.scene.layout_rect(node.id()) is Some(rect) &&
      self.scene.text_of(node.id()) is Some((current, style)) else {
      return false
    }
    let w = (rect.w - inset).max(0)
    let key = (w, shaper.font_epoch(), style)
    if last == Some(key) {
      return false
    }
    last = Some(key)
    let label = fit_label(original, side, trial => {
      let p = shaper.shape_styled(@engine.StyledText::new(trial, style, -1))
      shaper.release_shape(p.shape_id)
      p.width_pt <= w
    })
    if label == current {
      return false
    }
    self.layout_hook().remeasure = true
    self.scene.set_text(node.id(), label)
  })
  |> ignore
}
