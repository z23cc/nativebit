///|
/// Where a link leads. `Link::new` is the only way to make one, so every link of a document, of a
/// pasted text or of a file has a target that is safe to hand to a browser.
#derive(Debug)
pub struct Link {
  url : String
  title : String
}

///|
/// Many runs share one link, whose address can be long.
pub impl Eq for Link with fn equal(self, other) {
  physical_equal(self, other) ||
  (self.url == other.url && self.title == other.title)
}

///|
/// A link to an http, https or mailto address, or to a relative one, which has no scheme. `None`
/// for any other scheme, and for a target with a space or a control character in it.
pub fn Link::new(url : String, title~ : String = "") -> Link? {
  let url = clean_line(url.trim().to_owned())
  guard !url.is_empty() else { return None }
  // The end of the scheme, once it is known whether there is one.
  let mut scheme : Int32? = None
  for i in 0..<url.length() {
    let unit = url.code_unit_at(i).to_int()
    // Browsers read `\` as `/`.
    if unit <= 0x20 || unit is (0x7F..<=0xA0) || unit == '\\' {
      return None
    }
    if scheme is None {
      if unit == ':' {
        scheme = Some(i)
      } else if unit is ('/' | '?' | '#') {
        scheme = Some(0)
      }
    }
  }
  if scheme is Some(end) &&
    end > 0 &&
    !(url[:end].to_lower() is ("http" | "https" | "mailto")) {
    return None
  }
  Some({ url, title: clean_line(title), })
}

///|
/// Whether the target has a scheme.
pub fn Link::is_absolute(self : Link) -> Bool {
  let head = self.url[:8].to_lower()
  head.has_prefix("http:") ||
  head.has_prefix("https:") ||
  head.has_prefix("mailto:")
}

///|
/// A named color, which the view takes from the theme.
#derive(Eq, Debug)
pub(all) enum Tone {
  Gray
  Red
  Orange
  Yellow
  Green
  Blue
  Purple
  Pink
}

///|
#derive(Eq, Debug)
pub(all) struct Rgb {
  r : Byte
  g : Byte
  b : Byte
}

///|
/// The color of text or of a highlight.
#derive(Eq, Debug)
pub(all) enum Ink {
  Tone(Tone)
  Rgb(Rgb)
}

///|
/// How a piece of text looks. All of it holds together, so none of it has an order.
#derive(Eq, Debug)
pub(all) struct Style {
  bold : Bool
  italic : Bool
  underline : Bool
  strike : Bool
  code : Bool
  link : Link?
  color : Ink?
  highlight : Ink?
}

///|
let plain_style : Style = {
  bold: false,
  italic: false,
  underline: false,
  strike: false,
  code: false,
  link: None,
  color: None,
  highlight: None,
}

///|
pub fn Style::plain() -> Style {
  plain_style
}

///|
/// The styles that are on or off.
#derive(Eq, Debug)
pub(all) enum Mark {
  Bold
  Italic
  Underline
  Strike
  Code
}

///|
pub fn Style::has(self : Style, mark : Mark) -> Bool {
  match mark {
    Bold => self.bold
    Italic => self.italic
    Underline => self.underline
    Strike => self.strike
    Code => self.code
  }
}

///|
pub fn Style::with_mark(self : Style, mark : Mark, on : Bool) -> Style {
  match mark {
    Bold => { ..self, bold: on, }
    Italic => { ..self, italic: on, }
    Underline => { ..self, underline: on, }
    Strike => { ..self, strike: on, }
    Code => { ..self, code: on, }
  }
}

///|
/// A picture by its address, which goes to http or https or is a relative one. It is "" for any
/// other, and the picture is only its `alt` then. The size is in pt from 1 to 100000, `None` for the
/// size it has.
#derive(Eq, Debug)
pub(all) struct Picture {
  url : String
  alt : String
  title : String
  width : Int32?
  height : Int32?
}

///|
pub fn Picture::new(
  url : String,
  alt~ : String = "",
  title~ : String = "",
  width? : Int32,
  height? : Int32,
) -> Picture {
  Picture::{ url, alt, title, width, height, }.cleaned()
}

///|
fn Picture::cleaned(self : Picture) -> Picture {
  {
    url: picture_url(self.url).unwrap_or(""),
    alt: clean_line(self.alt),
    title: clean_line(self.title),
    width: self.width.bind(picture_size),
    height: self.height.bind(picture_size),
  }
}

///|
let max_picture_size : Int32 = 100000

///|
fn picture_size(n : Int32) -> Int32? {
  if n > 0 && n <= max_picture_size {
    Some(n)
  } else {
    None
  }
}

///|
/// The address when a picture may have it.
fn picture_url(url : String) -> String? {
  Link::new(url)
  .filter(link => !link.url[:7].to_lower().has_prefix("mailto:"))
  .map(link => link.url)
}

///|
/// A person, a page or whatever else the app names: `kind` and `id` are the app's, and `label` is
/// what a reader sees.
#derive(Eq, Debug)
pub(all) struct Mention {
  kind : String
  id : String
  label : String
}

///|
/// Something in the text that is no text. It takes one UTF-16 unit, U+FFFC in `Inlines::text`.
#derive(Eq, Debug)
pub(all) enum Atom {
  Picture(Picture)
  Mention(Mention)
}

///|
fn Atom::cleaned(self : Atom) -> Atom {
  match self {
    Picture(p) => Picture(p.cleaned())
    Mention(m) =>
      Mention({
        kind: clean_line(m.kind),
        id: clean_line(m.id),
        label: clean_line(m.label),
      })
  }
}

///|
/// What stands for the atom where there is only text.
pub fn Atom::label(self : Atom) -> String {
  match self {
    Picture(p) => p.alt
    Mention(m) => m.label
  }
}

///|
/// A stretch of one style, or one atom.
#derive(Eq, Debug)
pub struct Run {
  start : Int32
  end : Int32
  style : Style
  atom : Atom?
}

///|
/// The text of a block with its styles and atoms. It has one form only: no run is empty, two runs
/// of text beside each other differ in style, and the text is well-formed UTF-16 without control
/// characters other than tab and the line break, which is a break the author asked for.
///
/// Offsets are UTF-16 units. A function that takes one moves it back when it is inside a surrogate
/// pair.
#derive(Eq, Debug)
struct Inlines {
  text : String
  runs : ReadOnlyArray[Run]
}

///|
let no_inlines : Inlines = { text: "", runs: [], }

///|
/// `text` in one style. Line ends of any kind become `\n`, a lone surrogate becomes U+FFFD, and
/// other control characters and U+FFFC go.
pub fn Inlines::new(text : String, style~ : Style = plain_style) -> Inlines {
  from_clean(clean(text), style)
}

///|
fn from_clean(text : String, style : Style) -> Inlines {
  if text.is_empty() {
    no_inlines
  } else {
    { text, runs: [{ start: 0, end: text.length(), style, atom: None, }], }
  }
}

///|
pub fn Inlines::atom(atom : Atom, style~ : Style = plain_style) -> Inlines {
  {
    text: "\u{FFFC}",
    runs: [{ start: 0, end: 1, style, atom: Some(atom.cleaned()), }],
  }
}

///|
/// The text, with U+FFFC for an atom.
pub fn Inlines::text(self : Inlines) -> String {
  self.text
}

///|
/// The length in UTF-16 units.
pub fn Inlines::length(self : Inlines) -> Int32 {
  self.text.length()
}

///|
pub fn Inlines::is_empty(self : Inlines) -> Bool {
  self.text.is_empty()
}

///|
/// The runs in order. Together they cover the text.
pub fn Inlines::runs(self : Inlines) -> ReadOnlyArray[Run] {
  self.runs
}

///|
/// One text after the other.
pub fn Inlines::concat(parts : Array[Inlines]) -> Inlines {
  let out = InlinesBuilder()
  for part in parts {
    out.add(part, 0, part.length())
  }
  out.done()
}

///|
/// The part between two offsets.
pub fn Inlines::slice(self : Inlines, from : Int32, to : Int32) -> Inlines {
  let from = align_down(self.text, from)
  let to = align_down(self.text, to)
  if from >= to {
    no_inlines
  } else if from == 0 && to == self.length() {
    self
  } else {
    let out = InlinesBuilder()
    out.add(self, from, to)
    out.done()
  }
}

///|
/// The text with a label for each atom.
pub fn Inlines::plain_text(self : Inlines) -> String {
  guard self.runs.iter().any(run => run.atom is Some(_)) else {
    return self.text
  }
  let out = StringBuilder()
  for run in self.runs {
    match run.atom {
      Some(atom) => out.write_string(atom.label())
      None => out.write_view(self.text[run.start:run.end])
    }
  }
  out.to_string()
}

///|
/// Every run between two offsets in the style that `f` makes of its own.
fn Inlines::restyled(
  self : Inlines,
  from : Int32,
  to : Int32,
  f : (Style) -> Style,
) -> Inlines {
  let out = InlinesBuilder()
  for run in self.runs {
    let start = run.start.max(from)
    let end = run.end.min(to)
    if start < end {
      out.text.write_view(self.text[start:end])
      out.push(end - start, f(run.style), run.atom)
    }
  }
  out.done()
}

///|
/// The style of the unit at `offset`, `None` outside the text.
fn Inlines::style_at(self : Inlines, offset : Int32) -> Style? {
  self.run_at(offset).map(run => run.style)
}

///|
/// The run with the unit at `offset`, `None` outside the text.
fn Inlines::run_at(self : Inlines, offset : Int32) -> Run? {
  if offset < 0 || offset >= self.length() {
    None
  } else {
    Some(self.runs[self.run_index(offset)])
  }
}

///|
/// The index of the run with the unit at `offset`, which is in the text.
fn Inlines::run_index(self : Inlines, offset : Int32) -> Int32 {
  let mut low = 0
  let mut high = self.runs.length() - 1
  while low < high {
    let mid = (low + high) / 2
    if self.runs[mid].end <= offset {
      low = mid + 1
    } else {
      high = mid
    }
  }
  low
}

///|
/// Whether nothing would be lost if this were only its text.
fn Inlines::is_plain(self : Inlines) -> Bool {
  match self.runs.length() {
    0 => true
    1 => self.runs[0].style == plain_style && self.runs[0].atom is None
    _ => false
  }
}

///|
/// Puts pieces of clean text together in the one form `Inlines` has.
priv struct InlinesBuilder {
  text : StringBuilder
  runs : Array[Run]
  mut length : Int32
}

///|
fn InlinesBuilder::InlinesBuilder() -> InlinesBuilder {
  { text: StringBuilder(), runs: [], length: 0, }
}

///|
/// Adds a run for `length` units that the caller has written to `text`.
fn InlinesBuilder::push(
  self : InlinesBuilder,
  length : Int32,
  style : Style,
  atom : Atom?,
) -> Unit {
  if length <= 0 {
    return
  }
  let start = self.length
  self.length += length
  let end = self.length
  if atom is None &&
    self.runs.last() is Some(last) &&
    last.atom is None &&
    last.style == style {
    self.runs[self.runs.length() - 1] = { ..last, end, }
  } else {
    self.runs.push({ start, end, style, atom, })
  }
}

///|
/// Adds the part of `part` between two aligned offsets.
fn InlinesBuilder::add(
  self : InlinesBuilder,
  part : Inlines,
  from : Int32,
  to : Int32,
) -> Unit {
  if from >= to {
    return
  }
  self.text.write_view(part.text[from:to])
  let mut i = part.run_index(from)
  while part.runs.get(i) is Some(run) && run.start < to {
    self.push(run.end.min(to) - run.start.max(from), run.style, run.atom)
    i += 1
  }
}

///|
/// Adds text as `Inlines::new` reads it.
fn InlinesBuilder::add_text(
  self : InlinesBuilder,
  text : String,
  style : Style,
) -> Unit {
  let text = clean(text)
  self.text.write_string(text)
  self.push(text.length(), style, None)
}

///|
fn InlinesBuilder::add_atom(
  self : InlinesBuilder,
  atom : Atom,
  style : Style,
) -> Unit {
  self.text.write_char('\u{FFFC}')
  self.push(1, style, Some(atom.cleaned()))
}

///|
fn InlinesBuilder::done(self : InlinesBuilder) -> Inlines {
  if self.length == 0 {
    no_inlines
  } else {
    { text: self.text.to_string(), runs: ReadOnlyArray::from_array(self.runs), }
  }
}

///|
/// Moves an offset into the text and out of a surrogate pair, to its start.
fn align_down(text : String, offset : Int32) -> Int32 {
  let offset = offset.clamp(min=0, max=text.length())
  if splits_pair(text, offset) {
    offset - 1
  } else {
    offset
  }
}

///|
fn splits_pair(text : String, offset : Int32) -> Bool {
  offset > 0 &&
  offset < text.length() &&
  text.code_unit_at(offset).to_int() is (0xDC00..<0xE000) &&
  text.code_unit_at(offset - 1).to_int() is (0xD800..<0xDC00)
}

///|
/// Text as a document holds it. See `Inlines::new`.
fn clean(text : String) -> String {
  let length = text.length()
  let mut fine = true
  for i in 0..<length {
    let unit = text.code_unit_at(i).to_int()
    if unit < 0x20 {
      if unit != '\n' && unit != '\t' {
        fine = false
        break
      }
    } else if unit is (0x7F..<0xA0) ||
      unit is (0x2028..<=0x2029) ||
      unit is (0xD800..<0xE000) ||
      unit == 0xFFFC {
      // Pairs are common and stay, so look at them closer before giving up.
      if unit is (0xD800..<0xDC00) && i + 1 < length && splits_pair(text, i + 1) {
        continue
      }
      if unit is (0xDC00..<0xE000) && splits_pair(text, i) {
        continue
      }
      fine = false
      break
    }
  }
  if fine {
    return text
  }
  let out = StringBuilder(capacity=length)
  let mut kept = 0
  let mut i = 0
  while i < length {
    if clean_unit(text, i) is Some(put) {
      out.write_view(text[kept:i])
      out.write_string(put)
      kept = i + 1
    }
    i += 1
  }
  out.write_view(text[kept:])
  out.to_string()
}

///|
/// What a document has for a unit of a text, one unit or none. `None` when it takes it as it is.
fn clean_unit(text : String, i : Int32) -> String? {
  match text.code_unit_at(i).to_int() {
    '\n' | '\t' => None
    '\r' =>
      if i + 1 < text.length() && text.code_unit_at(i + 1) == '\n' {
        Some("")
      } else {
        Some("\n")
      }
    0x2028 | 0x2029 | 0x85 => Some("\n")
    0xFFFC | 0..<0x20 | 0x7F..<0xA0 => Some("")
    0xD800..<0xDC00 =>
      if splits_pair(text, i + 1) {
        None
      } else {
        Some("\u{FFFD}")
      }
    0xDC00..<0xE000 =>
      if splits_pair(text, i) {
        None
      } else {
        Some("\u{FFFD}")
      }
    _ => None
  }
}

///|
/// Whether a document leaves this UTF-16 unit out when `text` is put in. Of the others each is one
/// unit there.
pub fn leaves_out(text : String, i : Int32) -> Bool {
  clean_unit(text, i) is Some("")
}

///|
/// Clean text in one line.
fn clean_line(text : String) -> String {
  let text = clean(text)
  if text.contains_char('\n') || text.contains_char('\t') {
    text.replace_all(old="\n", new=" ").replace_all(old="\t", new=" ")
  } else {
    text
  }
}
