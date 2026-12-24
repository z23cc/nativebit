///|
/// Upstream chooses the previous grapheme’s trailing edge at a bidi junction.
/// Disambiguates visual line ownership when a caret sits on a soft-wrap boundary
/// (`line[i].utf16_start + line[i].utf16_len == line[i + 1].utf16_start`).
#derive(Eq, Debug)
pub(all) enum CaretAffinity {
  Downstream
  Upstream
}

///|
/// Pure MoonBit UTF-16 editable text state (`docs/phase2-spec.md` §2.1).
/// Strictly zero closures, zero generics (R1/R2/R3 compliant).
#derive(Eq, Debug)
pub(all) struct TextEditState {
  text : String
  anchor : Int32
  focus : Int32
  goal_x_pt : Float
  affinity : CaretAffinity
  marked_start : Int32
  marked_len : Int32
  marked_clauses : Array[MarkedClause]
}

///|
pub fn TextEditState::new(text~ : String = "") -> TextEditState {
  let len = text.length()
  {
    text,
    anchor: len,
    focus: len,
    goal_x_pt: -1.0,
    affinity: Downstream,
    marked_start: -1,
    marked_len: 0,
    marked_clauses: [],
  }
}

///|
pub fn TextEditState::has_marked(self : TextEditState) -> Bool {
  self.marked_start >= 0 && self.marked_len > 0
}

///|
pub fn TextEditState::selection_range(self : TextEditState) -> (Int32, Int32) {
  let len = self.text.length()
  let a = align_utf16_down(self.text, clamp_i32(self.anchor, 0, len))
  let f = align_utf16_down(self.text, clamp_i32(self.focus, 0, len))
  if a <= f {
    (a, f)
  } else {
    (f, a)
  }
}

///|
pub fn TextEditState::selected_text(self : TextEditState) -> String {
  let (s, e) = self.selection_range()
  utf16_slice(self.text, s, e)
}

///|
/// Returns the document text excluding any currently uncommitted IME marked range.
pub fn TextEditState::committed_text(self : TextEditState) -> String {
  if !self.has_marked() {
    return self.text
  }
  let (ms, me) = align_utf16_range_outward(
    self.text,
    self.marked_start,
    self.marked_start + self.marked_len,
  )
  replace_utf16_range(self.text, ms, me, "")
}

///|
fn clamp_i32(v : Int32, lo : Int32, hi : Int32) -> Int32 {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
/// Aligns a UTF-16 offset downward so it never splits a valid high+low surrogate pair.
pub fn align_utf16_down(text : String, pos : Int32) -> Int32 {
  let len = text.length()
  let p = clamp_i32(pos, 0, len)
  if p > 0 && p < len {
    if is_low_surrogate(text.code_unit_at(p).to_int()) &&
      is_high_surrogate(text.code_unit_at(p - 1).to_int()) {
      return p - 1
    }
  }
  p
}

///|
/// Aligns a UTF-16 offset upward so it never splits a valid high+low surrogate pair.
pub fn align_utf16_up(text : String, pos : Int32) -> Int32 {
  let len = text.length()
  let p = clamp_i32(pos, 0, len)
  if p > 0 && p < len {
    if is_low_surrogate(text.code_unit_at(p).to_int()) &&
      is_high_surrogate(text.code_unit_at(p - 1).to_int()) {
      return p + 1
    }
  }
  p
}

///|
/// Clamps `[start, end)` to `[0, text.length()]` and expands outward across split surrogate pairs.
pub fn align_utf16_range_outward(
  text : String,
  start : Int32,
  end : Int32,
) -> (Int32, Int32) {
  let len = text.length()
  let raw_s = clamp_i32(start, 0, len)
  let raw_e = clamp_i32(end, raw_s, len)
  let s = align_utf16_down(text, raw_s)
  let e = align_utf16_up(text, raw_e)
  (s, e)
}

///|
/// Steps backward by one Unicode scalar value (skipping full surrogate pairs).
pub fn prev_code_point(text : String, pos : Int32) -> Int32 {
  let p = align_utf16_down(text, pos)
  if p <= 0 {
    return 0
  }
  let prev = p - 1
  if prev > 0 &&
    is_low_surrogate(text.code_unit_at(prev).to_int()) &&
    is_high_surrogate(text.code_unit_at(prev - 1).to_int()) {
    prev - 1
  } else {
    prev
  }
}

///|
/// Steps forward by one Unicode scalar value (skipping full surrogate pairs).
pub fn next_code_point(text : String, pos : Int32) -> Int32 {
  let len = text.length()
  let p = align_utf16_down(text, pos)
  if p >= len {
    return len
  }
  if p + 1 < len &&
    is_high_surrogate(text.code_unit_at(p).to_int()) &&
    is_low_surrogate(text.code_unit_at(p + 1).to_int()) {
    p + 2
  } else {
    p + 1
  }
}

///|
fn utf16_slice(text : String, start : Int32, end : Int32) -> String {
  let len = text.length()
  let s = clamp_i32(start, 0, len)
  let e = clamp_i32(end, s, len)
  if s == e {
    return ""
  }
  if s == 0 && e == len {
    return text
  }
  text.unsafe_substring(start=s, end=e)
}

///|
fn replace_utf16_range(
  text : String,
  start : Int32,
  end : Int32,
  insert : String,
) -> String {
  let len = text.length()
  let (s, e) = align_utf16_range_outward(text, start, end)
  let sb = StringBuilder(capacity=len - (e - s) + insert.length())
  if s > 0 {
    sb.write_string(utf16_slice(text, 0, s))
  }
  if insert.length() > 0 {
    sb.write_string(insert)
  }
  if e < len {
    sb.write_string(utf16_slice(text, e, len))
  }
  sb.to_string()
}

///|
/// Hard single-line sanitizer: collapses `\r\n`, `\r`, `\n`, U+2028, U+2029 into spaces.
pub fn sanitize_single_line(s : String) -> String {
  let len = s.length()
  let mut has_break = false
  for i = 0; i < len; i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c == 0x0A || c == 0x0D || c == 0x2028 || c == 0x2029 {
      has_break = true
      break
    }
  }
  if !has_break {
    return s
  }
  let sb = StringBuilder(capacity=len)
  let mut i = 0
  while i < len {
    let c = s.code_unit_at(i).to_int()
    if c == 0x0D {
      if i + 1 < len && s.code_unit_at(i + 1).to_int() == 0x0A {
        i = i + 2
      } else {
        i = i + 1
      }
      sb.write_char(' ')
    } else if c == 0x0A || c == 0x2028 || c == 0x2029 {
      sb.write_char(' ')
      i = i + 1
    } else if is_high_surrogate(c) &&
      i + 1 < len &&
      is_low_surrogate(s.code_unit_at(i + 1).to_int()) {
      let lo = s.code_unit_at(i + 1).to_int()
      let cp = 0x10000 + ((c - 0xD800) << 10) + (lo - 0xDC00)
      sb.write_char(Int32::unsafe_to_char(cp))
      i = i + 2
    } else if is_high_surrogate(c) || is_low_surrogate(c) {
      sb.write_char('\u{FFFD}')
      i = i + 1
    } else {
      sb.write_char(Int32::unsafe_to_char(c))
      i = i + 1
    }
  }
  sb.to_string()
}

///|
// Word runs classify the base, never its combining suffix. Keep this small
// tokenizer independent of the full grapheme tables used by the field.
fn word_suffix(text : String, p : Int32) -> Bool {
  let c = text[p].to_int()
  c
  is (0x0300..<=0x036F
  | 0x1AB0..<=0x1AFF
  | 0x1DC0..<=0x1DFF
  | 0x200C
  | 0x200D
  | 0x20D0..<=0x20FF
  | 0xFE00..<=0xFE0F
  | 0xFE20..<=0xFE2F) ||
  (
    c == 0xDB40 &&
    p + 1 < text.length() &&
    text[p + 1].to_int() is (0xDD00..<=0xDDEF)
  )
}

///|
fn word_base(text : String, pos : Int32) -> Int32 {
  let mut p = pos
  while p > 0 && word_suffix(text, p) {
    p = prev_code_point(text, p)
  }
  p
}

///|
fn word_next(text : String, pos : Int32) -> Int32 {
  let mut p = next_code_point(text, pos)
  while p < text.length() && word_suffix(text, p) {
    p = next_code_point(text, p)
  }
  p
}

///|
/// Word class: 0 = whitespace, 1 = word (ASCII/Latin/digits/underscore), 2 = CJK/emoji, 3 = punctuation.
fn char_word_class(text : String, pos : Int32) -> Int32 {
  let c = text.code_unit_at(pos).to_int()
  if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x3000 {
    0
  } else if (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    c == 0x5F ||
    (c >= 0xC0 && c <= 0x02FF && c != 0xD7 && c != 0xF7) ||
    (c >= 0x0370 && c <= 0x1FFF) {
    1
  } else if is_high_surrogate(c) ||
    (c >= 0x3040 && c <= 0x9FFF) ||
    (c >= 0xAC00 && c <= 0xD7AF) ||
    (c >= 0xF900 && c <= 0xFAFF) ||
    c == 0xFFFC {
    2
  } else {
    3
  }
}

///|
/// Where the word before `pos` starts, as Option+Left moves.
pub fn prev_word_boundary(text : String, pos : Int32) -> Int32 {
  let mut p = align_utf16_down(text, pos)
  // Skip whitespace left
  while p > 0 {
    let prev = word_base(text, prev_code_point(text, p))
    if char_word_class(text, prev) == 0 {
      p = prev
    } else {
      break
    }
  }
  if p <= 0 {
    return 0
  }
  let first = word_base(text, prev_code_point(text, p))
  let cls = char_word_class(text, first)
  p = first
  // CJK/Emoji step one scalar per word; word/punct group contiguous runs of the same class
  if cls == 2 {
    return p
  }
  while p > 0 {
    let prev = word_base(text, prev_code_point(text, p))
    if char_word_class(text, prev) == cls {
      p = prev
    } else {
      break
    }
  }
  p
}

///|
/// Where the word after `pos` ends, as Option+Right moves.
pub fn next_word_boundary(text : String, pos : Int32) -> Int32 {
  let len = text.length()
  let mut p = align_utf16_down(text, pos)
  // Skip whitespace right
  if p < len {
    p = word_base(text, p)
  }
  while p < len {
    if char_word_class(text, p) == 0 {
      p = word_next(text, p)
    } else {
      break
    }
  }
  if p >= len {
    return len
  }
  let cls = char_word_class(text, p)
  p = word_next(text, p)
  if cls == 2 {
    return p
  }
  while p < len {
    if char_word_class(text, p) == cls {
      p = word_next(text, p)
    } else {
      break
    }
  }
  p
}

///|
/// Normalizes all offsets, selection bounds, and marked ranges to valid UTF-16 scalar boundaries.
pub fn TextEditState::normalized(self : TextEditState) -> TextEditState {
  let len = self.text.length()
  let a = align_utf16_down(self.text, clamp_i32(self.anchor, 0, len))
  let f = align_utf16_down(self.text, clamp_i32(self.focus, 0, len))
  let gx : Float = if self.goal_x_pt.is_nan() ||
    self.goal_x_pt.is_inf() ||
    self.goal_x_pt < 0.0 {
    -1.0
  } else {
    self.goal_x_pt
  }
  if self.marked_start < 0 || self.marked_len <= 0 {
    {
      text: self.text,
      anchor: a,
      focus: f,
      goal_x_pt: gx,
      affinity: self.affinity,
      marked_start: -1,
      marked_len: 0,
      marked_clauses: [],
    }
  } else {
    let (ms, me) = align_utf16_range_outward(
      self.text,
      self.marked_start,
      self.marked_start + self.marked_len,
    )
    let mlen = me - ms
    if mlen <= 0 {
      {
        text: self.text,
        anchor: a,
        focus: f,
        goal_x_pt: gx,
        affinity: self.affinity,
        marked_start: -1,
        marked_len: 0,
        marked_clauses: [],
      }
    } else {
      let clean_clauses : Array[MarkedClause] = []
      let mlen_u = mlen.reinterpret_as_uint()
      for cl in self.marked_clauses {
        if cl.start < mlen_u && cl.len > 0U {
          let max_l = mlen_u - cl.start
          let clamped_l = if cl.len > max_l { max_l } else { cl.len }
          clean_clauses.push({
            start: cl.start,
            len: clamped_l,
            style: cl.style,
          })
        }
      }
      {
        text: self.text,
        anchor: a,
        focus: f,
        goal_x_pt: gx,
        affinity: self.affinity,
        marked_start: ms,
        marked_len: mlen,
        marked_clauses: clean_clauses,
      }
    }
  }
}

///|
/// The UTF-16 range of the shown text an edit replaces: `[repl_start,
/// repl_start + repl_len)` aligned to whole code points, or with `repl_start < 0`
/// the composition, else the selection.
pub fn TextEditState::replacement_range(
  self : TextEditState,
  repl_start : Int32,
  repl_len : Int32,
) -> (Int32, Int32) {
  if repl_start >= 0 {
    let rlen = if repl_len > 0 { repl_len } else { 0 }
    align_utf16_range_outward(self.text, repl_start, repl_start + rlen)
  } else if self.has_marked() {
    align_utf16_range_outward(
      self.text,
      self.marked_start,
      self.marked_start + self.marked_len,
    )
  } else {
    self.selection_range()
  }
}

///|
/// Apply `KeyInterp::InsertText`: replaces target range, clears composition, places caret at end.
pub fn TextEditState::apply_insert_text(
  self : TextEditState,
  repl_start : Int32,
  repl_len : Int32,
  insert : String,
  multiline~ : Bool = false,
) -> TextEditState {
  let clean_ins = if multiline { insert } else { sanitize_single_line(insert) }
  let (s, e) = self.replacement_range(repl_start, repl_len)
  let next_text = replace_utf16_range(self.text, s, e, clean_ins)
  let caret = s + clean_ins.length()
  {
    text: next_text,
    anchor: caret,
    focus: caret,
    goal_x_pt: -1.0,
    affinity: Downstream,
    marked_start: -1,
    marked_len: 0,
    marked_clauses: [],
  }
}

///|
/// Apply `KeyInterp::SetMarkedText`: replaces target range with composition text and clauses.
/// Empty `marked` deletes the replaced range, exits composition, and places caret at `start`.
pub fn TextEditState::apply_set_marked_text(
  self : TextEditState,
  repl_start : Int32,
  repl_len : Int32,
  rel_sel_start : Int32,
  rel_sel_len : Int32,
  marked : String,
  clauses : Array[MarkedClause],
  multiline~ : Bool = false,
) -> TextEditState {
  let clean_marked = if multiline {
    marked
  } else {
    sanitize_single_line(marked)
  }
  let (s, e) = self.replacement_range(repl_start, repl_len)
  let next_text = replace_utf16_range(self.text, s, e, clean_marked)
  let mlen = clean_marked.length()
  if mlen == 0 {
    return {
      text: next_text,
      anchor: s,
      focus: s,
      goal_x_pt: -1.0,
      affinity: Downstream,
      marked_start: -1,
      marked_len: 0,
      marked_clauses: [],
    }
  }
  let (rs, re) = if rel_sel_start < 0 {
    (mlen, mlen)
  } else {
    let rlen = if rel_sel_len > 0 { rel_sel_len } else { 0 }
    align_utf16_range_outward(clean_marked, rel_sel_start, rel_sel_start + rlen)
  }
  let clean_clauses : Array[MarkedClause] = if clauses.length() == 0 {
    [
      {
        start: 0U,
        len: mlen.reinterpret_as_uint(),
        style: clause_style_unselected,
      },
    ]
  } else {
    let out : Array[MarkedClause] = Array(capacity=clauses.length())
    let mlen_u = mlen.reinterpret_as_uint()
    for cl in clauses {
      if cl.start < mlen_u && cl.len > 0U {
        let max_l = mlen_u - cl.start
        let clamped_l = if cl.len > max_l { max_l } else { cl.len }
        out.push({ start: cl.start, len: clamped_l, style: cl.style, })
      }
    }
    out
  }
  {
    text: next_text,
    anchor: s + rs,
    focus: s + re,
    goal_x_pt: -1.0,
    affinity: Downstream,
    marked_start: s,
    marked_len: mlen,
    marked_clauses: clean_clauses,
  }
}

///|
/// Apply `KeyInterp::UnmarkText`: commits marked text in place, exits composition, places caret at end.
pub fn TextEditState::apply_unmark_text(self : TextEditState) -> TextEditState {
  if !self.has_marked() {
    return {
      ..self,
      marked_start: -1,
      marked_len: 0,
      marked_clauses: [],
      goal_x_pt: -1.0,
      affinity: Downstream,
    }
  }
  let (_, me) = align_utf16_range_outward(
    self.text,
    self.marked_start,
    self.marked_start + self.marked_len,
  )
  {
    text: self.text,
    anchor: me,
    focus: me,
    goal_x_pt: -1.0,
    affinity: Downstream,
    marked_start: -1,
    marked_len: 0,
    marked_clauses: [],
  }
}

///|
/// Discard uncommitted composition text (used when external state overrides composition).
pub fn TextEditState::apply_discard_marked(
  self : TextEditState,
) -> TextEditState {
  if !self.has_marked() {
    return self
  }
  let (ms, me) = align_utf16_range_outward(
    self.text,
    self.marked_start,
    self.marked_start + self.marked_len,
  )
  let next_text = replace_utf16_range(self.text, ms, me, "")
  {
    text: next_text,
    anchor: ms,
    focus: ms,
    goal_x_pt: -1.0,
    affinity: Downstream,
    marked_start: -1,
    marked_len: 0,
    marked_clauses: [],
  }
}

///|
/// Paste text (typically read via `ClipboardPort`), replacing active selection or marked range.
pub fn TextEditState::apply_paste(
  self : TextEditState,
  pasted : String,
  multiline~ : Bool = false,
) -> TextEditState {
  self.apply_insert_text(-1, 0, pasted, multiline~)
}

///|
pub fn TextEditState::apply_select_all(self : TextEditState) -> TextEditState {
  let len = self.text.length()
  {
    text: self.text,
    anchor: 0,
    focus: len,
    goal_x_pt: -1.0,
    affinity: Downstream,
    marked_start: -1,
    marked_len: 0,
    marked_clauses: [],
  }
}

///|
/// Cut selected text (returning `(next_state, cut_text)`). No-op when selection is empty.
pub fn TextEditState::apply_cut(
  self : TextEditState,
) -> (TextEditState, String) {
  let (s, e) = self.selection_range()
  if s == e {
    return (self, "")
  }
  let cut = utf16_slice(self.text, s, e)
  let next_text = replace_utf16_range(self.text, s, e, "")
  (
    {
      text: next_text,
      anchor: s,
      focus: s,
      goal_x_pt: -1.0,
      affinity: Downstream,
      marked_start: -1,
      marked_len: 0,
      marked_clauses: [],
    },
    cut,
  )
}

///|
/// Set caret or extend selection from pointer click / drag.
pub fn TextEditState::apply_pointer_caret(
  self : TextEditState,
  offset : Int32,
  affinity : CaretAffinity,
  extend_selection~ : Bool = false,
) -> TextEditState {
  let aligned = align_utf16_down(self.text, offset)
  let next_anchor = if extend_selection {
    align_utf16_down(self.text, self.anchor)
  } else {
    aligned
  }
  { ..self, anchor: next_anchor, focus: aligned, goal_x_pt: -1.0, affinity, }
}

///|
/// Returns the visual lines for an editable text paragraph, synthesizing a trailing empty line
/// when `text == ""` or `text` ends with `\n` (C3 fix so post-newline caret has a real line band).
pub fn editable_visual_lines(
  text : String,
  sp : ShapedParagraph,
  font_size_pt : Float,
) -> Array[ShapedLine] {
  let clean_size = @nb.sanitize_float(font_size_pt)
  let size : Float = if clean_size > 0.0 { clean_size } else { 14.0 }
  let out : Array[ShapedLine] = Array(capacity=sp.lines.length() + 1)
  for ln in sp.lines {
    out.push(ln)
  }
  let len = text.length()
  let ends_with_nl = len > 0 && text.code_unit_at(len - 1).to_int() == 0x0A
  if out.length() == 0 {
    let ascent = size * (0.8 : Float)
    let descent = size * (0.2 : Float)
    let leading = size * (0.2 : Float)
    out.push({
      utf16_start: 0,
      utf16_len: 0,
      width_pt: 0.0,
      ascent_pt: ascent,
      descent_pt: descent,
      leading_pt: leading,
      baseline_y_pt: ascent,
      ink_left_pt: 0.0,
      ink_top_pt: -ascent,
      ink_right_pt: 0.0,
      ink_bottom_pt: descent + leading,
      gap_after_pt: 0,
      x_pt: 0.0,
      y_pt: 0.0,
      cut: Whole,
    })
  } else if ends_with_nl {
    let last = out[out.length() - 1]
    // Only synthesize when the shaper itself did not already emit a trailing empty line at `len`,
    // and not after a line that hides the end of the text.
    if last.cut is Whole && (last.utf16_start < len || last.utf16_len > 0) {
      let line_h = max_f(
        size,
        last.ascent_pt + last.descent_pt + last.leading_pt,
      )
      out.push({
        utf16_start: len,
        utf16_len: 0,
        width_pt: 0.0,
        ascent_pt: last.ascent_pt,
        descent_pt: last.descent_pt,
        leading_pt: last.leading_pt,
        baseline_y_pt: last.baseline_y_pt + line_h + last.gap_after_pt,
        ink_left_pt: 0.0,
        ink_top_pt: -last.ascent_pt,
        ink_right_pt: 0.0,
        ink_bottom_pt: last.descent_pt + last.leading_pt,
        gap_after_pt: 0,
        x_pt: 0.0,
        y_pt: 0.0,
        cut: Whole,
      })
    }
  }
  out
}

///|
/// Extra content height contributed by a synthesized trailing virtual empty line (0.0 if none).
pub fn editable_extra_height_pt(
  text : String,
  sp : ShapedParagraph,
  font_size_pt : Float,
) -> Float {
  let lines = editable_visual_lines(text, sp, font_size_pt)
  if lines.length() == 0 {
    return 0.0
  }
  let last = lines[lines.length() - 1]
  let total_h = last.baseline_y_pt + last.descent_pt + last.leading_pt
  max_f(0.0, total_h - sp.height_pt)
}

///|
/// Vertical band `[top_pt, bot_pt)` for visual line `idx`, shared identically by
/// pointer hit-testing, drag-selection, selection quad painting, and caret geometry.
pub fn visual_line_band(
  lines : Array[ShapedLine],
  idx : Int32,
) -> (Float, Float) {
  let n = lines.length()
  if n == 0 {
    return (0.0, 0.0)
  }
  let i = clamp_i32(idx, 0, n - 1)
  let ln = lines[i]
  let top = ln.baseline_y_pt - ln.ascent_pt
  let bot = if ln.gap_after_pt == 0 && i + 1 < n {
    let next = lines[i + 1]
    max_f(top, next.baseline_y_pt - next.ascent_pt)
  } else {
    ln.baseline_y_pt + ln.descent_pt + ln.leading_pt
  }
  (top, bot)
}

///|
/// True iff line `line_idx` wraps softly into `line_idx + 1` (no intervening `\n`).
pub fn is_soft_wrap_boundary(
  lines : Array[ShapedLine],
  line_idx : Int32,
) -> Bool {
  if line_idx < 0 || line_idx + 1 >= lines.length() {
    return false
  }
  let a = lines[line_idx]
  let b = lines[line_idx + 1]
  a.utf16_start + a.utf16_len == b.utf16_start
}

///|
/// Resolves `(offset, affinity)` to `(visual_line_idx, normalized_affinity)`.
/// Affinity is `Upstream` ONLY on genuine soft-wrap boundaries; elsewhere normalized to `Downstream`.
pub fn resolve_caret_visual_line(
  lines : Array[ShapedLine],
  offset : Int32,
  affinity : CaretAffinity,
) -> (Int32, CaretAffinity) {
  let n = lines.length()
  if n == 0 {
    return (0, Downstream)
  }
  for i = 0; i < n; i = i + 1 {
    let ln = lines[i]
    let lo = ln.utf16_start
    let hi = lo + ln.utf16_len
    if offset < lo {
      return (i, Downstream)
    }
    if offset < hi {
      return (i, Downstream)
    }
    if offset == hi {
      if is_soft_wrap_boundary(lines, i) {
        if affinity is Upstream {
          return (i, Upstream)
        } else {
          return (i + 1, Downstream)
        }
      }
      return (i, Downstream)
    }
  }
  (n - 1, Downstream)
}

///|
/// Queries logical-`pt` X offset for `abs_utf16` on `line_idx`, handling synthetic trailing empty lines.
pub fn[T : TextLayoutPort] caret_x_on_visual_line(
  shaper : T,
  sp : ShapedParagraph,
  lines : Array[ShapedLine],
  line_idx : Int32,
  abs_utf16 : Int32,
) -> Float? {
  if line_idx < 0 || line_idx >= lines.length() {
    return None
  }
  if line_idx >= sp.lines.length() {
    // Synthesized trailing empty line
    let ln = lines[line_idx]
    if abs_utf16 == ln.utf16_start {
      return Some((0.0 : Float))
    } else {
      return None
    }
  }
  match shaper.caret_x_for_utf16(sp.shape_id, line_idx, abs_utf16) {
    Some(x) => Some(x + sp.lines[line_idx].x_pt)
    None => None
  }
}

///|
/// `caret_x_on_visual_line` for a caret that is drawn. In text that wraps, it stays in the box of
/// node `slot` when it is in blanks that hang out of it. Only the box as it is now has the edge: a
/// shape can come from a wider one, and alignment moves its lines.
fn[T : TextLayoutPort] Scene::caret_x_in_box(
  self : Scene,
  shaper : T,
  slot : Int32,
  sp : ShapedParagraph,
  lines : Array[ShapedLine],
  li : Int32,
  at : Int32,
  side : CaretAffinity,
) -> Float? {
  let caret = if shaper.visual_x(sp, self.texts[slot], li, at, side) is Some(x) {
    Some(lines[li].x_pt + x)
  } else {
    caret_x_on_visual_line(shaper, sp, lines, li, at)
  }
  guard caret is Some(x) && self.text_styles[slot].wrap else { return caret }
  let (_, _, _, _, pad_h, _) = box_edges(self.layouts[slot])
  let ln = lines[li]
  Some(min_f(x, max_f(ln.x_pt + ln.width_pt, self.rects[slot].w - pad_h)))
}

///|
/// Maps text-local `(local_x_pt, local_y_pt)` to `(abs_utf16, CaretAffinity)` via the shaped lines.
pub fn[T : TextLayoutPort] hit_test_visual_text(
  shaper : T,
  text : String,
  sp : ShapedParagraph,
  font_size_pt : Float,
  local_x_pt : Float,
  local_y_pt : Float,
) -> (Int32, CaretAffinity)? {
  let lines = editable_visual_lines(text, sp, font_size_pt)
  let n = lines.length()
  if n == 0 {
    return Some((0, Downstream))
  }
  let y = @nb.sanitize_float(local_y_pt)
  let mut target_line = n - 1
  for i = 0; i < n; i = i + 1 {
    let (top, bot) = visual_line_band(lines, i)
    if i == 0 && y < top {
      target_line = 0
      break
    }
    if y < bot || i == n - 1 {
      target_line = i
      break
    }
  }
  let ln = lines[target_line]
  if shaper.visual_hit(sp, text, target_line, local_x_pt - ln.x_pt)
    is Some(found) {
    return Some(found)
  }
  let raw_off = if target_line >= sp.lines.length() {
    Some(ln.utf16_start)
  } else {
    shaper.utf16_for_x(sp.shape_id, target_line, local_x_pt - ln.x_pt)
  }
  match raw_off {
    None => None
    Some(off) => {
      let aligned = align_utf16_down(text, off)
      let hi = ln.utf16_start + ln.utf16_len
      let aff : CaretAffinity = if aligned == hi &&
        is_soft_wrap_boundary(lines, target_line) {
        Upstream
      } else {
        Downstream
      }
      Some((aligned, aff))
    }
  }
}

///|
/// Maps text-local `(local_x_pt, local_y_pt)` to the starting UTF-16 scalar offset of the
/// glyph/cluster directly under the pointer (for double-click word and triple-click paragraph
/// selection), rather than snapping to the nearest caret boundary on the right half of a glyph.
pub fn[T : TextLayoutPort] hit_test_glyph_visual_text(
  shaper : T,
  text : String,
  sp : ShapedParagraph,
  font_size_pt : Float,
  local_x_pt : Float,
  local_y_pt : Float,
) -> Int32? {
  let lines = editable_visual_lines(text, sp, font_size_pt)
  let n = lines.length()
  if n == 0 {
    return Some(0)
  }
  let y = @nb.sanitize_float(local_y_pt)
  let x = @nb.sanitize_float(local_x_pt)
  let mut target_line = n - 1
  for i = 0; i < n; i = i + 1 {
    let (top, bot) = visual_line_band(lines, i)
    if i == 0 && y < top {
      target_line = 0
      break
    }
    if y < bot || i == n - 1 {
      target_line = i
      break
    }
  }
  let ln = lines[target_line]
  let lo = ln.utf16_start
  let hi = lo + ln.utf16_len
  if target_line >= sp.lines.length() || lo >= hi {
    return Some(lo)
  }
  match shaper.glyph_utf16_for_x(sp.shape_id, target_line, x - ln.x_pt) {
    None => None
    Some(raw_off) => {
      let mut off = align_utf16_down(text, clamp_i32(raw_off, lo, hi))
      if off == hi && hi > lo {
        off = prev_code_point(text, hi)
      }
      Some(off)
    }
  }
}

///|
fn TextEditState::move_caret_to(
  self : TextEditState,
  target : Int32,
  expand : Bool,
  affinity : CaretAffinity,
  goal_x_pt : Float,
) -> TextEditState {
  let aligned = align_utf16_down(self.text, target)
  let next_anchor = if expand {
    align_utf16_down(self.text, self.anchor)
  } else {
    aligned
  }
  { ..self, anchor: next_anchor, focus: aligned, goal_x_pt, affinity, }
}

///|
fn TextEditState::delete_range(
  self : TextEditState,
  start : Int32,
  end : Int32,
) -> TextEditState {
  let (s, e) = align_utf16_range_outward(self.text, start, end)
  if s == e {
    return { ..self, goal_x_pt: -1.0, affinity: Downstream, }
  }
  let next_text = replace_utf16_range(self.text, s, e, "")
  {
    text: next_text,
    anchor: s,
    focus: s,
    goal_x_pt: -1.0,
    affinity: Downstream,
    marked_start: -1,
    marked_len: 0,
    marked_clauses: [],
  }
}

///|
/// Execute one frozen `KeyInterp::Selector` (`1..23`) without a layout,
/// returning `(next_state, consumed)`. Visual-line selectors treat the whole
/// text as one line; `apply_selector` with a shaped paragraph moves by its
/// visual lines instead.
pub fn TextEditState::apply_unshaped_selector(
  self : TextEditState,
  selector_id : UInt32,
  multiline~ : Bool = false,
) -> (TextEditState, Bool) {
  let (sel_s, sel_e) = self.selection_range()
  let has_sel = sel_s < sel_e
  let cur = align_utf16_down(self.text, self.focus)
  let len = self.text.length()

  if selector_id == sel_move_left {
    let target = if has_sel { sel_s } else { prev_code_point(self.text, cur) }
    return (self.move_caret_to(target, false, Downstream, -1.0), true)
  }
  if selector_id == sel_move_right {
    let target = if has_sel { sel_e } else { next_code_point(self.text, cur) }
    return (self.move_caret_to(target, false, Downstream, -1.0), true)
  }
  if selector_id == sel_move_left_and_modify_selection {
    let target = prev_code_point(self.text, cur)
    return (self.move_caret_to(target, true, Downstream, -1.0), true)
  }
  if selector_id == sel_move_right_and_modify_selection {
    let target = next_code_point(self.text, cur)
    return (self.move_caret_to(target, true, Downstream, -1.0), true)
  }
  if selector_id == sel_move_word_left {
    let target = prev_word_boundary(self.text, cur)
    return (self.move_caret_to(target, false, Downstream, -1.0), true)
  }
  if selector_id == sel_move_word_right {
    let target = next_word_boundary(self.text, cur)
    return (self.move_caret_to(target, false, Downstream, -1.0), true)
  }
  if selector_id == sel_delete_backward {
    if has_sel {
      return (self.delete_range(sel_s, sel_e), true)
    }
    let prev = prev_code_point(self.text, cur)
    return (self.delete_range(prev, cur), true)
  }
  if selector_id == sel_delete_forward {
    if has_sel {
      return (self.delete_range(sel_s, sel_e), true)
    }
    let next = next_code_point(self.text, cur)
    return (self.delete_range(cur, next), true)
  }
  if selector_id == sel_delete_word_backward {
    if has_sel {
      return (self.delete_range(sel_s, sel_e), true)
    }
    let prev = prev_word_boundary(self.text, cur)
    return (self.delete_range(prev, cur), true)
  }
  if selector_id == sel_delete_word_forward {
    if has_sel {
      return (self.delete_range(sel_s, sel_e), true)
    }
    let next = next_word_boundary(self.text, cur)
    return (self.delete_range(cur, next), true)
  }
  if selector_id == sel_insert_newline {
    if multiline {
      return (self.apply_insert_text(-1, 0, "\n", multiline=true), true)
    }
    return (self, false)
  }
  if selector_id == sel_insert_tab || selector_id == sel_insert_backtab {
    // Batch 1: Tab / Shift+Tab falls through to focus traversal when not composing
    return (self, false)
  }
  if selector_id == sel_cancel_operation {
    if has_sel {
      return (self.move_caret_to(cur, false, Downstream, -1.0), true)
    }
    return (self, false)
  }

  // Visual line operations (Up/Down, Line Start/End, DeleteToBeginningOfLine)
  let is_up = selector_id == sel_move_up ||
    selector_id == sel_move_up_and_modify_selection
  let is_down = selector_id == sel_move_down ||
    selector_id == sel_move_down_and_modify_selection
  let is_bol = selector_id == sel_move_to_beginning_of_line ||
    selector_id == sel_move_to_beginning_of_line_and_modify_selection
  let is_eol = selector_id == sel_move_to_end_of_line ||
    selector_id == sel_move_to_end_of_line_and_modify_selection
  let is_del_bol = selector_id == sel_delete_to_beginning_of_line

  if is_up || is_down || is_bol || is_eol || is_del_bol {
    let expand = selector_id == sel_move_up_and_modify_selection ||
      selector_id == sel_move_down_and_modify_selection ||
      selector_id == sel_move_to_beginning_of_line_and_modify_selection ||
      selector_id == sel_move_to_end_of_line_and_modify_selection
    // Without a layout the lines are the hard lines: a soft wrap is not
    // known, and the whole text is never taken for one line.
    let bol = find_hard_line_start(self.text, cur)
    let eol = find_hard_line_end(self.text, cur)
    let gx = self.goal_x_pt
    if is_bol {
      return (self.move_caret_to(bol, expand, Downstream, gx), true)
    }
    if is_eol {
      return (self.move_caret_to(eol, expand, Downstream, gx), true)
    }
    if is_del_bol {
      return (
        if has_sel {
          self.delete_range(sel_s, sel_e)
        } else {
          self.delete_range(bol, cur)
        },
        true,
      )
    }
    // Up and Down keep the UTF-16 column, clamped to the target line.
    let col = cur - bol
    if is_up {
      if bol == 0 {
        return (self.move_caret_to(0, expand, Downstream, gx), true)
      }
      let start = find_hard_line_start(self.text, bol - 1)
      let target = align_utf16_down(
        self.text,
        clamp_i32(start + col, start, bol - 1),
      )
      return (self.move_caret_to(target, expand, Downstream, gx), true)
    }
    if is_down {
      if eol == len {
        return (self.move_caret_to(len, expand, Downstream, gx), true)
      }
      let start = eol + 1
      let end = find_hard_line_end(self.text, start)
      let target = align_utf16_down(
        self.text,
        clamp_i32(start + col, start, end),
      )
      return (self.move_caret_to(target, expand, Downstream, gx), true)
    }
  }
  (self, false)
}

///|
/// Execute one frozen `KeyInterp::Selector` (`1..23`), returning `(next_state, consumed)`.
/// Only a visual-line selector with a shaped paragraph consults `shaper`;
/// every other one is `apply_unshaped_selector`.
pub fn[T : TextLayoutPort] TextEditState::apply_selector(
  self : TextEditState,
  selector_id : UInt32,
  shaper : T,
  sp_opt : ShapedParagraph?,
  font_size_pt : Float,
  multiline~ : Bool = false,
) -> (TextEditState, Bool) {
  guard is_visual_line_selector(selector_id) && sp_opt is Some(sp) else {
    return self.apply_unshaped_selector(selector_id, multiline~)
  }
  let (sel_s, sel_e) = self.selection_range()
  let has_sel = sel_s < sel_e
  let cur = align_utf16_down(self.text, self.focus)
  let len = self.text.length()
  let is_up = selector_id == sel_move_up ||
    selector_id == sel_move_up_and_modify_selection
  let is_down = selector_id == sel_move_down ||
    selector_id == sel_move_down_and_modify_selection
  let is_bol = selector_id == sel_move_to_beginning_of_line ||
    selector_id == sel_move_to_beginning_of_line_and_modify_selection
  let is_eol = selector_id == sel_move_to_end_of_line ||
    selector_id == sel_move_to_end_of_line_and_modify_selection
  let is_del_bol = selector_id == sel_delete_to_beginning_of_line

  if is_up || is_down || is_bol || is_eol || is_del_bol {
    let expand = selector_id == sel_move_up_and_modify_selection ||
      selector_id == sel_move_down_and_modify_selection ||
      selector_id == sel_move_to_beginning_of_line_and_modify_selection ||
      selector_id == sel_move_to_end_of_line_and_modify_selection
    let lines = editable_visual_lines(self.text, sp, font_size_pt)
    let n = lines.length()
    let (cur_line, _) = resolve_caret_visual_line(lines, cur, self.affinity)
    if is_bol {
      let target = lines[cur_line].utf16_start
      return (self.move_caret_to(target, expand, Downstream, -1.0), true)
    }
    if is_eol {
      let ln = lines[cur_line]
      let target = ln.utf16_start + ln.utf16_len
      let aff : CaretAffinity = if is_soft_wrap_boundary(lines, cur_line) {
        Upstream
      } else {
        Downstream
      }
      return (self.move_caret_to(target, expand, aff, -1.0), true)
    }
    if is_del_bol {
      if has_sel {
        return (self.delete_range(sel_s, sel_e), true)
      }
      let target = lines[cur_line].utf16_start
      return (self.delete_range(target, cur), true)
    }
    // Up / Down with sticky goal_x_pt
    let gx : Float = if self.goal_x_pt >= 0.0 &&
      !self.goal_x_pt.is_nan() &&
      !self.goal_x_pt.is_inf() {
      self.goal_x_pt
    } else {
      match caret_x_on_visual_line(shaper, sp, lines, cur_line, cur) {
        Some(x) => x
        None => 0.0
      }
    }
    if is_up {
      if cur_line <= 0 {
        return (self.move_caret_to(0, expand, Downstream, gx), true)
      }
      let dst_line = cur_line - 1
      let dst_ln = lines[dst_line]
      let raw_off = if dst_line >= sp.lines.length() {
        Some(dst_ln.utf16_start)
      } else {
        shaper.utf16_for_x(sp.shape_id, dst_line, gx - dst_ln.x_pt)
      }
      match raw_off {
        Some(off) => {
          let aligned = align_utf16_down(self.text, off)
          let hi = dst_ln.utf16_start + dst_ln.utf16_len
          let aff : CaretAffinity = if aligned == hi &&
            is_soft_wrap_boundary(lines, dst_line) {
            Upstream
          } else {
            Downstream
          }
          return (self.move_caret_to(aligned, expand, aff, gx), true)
        }
        None =>
          return (
            self.move_caret_to(dst_ln.utf16_start, expand, Downstream, gx),
            true,
          )
      }
    }
    if is_down {
      if cur_line + 1 >= n {
        return (self.move_caret_to(len, expand, Downstream, gx), true)
      }
      let dst_line = cur_line + 1
      let dst_ln = lines[dst_line]
      let raw_off = if dst_line >= sp.lines.length() {
        Some(dst_ln.utf16_start)
      } else {
        shaper.utf16_for_x(sp.shape_id, dst_line, gx - dst_ln.x_pt)
      }
      match raw_off {
        Some(off) => {
          let aligned = align_utf16_down(self.text, off)
          let hi = dst_ln.utf16_start + dst_ln.utf16_len
          let aff : CaretAffinity = if aligned == hi &&
            is_soft_wrap_boundary(lines, dst_line) {
            Upstream
          } else {
            Downstream
          }
          return (self.move_caret_to(aligned, expand, aff, gx), true)
        }
        None =>
          return (
            self.move_caret_to(dst_ln.utf16_start, expand, Downstream, gx),
            true,
          )
      }
    }
  }
  (self, false)
}

///|
/// Execute one `KeyInterp` sub-record according to `docs/phase2-spec.md` §2.1:
/// `Selector` runs ONLY when `!self.has_marked()` at that step.
pub fn[T : TextLayoutPort] TextEditState::apply_key_interp(
  self : TextEditState,
  interp : KeyInterp,
  shaper : T,
  sp_opt : ShapedParagraph?,
  font_size_pt : Float,
  multiline~ : Bool = false,
) -> (TextEditState, Bool) {
  match interp {
    InsertText(repl_start, repl_len, s) =>
      (self.apply_insert_text(repl_start, repl_len, s, multiline~), true)
    SetMarkedText(repl_start, repl_len, sel_s, sel_l, s, clauses) =>
      (
        self.apply_set_marked_text(
          repl_start,
          repl_len,
          sel_s,
          sel_l,
          s,
          clauses,
          multiline~,
        ),
        true,
      )
    UnmarkText => (self.apply_unmark_text(), true)
    Selector(code) =>
      if self.has_marked() {
        // Composition owns selectors until committed or unmarked.
        (self, true)
      } else {
        self.apply_selector(code, shaper, sp_opt, font_size_pt, multiline~)
      }
    SpillRef(_) => (self, false)
  }
}

///|
/// Selectors whose result depends on visual line layout.
pub fn is_visual_line_selector(sel : UInt32) -> Bool {
  sel == sel_move_up ||
  sel == sel_move_down ||
  sel == sel_move_up_and_modify_selection ||
  sel == sel_move_down_and_modify_selection ||
  sel == sel_move_to_beginning_of_line ||
  sel == sel_move_to_beginning_of_line_and_modify_selection ||
  sel == sel_move_to_end_of_line ||
  sel == sel_move_to_end_of_line_and_modify_selection ||
  sel == sel_delete_to_beginning_of_line
}

///|
/// Single-source word range at UTF-16 offset `pos`, reusing `char_word_class` from `Opt+Arrow`
/// (`docs/phase3-spec.md` §3.1.2). Never splits surrogate pairs and never crosses hard `\n`.
pub fn word_range_at(text : String, pos : Int32) -> (Int32, Int32) {
  let len = text.length()
  if len == 0 {
    return (0, 0)
  }
  let mut p = align_utf16_down(text, pos)
  if p >= len {
    p = prev_code_point(text, len)
  }
  // If clicked right on a hard newline, select the newline itself.
  p = word_base(text, p)
  if text.code_unit_at(p).to_int() == 0x0A {
    return (p, p + 1)
  }
  let cls = char_word_class(text, p)
  if cls == 2 {
    // CJK / Emoji: single scalar word unit (matches Opt+Arrow tokenizer).
    return (p, word_next(text, p))
  }
  let mut start = p
  while start > 0 {
    let prev = word_base(text, prev_code_point(text, start))
    if text.code_unit_at(prev).to_int() == 0x0A {
      break
    }
    if char_word_class(text, prev) == cls {
      start = prev
    } else {
      break
    }
  }
  let mut end = word_next(text, p)
  while end < len {
    if text.code_unit_at(end).to_int() == 0x0A {
      break
    }
    if char_word_class(text, end) == cls {
      end = word_next(text, end)
    } else {
      break
    }
  }
  (start, end)
}

///|
/// Hard-paragraph range (`\n`-delimited, including trailing `\n` when present) at UTF-16 offset `pos`
/// for triple-click and paragraph-granularity drag selection (`docs/phase3-spec.md` §3.1.2).
pub fn paragraph_range_at(text : String, pos : Int32) -> (Int32, Int32) {
  let len = text.length()
  if len == 0 {
    return (0, 0)
  }
  let p = align_utf16_down(text, pos)
  let mut start = if p == len &&
    p > 0 &&
    text.code_unit_at(p - 1).to_int() == 0x0A {
    p
  } else {
    p
  }
  while start > 0 {
    if text.code_unit_at(start - 1).to_int() == 0x0A {
      break
    }
    start = prev_code_point(text, start)
  }
  let mut end = p
  while end < len {
    let cu = text.code_unit_at(end).to_int()
    end = next_code_point(text, end)
    if cu == 0x0A {
      break
    }
  }
  (start, end)
}

///|
/// Extend or set selection at word/paragraph granularity bidirectionally from `anchor_range`
/// toward `hit_range` (`docs/phase3-spec.md` §3.1.2).
pub fn TextEditState::apply_pointer_range(
  self : TextEditState,
  anchor_range : (Int32, Int32),
  hit_range : (Int32, Int32),
) -> TextEditState {
  let (a0, a1) = align_utf16_range_outward(
    self.text,
    anchor_range.0,
    anchor_range.1,
  )
  let (h0, h1) = align_utf16_range_outward(self.text, hit_range.0, hit_range.1)
  let (next_anchor, next_focus) = if h0 < a0 {
    (a1, h0)
  } else if h1 > a1 {
    (a0, h1)
  } else {
    (a0, a1)
  }
  {
    ..self,
    anchor: next_anchor,
    focus: next_focus,
    goal_x_pt: -1.0,
    affinity: Downstream,
  }.normalized()
}

///|
/// Multiline `PageUp` (`direction < 0`) / `PageDown` (`direction > 0`) moving by the editor's
/// own viewport height while preserving sticky `goal_x_pt` (`docs/phase3-spec.md` §3.1.3).
pub fn[T : TextLayoutPort] TextEditState::apply_page_move(
  self : TextEditState,
  direction : Int32,
  viewport_h_pt : Float,
  expand : Bool,
  shaper : T,
  sp_opt : ShapedParagraph?,
  font_size_pt : Float,
) -> TextEditState {
  if self.has_marked() {
    return self
  }
  let len = self.text.length()
  let cur = align_utf16_down(self.text, clamp_i32(self.focus, 0, len))
  guard sp_opt is Some(sp) else {
    let target = if direction < 0 { 0 } else { len }
    return self.move_caret_to(target, expand, Downstream, -1.0)
  }
  let lines = editable_visual_lines(self.text, sp, font_size_pt)
  let n = lines.length()
  if n == 0 {
    return self
  }
  let (cur_line, _eff_aff) = resolve_caret_visual_line(
    lines,
    cur,
    self.affinity,
  )
  let gx : Float = if self.goal_x_pt >= 0.0 &&
    !self.goal_x_pt.is_nan() &&
    !self.goal_x_pt.is_inf() {
    self.goal_x_pt
  } else {
    match caret_x_on_visual_line(shaper, sp, lines, cur_line, cur) {
      Some(x) => x
      None => 0.0
    }
  }
  let (band_top, band_bot) = visual_line_band(lines, cur_line)
  let line_h = if band_bot > band_top {
    band_bot - band_top
  } else if font_size_pt > 0.0 {
    font_size_pt * 1.25
  } else {
    16.0
  }
  let safe_vh = if viewport_h_pt.is_nan() ||
    viewport_h_pt.is_inf() ||
    viewport_h_pt <= 0.0 {
    line_h
  } else {
    viewport_h_pt
  }
  let raw_step = (safe_vh / line_h).to_int() - 1
  let step = if raw_step >= 1 { raw_step } else { 1 }
  if direction < 0 {
    if cur_line <= 0 {
      return self.move_caret_to(0, expand, Downstream, gx)
    }
    let dst_line = if cur_line > step { cur_line - step } else { 0 }
    let dst_ln = lines[dst_line]
    let raw_off = if dst_line >= sp.lines.length() {
      Some(dst_ln.utf16_start)
    } else {
      shaper.utf16_for_x(sp.shape_id, dst_line, gx - dst_ln.x_pt)
    }
    match raw_off {
      Some(off) => {
        let aligned = align_utf16_down(self.text, off)
        let hi = dst_ln.utf16_start + dst_ln.utf16_len
        let aff : CaretAffinity = if aligned == hi &&
          is_soft_wrap_boundary(lines, dst_line) {
          Upstream
        } else {
          Downstream
        }
        self.move_caret_to(aligned, expand, aff, gx)
      }
      None => self.move_caret_to(dst_ln.utf16_start, expand, Downstream, gx)
    }
  } else {
    if cur_line + 1 >= n {
      return self.move_caret_to(len, expand, Downstream, gx)
    }
    let dst_line = if cur_line + step < n { cur_line + step } else { n - 1 }
    let dst_ln = lines[dst_line]
    let raw_off = if dst_line >= sp.lines.length() {
      Some(dst_ln.utf16_start)
    } else {
      shaper.utf16_for_x(sp.shape_id, dst_line, gx - dst_ln.x_pt)
    }
    match raw_off {
      Some(off) => {
        let aligned = align_utf16_down(self.text, off)
        let hi = dst_ln.utf16_start + dst_ln.utf16_len
        let aff : CaretAffinity = if aligned == hi &&
          is_soft_wrap_boundary(lines, dst_line) {
          Upstream
        } else {
          Downstream
        }
        self.move_caret_to(aligned, expand, aff, gx)
      }
      None => self.move_caret_to(dst_ln.utf16_start, expand, Downstream, gx)
    }
  }
}

///|
/// The end of the hard line holding `pos`: the next LF, or the end of `text`.
fn find_hard_line_end(text : String, pos : Int32) -> Int32 {
  let len = text.length()
  let mut p = clamp_i32(pos, 0, len)
  while p < len && text.code_unit_at(p).to_int() != 0x0A {
    p = p + 1
  }
  p
}

///|
fn find_hard_line_start(text : String, pos : Int32) -> Int32 {
  let mut p = align_utf16_down(text, clamp_i32(pos, 0, text.length()))
  while p > 0 {
    if text.code_unit_at(p - 1).to_int() == 0x0A {
      break
    }
    p = prev_code_point(text, p)
  }
  p
}

///|
/// Trim unchanged scalar-aligned prefix and suffix between `old_text[start..old_end]` and `repl`
/// so returned `(edit_start, trim_old_end, trim_new_end)` bounds cover only the modified slice.
fn trim_edit_bounds(
  old_text : String,
  start : Int32,
  old_end : Int32,
  repl : String,
) -> (Int32, Int32, Int32) {
  let old_len = old_end - start
  let new_len = repl.length()
  let mut pref = 0
  while pref < old_len &&
        pref < new_len &&
        old_text.code_unit_at(start + pref) == repl.code_unit_at(pref) {
    pref = pref + 1
  }
  if pref > 0 &&
    pref < old_len &&
    is_low_surrogate(old_text.code_unit_at(start + pref).to_int()) &&
    is_high_surrogate(old_text.code_unit_at(start + pref - 1).to_int()) {
    pref = pref - 1
  }
  let mut suf = 0
  while suf < old_len - pref &&
        suf < new_len - pref &&
        old_text.code_unit_at(old_end - 1 - suf) ==
        repl.code_unit_at(new_len - 1 - suf) {
    suf = suf + 1
  }
  if suf > 0 {
    let old_suf_idx = old_end - suf
    if old_suf_idx > start + pref &&
      old_suf_idx < old_end &&
      is_low_surrogate(old_text.code_unit_at(old_suf_idx).to_int()) &&
      is_high_surrogate(old_text.code_unit_at(old_suf_idx - 1).to_int()) {
      suf = suf - 1
    }
  }
  (start + pref, old_end - suf, start + new_len - suf)
}

///|
/// Multiline `Tab` indentation when `tab_inserts == true` (`docs/phase3-spec.md` §3.1.3).
/// Collapsed caret inserts `indent_str`; non-empty selection indents every touched hard line.
/// Returns `(next_state, (edit_start, old_end, new_end))` for O(delta) `EditOp` construction.
pub fn TextEditState::apply_indent(
  self : TextEditState,
  indent_str~ : String = "\t",
) -> (TextEditState, (Int32, Int32, Int32)) {
  let cur = self.normalized()
  let (sel_s, sel_e) = cur.selection_range()
  let ind_len = indent_str.length()
  if sel_s == sel_e {
    let next_text = replace_utf16_range(cur.text, sel_s, sel_s, indent_str)
    let next_pos = sel_s + ind_len
    let next = TextEditState::{
      ..cur,
      text: next_text,
      anchor: next_pos,
      focus: next_pos,
      goal_x_pt: -1.0,
      affinity: Downstream,
    }.normalized()
    return (next, (sel_s, sel_s, next_pos))
  }
  let block_start = find_hard_line_start(cur.text, sel_s)
  // Exclude trailing empty line if selection ends right after a newline.
  let eff_end = if sel_e > sel_s &&
    cur.text.code_unit_at(sel_e - 1).to_int() == 0x0A {
    sel_e - 1
  } else {
    sel_e
  }
  // Only characters up to the start of the last touched hard line need rewriting;
  // the last touched line's body is untouched and never copied into the EditOp.
  let block_end = find_hard_line_start(cur.text, eff_end)
  let sb = StringBuilder()
  let mut lines_indented = 0
  let mut i = block_start
  let mut at_line_start = true
  while i < block_end {
    if at_line_start {
      sb.write_string(indent_str)
      lines_indented = lines_indented + 1
      at_line_start = false
    }
    let cu = cur.text.code_unit_at(i).to_int()
    if i + 1 < block_end &&
      is_high_surrogate(cu) &&
      is_low_surrogate(cur.text.code_unit_at(i + 1).to_int()) {
      let lo = cur.text.code_unit_at(i + 1).to_int()
      let cp = 0x10000 + ((cu - 0xD800) << 10) + (lo - 0xDC00)
      sb.write_char(Int32::unsafe_to_char(cp))
      i = i + 2
    } else {
      sb.write_char(Int32::unsafe_to_char(cu))
      if cu == 0x0A {
        at_line_start = true
      }
      i = i + 1
    }
  }
  if at_line_start {
    sb.write_string(indent_str)
    lines_indented = lines_indented + 1
  }
  let repl = sb.to_string()
  let next_text = replace_utf16_range(cur.text, block_start, block_end, repl)
  let delta_total = lines_indented * ind_len
  let next_a = if cur.anchor <= cur.focus {
    cur.anchor + ind_len
  } else {
    cur.anchor + delta_total
  }
  let next_f = if cur.anchor <= cur.focus {
    cur.focus + delta_total
  } else {
    cur.focus + ind_len
  }
  let next = TextEditState::{
    ..cur,
    text: next_text,
    anchor: next_a,
    focus: next_f,
    goal_x_pt: -1.0,
    affinity: Downstream,
  }.normalized()
  (next, trim_edit_bounds(cur.text, block_start, block_end, repl))
}

///|
/// Multiline `Shift+Tab` dedentation when `tab_inserts == true` (`docs/phase3-spec.md` §3.1.3).
/// Strips one leading `\t` or up to `spaces_per_tab` leading ASCII spaces from each touched hard line.
/// Returns `None` when no touched line has removable leading whitespace.
pub fn TextEditState::apply_dedent(
  self : TextEditState,
  spaces_per_tab~ : Int32 = 2,
) -> (TextEditState, (Int32, Int32, Int32))? {
  let cur = self.normalized()
  let (sel_s, sel_e) = cur.selection_range()
  let block_start = find_hard_line_start(cur.text, sel_s)
  let eff_end = if sel_e > sel_s &&
    cur.text.code_unit_at(sel_e - 1).to_int() == 0x0A {
    sel_e - 1
  } else {
    sel_e
  }
  // Stop right after the removable leading whitespace of the last touched line so an
  // untouched tail (e.g. a 500k-CU single line) is never scanned or copied into the EditOp.
  let last_line_start = find_hard_line_start(cur.text, eff_end)
  let tlen = cur.text.length()
  let mut block_end = last_line_start
  if block_end < tlen {
    if cur.text.code_unit_at(block_end).to_int() == 0x09 {
      block_end = block_end + 1
    } else {
      let mut sp = 0
      while sp < spaces_per_tab &&
            block_end < tlen &&
            cur.text.code_unit_at(block_end).to_int() == 0x20 {
        block_end = block_end + 1
        sp = sp + 1
      }
    }
  }
  let sb = StringBuilder()
  let mut total_removed = 0
  let mut first_line_removed = 0
  let mut last_line_new_start = block_start
  let mut out_len = 0
  let mut line_idx = 0
  let mut i = block_start
  let mut at_line_start = true
  while i < block_end {
    if at_line_start {
      last_line_new_start = block_start + out_len
      let mut stripped = 0
      if cur.text.code_unit_at(i).to_int() == 0x09 {
        stripped = 1
      } else {
        while stripped < spaces_per_tab &&
              i + stripped < block_end &&
              cur.text.code_unit_at(i + stripped).to_int() == 0x20 {
          stripped = stripped + 1
        }
      }
      if line_idx == 0 {
        first_line_removed = stripped
      }
      total_removed = total_removed + stripped
      i = i + stripped
      line_idx = line_idx + 1
      at_line_start = false
      if i >= block_end {
        break
      }
    }
    let cu = cur.text.code_unit_at(i).to_int()
    if i + 1 < block_end &&
      is_high_surrogate(cu) &&
      is_low_surrogate(cur.text.code_unit_at(i + 1).to_int()) {
      let lo = cur.text.code_unit_at(i + 1).to_int()
      let cp = 0x10000 + ((cu - 0xD800) << 10) + (lo - 0xDC00)
      sb.write_char(Int32::unsafe_to_char(cp))
      out_len = out_len + 2
      i = i + 2
    } else {
      sb.write_char(Int32::unsafe_to_char(cu))
      out_len = out_len + 1
      if cu == 0x0A {
        at_line_start = true
      }
      i = i + 1
    }
  }
  if at_line_start {
    last_line_new_start = block_start + out_len
  }
  if total_removed == 0 {
    return None
  }
  let repl = sb.to_string()
  let next_text = replace_utf16_range(cur.text, block_start, block_end, repl)
  let adj_first = fn(pos : Int32) -> Int32 {
    let rel = pos - block_start
    if rel <= first_line_removed {
      block_start
    } else {
      pos - first_line_removed
    }
  }
  let adj_last = fn(pos : Int32) -> Int32 {
    let raw = pos - total_removed
    if raw < last_line_new_start {
      last_line_new_start
    } else {
      raw
    }
  }
  let (next_a, next_f) = if sel_s == sel_e {
    let p = adj_first(sel_s)
    (p, p)
  } else if cur.anchor <= cur.focus {
    (adj_first(cur.anchor), adj_last(cur.focus))
  } else {
    (adj_last(cur.anchor), adj_first(cur.focus))
  }
  let next = TextEditState::{
    ..cur,
    text: next_text,
    anchor: next_a,
    focus: next_f,
    goal_x_pt: -1.0,
    affinity: Downstream,
  }.normalized()
  Some((next, trim_edit_bounds(cur.text, block_start, block_end, repl)))
}
