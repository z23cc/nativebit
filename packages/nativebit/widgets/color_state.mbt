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
fn ColorChannel::name(self : ColorChannel, ui : Ui) -> String {
  match self {
    Red => ui.word(Red, "Red")
    Green => ui.word(Green, "Green")
    Blue => ui.word(Blue, "Blue")
    Hue => ui.word(Hue, "Hue")
    Saturation => ui.word(Saturation, "Saturation")
    Brightness => ui.word(Brightness, "Brightness")
    Lightness => ui.word(Lightness, "Lightness")
    Chroma => ui.word(Chroma, "Chroma")
    LabA => "a"
    LabB => "b"
    Alpha => ui.word(Alpha, "Alpha")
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
fn ColorSpace::contains(self : ColorSpace, ch : ColorChannel) -> Bool {
  let (x, y, z) = self.axes()
  ch == Alpha || ch == x || ch == y || ch == z
}

///|
/// Prefer the requested space, then infer a space containing both channels.
fn color_space(
  preferred : ColorSpace,
  a : ColorChannel,
  b~ : ColorChannel = Alpha,
) -> ColorSpace? {
  for space in [preferred, Hsb, Hsl, Rgb, Oklch, Oklab] {
    if space.contains(a) && space.contains(b) {
      return Some(space)
    }
  }
  None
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
  ((self.get(ch) - low) / (high - low)).clamp(min=0, max=1)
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
    let p = if edit is Some(e) &&
      (e.space == Hsl || e.space == Hsb) &&
      (space == Hsl || space == Hsb) &&
      c.r() == c.g() &&
      c.g() == c.b() {
      { ..p, x: e.x, }
    } else {
      p
    }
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
priv enum ColorInput {
  Drag
  Field(ColorChannel?, () -> Unit)
  Step
}

///|
/// One edit per picker starts at the app's held color. Previews call on_change.
/// Commit once with the color the app holds after those calls, only if it differs
/// from the origin. Cancel restores a changed preview even when disabled, without
/// committing. Finish the old edit before reading another origin. A drag excludes
/// keys and AX steps. Release, Return and field blur commit. Escape, drag Cancel,
/// window blur during a drag and disabling cancel. Unmount commits a field and
/// cancels a drag. Equal proposals do not notify the app.
priv struct ColorSession {
  owner : @engine.StableId?
  input : ColorInput
  origin : ColorEdit
  mut draft : String?
  mut previewed : Bool
}

///|
/// Share this binding across the parts of one controlled picker.
struct ColorPicker {
  current : @signal.Memo[ColorEdit]
  edits : @signal.Signal[ColorEdit]
  held : () -> @nb.Color
  mut session : ColorSession?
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
  // Keep a late proposal separate from the last acknowledged coordinates.
  let accepted = Ref(edits.peek())
  let acknowledged = Ref(edits.peek())
  let current = sc.memo(() => {
    let c = value()
    let proposal = edits.get()
    // Consume each proposal once. Returning to its bytes later is an outside edit.
    let pending = !physical_equal(acknowledged.val, proposal)
    if pending && c == proposal.color {
      accepted.val = proposal
      acknowledged.val = proposal
    } else if c != accepted.val.color {
      let rounded_alpha = pending &&
        c.r() == proposal.color.r() &&
        c.g() == proposal.color.g() &&
        c.b() == proposal.color.b()
      if rounded_alpha {
        acknowledged.val = proposal
      }
      accepted.val = color_edit(
        c,
        previous=Some(if rounded_alpha { proposal } else { accepted.val }),
      )
    }
    accepted.val
  })
  let picker : ColorPicker = {
    current,
    edits,
    held: () => sc.graph().untrack(value),
    session: None,
    change: on_change,
    commit: on_commit,
    enabled,
  }
  sc.effect(() => {
    if !enabled() {
      sc.graph().untrack(() => picker.finish(false))
    }
  })
  picker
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
fn ColorPicker::owns(self : ColorPicker, id : @engine.StableId) -> Bool {
  self.session is Some(s) && s.owner == Some(id)
}

///|
fn ColorPicker::preview(self : ColorPicker, v : ColorChannels) -> Unit {
  guard self.session is Some(s) else { return }
  let color = v.to_color()
  let before = (self.held)()
  self.edits.set(
    color_edit(color, previous=Some(self.current.peek()), edit=Some(v)),
  )
  if color != before {
    // An owner may accept this request on a later frame. Compare at finish.
    s.previewed = true
    (self.change)(color)
  }
}

///|
fn ColorPicker::finish(self : ColorPicker, commit : Bool) -> Unit {
  guard self.session is Some(s) else { return }
  let save = commit && (self.enabled)()
  if save &&
    s.input is Field(None, _) &&
    s.draft is Some(text) &&
    ColorChannels::parse(text) is Some(v) {
    self.preview(v)
  }
  self.session = None
  let held = (self.held)()
  if save {
    if held != s.origin.color {
      (self.commit)(held)
    }
  } else {
    self.edits.set(s.origin)
    if s.previewed && held != s.origin.color {
      (self.change)(s.origin.color)
    }
  }
  if s.input is Field(_, reset) {
    reset()
  }
}

///|
fn ColorPicker::end_for(
  self : ColorPicker,
  id : @engine.StableId,
  commit : Bool,
) -> Unit {
  if self.owns(id) {
    self.finish(commit)
  }
}

///|
fn ColorPicker::begin(
  self : ColorPicker,
  owner : @engine.StableId?,
  input : ColorInput,
) -> Bool {
  guard (self.enabled)() else { return false }
  if self.session is Some(s) && s.input is Drag {
    return false
  }
  self.finish(true)
  self.session = Some({
    owner,
    input,
    origin: self.current.peek(),
    draft: None,
    previewed: false,
  })
  true
}

///|
fn ColorPicker::draft(
  self : ColorPicker,
  id : @engine.StableId,
  text : String,
  space : ColorSpace,
  axis : ColorChannel?,
  reset : () -> Unit,
) -> Unit {
  guard self.owns(id) || self.begin(Some(id), Field(axis, reset)) else {
    reset()
    return
  }
  guard self.session is Some(s) && s.draft != Some(text) else { return }
  s.draft = Some(text)
  if axis is Some(ch) && color_text_number(text) is Some(n) {
    self.preview(self.channels(space).put(ch, n))
  }
}

///|
fn ColorPicker::step(self : ColorPicker, update : () -> ColorChannels) -> Unit {
  if self.begin(None, Step) {
    self.preview(update())
    self.finish(true)
  }
}

///|
fn ColorPicker::choose(self : ColorPicker, color : @nb.Color) -> Unit {
  self.step(() => ColorChannels::from_color(color, Rgb))
}

///|
/// A plain finite number, as a channel's own field takes it.
fn color_text_number(text : String) -> Double? {
  let v = @string.parse_double(text) catch { _ => return None }
  // The parser of the core library takes `1_0`.
  if v.is_finite() && !text.contains("_") {
    Some(v)
  } else {
    None
  }
}
