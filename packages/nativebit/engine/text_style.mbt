///|
/// Stroke weight of a face. A host maps it to the nearest weight its font has.
#derive(Eq, Debug)
pub(all) enum FontWeight {
  Regular
  Medium
  Semibold
  Bold
}

///|
/// `Ui` is the host's interface font and `Mono` its fixed-width font.
#derive(Eq, Debug)
pub(all) enum FontFamily {
  Ui
  Mono
  App(FontId)
}

///|
/// Assigned by the application's font registry. Zero is reserved for system families.
#derive(Eq, Debug)
struct FontId {
  slot : UInt32
}

///|
fn family_bits(family : FontFamily) -> UInt32 {
  match family {
    Ui => 0U
    Mono => 8U
    App(id) => id.slot << 24
  }
}

///|
/// Where a line sits inside its paragraph box. `Start` is the left edge.
#derive(Eq, Debug)
pub(all) enum TextAlign {
  Start
  Center
  End
}

///|
/// Everything about a paragraph beyond size, color and wrapping. Build one with
/// `TextStyle::with_format` or `with_family`: only the constructors link the styled layout, so an
/// app whose text is all plain ships none of it.
pub struct TextFormat {
  // Bits 0-3 are the face (weight, italic, mono), 5 is the ellipsis, 6-7 the alignment and the
  // next 16 max_lines. The top byte is the app family slot.
  priv bits : UInt32
  /// Line pitch as a multiple of the font size. `0` keeps the font's own line height.
  line_height : Float
  letter_spacing : Float
  priv runs : TextRuns?
  priv ops : TextOps?
}

///|
const FaceBits : UInt32 = 0xFF00000FU

///|
const EllipsisBit : UInt32 = 0x20U

///|
const AlignBits : UInt32 = 0xC0U

///|
pub fn TextFormat::plain() -> TextFormat {
  default_text_style.format
}

///|
pub impl Eq for TextFormat with fn equal(self, other) {
  match self.ops_with(other) {
    Some(ops) => (ops.equal)(self, other)
    None => true
  }
}

///|
/// The styled layout when either format needs it.
fn TextFormat::ops_with(self : TextFormat, other : TextFormat) -> TextOps? {
  match self.ops {
    None => other.ops
    ops => ops
  }
}

///|
fn same_format(a : TextFormat, b : TextFormat) -> Bool {
  a.bits == b.bits &&
  same_spacing(a, b) &&
  a.line_height == b.line_height &&
  a.letter_spacing == b.letter_spacing &&
  (match (a.runs, b.runs) {
    (Some(a), Some(b)) => a.raw == b.raw
    (Some(runs), None) | (None, Some(runs)) => runs.raw.is_empty()
    (None, None) => true
  })
}

///|
pub impl Debug for TextFormat with fn to_repr(self) {
  Debug::to_repr(
    (
      self.weight(),
      self.italic(),
      self.family(),
      self.align(),
      self.line_height,
      self.letter_spacing,
      self.max_lines(),
      self.ellipsis(),
    ),
  )
}

///|
fn weight_of(bits : UInt32) -> FontWeight {
  match bits & 3U {
    0U => Regular
    1U => Medium
    2U => Semibold
    _ => Bold
  }
}

///|
fn weight_bits(weight : FontWeight) -> UInt32 {
  match weight {
    Regular => 0U
    Medium => 1U
    Semibold => 2U
    Bold => 3U
  }
}

///|
pub fn TextFormat::weight(self : TextFormat) -> FontWeight {
  weight_of(self.bits)
}

///|
pub fn TextFormat::italic(self : TextFormat) -> Bool {
  (self.bits & 4U) != 0U
}

///|
pub fn TextFormat::family(self : TextFormat) -> FontFamily {
  if self.bits >> 24 != 0U {
    App({ slot: self.bits >> 24, })
  } else if (self.bits & 8U) != 0U {
    Mono
  } else {
    Ui
  }
}

///|
pub fn TextFormat::align(self : TextFormat) -> TextAlign {
  match (self.bits >> 6) & 3U {
    0U => Start
    1U => Center
    _ => End
  }
}

///|
/// The most visual lines the paragraph shows. `0` means no limit.
pub fn TextFormat::max_lines(self : TextFormat) -> Int32 {
  ((self.bits >> 8) & 0xFFFFU).reinterpret_as_int()
}

///|
pub fn TextFormat::ellipsis(self : TextFormat) -> Bool {
  (self.bits & EllipsisBit) != 0U
}

///|
fn replace_bits(
  bits : UInt32,
  mask : UInt32,
  shift : Int32,
  v : UInt32,
) -> UInt32 {
  (bits & (mask << shift).lnot()) | ((v & mask) << shift)
}

///|
/// `self` with the given format options changed and the others kept. `line_height` and `max_lines`
/// take `0` for "natural" and "unlimited". `ellipsis` ends the last allowed line with `…`; without
/// wrapping it shortens every line that is wider than its box.
pub fn TextStyle::with_format(
  self : TextStyle,
  weight? : FontWeight,
  italic? : Bool,
  family? : FontFamily,
  align? : TextAlign,
  line_height? : Float,
  letter_spacing? : Float,
  max_lines? : Int32,
  ellipsis? : Bool,
) -> TextStyle {
  let old = self.format
  let mut bits = old.bits
  if weight is Some(w) {
    bits = replace_bits(bits, 3U, 0, weight_bits(w))
  }
  if italic is Some(on) {
    bits = replace_bits(bits, 1U, 2, if on { 1U } else { 0U })
  }
  if family is Some(f) {
    bits = (bits & 0x00FFFFF7U) | family_bits(f)
  }
  if ellipsis is Some(on) {
    bits = replace_bits(bits, 1U, 5, if on { 1U } else { 0U })
  }
  if align is Some(a) {
    let v = match a {
      Start => 0U
      Center => 1U
      End => 2U
    }
    bits = replace_bits(bits, 3U, 6, v)
    text_ops.place = place_styled_slot
  }
  if max_lines is Some(n) {
    bits = replace_bits(
      bits,
      0xFFFFU,
      8,
      n.clamp(min=0, max=0xFFFF).reinterpret_as_uint(),
    )
  }
  let line_height = match line_height {
    Some(v) => {
      text_ops.space = space_styled_lines
      max_f(0.0, @nb.sanitize_float(v))
    }
    None => old.line_height
  }
  {
    ..self,
    format: {
      bits,
      line_height,
      letter_spacing: @nb.sanitize_float(
        letter_spacing.unwrap_or(old.letter_spacing),
      ),
      runs: old.runs,
      ops: Some(text_ops),
    },
  }
}

///|
/// `with_format(family~)` without the rest of the format options: code editors need no more, and
/// an app that only calls this one links no alignment or line height.
pub fn TextStyle::with_family(
  self : TextStyle,
  family : FontFamily,
) -> TextStyle {
  let bits = (self.format.bits & 0x00FFFFF7U) | family_bits(family)
  { ..self, format: { ..self.format, bits, ops: Some(text_ops), }, }
}

///|
/// The plain format with these changes. See `TextStyle::with_format`.
pub fn TextFormat::new(
  weight? : FontWeight,
  italic? : Bool,
  family? : FontFamily,
  align? : TextAlign,
  line_height? : Float,
  letter_spacing? : Float,
  max_lines? : Int32,
  ellipsis? : Bool,
) -> TextFormat {
  TextStyle::default().with_format(
    weight?,
    italic?,
    family?,
    align?,
    line_height?,
    letter_spacing?,
    max_lines?,
    ellipsis?,
  ).format
}

///|
/// What one range of a paragraph changes, in UTF-16 code units with an exclusive end. Runs are
/// sorted and disjoint, and everything a run leaves out comes from the paragraph.
#derive(Eq, Debug)
pub struct TextRun {
  start : Int32
  end : Int32
  // Bits 0-3 are face values and bits 4-7 say which of them the run sets.
  priv attrs : UInt32
  priv ink : @nb.Color
  /// Fill behind the glyphs. Transparent paints nothing.
  background : @nb.Color
  /// Font size as a multiple of the paragraph's.
  scale : Float
  priv under : RunLine?
  priv through : RunLine?
  priv spacing : Float
}

///|
const RunColorBit : UInt32 = 0x100U

///|
/// Next to `RunColorBit`, as `StyledText::packed` has them.
const RunBoxBit : UInt32 = 0x200U

///|
const RunScaleBit : UInt32 = 0x2000U

///|
const RunUnderlineBit : UInt32 = 0x400U

///|
const RunStrikeBit : UInt32 = 0x800U

///|
/// The attributes that move glyphs.
const RunShapeMask : UInt32 = 0xFF0032FFU

///|
const RunSpacingBit : UInt32 = 0x1000U

///|
pub fn TextRun::new(
  start : Int32,
  end : Int32,
  color? : @nb.Color,
  background~ : @nb.Color = @nb.Color::transparent(),
  weight? : FontWeight,
  italic? : Bool,
  family? : FontFamily,
  scale~ : Float = 1.0,
  letter_spacing? : Float,
  underline~ : Bool = false,
  strikethrough~ : Bool = false,
) -> TextRun {
  let mut attrs = 0U
  if weight is Some(w) {
    attrs = attrs | 0x30U | weight_bits(w)
  }
  if italic is Some(on) {
    attrs = attrs | 0x40U | (if on { 4U } else { 0U })
  }
  if family is Some(f) {
    attrs = attrs | 0x80U | family_bits(f)
  }
  let clean = @nb.sanitize_float(scale)
  let scale : Float = if clean > 0.0 { clean } else { 1.0 }
  if scale != 1.0 {
    attrs = attrs | RunScaleBit
  }
  if underline {
    attrs = attrs | RunUnderlineBit
  }
  if strikethrough {
    attrs = attrs | RunStrikeBit
  }
  if underline || strikethrough || background.a() != 0 {
    text_ops.place = place_styled_slot
  }
  let ink = match color {
    Some(c) => {
      attrs = attrs | RunColorBit
      c
    }
    None => @nb.Color::transparent()
  }
  if letter_spacing is Some(_) {
    attrs = attrs | RunSpacingBit
  }
  {
    start,
    end,
    attrs,
    under: None,
    through: None,
    ink,
    background,
    scale,
    spacing: @nb.sanitize_float(letter_spacing.unwrap_or(0)),
  }
}

///|
/// `TextRun::new(start, end, color~)` for syntax colors: an app whose runs all come from here links
/// no backgrounds or lines.
pub fn TextRun::colored(
  start : Int32,
  end : Int32,
  color : @nb.Color,
) -> TextRun {
  {
    start,
    end,
    under: None,
    through: None,
    attrs: RunColorBit,
    ink: color,
    background: @nb.Color::transparent(),
    scale: 1.0,
    spacing: 0,
  }
}

///|
/// A run can override a paragraph's spacing with zero. An inline box has none.
pub fn TextRun::letter_spacing(self : TextRun) -> Float? {
  if (self.attrs & (RunSpacingBit | RunBoxBit)) == RunSpacingBit {
    Some(self.spacing)
  } else {
    None
  }
}

///|
fn TextRun::scaled_spacing(self : TextRun, base : Float) -> Float {
  (if (self.attrs & RunSpacingBit) != 0U { self.spacing } else { base }) *
  self.scale
}

///|
/// The run's own text color, or `None` when it keeps the paragraph's.
pub fn TextRun::color(self : TextRun) -> @nb.Color? {
  if (self.attrs & RunColorBit) != 0U {
    Some(self.ink)
  } else {
    None
  }
}

///|
pub fn TextRun::underline(self : TextRun) -> Bool {
  (self.attrs & RunUnderlineBit) != 0U
}

///|
pub fn TextRun::strikethrough(self : TextRun) -> Bool {
  (self.attrs & RunStrikeBit) != 0U
}

///|
/// The same run over another range.
pub fn TextRun::with_range(
  self : TextRun,
  start : Int32,
  end : Int32,
) -> TextRun {
  { ..self, start, end, }
}

///|
/// The runs that fit `text`, in an array of their own.
fn checked_runs(text : String, runs : Array[TextRun]) -> Array[TextRun] {
  let out = []
  let mut prev = 0
  for run in runs {
    if run.start >= prev &&
      run.start < run.end &&
      run.end <= text.length() &&
      !text[run.start].is_trailing_surrogate() &&
      (run.end == text.length() || !text[run.end].is_trailing_surrogate()) {
      out.push(run)
      prev = run.end
    }
  }
  out
}

///|
/// Do `a` and `b` agree on the attributes in `mask`? Runs without any of them do not count, so
/// moving an underline leaves the shaping part equal.
fn same_runs(a : Array[TextRun], b : Array[TextRun], mask : UInt32) -> Bool {
  let mut i = 0
  let mut j = 0
  while true {
    while i < a.length() && (a[i].attrs & mask) == 0U {
      i += 1
    }
    while j < b.length() && (b[j].attrs & mask) == 0U {
      j += 1
    }
    if i == a.length() || j == b.length() {
      break
    }
    let x = a[i]
    let y = b[j]
    guard x.start == y.start &&
      x.end == y.end &&
      (x.attrs & mask) == (y.attrs & mask) &&
      (mask == RunColorBit || (x.scale == y.scale && x.spacing == y.spacing)) &&
      (mask != RunColorBit || x.ink == y.ink) else {
      return false
    }
    i += 1
    j += 1
  }
  i == a.length() && j == b.length()
}

///|
/// The runs of a style. A slot has an object of its own and nothing else writes to it.
priv struct TextRuns {
  /// As the caller gave them. A change of text checks these again, which keeps the result
  /// independent of the order of `set_text` and `set_text_runs`.
  mut raw : Array[TextRun]
  items : Array[TextRun]
  /// Painted below and above the glyphs, relative to the text origin. A transparent color stands
  /// for the paragraph's text color, which can animate without a layout.
  mut below : Array[OverlayQuad]
  mut above : Array[OverlayQuad]
}

///|
/// Copies the array: its caller may go on writing to it.
fn TextRuns::new(raw : Array[TextRun]) -> TextRuns {
  { raw: raw.copy(), items: [], below: [], above: [], }
}

///|
/// `self` with runs, for a Text created or reconciled together with them. `Scene::set_text_runs`
/// changes the runs of a live node, and a later `Scene::set_text_style` without runs keeps them.
pub fn TextStyle::with_runs(
  self : TextStyle,
  runs : Array[TextRun],
) -> TextStyle {
  {
    ..self,
    format: {
      ..self.format,
      runs: Some(TextRuns::new(runs)),
      ops: Some(text_ops),
    },
  }
}

///|
/// Set what `id`'s ranges look like. `None` removes the runs. Ranges that do not fit the current
/// text are dropped, and checked again whenever the text changes.
///
/// A change of weight, slant, family or size shapes the paragraph again. A color change keeps its
/// lines, and a background, underline or strikethrough only repaints.
pub fn Scene::set_text_runs(
  self : Scene,
  id : StableId,
  runs : Array[TextRun]?,
) -> Bool {
  guard self.is_valid(id) else { return false }
  let slot = id.idx
  guard self.kinds[slot] is Text else { return false }
  let old = self.text_styles[slot]
  let before = shown_runs(old.format.runs)
  restyle_slot(self, slot, {
    ..old,
    format: {
      ..old.format,
      runs: runs.map(TextRuns::new),
      ops: Some(text_ops),
    },
  })
  if shown_runs(self.text_styles[slot].format.runs) == before {
    return false
  }
  self.mark_slot_layout_dirty(slot)
  self.dirty = self.dirty | dirty_paint
  self.mutated_since_accept = true
  true
}

///|
/// The runs `id` shows, already checked against its text.
pub fn Scene::text_runs(self : Scene, id : StableId) -> Array[TextRun] {
  guard self.is_valid(id) else { return [] }
  shown_runs(self.text_styles[id.idx].format.runs).copy()
}

///|
fn shown_runs(runs : TextRuns?) -> Array[TextRun] {
  match runs {
    Some(runs) => runs.items
    None => []
  }
}

///|
/// Put `style` on a slot, checking its runs against the slot's text. Also runs after the text
/// changed: a shorter text would otherwise leave a run past its end or inside a surrogate pair.
///
/// The held shape stays as it is: the next layout compares what it was made from.
fn restyle_slot(scene : Scene, slot : Int32, style : TextStyle) -> Unit {
  let old = scene.text_styles[slot].format
  let runs = match style.format.runs {
    Some(given) => {
      let items = checked_runs(scene.texts[slot], given.raw)
      match old.runs {
        Some(cur) if cur.items == items => {
          cur.raw = given.raw
          Some(cur)
        }
        _ => Some({ ..given, items, below: [], above: [], })
      }
    }
    None => None
  }
  scene.text_styles[slot] = { ..style, format: { ..style.format, runs, }, }
}

///|
/// Resolve the face overrides on a span before asking a host for its outlines.
pub fn TextRun::face(self : TextRun, base : TextFormat) -> TextFormat {
  let mask = ((self.attrs & 0x70U) >> 4) |
    (if (self.attrs & 0x80U) != 0U { 0xff000008U } else { 0U })
  { ..base, bits: (base.bits & mask.lnot()) | (self.attrs & mask), }
}
