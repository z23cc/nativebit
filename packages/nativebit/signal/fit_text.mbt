///|
/// Fit an unpadded text node to its assigned width, or both dimensions
/// when wrapping. The parent supplies the dimensions, never the trial text.
pub fn SceneDriver::fit_text(
  self : SceneDriver,
  node : NodeHandle,
  size~ : Float,
  min_scale~ : Float,
) -> Unit {
  guard size > 0 &&
    size.is_finite() &&
    node.is_alive() &&
    physical_equal(self.scene, node.scene()) else {
    return
  }
  let min = if min_scale.is_finite() && min_scale > 0 {
    min_scale.min(1)
  } else {
    1
  }
  let mut last : (String, @engine.TextStyle, Float, Float, UInt32)? = None
  self.on_layout(node, _ => {
    guard self.text_shaper is Some(shaper) &&
      self.scene.layout_rect(node.id()) is Some(rect) &&
      self.scene.text_of(node.id()) is Some((text, style)) else {
      return false
    }
    let w = rect.w.max(0)
    let h = if style.wrap { rect.h.max(0) } else { -1 }
    let epoch = shaper.font_epoch()
    guard last != Some((text, style, w, h, epoch)) else { return false }
    let fits = (trial : Float) => {
      let s = { ..style, font_size_pt: trial, }
      let req = @engine.StyledText::new(
        text,
        s,
        if style.wrap {
          w
        } else {
          -1
        },
      )
      let p = shaper.shape_styled(req)
      shaper.release_shape(p.shape_id)
      let height = if style.format.line_height > 0 {
        Float::from_int(p.lines.length()) * trial * style.format.line_height
      } else {
        p.height_pt
      }
      p.width_pt <= w && (h < 0 || height <= h)
    }
    let mut lo = size * min
    let mut hi = size
    if fits(size) {
      lo = size
    } else {
      for _ in 0..<12 {
        if hi - lo <= 0.015625 {
          break
        }
        let mid = (lo + hi) / 2
        if fits(mid) {
          lo = mid
        } else {
          hi = mid
        }
      }
    }
    let next = { ..style, font_size_pt: lo, }
    last = Some((text, next, w, h, epoch))
    guard style != next else { return false }
    self.layout_hook().remeasure = true
    self.scene.set_text_style(node.id(), next)
  })
  |> ignore
}
