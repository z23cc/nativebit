///|
pub using @nb {contrast_ratio, parse_color, type ColorChannels, type ColorSpace}

///|
#derive(Eq, Debug)
pub(all) enum ColorFormat {
  Hex
  ShortHex
  Rgb
  Rgba
  Hsl
  Hsla
  Hsb
  Oklch
  Oklab
}

///|
/// CSS text keeps the seven decimals that restore every sRGB byte.
fn color_decimal(n : Double, scale~ : Double = 10000000) -> String {
  let v = (n * scale).round() / scale
  if v == v.round() {
    v.to_int().to_string()
  } else {
    v.to_string()
  }
}

///|
fn color_hex(c : @nb.Color, short : Bool) -> String {
  let bytes = [c.r(), c.g(), c.b()]
  if c.a() != 255 {
    bytes.push(c.a())
  }
  let compact = short && bytes.iter().all(n => n % 17 == 0)
  let mut out = "#"
  for n in bytes {
    if !compact {
      out += (n / 16).to_string(radix=16)
    }
    out += (n % 16).to_string(radix=16)
  }
  out
}

///|
fn ColorFormat::space(self : ColorFormat) -> ColorSpace {
  match self {
    Hsl | Hsla => Hsl
    Hsb => Hsb
    Oklch => Oklch
    Oklab => Oklab
    _ => Rgb
  }
}

///|
fn channel_text(
  v : ColorChannels,
  format : ColorFormat,
  legacy : Bool,
) -> String {
  let comma = legacy || format == Rgba || format == Hsla
  let sep = if comma { ", " } else { " " }
  let x = color_decimal(v.x)
  let y = color_decimal(v.y)
  let z = color_decimal(v.z)
  let alpha = v.alpha < 100 || format == Rgba || format == Hsla
  let tail = if alpha {
    (if comma { ", " } else { " / " }) + color_decimal(v.alpha / 100)
  } else {
    ""
  }
  let (name, body) = match v.space {
    Rgb => (if comma && alpha { "rgba" } else { "rgb" }, x + sep + y + sep + z)
    Hsl | Hsb =>
      (
        if v.space == Hsb {
          "hsb"
        } else if comma && alpha {
          "hsla"
        } else {
          "hsl"
        },
        x + sep + y + "%" + sep + z + "%",
      )
    Oklch | Oklab =>
      (
        if v.space == Oklch {
          "oklch"
        } else {
          "oklab"
        },
        x + "%" + sep + y + sep + z,
      )
  }
  name + "(" + body + tail + ")"
}

///|
/// Short hex expands when a byte cannot be abbreviated.
pub fn format_color(
  color : @nb.Color,
  format~ : ColorFormat = Hex,
  legacy~ : Bool = false,
) -> String {
  match format {
    Hex | ShortHex => color_hex(color, format == ShortHex)
    _ =>
      channel_text(
        ColorChannels::from_color(color, format.space()),
        format,
        legacy,
      )
  }
}
