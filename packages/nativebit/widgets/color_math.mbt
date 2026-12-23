///|
/// Channels are in display units, including alpha in percent.
#derive(Eq, Debug)
pub(all) enum ColorSpace {
  Rgb
  Hsl
  Hsb
  Oklch
  Oklab
}

///|
#derive(Eq, Debug)
pub(all) struct ColorChannels {
  space : ColorSpace
  x : Double
  y : Double
  z : Double
  alpha : Double
}

///|
fn color_unit(v : Double) -> Double {
  if v > 1 {
    1
  } else if v > 0 {
    v
  } else {
    0
  }
}

///|
fn color_angle(v : Double) -> Double {
  v - 360 * (v / 360).floor()
}

///|
fn color_linear(v : Double) -> Double {
  if v <= 0.04045 {
    v / 12.92
  } else {
    @math.pow((v + 0.055) / 1.055, 2.4)
  }
}

///|
fn color_gamma(v : Double) -> Double {
  if v <= 0.0031308 {
    12.92 * v
  } else {
    1.055 * @math.pow(v, 1 / 2.4) - 0.055
  }
}

///|
fn color_byte(v : Double) -> Int32 {
  (color_unit(v) * 255).round().to_int()
}

///|
fn luminance(c : @nb.Color) -> Double {
  0.2126 * color_linear(c.r().to_double() / 255) +
  0.7152 * color_linear(c.g().to_double() / 255) +
  0.0722 * color_linear(c.b().to_double() / 255)
}

///|
/// WCAG contrast between two opaque sRGB colors.
pub fn contrast_ratio(a : @nb.Color, b : @nb.Color) -> Double {
  let x = luminance(a) + 0.05
  let y = luminance(b) + 0.05
  if x > y {
    x / y
  } else {
    y / x
  }
}

///|
/// Convert straight sRGB bytes to editable channels.
pub fn ColorChannels::from_color(
  c : @nb.Color,
  space : ColorSpace,
) -> ColorChannels {
  let r = c.r().to_double() / 255
  let g = c.g().to_double() / 255
  let b = c.b().to_double() / 255
  let alpha = c.a().to_double() * 100 / 255
  match space {
    Rgb =>
      {
        space,
        x: c.r().to_double(),
        y: c.g().to_double(),
        z: c.b().to_double(),
        alpha,
      }
    Hsl | Hsb => {
      let hi = r.max(g).max(b)
      let lo = r.min(g).min(b)
      let d = hi - lo
      let h = if d == 0 {
        0.0
      } else if hi == r {
        color_angle(60.0 * (g - b) / d)
      } else if hi == g {
        120.0 + 60 * (b - r) / d
      } else {
        240.0 + 60 * (r - g) / d
      }
      let l = (hi + lo) / 2
      let s = if d == 0 {
        0.0
      } else if space == Hsb {
        d / hi
      } else {
        d / (1.0 - (2.0 * l - 1).abs())
      }
      {
        space,
        x: h,
        y: s * 100,
        z: if space == Hsb {
          hi * 100
        } else {
          l * 100
        },
        alpha,
      }
    }
    Oklch | Oklab => {
      let r = color_linear(r)
      let g = color_linear(g)
      let b = color_linear(b)
      let l = @math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
      let m = @math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
      let s = @math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
      let x = (0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s) * 100
      let a = 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s
      let bb = 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s
      if r == g && g == b {
        { space, x, y: 0, z: 0, alpha, }
      } else if space == Oklab {
        { space, x, y: a, z: bb, alpha, }
      } else {
        {
          space,
          x,
          y: @math.hypot(a, bb),
          z: color_angle(@math.atan2(bb, a) * 180 / @math.PI),
          alpha,
        }
      }
    }
  }
}

///|
fn lab_rgb(light : Double, a : Double, b : Double) -> (Double, Double, Double) {
  let l = light + 0.3963377774 * a + 0.2158037573 * b
  let m = light - 0.1055613458 * a - 0.0638541728 * b
  let s = light - 0.0894841775 * a - 1.291485548 * b
  let l = l * l * l
  let m = m * m * m
  let s = s * s * s
  (
    4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
    -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s,
  )
}

///|
fn in_gamut(v : Double) -> Bool {
  v >= -0.0000005 && v <= 1.0000005
}

///|
/// Reduce chroma along a constant lightness and hue ray.
fn mapped_rgb(
  light : Double,
  a : Double,
  b : Double,
) -> (Double, Double, Double) {
  let mut rgb = lab_rgb(light, a, b)
  if !in_gamut(rgb.0) || !in_gamut(rgb.1) || !in_gamut(rgb.2) {
    let mut lo = 0.0
    let mut hi = 1.0
    rgb = (light * light * light, light * light * light, light * light * light)
    for i = 0; i < 22; i = i + 1 {
      let mid = (lo + hi) / 2
      let sample = lab_rgb(light, a * mid, b * mid)
      if in_gamut(sample.0) && in_gamut(sample.1) && in_gamut(sample.2) {
        lo = mid
        rgb = sample
      } else {
        hi = mid
      }
    }
  }
  (color_gamma(rgb.0), color_gamma(rgb.1), color_gamma(rgb.2))
}

///|
/// Round only at the sRGB boundary.
pub fn ColorChannels::to_color(self : ColorChannels) -> @nb.Color {
  let { space, x, y, z, alpha, } = self
  let (r, g, b) = match space {
    Rgb => (x / 255, y / 255, z / 255)
    Hsb | Hsl => {
      let h = color_angle(x) / 60
      let v = color_unit(z / 100)
      let c = color_unit(y / 100) *
        (if space == Hsb { v } else { 1.0 - (2.0 * v - 1).abs() })
      let m = if space == Hsb { v - c } else { v - c / 2 }
      let t = c * (1.0 - (h - 2.0 * (h / 2).floor() - 1).abs()) + m
      let p = c + m
      match h.to_int() {
        0 => (p, t, m)
        1 => (t, p, m)
        2 => (m, p, t)
        3 => (m, t, p)
        4 => (t, m, p)
        _ => (p, m, t)
      }
    }
    Oklab => mapped_rgb(color_unit(x / 100), y, z)
    Oklch => {
      let rad = z * @math.PI / 180
      mapped_rgb(color_unit(x / 100), y * @math.cos(rad), y * @math.sin(rad))
    }
  }
  @nb.Color::rgba(
    color_byte(r),
    color_byte(g),
    color_byte(b),
    color_byte(alpha / 100),
  )
}
