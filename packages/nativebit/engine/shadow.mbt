///|
/// A box casts at most four shadows. The first in each group lies on top.
#derive(Eq, Debug)
pub struct Shadow {
  color : @nb.Color
  blur_pt : Float
  offset_x_pt : Float
  offset_y_pt : Float
  spread_pt : Float
  inset : Bool
}

///|
pub fn Shadow::new(
  color : @nb.Color,
  blur_pt~ : Float = 0.0,
  offset_x_pt~ : Float = 0.0,
  offset_y_pt~ : Float = 0.0,
  spread_pt~ : Float = 0.0,
  inset~ : Bool = false,
) -> Shadow {
  {
    color,
    blur_pt: max_f(0.0, canonical_float(blur_pt)),
    offset_x_pt: canonical_float(offset_x_pt),
    offset_y_pt: canonical_float(offset_y_pt),
    spread_pt: canonical_float(spread_pt),
    inset,
  }
}

///|
let no_shadow : Shadow = Shadow::new(@nb.Color::transparent())

///|
fn PaintProps::first_shadow(self : PaintProps) -> Shadow {
  if self.shadows.length() > 0 {
    self.shadows[0]
  } else {
    no_shadow
  }
}

///|
fn PaintProps::animate_shadow(
  self : PaintProps,
  first : Shadow,
) -> ReadOnlyArray[Shadow] {
  let a = self.shadows
  match a.length() {
    0 | 1 => [first]
    2 => [first, a[1]]
    3 => [first, a[1], a[2]]
    _ => [first, a[1], a[2], a[3]]
  }
}

///|
fn PacketEncoder::shadow_layers(
  self : PacketEncoder,
  side : SidecarEncoder,
  box : NbQuad,
  layers : ReadOnlyArray[Shadow],
  inset : Bool,
  sx : Float,
  sy : Float,
  opacity : Float,
  clip : PixelClip,
) -> Unit {
  let scale = if sx < sy { sx } else { sy }
  for i = layers.length().min(4) - 1; i >= 0; i = i - 1 {
    let sh = layers[i]
    if sh.inset != inset {
      continue
    }
    let spread = canonical_float(sh.spread_pt * scale).clamp(
      min=-16777216.0,
      max=16777216.0,
    )
    let q = sanitize_quad(
      {
        ..box,
        fill: @nb.Color::transparent(),
        border: @nb.Color::transparent(),
        shadow: sh.color,
        shadow_offset_x: sh.offset_x_pt * sx,
        shadow_offset_y: sh.offset_y_pt * sy,
        shadow_blur: sh.blur_pt * scale,
      },
      opacity,
    )
    if q.shadow.a() == 0 || q.w <= 0.0 || q.h <= 0.0 {
      continue
    }
    let (x, y, r, b) = quad_paint_extents_px_d(q)
    let pad = if inset { 0.0 } else { max_f(0.0, spread).to_double() }
    if clip.intersects(x - pad, y - pad, r + pad, b + pad) {
      let ord = self.push_isolated_quad(q)
      side.req_caps = side.req_caps | host_cap_shadow
      side.entries.push(ShadowLayer(ord.reinterpret_as_uint(), spread, inset))
    }
  }
}

///|
fn PaintProps::needs_shadow_layers(self : PaintProps) -> Bool {
  match self.shadows {
    [] => false
    [sh] => sh.inset || sh.spread_pt != 0.0
    _ => true
  }
}
