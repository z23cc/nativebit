///|
#derive(Eq, Debug)
pub(all) enum TextLineStyle {
  Solid
  Dotted
  Dashed
  Wavy
  Double
}

///|
#derive(Eq, Debug)
priv struct RunLine {
  kind : TextLineStyle
  width : Float
  color : @nb.Color?
}

///|
/// Nonpositive or non-finite thickness chooses the font's default.
pub fn TextRun::with_underline(
  self : TextRun,
  kind : TextLineStyle,
  thickness~ : Float = 0,
  color? : @nb.Color,
) -> TextRun {
  text_ops.place = place_styled_slot
  {
    ..self,
    attrs: self.attrs | RunUnderlineBit,
    under: Some({ kind, width: @nb.sanitize_float(thickness), color, }),
  }
}

///|
pub fn TextRun::with_strikethrough(
  self : TextRun,
  kind : TextLineStyle,
  thickness~ : Float = 0,
  color? : @nb.Color,
) -> TextRun {
  text_ops.place = place_styled_slot
  {
    ..self,
    attrs: self.attrs | RunStrikeBit,
    through: Some({ kind, width: @nb.sanitize_float(thickness), color, }),
  }
}

///|
fn push_line(
  out : Array[OverlayQuad],
  left : Float,
  right : Float,
  y : Float,
  thick : Float,
  ink : @nb.Color,
  line : RunLine?,
  budget : Int32,
) -> Int32 {
  guard line is Some({ kind, width, color, }) else {
    out.push({ rect: @nb.Rect::new(left, y, right - left, thick), color: ink, })
    return budget
  }
  if color is Some(c) && c.a() == 0 {
    return budget
  }
  let color = color.unwrap_or(ink)
  let width = if width > 0 { width.clamp(min=0.25, max=128) } else { thick }
  let add = (x : Float, y : Float, w : Float) => {
    out.push({ rect: @nb.Rect::new(x, y, w, width), color, })
  }
  match kind {
    Solid | Double => {
      add(left, y, right - left)
      if kind is Double {
        add(left, y + 2 * width, right - left)
      }
      budget
    }
    _ => {
      let dash = match kind {
        Dotted => width
        Dashed => 3 * width
        _ => 2 * width
      }
      let pitch = if kind is Wavy { dash } else { dash + width }
      let mut x = left
      let mut dy : Float = 0
      let mut n = budget
      while x < right && n > 0 {
        add(x, y + dy, min_f(dash, right - x))
        if kind is Wavy {
          dy = width - dy
        }
        x += pitch
        n -= 1
      }
      n
    }
  }
}
