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
/// Narrow text layout port with two implementations:
/// 1. Native host whole-paragraph shaper (macOS CoreText in logical `pt`, no `scale`)
/// 2. Pure MoonBit `DeterministicMetricsShaper` for CI / headless / `wasm-gc`
pub(open) trait TextLayoutPort {
  fn font_epoch(Self) -> UInt32
  fn shape_paragraph(Self, String, Float, Float) -> ShapedParagraph
  fn release_shape(Self, UInt32) -> Unit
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
}

///|
pub fn DeterministicMetricsShaper::new(
  font_epoch~ : UInt32 = 1U,
) -> DeterministicMetricsShaper {
  { next_shape_id: 1U, font_epoch, }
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
  {
    shape_id,
    font_epoch: self.font_epoch,
    width_pt: max_line_w,
    height_pt: Float::from_int(lines.length()) * line_h,
    lines,
  }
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
  _self,
  _shape_id,
) {
  ()
}
