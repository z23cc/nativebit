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
  // Conservative glyph-path ink bounds in logical pt relative to (line_origin_x, baseline_y_pt), Y-down.
  ink_left_pt : Float
  ink_top_pt : Float
  ink_right_pt : Float
  ink_bottom_pt : Float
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
/// Foreground override in UTF-16 code units, with an exclusive end.
/// Code paragraphs use sorted, disjoint spans. Gaps inherit the text color.
#derive(Eq, Debug)
pub(all) struct TextSpan {
  start : Int32
  end : Int32
  color : @nb.Color
}

///|
/// Snapshot valid runs so a caller editing its array cannot change a retained shape.
fn checked_spans(text : String, spans : Array[TextSpan]) -> Array[TextSpan] {
  let out = []
  let mut prev = 0
  for span in spans {
    if span.start >= prev &&
      span.start < span.end &&
      span.end <= text.length() &&
      !text[span.start].is_trailing_surrogate() &&
      (span.end == text.length() || !text[span.end].is_trailing_surrogate()) {
      out.push(span)
      prev = span.end
    }
  }
  out
}

///|
/// Whole-paragraph measurement, hit testing and resource lifetime.
pub(open) trait TextLayoutPort {
  fn font_epoch(Self) -> UInt32
  fn shape_paragraph(Self, String, Float, Float) -> ShapedParagraph
  fn shape_code(Self, String, Float, Float, Array[TextSpan]) -> ShapedParagraph = _
  fn release_shape(Self, UInt32) -> Unit
  fn caret_x_for_utf16(Self, UInt32, Int32, Int32) -> Float?
  fn utf16_for_x(Self, UInt32, Int32, Float) -> Int32?
  fn glyph_utf16_for_x(Self, UInt32, Int32, Float) -> Int32? = _
}

///|
/// Ports without monospace and span support keep their normal layout.
impl TextLayoutPort with fn shape_code(self, text, size, width, _) {
  self.shape_paragraph(text, size, width)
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
struct DeterministicShapeEntry {
  font_epoch : UInt32
  text : String
  font_size_pt : Float
  lines : Array[ShapedLine]
}

///|
/// Pure MoonBit Tier 0/1 deterministic text shaper (explicit logical approximation;
/// goldens are strictly isolated from native CoreText goldens).
/// Allocates `shape_id` sequentially starting at `1` per instance.
///
/// UTF-16 safety: keeps valid high+low surrogate pairs indivisible across line breaks.
/// Multi-code-point grapheme clusters (ZWJ sequences, regional indicators, VS16,
/// combining marks) are intentionally treated as separate code points in this Tier 0/1 stub.
pub struct DeterministicMetricsShaper {
  priv mut next_shape_id : UInt32
  priv mut font_epoch : UInt32
  priv shapes : Map[UInt32, DeterministicShapeEntry]
}

///|
pub fn DeterministicMetricsShaper::new(
  font_epoch~ : UInt32 = 1U,
) -> DeterministicMetricsShaper {
  { next_shape_id: 1U, font_epoch, shapes: Default::default(), }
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
pub fn DeterministicMetricsShaper::shape_paragraph(
  self : DeterministicMetricsShaper,
  text : String,
  font_size_pt : Float,
  max_w_pt : Float,
) -> ShapedParagraph {
  let shape_id = self.next_shape_id
  self.next_shape_id = self.next_shape_id + 1U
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
  while i < len {
    let code = text.code_unit_at(i).to_int()
    if code == 0x0A {
      let baseline_y = Float::from_int(lines.length()) * line_h + ascent
      lines.push({
        utf16_start: line_start,
        utf16_len: i - line_start,
        width_pt: line_w,
        ascent_pt: ascent,
        descent_pt: descent,
        leading_pt: leading,
        baseline_y_pt: baseline_y,
        ink_left_pt: 0.0,
        ink_top_pt: -ascent,
        ink_right_pt: line_w,
        ink_bottom_pt: descent + leading,
      })
      if line_w > max_line_w {
        max_line_w = line_w
      }
      i = i + 1
      line_start = i
      line_w = 0.0
      continue
    }
    let is_pair = is_high_surrogate(code) &&
      i + 1 < len &&
      is_low_surrogate(text.code_unit_at(i + 1).to_int())
    let step = if is_pair { 2 } else { 1 }
    let adv = if is_pair { size } else { bmp_code_unit_advance_pt(code, size) }
    if wrap && i > line_start && line_w + adv > clean_max_w {
      let baseline_y = Float::from_int(lines.length()) * line_h + ascent
      lines.push({
        utf16_start: line_start,
        utf16_len: i - line_start,
        width_pt: line_w,
        ascent_pt: ascent,
        descent_pt: descent,
        leading_pt: leading,
        baseline_y_pt: baseline_y,
        ink_left_pt: 0.0,
        ink_top_pt: -ascent,
        ink_right_pt: line_w,
        ink_bottom_pt: descent + leading,
      })
      if line_w > max_line_w {
        max_line_w = line_w
      }
      line_start = i
      line_w = 0.0
    }
    line_w = line_w + adv
    i = i + step
  }
  if line_start < len || lines.length() == 0 {
    let baseline_y = Float::from_int(lines.length()) * line_h + ascent
    lines.push({
      utf16_start: line_start,
      utf16_len: len - line_start,
      width_pt: line_w,
      ascent_pt: ascent,
      descent_pt: descent,
      leading_pt: leading,
      baseline_y_pt: baseline_y,
      ink_left_pt: 0.0,
      ink_top_pt: -ascent,
      ink_right_pt: line_w,
      ink_bottom_pt: descent + leading,
    })
    if line_w > max_line_w {
      max_line_w = line_w
    }
  }
  self.shapes[shape_id] = {
    font_epoch: self.font_epoch,
    text,
    font_size_pt: size,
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
  if target == lo {
    return Some((0.0 : Float))
  }
  let size = entry.font_size_pt
  let mut i = lo
  let mut x : Float = 0.0
  while i < target {
    let code = text.code_unit_at(i).to_int()
    let is_pair = is_high_surrogate(code) &&
      i + 1 < hi &&
      is_low_surrogate(text.code_unit_at(i + 1).to_int())
    let step = if is_pair { 2 } else { 1 }
    let adv = if is_pair { size } else { bmp_code_unit_advance_pt(code, size) }
    x = x + adv
    i = i + step
  }
  Some(x)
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
  if x_pt.is_nan() || (x_pt.is_inf() && x_pt < 0.0) || x_pt <= 0.0 {
    return Some(lo)
  }
  if x_pt.is_inf() && x_pt > 0.0 {
    return Some(hi)
  }
  let text = entry.text
  let size = entry.font_size_pt
  let mut i = lo
  let mut cur_x : Float = 0.0
  while i < hi {
    let code = text.code_unit_at(i).to_int()
    let is_pair = is_high_surrogate(code) &&
      i + 1 < hi &&
      is_low_surrogate(text.code_unit_at(i + 1).to_int())
    let step = if is_pair { 2 } else { 1 }
    let adv = if is_pair { size } else { bmp_code_unit_advance_pt(code, size) }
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
  if lo >= hi || x_pt.is_nan() || (x_pt.is_inf() && x_pt < 0.0) || x_pt <= 0.0 {
    return Some(lo)
  }
  let text = entry.text
  let size = entry.font_size_pt
  let mut i = lo
  let mut last_i = lo
  let mut cur_x : Float = 0.0
  while i < hi {
    last_i = i
    let code = text.code_unit_at(i).to_int()
    let is_pair = is_high_surrogate(code) &&
      i + 1 < hi &&
      is_low_surrogate(text.code_unit_at(i + 1).to_int())
    let step = if is_pair { 2 } else { 1 }
    let adv = if is_pair { size } else { bmp_code_unit_advance_pt(code, size) }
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
