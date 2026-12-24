///|
#derive(Eq, Debug)
pub(all) enum FontError {
  InvalidFont
  UnsupportedFormat
  InvalidFace
  FontLimit
  Unavailable
}

///|
/// One TTF or OTF face. Set max_weight above weight for a variable weight range.
#derive(Eq)
pub struct FontFace {
  priv features : Array[(String, UInt32)]
  priv axes : Array[(String, Float)]
  installed : String?
  bytes : Bytes
  weight : Int32
  max_weight : Int32
  italic : Bool
}

///|
pub fn FontFace::new(
  bytes : Bytes,
  weight~ : Int32 = 400,
  max_weight? : Int32,
  italic~ : Bool = false,
) -> FontFace {
  {
    bytes,
    features: [],
    axes: [],
    installed: None,
    weight,
    max_weight: max_weight.unwrap_or(weight),
    italic,
  }
}

///|
pub fn FontFace::installed(name : String) -> FontFace {
  { ..FontFace::new(b""), installed: Some(name), }
}

///|
/// Register a variant once and use its family on the paragraph or on individual runs.
/// Tags are four printable ASCII bytes. Each tag occurs at most once per list.
pub fn FontFace::with_settings(
  self : FontFace,
  features~ : Array[(String, UInt32)] = [],
  axes~ : Array[(String, Float)] = [],
) -> FontFace? {
  let unique = (tags : Array[String]) => {
    let seen = Map([])
    for tag in tags {
      guard tag.length() == 4 &&
        tag.iter().all(c => c is (' '..<='~')) &&
        !seen.contains(tag) else {
        return false
      }
      seen[tag] = ()
    }
    true
  }
  guard features.length() + axes.length() <= 64 &&
    axes.all(a => a.1.is_finite()) &&
    unique(features.map(f => f.0)) &&
    unique(axes.map(a => a.0)) else {
    return None
  }
  Some({ ..self, features: features.copy(), axes: axes.copy(), })
}

///|
/// Registration only. Pairs of tag (big endian, top bit for axes) and value.
pub fn FontFace::setting_words(self : FontFace) -> FixedArray[UInt32] {
  let out = []
  let add = (tag : String, kind : UInt32, value : UInt32) => {
    let mut key = 0U
    for c in tag {
      key = (key << 8) | c.to_int().reinterpret_as_uint()
    }
    out.push(key | kind)
    out.push(value)
  }
  for (tag, n) in self.features {
    add(tag, 0U, n)
  }
  for (tag, x) in self.axes {
    add(tag, 0x80000000U, x.reinterpret_as_uint())
  }
  FixedArray::from_array(out[:])
}

///|
/// Family spelling for the same application's canvas and SVG outline provider.
pub fn FontFamily::outline_name(self : FontFamily) -> String {
  match self {
    Ui => "system-ui"
    Mono => "monospace"
    App(id) => "nb-app-" + id.slot.to_string()
  }
}

///|
pub type FontResult = Result[FontFamily, FontError]

///|
priv struct FamilyLoad {
  faces : Array[FontFace]
  callbacks : Array[(FontResult) -> Unit]
  slot : UInt32
  mut result : Result[Unit, FontError]?
  mut visible : Bool
}

///|
/// A host stages a whole family under a private slot. Publication is a separate frame boundary.
struct FontBook {
  prepare : (UInt32, Array[FontFace], (Result[Unit, FontError]) -> Unit) -> Unit
  publish : () -> Unit
  loads : Array[FamilyLoad]
  ready : Array[FamilyLoad]
  mut bytes : Int32
  mut count : Int32
}

///|
pub fn FontBook::new(
  prepare~ : (UInt32, Array[FontFace], (Result[Unit, FontError]) -> Unit) -> Unit,
  publish~ : () -> Unit,
) -> FontBook {
  { prepare, publish, loads: [], ready: [], bytes: 0, count: 0, }
}

///|
/// Replay observes the same publication boundary without consulting installed fonts.
pub fn FontBook::deterministic(shaper : DeterministicMetricsShaper) -> FontBook {
  FontBook::new(prepare=(_, _, finish) => finish(Ok(())), publish=() => {
    shaper.bump_font_epoch() |> ignore
  })
}

///|
fn font_word(bytes : Bytes, at : Int32) -> UInt32 {
  (bytes[at].to_uint() << 24) |
  (bytes[at + 1].to_uint() << 16) |
  (bytes[at + 2].to_uint() << 8) |
  bytes[at + 3].to_uint()
}

///|
/// Bound the sfnt directory and every referenced range before invoking a host parser.
fn check_font(bytes : Bytes) -> FontError? {
  guard bytes.length() >= 4 else { return Some(InvalidFont) }
  match font_word(bytes, 0) {
    0x774F4646U | 0x774F4632U | 0x74746366U => return Some(UnsupportedFormat)
    0x00010000U | 0x4F54544FU => ()
    _ => return Some(InvalidFont)
  }
  guard bytes.length() >= 12 else { return Some(InvalidFont) }
  let n = bytes[4].to_int() * 256 + bytes[5].to_int()
  let start = 12 + n * 16
  guard n <= 4095 && start <= bytes.length() else { return Some(InvalidFont) }
  let mut required = 0
  for i in 0..<n {
    let pos = 12 + i * 16
    let at = font_word(bytes, pos + 8).reinterpret_as_int()
    let len = font_word(bytes, pos + 12).reinterpret_as_int()
    guard at >= start && len >= 0 && len <= bytes.length() - at else {
      return Some(InvalidFont)
    }
    match font_word(bytes, pos) {
      0x68656164U if len >= 54 => required = required | 1 // head
      0x6D617870U if len >= 6 => required = required | 2 // maxp
      0x636D6170U if len >= 4 => required = required | 4 // cmap
      _ => ()
    }
  }
  if required == 7 {
    None
  } else {
    Some(InvalidFont)
  }
}

///|
/// Keep Ui until done succeeds. Identical requests share one load, including while pending.
pub fn FontBook::register(
  self : FontBook,
  faces : Array[FontFace],
  done~ : (FontResult) -> Unit,
) -> Unit {
  guard !faces.is_empty() else { return done(Err(InvalidFace)) }
  guard faces.length() <= 32 else { return done(Err(FontLimit)) }
  let mut size = 0
  for i, f in faces {
    guard f.weight >= 1 && f.max_weight >= f.weight && f.max_weight <= 1000 else {
      return done(Err(InvalidFace))
    }
    for j in 0..<i {
      let other = faces[j]
      if f.italic == other.italic &&
        f.weight <= other.max_weight &&
        other.weight <= f.max_weight {
        return done(Err(InvalidFace))
      }
    }
    if f.bytes.length() > 33554432 || f.bytes.length() > 67108864 - size {
      return done(Err(FontLimit))
    }
    if f.installed is Some(name) {
      if faces.length() != 1 ||
        name.is_empty() ||
        name.length() > 255 ||
        name.has_prefix("nb-app-") {
        return done(Err(InvalidFace))
      }
    } else if check_font(f.bytes) is Some(e) {
      return done(Err(e))
    }
    size += f.bytes.length()
  }
  for load in self.loads {
    if faces == load.faces {
      if load.visible {
        done(Ok(App({ slot: load.slot, })))
      } else {
        load.callbacks.push(done)
      }
      return
    }
  }
  if self.bytes + size > 67108864 || self.count + faces.length() > 32 {
    return done(Err(FontLimit))
  }
  let mut slot = 1U
  while self.loads.any(l => l.slot == slot) {
    slot += 1U
  }
  let load : FamilyLoad = {
    faces: faces.copy(),
    callbacks: [done],
    slot,
    result: None,
    visible: false,
  }
  self.loads.push(load)
  self.bytes += size
  self.count += faces.length()
  (self.prepare)(slot, faces.copy(), r => {
    if load.result is None {
      load.result = Some(r)
      self.ready.push(load)
    }
  })
}

///|
pub fn FontBook::ready(self : FontBook) -> Bool {
  !self.ready.is_empty()
}

///|
/// Host-only. Move the epoch once, before running application callbacks. Reentrant requests
/// join the next frame.
pub fn FontBook::flush(self : FontBook) -> Bool {
  guard self.ready() else { return false }
  let batch = self.ready.copy()
  self.ready.clear()
  let changed = batch.any(l => l.result is Some(Ok(_)))
  if changed {
    (self.publish)()
  }
  for load in batch {
    let result : FontResult = match load.result.unwrap() {
      Ok(_) => {
        load.visible = true
        Ok(App({ slot: load.slot, }))
      }
      Err(e) => {
        self.loads.retain(l => l.slot != load.slot)
        self.count -= load.faces.length()
        for f in load.faces {
          self.bytes -= f.bytes.length()
        }
        Err(e)
      }
    }
    for done in load.callbacks {
      done(result)
    }
    load.callbacks.clear()
  }
  changed
}
