///|
priv enum Blend {
  Normal
  Plus
  Multiply
  Screen
  Overlay
  Darken
  Lighten
  Dodge
  Burn
  HardLight
  SoftLight
  Difference
  Exclusion
  Hue
  Saturation
  Color
  Luminosity
}

///|
fn blend_mode(s : String) -> Blend {
  match s {
    "plus-lighter" => Plus
    "multiply" => Multiply
    "screen" => Screen
    "overlay" => Overlay
    "darken" => Darken
    "lighten" => Lighten
    "color-dodge" => Dodge
    "color-burn" => Burn
    "hard-light" => HardLight
    "soft-light" => SoftLight
    "difference" => Difference
    "exclusion" => Exclusion
    "hue" => Hue
    "saturation" => Saturation
    "color" => Color
    "luminosity" => Luminosity
    _ => Normal
  }
}

///|
/// Put `p` with weight `k` over `under` in this mode. Both are premultiplied.
fn Blend::mix(mode : Blend, under : Pixel, p : Pixel, k : Double) -> Pixel {
  let a = p.a / 255 * k
  let b = under.a / 255
  let rest = { b: p.b * k, g: p.g * k, r: p.r * k, a: p.a * k, }
  let over = (s : Double, d : Double, f : Double) => {
    s * (1 - b) + d * (1 - a) + a * b * f * 255
  }
  let alpha = rest.a + under.a * (1 - a)
  if mode is Plus {
    return {
      b: rest.b + under.b,
      g: rest.g + under.g,
      r: rest.r + under.r,
      a: rest.a + under.a,
    }
  }
  if a <= 0 || b <= 0 {
    return {
      b: over(rest.b, under.b, 0),
      g: over(rest.g, under.g, 0),
      r: over(rest.r, under.r, 0),
      a: alpha,
    }
  }
  let s = (rest.r / (a * 255), rest.g / (a * 255), rest.b / (a * 255))
  let d = (under.r / under.a, under.g / under.a, under.b / under.a)
  let f = match mode {
    Hue => with_light(with_range(s, range(d)), light(d))
    Saturation => with_light(with_range(d, range(s)), light(d))
    Color => with_light(s, light(d))
    Luminosity => with_light(d, light(s))
    _ =>
      (mode.channel(d.0, s.0), mode.channel(d.1, s.1), mode.channel(d.2, s.2))
  }
  {
    b: over(rest.b, under.b, f.2),
    g: over(rest.g, under.g, f.1),
    r: over(rest.r, under.r, f.0),
    a: alpha,
  }
}

///|
/// One channel of a separable mode, `d` below and `s` above.
fn Blend::channel(mode : Blend, d : Double, s : Double) -> Double {
  match mode {
    Multiply => s * d
    Screen => s + d - s * d
    Overlay => Blend::HardLight.channel(s, d)
    Darken => s.min(d)
    Lighten => s.max(d)
    Dodge => if d <= 0 { 0 } else if s >= 1 { 1 } else { (d / (1 - s)).min(1) }
    Burn =>
      if d >= 1 {
        1
      } else if s <= 0 {
        0
      } else {
        1.0 - ((1.0 - d) / s).min(1)
      }
    HardLight =>
      if s <= 0.5 {
        2 * s * d
      } else {
        2 * s - 1 + d - (2 * s - 1) * d
      }
    SoftLight =>
      if s <= 0.5 {
        d - (1 - 2 * s) * d * (1 - d)
      } else {
        let g = if d <= 0.25 { ((16.0 * d - 12) * d + 4) * d } else { d.sqrt() }
        d + (2.0 * s - 1) * (g - d)
      }
    Difference => (s - d).abs()
    Exclusion => s + d - 2 * s * d
    _ => s
  }
}

///|
type Rgb = (Double, Double, Double)

///|
fn light(c : Rgb) -> Double {
  0.3 * c.0 + 0.59 * c.1 + 0.11 * c.2
}

///|
fn range(c : Rgb) -> Double {
  c.0.max(c.1).max(c.2) - c.0.min(c.1).min(c.2)
}

///|
/// The color moved to a lightness, and towards gray where a channel would leave its range.
fn with_light(c : Rgb, l : Double) -> Rgb {
  let d = l - light(c)
  let c = (c.0 + d, c.1 + d, c.2 + d)
  let low = c.0.min(c.1).min(c.2)
  let high = c.0.max(c.1).max(c.2)
  let near = (v : Double) => {
    let v = if low < 0 { l + (v - l) * l / (l - low) } else { v }
    if high > 1 {
      l + (v - l) * (1 - l) / (high - l)
    } else {
      v
    }
  }
  (near(c.0), near(c.1), near(c.2))
}

///|
fn with_range(c : Rgb, s : Double) -> Rgb {
  let low = c.0.min(c.1).min(c.2)
  let k = range(c)
  let f = (v : Double) => if k > 0 { (v - low) * s / k } else { 0.0 }
  (f(c.0), f(c.1), f(c.2))
}
