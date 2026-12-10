///|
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
    (c >= 0xF900 && c <= 0xFAFF) {
    2
  } else {
    3
  }
}

///|
fn prev_word_boundary(text : String, pos : Int32) -> Int32 {
  let mut p = align_utf16_down(text, pos)
  // Skip whitespace left
  while p > 0 {
    let prev = prev_code_point(text, p)
    if char_word_class(text, prev) == 0 {
      p = prev
    } else {
      break
    }
  }
  if p <= 0 {
    return 0
  }
  let first = prev_code_point(text, p)
  let cls = char_word_class(text, first)
  p = first
  // CJK/Emoji step one scalar per word; word/punct group contiguous runs of the same class
  if cls == 2 {
    return p
  }
  while p > 0 {
    let prev = prev_code_point(text, p)
    if char_word_class(text, prev) == cls {
      p = prev
    } else {
      break
    }
  }
  p
}

///|
fn next_word_boundary(text : String, pos : Int32) -> Int32 {
  let len = text.length()
  let mut p = align_utf16_down(text, pos)
  // Skip whitespace right
  while p < len {
    if char_word_class(text, p) == 0 {
      p = next_code_point(text, p)
    } else {
      break
    }
  }
  if p >= len {
    return len
  }
  let cls = char_word_class(text, p)
  p = next_code_point(text, p)
  if cls == 2 {
    return p
  }
  while p < len {
    if char_word_class(text, p) == cls {
      p = next_code_point(text, p)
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
fn TextEditState::resolve_replacement_range(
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
  let (s, e) = self.resolve_replacement_range(repl_start, repl_len)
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
  let (s, e) = self.resolve_replacement_range(repl_start, repl_len)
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
    })
  } else if ends_with_nl {
    let last = out[out.length() - 1]
    // Only synthesize when the shaper itself did not already emit a trailing empty line at `len`
    if last.utf16_start < len || last.utf16_len > 0 {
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
        baseline_y_pt: last.baseline_y_pt + line_h,
        ink_left_pt: 0.0,
        ink_top_pt: -last.ascent_pt,
        ink_right_pt: 0.0,
        ink_bottom_pt: last.descent_pt + last.leading_pt,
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
/// Seamless vertical band `[top_pt, bot_pt)` for visual line `idx`, shared identically by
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
  let bot = if i + 1 < n {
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
  shaper.caret_x_for_utf16(sp.shape_id, line_idx, abs_utf16)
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
  let raw_off = if target_line >= sp.lines.length() {
    Some(ln.utf16_start)
  } else {
    shaper.utf16_for_x(sp.shape_id, target_line, local_x_pt)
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
/// Execute one frozen `KeyInterp::Selector` (`1..23`), returning `(next_state, consumed)`.
pub fn[T : TextLayoutPort] TextEditState::apply_selector(
  self : TextEditState,
  selector_id : UInt32,
  shaper : T,
  sp_opt : ShapedParagraph?,
  font_size_pt : Float,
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
    match sp_opt {
      None => {
        if is_bol || is_up {
          return (
            self.move_caret_to(0, expand, Downstream, self.goal_x_pt),
            true,
          )
        }
        if is_eol || is_down {
          return (
            self.move_caret_to(len, expand, Downstream, self.goal_x_pt),
            true,
          )
        }
        if is_del_bol {
          return (
            if has_sel {
              self.delete_range(sel_s, sel_e)
            } else {
              self.delete_range(0, cur)
            },
            true,
          )
        }
      }
      Some(sp) => {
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
            shaper.utf16_for_x(sp.shape_id, dst_line, gx)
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
            shaper.utf16_for_x(sp.shape_id, dst_line, gx)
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
