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

///|
fn parse_hex(s : StringView) -> @nb.Color? {
  let n = s.length()
  guard n == 3 || n == 4 || n == 6 || n == 8 else { return None }
  let bytes = [0, 0, 0, 255]
  let stride = if n < 5 { 1 } else { 2 }
  for i = 0; i < n / stride; i = i + 1 {
    let mut v = 0
    for j = 0; j < stride; j = j + 1 {
      let k = s[i * stride + j].to_int()
      if k >= 48 && k <= 57 {
        v = v * 16 + k - 48
      } else if k >= 97 && k <= 102 {
        v = v * 16 + k - 87
      } else {
        return None
      }
    }
    bytes[i] = if stride == 1 { v * 17 } else { v }
  }
  Some(@nb.Color::rgba(bytes[0], bytes[1], bytes[2], bytes[3]))
}

///|
fn color_number(s : StringView) -> Double? {
  for ch in s {
    match ch {
      '0'..<='9' | '+' | '-' | '.' | 'e' => ()
      _ => return None
    }
  }
  let v = @string.parse_double(s) catch { _ => return None }
  if v.is_finite() {
    Some(v)
  } else {
    None
  }
}

///|
fn color_component(s : StringView, scale : Double, hue : Bool) -> Double? {
  if hue {
    for
      unit in [
        ("deg", 1.0),
        ("turn", 360.0),
        ("grad", 0.9),
        ("rad", 180.0 / @math.PI),
      ] {
      if s.strip_suffix(unit.0[:]) is Some(v) {
        guard color_number(v) is Some(n) else { return None }
        let angle = n * unit.1
        return if angle.is_finite() { Some(color_angle(angle)) } else { None }
      }
    }
    return color_number(s).map(color_angle)
  }
  if s.strip_suffix("%") is Some(v) {
    return color_number(v).map(n => n / 100 * scale)
  }
  color_number(s)
}

///|
fn parse_channels(text : String) -> ColorChannels? {
  let s = text.trim().to_lower()
  if s.strip_prefix("#") is Some(hex) {
    return parse_hex(hex).map(c => ColorChannels::from_color(c, Rgb))
  }
  guard s.strip_suffix(")") is Some(body) else { return None }
  guard body.split("(").collect() is [name, args] else { return None }
  let space : ColorSpace = match name.to_owned() {
    "rgb" | "rgba" => Rgb
    "hsl" | "hsla" => Hsl
    "hsb" => Hsb
    "oklch" => Oklch
    "oklab" => Oklab
    _ => return None
  }
  let parts : Array[StringView] = []
  if args.contains(",") {
    for v in args.split(",") {
      parts.push(v.trim())
    }
  } else {
    let sections = args.split("/").collect()
    guard sections.length() <= 2 else { return None }
    let mut rest = sections[0].trim()
    while !rest.is_empty() {
      let mut i = 0
      while i < rest.length() && rest[i] > 32 {
        i = i + 1
      }
      guard i > 0 else { return None }
      parts.push(rest[:i])
      rest = rest[i:].trim()
    }
    guard parts.length() == 3 else { return None }
    if sections.length() == 2 {
      parts.push(sections[1].trim())
    }
  }
  guard parts.length() == 3 || parts.length() == 4 else { return None }
  let hsv = space == Hsl || space == Hsb
  let lab = space == Oklch || space == Oklab
  guard color_component(parts[0], if lab { 1 } else { 255 }, hsv) is Some(x) else {
    return None
  }
  guard color_component(
      parts[1],
      if lab {
        0.4
      } else if hsv {
        100
      } else {
        255
      },
      false,
    )
    is Some(y) else {
    return None
  }
  guard color_component(
      parts[2],
      if lab {
        0.4
      } else if hsv {
        100
      } else {
        255
      },
      space == Oklch,
    )
    is Some(z) else {
    return None
  }
  guard (if parts.length() == 4 {
      color_component(parts[3], 1, false)
    } else {
      Some(1.0)
    })
    is Some(a) else {
    return None
  }
  Some({
    space,
    x: if lab {
      color_unit(x) * 100
    } else if hsv {
      x
    } else {
      color_unit(x / 255) * 255
    },
    y: if space == Oklch {
      y.max(0)
    } else if lab {
      y
    } else if hsv {
      color_unit(y / 100) * 100
    } else {
      color_unit(y / 255) * 255
    },
    z: if lab {
      z
    } else if hsv {
      color_unit(z / 100) * 100
    } else {
      color_unit(z / 255) * 255
    },
    alpha: color_unit(a) * 100,
  })
}

///|
/// Read hex or a comma- or space-separated functional color.
pub fn parse_color(text : String) -> @nb.Color? {
  parse_channels(text).map(v => v.to_color())
}
