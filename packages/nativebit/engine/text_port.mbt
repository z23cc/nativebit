///|
/// What a line leaves out, as the port that broke the text knows it.
#derive(Eq, Debug)
pub(all) enum LineCut {
  /// The line and its break are the whole of the text up to the next line.
  Whole
  /// Text after this line is on no line.
  Hidden
  /// Like `Hidden`, and the line ends with `…`, which its `width_pt` includes.
  Dotted
}

///|
/// The value a host reports: `0` for `Whole`, `1` for `Hidden` and `2` for `Dotted`.
pub fn LineCut::from_code(code : Int32) -> LineCut {
  match code {
    1 => Hidden
    2 => Dotted
    _ => Whole
  }
}

///|
/// Metrics for one visual line produced by a `TextLayoutPort`.
#derive(Eq, Debug)
pub(all) struct ShapedLine {
  utf16_start : Int32
  utf16_len : Int32
  width_pt : Float
  ascent_pt : Float
  descent_pt : Float
  leading_pt : Float
  baseline_y_pt : Float
  // Conservative glyph-path ink bounds in logical pt relative to (paragraph left edge, baseline_y_pt), Y-down.
  ink_left_pt : Float
  ink_top_pt : Float
  ink_right_pt : Float
  ink_bottom_pt : Float
  /// Space reserved below this visual line. Custom text ports must supply zero.
  gap_after_pt : Float
  // Where the engine moved the line from its place in the shape, for alignment and line height.
  // A port returns 0 for both, and its x queries stay relative to the unmoved line.
  x_pt : Float
  y_pt : Float
  cut : LineCut
}

///|
/// Scale-independent whole-paragraph shaping result returned to `engine`.
/// Glyph IDs and atlas UVs never cross out of the host.
#derive(Eq, Debug)
pub(all) struct ShapedParagraph {
  shape_id : UInt32
  font_epoch : UInt32
  width_pt : Float
  height_pt : Float
  lines : Array[ShapedLine]
}

///|
/// Whole-paragraph measurement, hit testing and resource lifetime.
pub(open) trait TextLayoutPort {
  /// A direction-aware window wraps the port only during layout.
  fn flow_box(Self, Scene, Int32, Bool) -> Unit = _
  fn flow_placement(Self, Int32, Placement) -> Placement = _
  fn font_epoch(Self) -> UInt32
  /// Regular interface text: all lines, wrapped at the width when it is not negative.
  fn shape_paragraph(Self, String, Float, Float) -> ShapedParagraph
  /// Text with a format or runs. See `StyledText` for what a port owes.
  fn shape_styled(Self, StyledText) -> ShapedParagraph = _
  fn release_shape(Self, UInt32) -> Unit
  fn caret_x_for_utf16(Self, UInt32, Int32, Int32) -> Float?
  fn utf16_for_x(Self, UInt32, Int32, Float) -> Int32?
  fn glyph_utf16_for_x(Self, UInt32, Int32, Float) -> Int32? = _
  /// Where a range of a line is drawn, as `(left, right)` stretches in any order. Text of both
  /// directions can take several.
  fn line_spans(Self, SpanQuery) -> Array[(Float, Float)] = _
}

///|
/// Ports without styled text keep their normal layout.
impl TextLayoutPort with fn shape_styled(self, req) {
  self.shape_paragraph(req.text, req.font_size_pt, req.max_w_pt)
}

///|
/// The stretch between the two carets, which is exact for text of one direction.
impl TextLayoutPort with fn line_spans(self, q) {
  match
    (
      self.caret_x_for_utf16(q.shape_id, q.line, q.start),
      self.caret_x_for_utf16(q.shape_id, q.line, q.end),
    ) {
    (Some(a), Some(b)) => [(min_f(a, b), max_f(a, b))]
    _ => []
  }
}

///|
/// Default fallback delegates to nearest-caret `utf16_for_x`.
/// Concrete shapers and wrapper shapers (e.g. `LayoutEpochGuardShaper`, test wrappers)
/// MUST implement/forward `glyph_utf16_for_x` so word/paragraph hit-testing resolves the
/// visual glyph/cluster directly under `x_pt` (including RTL and BiDi runs).
impl TextLayoutPort with fn glyph_utf16_for_x(self, shape_id, line_idx, x_pt) {
  self.utf16_for_x(shape_id, line_idx, x_pt)
}

///|
priv struct DeterministicShapeEntry {
  font_epoch : UInt32
  text : String
  font_size_pt : Float
  /// Advance of each code unit of styled text.
  advances : Array[Float]?
  rtl : Bool
  lines : Array[ShapedLine]
}

///|
/// Pure MoonBit Tier 0/1 deterministic text shaper (explicit logical approximation;
/// goldens are strictly isolated from native CoreText goldens).
/// Allocates `shape_id` sequentially starting at `1` per instance.
///
/// UTF-16 safety: keeps valid high+low surrogate pairs indivisible across line breaks.
/// Multi-code-point grapheme clusters (ZWJ sequences, regional indicators, VS16,
/// combining marks) are approximated only for spaced text in this Tier 0/1 stub.
struct DeterministicMetricsShaper {
  mut next_shape_id : UInt32
  mut font_epoch : UInt32
  shapes : Map[UInt32, DeterministicShapeEntry]
  styled : StyledMetrics?
}

///|
/// Styled text for the deterministic shaper, absent from one made with `plain`.
priv struct StyledMetrics {
  shape : (DeterministicMetricsShaper, StyledText) -> ShapedParagraph
  spans : (DeterministicMetricsShaper, SpanQuery) -> Array[(Float, Float)]
}

///|
pub fn DeterministicMetricsShaper::new(
  font_epoch~ : UInt32 = 1U,
) -> DeterministicMetricsShaper {
  {
    next_shape_id: 1U,
    font_epoch,
    shapes: Default::default(),
    styled: Some(styled_metrics),
  }
}

///|
/// A shaper that lays styled text out as plain text, for a build that must not link the other.
pub fn DeterministicMetricsShaper::plain() -> DeterministicMetricsShaper {
  {
    next_shape_id: 1U,
    font_epoch: 1U,
    shapes: Default::default(),
    styled: None,
  }
}

///|
pub fn DeterministicMetricsShaper::current_font_epoch(
  self : DeterministicMetricsShaper,
) -> UInt32 {
  self.font_epoch
}

///|
/// Simulate a host font-table reset (as accompanies `SubmitResult::NeedReshape`).
pub fn DeterministicMetricsShaper::bump_font_epoch(
  self : DeterministicMetricsShaper,
) -> UInt32 {
  self.font_epoch = self.font_epoch + 1U
  self.shapes.clear()
  self.font_epoch
}

///|
fn is_high_surrogate(code : Int32) -> Bool {
  code >= 0xD800 && code <= 0xDBFF
}

///|
fn is_low_surrogate(code : Int32) -> Bool {
  code >= 0xDC00 && code <= 0xDFFF
}

///|
fn bmp_code_unit_advance_pt(code : Int32, font_size_pt : Float) -> Float {
  if (code >= 0x3000 && code <= 0x9FFF) || (code >= 0xFF00 && code <= 0xFFEF) {
    font_size_pt
  } else if code == 0x20 {
    font_size_pt * (0.35 : Float)
  } else {
    font_size_pt * (0.6 : Float)
  }
}

///|
/// Advance and UTF-16 length of the character at `i`.
fn unit_advance(text : String, i : Int32, size : Float) -> (Float, Int32) {
  let code = text.code_unit_at(i).to_int()
  if is_high_surrogate(code) &&
    i + 1 < text.length() &&
    is_low_surrogate(text.code_unit_at(i + 1).to_int()) {
    (size, 2)
  } else {
    (bmp_code_unit_advance_pt(code, size), 1)
  }
}

///|
fn DeterministicShapeEntry::advance(
  self : DeterministicShapeEntry,
  i : Int32,
) -> (Float, Int32) {
  let (adv, step) = unit_advance(self.text, i, self.font_size_pt)
  match self.advances {
    Some(advances) => {
      let mut end = i + step
      while end < advances.length() && advances[end] < 0 {
        end += 1
      }
      (advances[i], end - i)
    }
    None => (adv, step)
  }
}

///|
pub fn DeterministicMetricsShaper::shape_paragraph(
  self : DeterministicMetricsShaper,
  text : String,
  font_size_pt : Float,
  max_w_pt : Float,
) -> ShapedParagraph {
  let clean_size = @nb.sanitize_float(font_size_pt)
  let size = if clean_size > 0.0 { clean_size } else { (14.0 : Float) }
  // Negative or non-finite max_w_pt means unconstrained (no soft wrap);
  // max_w_pt >= 0.0 wraps at that width (0.0 = narrowest possible wrap, 1 cluster per line).
  let constrained = !max_w_pt.is_nan() && !max_w_pt.is_inf() && max_w_pt >= 0.0
  let clean_max_w : Float = if constrained { max_w_pt } else { -1.0 }
  let ascent = size * (0.8 : Float)
  let descent = size * (0.2 : Float)
  let leading = size * (0.2 : Float)
  let line_h = ascent + descent + leading
  let lines : Array[ShapedLine] = []
  let len = text.length()
  let wrap = constrained
  let mut line_start = 0
  let mut line_w : Float = 0.0
  let mut max_line_w : Float = 0.0
  let mut i = 0
  while true {
    let hard = i >= len || text.code_unit_at(i).to_int() == 0x0A
    let (adv, step) : (Float, Int32) = if hard {
      (0.0, 1)
    } else {
      unit_advance(text, i, size)
    }
    if hard || (wrap && i > line_start && line_w + adv > clean_max_w) {
      if i >= len && line_start >= len && lines.length() > 0 {
        break
      }
      lines.push({
        utf16_start: line_start,
        utf16_len: i - line_start,
        width_pt: line_w,
        ascent_pt: ascent,
        descent_pt: descent,
        leading_pt: leading,
        baseline_y_pt: Float::from_int(lines.length()) * line_h + ascent,
        ink_left_pt: 0.0,
        ink_top_pt: -ascent,
        ink_right_pt: line_w,
        ink_bottom_pt: descent + leading,
        gap_after_pt: 0,
        x_pt: 0.0,
        y_pt: 0.0,
        cut: Whole,
      })
      if line_w > max_line_w {
        max_line_w = line_w
      }
      if i >= len {
        break
      }
      line_w = 0.0
      if hard {
        i = i + 1
        line_start = i
        continue
      }
      line_start = i
    }
    line_w = line_w + adv
    i = i + step
  }
  let shape_id = self.next_shape_id
  self.next_shape_id = self.next_shape_id + 1U
  self.shapes[shape_id] = {
    font_epoch: self.font_epoch,
    text,
    font_size_pt: size,
    advances: None,
    rtl: false,
    lines,
  }
  {
    shape_id,
    font_epoch: self.font_epoch,
    width_pt: max_line_w,
    height_pt: Float::from_int(lines.length()) * line_h,
    lines,
  }
}

///|
pub fn DeterministicMetricsShaper::release_shape(
  self : DeterministicMetricsShaper,
  shape_id : UInt32,
) -> Unit {
  self.shapes.remove(shape_id)
}

///|
pub fn DeterministicMetricsShaper::caret_x_for_utf16(
  self : DeterministicMetricsShaper,
  shape_id : UInt32,
  line_idx : Int32,
  abs_utf16 : Int32,
) -> Float? {
  guard self.shapes.get(shape_id) is Some(entry) else { return None }
  if entry.font_epoch != self.font_epoch ||
    line_idx < 0 ||
    line_idx >= entry.lines.length() {
    return None
  }
  let ln = entry.lines[line_idx]
  let lo = ln.utf16_start
  let hi = lo + ln.utf16_len
  if abs_utf16 < lo || abs_utf16 > hi {
    return None
  }
  let text = entry.text
  let mut target = abs_utf16
  if target > lo && target < hi {
    if is_low_surrogate(text.code_unit_at(target).to_int()) &&
      is_high_surrogate(text.code_unit_at(target - 1).to_int()) {
      target = target - 1
    }
  }

  let mut i = lo
  let mut x : Float = 0.0
  while i < target {
    let (adv, step) = entry.advance(i)
    if i + step > target {
      break
    }
    x = x + adv
    i = i + step
  }
  Some(if entry.rtl { ln.width_pt - x } else { x })
}

///|
pub fn DeterministicMetricsShaper::utf16_for_x(
  self : DeterministicMetricsShaper,
  shape_id : UInt32,
  line_idx : Int32,
  x_pt : Float,
) -> Int32? {
  guard self.shapes.get(shape_id) is Some(entry) else { return None }
  if entry.font_epoch != self.font_epoch ||
    line_idx < 0 ||
    line_idx >= entry.lines.length() {
    return None
  }
  let ln = entry.lines[line_idx]
  let lo = ln.utf16_start
  let hi = lo + ln.utf16_len
  let x_pt = if entry.rtl { ln.width_pt - x_pt } else { x_pt }
  if x_pt.is_nan() || (x_pt.is_inf() && x_pt < 0.0) || x_pt <= 0.0 {
    return Some(lo)
  }
  if x_pt.is_inf() && x_pt > 0.0 {
    return Some(hi)
  }
  let mut i = lo
  let mut cur_x : Float = 0.0
  while i < hi {
    let (adv, step) = entry.advance(i)
    let mid = cur_x + adv * (0.5 : Float)
    if x_pt <= mid {
      return Some(i)
    }
    cur_x = cur_x + adv
    i = i + step
  }
  Some(hi)
}

///|
/// Returns the starting UTF-16 offset of the glyph/scalar whose horizontal visual box
/// `[x0, x0 + adv)` contains `x_pt` (anchoring margins to the first/last glyph on `line_idx`).
pub fn DeterministicMetricsShaper::glyph_utf16_for_x(
  self : DeterministicMetricsShaper,
  shape_id : UInt32,
  line_idx : Int32,
  x_pt : Float,
) -> Int32? {
  guard self.shapes.get(shape_id) is Some(entry) else { return None }
  if entry.font_epoch != self.font_epoch ||
    line_idx < 0 ||
    line_idx >= entry.lines.length() {
    return None
  }
  let ln = entry.lines[line_idx]
  let lo = ln.utf16_start
  let hi = lo + ln.utf16_len
  let x_pt = if entry.rtl { ln.width_pt - x_pt } else { x_pt }
  if lo >= hi || x_pt.is_nan() || (x_pt.is_inf() && x_pt < 0.0) || x_pt <= 0.0 {
    return Some(lo)
  }
  let mut i = lo
  let mut last_i = lo
  let mut cur_x : Float = 0.0
  while i < hi {
    last_i = i
    let (adv, step) = entry.advance(i)
    cur_x = cur_x + adv
    if x_pt < cur_x {
      return Some(i)
    }
    i = i + step
  }
  Some(last_i)
}

///|
pub impl TextLayoutPort for DeterministicMetricsShaper with fn font_epoch(self) {
  self.font_epoch
}

///|
pub impl TextLayoutPort for DeterministicMetricsShaper with fn shape_paragraph(
  self,
  text,
  font_size_pt,
  max_w_pt,
) {
  self.shape_paragraph(text, font_size_pt, max_w_pt)
}

///|
pub impl TextLayoutPort for DeterministicMetricsShaper with fn shape_styled(
  self,
  req,
) {
  match self.styled {
    Some(styled) => (styled.shape)(self, req)
    None => self.shape_paragraph(req.text, req.font_size_pt, req.max_w_pt)
  }
}

///|
/// Empty for a shaper made with `plain`, whose callers take the carets instead.
pub impl TextLayoutPort for DeterministicMetricsShaper with fn line_spans(
  self,
  q,
) {
  match self.styled {
    Some(styled) => (styled.spans)(self, q)
    None => []
  }
}

///|
pub impl TextLayoutPort for DeterministicMetricsShaper with fn release_shape(
  self,
  shape_id,
) {
  self.release_shape(shape_id)
}

///|
pub impl TextLayoutPort for DeterministicMetricsShaper with fn caret_x_for_utf16(
  self,
  shape_id,
  line_idx,
  abs_utf16,
) {
  self.caret_x_for_utf16(shape_id, line_idx, abs_utf16)
}

///|
pub impl TextLayoutPort for DeterministicMetricsShaper with fn utf16_for_x(
  self,
  shape_id,
  line_idx,
  x_pt,
) {
  self.utf16_for_x(shape_id, line_idx, x_pt)
}

///|
pub impl TextLayoutPort for DeterministicMetricsShaper with fn glyph_utf16_for_x(
  self,
  shape_id,
  line_idx,
  x_pt,
) {
  self.glyph_utf16_for_x(shape_id, line_idx, x_pt)
}
