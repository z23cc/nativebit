///|
#derive(Eq, Debug)
pub(all) enum ColorChannel {
  Red
  Green
  Blue
  Hue
  Saturation
  Brightness
  Lightness
  Chroma
  LabA
  LabB
  Alpha
}

///|
fn ColorChannel::name(self : ColorChannel) -> String {
  match self {
    Red => "Red"
    Green => "Green"
    Blue => "Blue"
    Hue => "Hue"
    Saturation => "Saturation"
    Brightness => "Brightness"
    Lightness => "Lightness"
    Chroma => "Chroma"
    LabA => "a"
    LabB => "b"
    Alpha => "Alpha"
  }
}

///|
fn ColorChannel::bounds(self : ColorChannel) -> (Double, Double) {
  match self {
    Red | Green | Blue => (0, 255)
    Hue => (0, 360)
    Chroma => (0, 0.4)
    LabA | LabB => (-0.4, 0.4)
    _ => (0, 100)
  }
}

///|
fn ColorSpace::axes(
  self : ColorSpace,
) -> (ColorChannel, ColorChannel, ColorChannel) {
  match self {
    Rgb => (Red, Green, Blue)
    Hsl => (Hue, Saturation, Lightness)
    Hsb => (Hue, Saturation, Brightness)
    Oklch => (Lightness, Chroma, Hue)
    Oklab => (Lightness, LabA, LabB)
  }
}

///|
fn ColorSpace::axis(self : ColorSpace, ch : ColorChannel) -> ColorChannel {
  let (x, y, z) = self.axes()
  if ch == y || ch == z || ch == Alpha {
    ch
  } else {
    x
  }
}

///|
fn ColorChannels::get(self : ColorChannels, ch : ColorChannel) -> Double {
  let (_, y, z) = self.space.axes()
  if ch == Alpha {
    self.alpha
  } else if ch == y {
    self.y
  } else if ch == z {
    self.z
  } else {
    self.x
  }
}

///|
fn ColorChannels::fraction(self : ColorChannels, ch : ColorChannel) -> Double {
  let (low, high) = ch.bounds()
  color_unit((self.get(ch) - low) / (high - low))
}

///|
fn ColorChannels::put(
  self : ColorChannels,
  ch : ColorChannel,
  n : Double,
) -> ColorChannels {
  let (_, y, z) = self.space.axes()
  let (lo, hi) = ch.bounds()
  let v = n.min(hi).max(lo)
  if ch == Alpha {
    { ..self, alpha: v, }
  } else if ch == y {
    { ..self, y: v, }
  } else if ch == z {
    { ..self, z: v, }
  } else {
    { ..self, x: v, }
  }
}

///|
fn ColorChannels::at(
  self : ColorChannels,
  ch : ColorChannel,
  f : Double,
) -> ColorChannels {
  let (low, high) = ch.bounds()
  self.put(ch, low + f * (high - low))
}

///|
/// Keep an edit in every space until its sRGB bytes actually change.
#derive(Eq)
priv struct ColorEdit {
  color : @nb.Color
  values : Array[ColorChannels]
}

///|
fn color_edit(
  c : @nb.Color,
  previous~ : ColorEdit? = None,
  edit~ : ColorChannels? = None,
) -> ColorEdit {
  let spaces : Array[ColorSpace] = [Rgb, Hsl, Hsb, Oklch, Oklab]
  let values = spaces.mapi((i, space) => {
    if edit is Some(e) && e.space == space {
      return e
    }
    let v = ColorChannels::from_color(c, space)
    guard previous is Some(old) else { return v }
    let p = old.values[i]
    let a = if edit is Some(e) { e.alpha } else { v.alpha }
    if old.color.r() == c.r() &&
      old.color.g() == c.g() &&
      old.color.b() == c.b() {
      return { ..p, alpha: a, }
    }
    if c.r() == c.g() && c.g() == c.b() {
      match space {
        Hsb | Hsl =>
          return {
            ..v,
            x: p.x,
            y: if v.z == 0 || (space == Hsl && v.z == 100) {
              p.y
            } else {
              v.y
            },
            alpha: a,
          }
        Oklch => return { ..v, z: p.z, alpha: a, }
        _ => ()
      }
    }
    { ..v, alpha: a, }
  })
  { color: c, values, }
}

///|
/// Share this binding across the parts of one controlled picker.
struct ColorPicker {
  current : @signal.Memo[ColorEdit]
  edits : @signal.Signal[ColorEdit]
  change : (@nb.Color) -> Unit
  commit : (@nb.Color) -> Unit
  enabled : () -> Bool
}

///|
pub fn ColorPicker::new(
  sc : @signal.Scope,
  value : () -> @nb.Color,
  on_change : (@nb.Color) -> Unit,
  on_commit~ : (@nb.Color) -> Unit = _ => (),
  enabled~ : () -> Bool = always,
) -> ColorPicker {
  let edits = sc.signal(color_edit(sc.graph().untrack(value)))
  let current = sc.memo(() => {
    let c = value()
    let e = edits.get()
    if c == e.color {
      e
    } else {
      color_edit(c)
    }
  })
  sc.effect(() => edits.set_if_changed(current.get()) |> ignore)
  { current, edits, change: on_change, commit: on_commit, enabled, }
}

///|
pub fn ColorPicker::value(self : ColorPicker) -> @nb.Color {
  self.current.get().color
}

///|
pub fn ColorPicker::channels(
  self : ColorPicker,
  space : ColorSpace,
) -> ColorChannels {
  self.current.get().values[match space {
    Rgb => 0
    Hsl => 1
    Hsb => 2
    Oklch => 3
    Oklab => 4
  }]
}

///|
fn ColorPicker::send(self : ColorPicker, e : ColorEdit, done : Bool) -> Unit {
  guard (self.enabled)() else { return }
  self.edits.set_if_changed(e) |> ignore
  (self.change)(e.color)
  if done {
    (self.commit)(e.color)
  }
}

///|
fn ColorPicker::apply(
  self : ColorPicker,
  v : ColorChannels,
  done : Bool,
) -> Unit {
  self.send(
    color_edit(v.to_color(), previous=Some(self.current.peek()), edit=Some(v)),
    done,
  )
}

///|
/// Choosing the same swatch must keep coordinates that its bytes cannot express.
fn ColorPicker::choose(self : ColorPicker, color : @nb.Color) -> Unit {
  let current = self.current.peek()
  self.send(
    if current.color == color {
      current
    } else {
      color_edit(color)
    },
    true,
  )
}
