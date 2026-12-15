///|
/// A literal match in a document. Start is zero-based; line and column are
/// one-based. preview_offset is the start relative to the clipped preview. Both start and column use UTF-16 code units.
pub struct SearchHit {
  start : Int32
  line : Int32
  column : Int32
  preview : String
  preview_offset : Int32
}

///|
fn is_line_break(unit : UInt16) -> Bool {
  unit == 0x0A || unit == 0x0D
}

///|
fn is_search_query(query : String) -> Bool {
  guard !query.is_empty() else { return false }
  for i in 0..<query.length() {
    if is_line_break(query[i]) {
      return false
    }
  }
  true
}

///|
fn search_preview(
  text : String,
  line_start : Int32,
  match_start : Int32,
  length : Int32,
) -> (String, Int32) {
  let budget = 80
  let left = (match_start - (budget - length).max(0) / 2).max(line_start)
  let bound = left + budget.min(text.length() - left)
  let mut right = match_start
  while right < bound && !is_line_break(text[right]) {
    right += 1
  }
  // The slice drops an incomplete surrogate pair on either edge.
  let prefix = text[left:match_start]
  (text[left:right].to_owned(), prefix.length())
}

///|
/// Return up to `limit` case-sensitive, non-overlapping matches for a nonempty
/// single-line query, in source order. CRLF, LF and CR delimit lines. Each
/// preview contains up to 80 UTF-16 code units from the matching line.
pub fn search_text(
  text : String,
  query : String,
  limit : Int32,
) -> Array[SearchHit] {
  let hits = []
  guard limit > 0 && is_search_query(query) else { return hits }
  let needle = query[:]
  let mut line = 1
  let mut line_start = 0
  for offset = 0; hits.length() < limit; {
    guard text[offset:].find(needle) is Some(relative) else { break }
    let start = offset + relative
    let mut cursor = offset
    while cursor < start {
      let unit = text[cursor]
      cursor += 1
      if is_line_break(unit) {
        if unit == 0x0D && cursor < start && text[cursor] == 0x0A {
          cursor += 1
        }
        line += 1
        line_start = cursor
      }
    }
    let (preview, preview_offset) = search_preview(
      text,
      line_start,
      start,
      query.length(),
    )
    hits.push({
      start,
      line,
      column: start - line_start + 1,
      preview,
      preview_offset,
    })
    continue start + query.length()
  }
  hits
}

///|
/// Select and reveal a verified match without changing the document, search
/// fields, or history. A stale range or active IME composition yields None.
pub fn State::reveal_match(
  self : State,
  start : Int32,
  query : String,
) -> State? {
  guard !self.is_composing() &&
    is_search_query(query) &&
    start >= 0 &&
    start <= self.source.length() - query.length() else {
    return None
  }
  let end = start + query.length()
  guard self.source.get_view(start~, end~) is Some(current) &&
    current == query[:] else {
    return None
  }
  Some(self.select_range(start, end))
}
