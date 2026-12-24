///|
priv struct FontSlice {
  first : Char
  last : Char
  load : ((Bytes?) -> Unit) -> Unit
  family : Signal[@engine.FontFamily?]
  mut asked : Bool
}

///|
/// A family shared by the styled paragraphs of a page.
struct FontSlices {
  driver : SceneDriver
  scope : Scope
  slices : Array[FontSlice]
}

///|
pub fn FontSlices::new(driver : SceneDriver, scope : Scope) -> FontSlices {
  { driver, scope, slices: [], }
}

///|
/// Declare inclusive, disjoint ranges before binding the page. Complete a
/// request on the UI thread with one file, or None on failure.
pub fn FontSlices::add(
  self : FontSlices,
  first : Char,
  last : Char,
  load : ((Bytes?) -> Unit) -> Unit,
) -> Bool {
  guard !self.scope.is_disposed() &&
    first <= last &&
    !self.slices.any(s => first <= s.last && last >= s.first) else {
    return false
  }
  self.slices.push({
    first,
    last,
    load,
    family: self.scope.signal(None),
    asked: false,
  })
  true
}

///|
fn FontSlices::resolve(self : FontSlices, ch : Char) -> @engine.FontFamily? {
  guard self.slices.iter().find_first(s => ch >= s.first && ch <= s.last)
    is Some(slice) else {
    return None
  }
  if !slice.asked {
    slice.asked = true
    let mut completed = false
    self.scope
    .graph()
    .untrack(() => {
      (slice.load)(bytes => {
        guard !completed else { return }
        completed = true
        guard !self.scope.is_disposed() && bytes is Some(file) else { return }
        self.driver.register_font([@engine.FontFace::new(file)], done=result => {
          if !self.scope.is_disposed() && result is Ok(font) {
            slice.family.set(Some(font))
          }
        })
      })
    })
  }
  slice.family.get()
}

///|
/// Bind this in styled_text's runs. The base scalar selects a font for
/// the entire grapheme. Pending and failed slices inherit the base style.
pub fn FontSlices::runs(
  self : FontSlices,
  text : String,
) -> Array[@engine.TextRun] {
  let runs = []
  guard !self.scope.is_disposed() else { return runs }
  let mut start = 0
  let mut i = 0
  let mut family = None
  while i < text.length() {
    let next = self.resolve(text[i:].iter().next().unwrap())
    if next != family {
      if family is Some(f) {
        runs.push(@engine.TextRun::new(start, i, family=f))
      }
      family = next
      start = i
    }
    i = @graphemes.next_boundary(text, i)
  }
  if family is Some(f) {
    runs.push(@engine.TextRun::new(start, i, family=f))
  }
  runs
}
