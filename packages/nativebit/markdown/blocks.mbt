///|
/// Quotes and list items nest this deep. Markers below that are the text of the deepest block.
let max_depth : Int32 = 32

///|
/// A line with more cells than this heads no table.
let max_columns : Int32 = 128

///|
/// Lines `[start, end)` of the source.
priv struct Range {
  start : Int32
  end : Int32
}

///|
priv struct Marker {
  /// `-`, `+` or `*`, or `.` or `)` after a number.
  ch : Int32
  start : Int32?
  /// The columns before the marker, and from the marker to the content.
  offset : Int32
  padding : Int32
}

///|
priv enum Kind {
  Root
  Quote
  List(Marker)
  Item(Marker)
  Paragraph
  Heading(Int32)
  /// The fence's character and length, the columns before it, and the text after it.
  Fenced(Int32, Int32, Int32, String)
  /// A `<details>` element, and whether it starts open.
  Details(Bool)
  Indented
  Table(Array[Align], Range)
  Rule
}

///|
priv struct Node {
  mut kind : Kind
  /// The summary line of a details block, without its tags. There is one at most, also an empty one.
  mut summary : String?
  /// Where the line begins that the block began on.
  start : Int32
  children : Array[Node]
  /// The lines of a paragraph, a heading or a table.
  lines : Array[Range]
  code : StringBuilder
  mut blank_after : Bool
  mut loose : Bool
  /// The text may still go on: what is open in it is shown as if it were closed.
  mut growing : Bool
}

///|
fn Node::new(kind : Kind, start : Int32) -> Node {
  {
    kind,
    summary: None,
    start,
    children: [],
    lines: [],
    code: StringBuilder(),
    blank_after: false,
    loose: false,
    growing: false,
  }
}

///|
/// Reads a text line by line, as CommonMark's block structure algorithm does. Each line costs its
/// length and at most `max_depth` steps.
priv struct Blocks {
  src : String
  /// From the root to the innermost open block.
  open : Array[Node]
  definitions : Map[String, Link]
  /// Footnote definitions by id, as raw inline text.
  footnotes : Map[String, String]
  // The line, and where in it reading stands.
  mut line : Int32
  mut end : Int32
  mut pos : Int32
  mut col : Int32
  /// Columns left of a tab that a marker took a part of.
  mut tab : Int32
  // The next character that is no blank.
  mut next : Int32
  mut next_col : Int32
  /// How many closing tags of details were taken off the end of the line.
  mut cut : Int32
  /// The last line that goes on behind a closing tag. Reading cannot begin with it, as the tag would
  /// be text then.
  mut resumed : Int32
  /// The last line, still without its line break, in a text that grows.
  mut partial : Bool
  math : MathSyntax?
  /// The lines that begin before this offset are the inside of a formula.
  mut formula_end : Int32
  missing : FixedArray[Int32]
}

///|
fn Blocks::new(src : String, math : MathSyntax?) -> Blocks {
  {
    src,
    open: [Node::new(Root, 0)],
    definitions: Map([]),
    footnotes: Map([]),
    line: 0,
    end: 0,
    pos: 0,
    col: 0,
    tab: 0,
    next: 0,
    next_col: 0,
    cut: 0,
    resumed: -1,
    partial: false,
    math,
    formula_end: 0,
    missing: FixedArray::make(4, 0),
  }
}

///|
fn Blocks::tip(self : Blocks) -> Node {
  self.open[self.open.length() - 1]
}

///|
/// The code unit at `i` of the line, or -1 at its end.
fn Blocks::peek(self : Blocks, i : Int32) -> Int32 {
  if i < self.end {
    at(self.src, i)
  } else {
    -1
  }
}

///|
fn Blocks::look(self : Blocks) -> Unit {
  let mut p = self.pos
  let mut col = self.col
  while p < self.end {
    match at(self.src, p) {
      ' ' => col += 1
      '\t' =>
        col += if p == self.pos && self.tab > 0 {
          self.tab
        } else {
          4 - col % 4
        }
      _ => break
    }
    p += 1
  }
  self.next = p
  self.next_col = col
}

///|
fn Blocks::blank(self : Blocks) -> Bool {
  self.next >= self.end
}

///|
fn Blocks::indent(self : Blocks) -> Int32 {
  self.next_col - self.col
}

///|
fn Blocks::to_next(self : Blocks) -> Unit {
  self.pos = self.next
  self.col = self.next_col
  self.tab = 0
}

///|
/// Passes `n` characters that are no tabs.
fn Blocks::skip(self : Blocks, n : Int32) -> Unit {
  self.pos += n
  self.col += n
  self.tab = 0
}

///|
/// Passes up to `n` columns of blanks, which may end inside a tab.
fn Blocks::skip_columns(self : Blocks, n : Int32) -> Unit {
  let mut n = n
  while n > 0 && is_blank(self.peek(self.pos)) {
    let width = if at(self.src, self.pos) == ' ' {
      1
    } else if self.tab > 0 {
      self.tab
    } else {
      4 - self.col % 4
    }
    let step = n.min(width)
    self.col += step
    n -= step
    if step == width {
      self.pos += 1
      self.tab = 0
    } else {
      self.tab = width - step
    }
  }
}

///|
/// Closes the innermost block.
fn Blocks::close(self : Blocks) -> Unit {
  guard self.open.pop() is Some(node) else { return }
  match node.kind {
    Paragraph => {
      self.take_definitions(node)
      if node.lines.is_empty() {
        self.drop_child(node)
      }
    }
    List(_) => node.loose = is_loose(node)
    _ => ()
  }
}

///|
/// Takes back a block that was the last one of the innermost open block.
fn Blocks::drop_child(self : Blocks, node : Node) -> Unit {
  let children = self.tip().children
  if children.last() is Some(last) && physical_equal(last, node) {
    children.pop() |> ignore
  }
}

///|
fn ends_blank(node : Node) -> Bool {
  let mut node = node
  while true {
    if node.blank_after {
      return true
    }
    guard node.kind is (List(_) | Item(_)) && node.children.last() is Some(last) else {
      return false
    }
    node = last
  }
  false
}

///|
/// Whether a blank line stands between two items, or between two blocks of an item.
fn is_loose(list : Node) -> Bool {
  for i, item in list.children {
    let more = i + 1 < list.children.length()
    if more && ends_blank(item) {
      return true
    }
    for k, block in item.children {
      if (more || k + 1 < item.children.length()) && ends_blank(block) {
        return true
      }
    }
  }
  false
}

///|
/// Opens a block in the innermost one that can hold it, and closes those that cannot.
fn Blocks::add(self : Blocks, kind : Kind, start : Int32) -> Node {
  while true {
    match self.tip().kind {
      Root | Quote | Item(_) | Details(_) => break
      List(_) if kind is Item(_) => break
      _ => self.close()
    }
  }
  let node = Node::new(kind, start)
  self.tip().children.push(node)
  self.open.push(node)
  node
}

///|
fn Blocks::close_to(self : Blocks, length : Int32) -> Unit {
  while self.open.length() > length {
    self.close()
  }
}

///|
/// How many blocks quote or indent what is in the innermost one.
fn Blocks::depth(self : Blocks, matched : Int32) -> Int32 {
  let mut n = 0
  for i in 0..<matched {
    if self.open[i].kind is (Quote | Item(_) | Details(_)) {
      n += 1
    }
  }
  n
}

///|
/// Whether the open block at `i` goes on in this line. None when the line is its closing fence.
fn Blocks::goes_on(self : Blocks, i : Int32) -> Bool? {
  let node = self.open[i]
  self.look()
  match node.kind {
    Root | List(_) => Some(true)
    Quote =>
      if self.indent() <= 3 && self.peek(self.next) == '>' {
        self.to_next()
        self.skip(1)
        self.skip_columns(1)
        Some(true)
      } else {
        Some(false)
      }
    Item(marker) =>
      if self.blank() {
        if node.children.is_empty() {
          Some(false)
        } else {
          self.to_next()
          Some(true)
        }
      } else if self.indent() >= marker.offset + marker.padding {
        self.skip_columns(marker.offset + marker.padding)
        Some(true)
      } else {
        Some(false)
      }
    Paragraph | Table(_, _) => Some(!self.blank())
    Fenced(ch, length, offset, _) => {
      if self.indent() <= 3 {
        let mut p = self.next
        while self.peek(p) == ch {
          p += 1
        }
        if p - self.next >= length && self.only_blanks(p) {
          return None
        }
      }
      self.skip_columns(offset)
      Some(true)
    }
    Indented =>
      if self.indent() >= 4 {
        self.skip_columns(4)
        Some(true)
      } else if self.blank() {
        self.to_next()
        Some(true)
      } else {
        Some(false)
      }
    Details(_) => Some(true)
    Heading(_) | Rule => Some(false)
  }
}

///|
fn Blocks::only_blanks(self : Blocks, from : Int32) -> Bool {
  for p in from..<self.end {
    if !is_blank(at(self.src, p)) {
      return false
    }
  } nobreak {
    true
  }
}

///|
fn Blocks::is_rule(self : Blocks) -> Bool {
  let ch = self.peek(self.next)
  guard ch == '*' || ch == '-' || ch == '_' else { return false }
  let mut n = 0
  for p in self.next..<self.end {
    let c = at(self.src, p)
    if c == ch {
      n += 1
    } else if !is_blank(c) {
      return false
    }
  }
  n >= 3
}

///|
/// The marker of an item at `next`, with reading moved to its content.
fn Blocks::read_marker(self : Blocks, in_paragraph : Bool) -> Marker? {
  let offset = self.indent()
  let c = self.peek(self.next)
  let mut p = self.next
  let mut start = None
  let ch = if c == '-' || c == '+' || c == '*' {
    c
  } else {
    let mut n = 0
    while p - self.next < 9 && is_digit(self.peek(p)) {
      n = n * 10 + self.peek(p) - 48
      p += 1
    }
    let c = self.peek(p)
    guard p > self.next && (c == '.' || c == ')') else { return None }
    guard !in_paragraph || n == 1 else { return None }
    start = Some(n)
    c
  }
  p += 1
  guard self.peek(p) < 0 || is_blank(self.peek(p)) else { return None }
  guard !in_paragraph || !self.only_blanks(p) else { return None }
  let width = p - self.next
  self.to_next()
  self.skip(width)
  self.look()
  let gap = self.indent()
  let padding = if self.blank() || gap > 4 {
    self.skip_columns(1)
    width + 1
  } else {
    self.to_next()
    width + gap
  }
  Some({ ch, start, offset, padding, })
}

///|
/// The columns of the line under a table's header, or None when it is no such line.
fn Blocks::read_delimiters(self : Blocks) -> Array[Align]? {
  let align : Array[Align] = []
  let mut p = self.next
  let mut lines = false
  if self.peek(p) == '|' {
    lines = true
    p += 1
  }
  while true {
    while is_blank(self.peek(p)) {
      p += 1
    }
    if p >= self.end && !align.is_empty() {
      break
    }
    let left = self.peek(p) == ':'
    if left {
      p += 1
    }
    let start = p
    while self.peek(p) == '-' {
      p += 1
    }
    guard p > start && align.length() < max_columns else { return None }
    let right = self.peek(p) == ':'
    if right {
      p += 1
    }
    lines = lines || left || right
    align.push(
      match (left, right) {
        (false, false) => Natural
        (true, false) => Left
        (true, true) => Center
        (false, true) => Right
      },
    )
    while is_blank(self.peek(p)) {
      p += 1
    }
    if p >= self.end {
      break
    }
    guard self.peek(p) == '|' else { return None }
    lines = true
    p += 1
  }
  if lines {
    Some(align)
  } else {
    None
  }
}

///|
/// The cells of a row, without the blanks around them.
fn split_row(src : String, row : Range, limit : Int32) -> Array[Range] {
  let cells : Array[Range] = []
  let mut p = row.start
  let mut end = row.end
  while p < end && is_blank(at(src, p)) {
    p += 1
  }
  while end > p && is_blank(at(src, end - 1)) {
    end -= 1
  }
  if at(src, p) == '|' {
    p += 1
  }
  while p < end && cells.length() < limit {
    let start = p
    while p < end && at(src, p) != '|' {
      p += if at(src, p) == '\\' && p + 1 < end { 2 } else { 1 }
    }
    let mut from = start
    let mut to = p
    while from < to && is_blank(at(src, from)) {
      from += 1
    }
    while to > from && is_blank(at(src, to - 1)) {
      to -= 1
    }
    cells.push({ start: from, end: to, })
    p += 1
  }
  cells
}

///|
/// Makes the last line of the paragraph a table's header when it has a cell for each column.
fn Blocks::start_table(
  self : Blocks,
  paragraph : Node,
  align : Array[Align],
) -> Bool {
  guard paragraph.lines.last() is Some(header) &&
    header.start >= self.formula_end else {
    return false
  }
  guard split_row(self.src, header, max_columns + 1).length() == align.length() else {
    return false
  }
  paragraph.lines.pop() |> ignore
  self.close()
  // It starts where the paragraph did: read again from the header alone, a line that went on with
  // the paragraph could be something else.
  self.add(Table(align, header), paragraph.start) |> ignore
  true
}

///|
/// What the rest of a line began.
priv enum Begun {
  Nothing
  /// The rest of the line is in the new block.
  Block
  /// The line is used up.
  Line
}

///|
/// Whether `text` is at `p` of the line.
fn Blocks::starts(self : Blocks, p : Int32, text : String) -> Bool {
  p + text.length() <= self.end &&
  (0).until(text.length()).all(k => at(self.src, p + k) == at(text, k))
}

///|
/// Where `text` first is in the line from `p` on.
fn Blocks::find(self : Blocks, p : Int32, text : String) -> Int32? {
  p.until(self.end).find_first(p => self.starts(p, text))
}

///|
/// Goes on at `p`, behind a tag. What follows it stands on its own line.
fn Blocks::after_tag(self : Blocks, p : Int32) -> Begun {
  if self.only_blanks(p) {
    return Line
  }
  self.col = self.next_col + (p - self.next)
  self.pos = p
  self.tab = 0
  Block
}

///|
/// Takes a closing tag off the end of a line that opens details, whose own tag ends at `from`. It
/// closes the innermost ones once the line is read, so a line closes no more than it opens.
fn Blocks::cut_close(self : Blocks, from : Int32) -> Unit {
  let mut end = self.end
  while end > from && is_blank(at(self.src, end - 1)) {
    end -= 1
  }
  let start = end - details_end.length()
  let mut p = start
  while p > from && at(self.src, p - 1) == '\\' {
    p -= 1
  }
  if start >= from && (start - p) % 2 == 0 && self.starts(start, details_end) {
    self.end = start
    self.cut += 1
  }
}

///|
/// Closes the innermost details that the first `matched` blocks are in, with everything in them.
/// Inside of code the tag is code.
fn Blocks::close_details(self : Blocks, matched : Int32) -> Bool {
  for i = matched - 1; i > 0; i = i - 1 {
    match self.open[i].kind {
      Details(_) => {
        self.close_to(i)
        return true
      }
      Fenced(_, _, _, _) | Indented => break
      _ => ()
    }
  }
  false
}

///|
/// Closes what `cut_close` took the tags of, as if each stood on a line of its own.
fn Blocks::close_cut(self : Blocks) -> Unit {
  for _ in 0..<self.cut {
    if self.tip().kind is Indented {
      self.close()
    }
    if !self.close_details(self.open.length()) {
      self.tip().code.write_string("\{details_end}\n")
    }
  }
  self.cut = 0
}

///|
let details_end : String = "</details>"

///|
/// Where `needle` first occurs in `s`, or -1.
fn find_in(s : String, needle : String) -> Int32 {
  match s.find(needle) {
    Some(i) => i
    None => -1
  }
}

///|
/// Starts the block that the line begins with, if it begins one. `matched` open blocks go on.
fn Blocks::start_block(self : Blocks, matched : Int32) -> Begun {
  let container = self.open[matched - 1]
  let in_paragraph = container.kind is Paragraph
  if self.indent() >= 4 {
    // An open paragraph takes the text, whether or not its containers go on.
    if self.tip().kind is Paragraph ||
      self.blank() ||
      container.kind is Table(_, _) {
      return Nothing
    }
    self.close_to(matched)
    self.skip_columns(4)
    self.add(Indented, self.line) |> ignore
    return Block
  }
  let c = self.peek(self.next)
  match c {
    '>' if self.depth(matched) < max_depth => {
      self.close_to(matched)
      self.to_next()
      self.skip(1)
      self.skip_columns(1)
      self.add(Quote, self.line) |> ignore
      return Block
    }
    '#' => {
      let mut p = self.next
      while self.peek(p) == '#' {
        p += 1
      }
      let level = p - self.next
      if level <= 6 && (self.peek(p) < 0 || is_blank(self.peek(p))) {
        self.close_to(matched)
        let node = self.add(Heading(level), self.line)
        node.lines.push(self.heading_text(p))
        node.growing = self.partial
        self.close()
        return Line
      }
    }
    '`' | '~' => {
      let mut p = self.next
      while self.peek(p) == c {
        p += 1
      }
      let length = p - self.next
      if length >= 3 {
        let info = slice(self.src, p, self.end)
        if c == '~' || !info.contains("`") {
          let offset = self.indent()
          self.close_to(matched)
          self.add(Fenced(c, length, offset, info), self.line) |> ignore
          return Line
        }
      }
    }
    _ => ()
  }
  if in_paragraph && (c == '=' || c == '-') {
    let mut p = self.next
    while self.peek(p) == c {
      p += 1
    }
    if self.only_blanks(p) {
      self.take_definitions(container)
      if !container.lines.is_empty() {
        container.kind = Heading(if c == '=' { 1 } else { 2 })
        self.close()
        return Line
      }
    }
  }
  if self.is_rule() {
    self.close_to(matched)
    self.add(Rule, self.line) |> ignore
    self.close()
    return Line
  }
  if container.kind is Details(_) &&
    container.summary is None &&
    self.starts(self.next, "<summary>") {
    let from = self.next + 9
    let end = self.find(from, "</summary>").unwrap_or(self.end)
    container.summary = Some(slice(self.src, from, end).trim().to_owned())
    return self.after_tag(end + 10)
  }
  if !in_paragraph &&
    self.depth(matched) < max_depth &&
    self.starts(self.next, "<details") &&
    self.peek(self.next + 8) is ('>' | ' ') {
    let from = self.next + 8
    let end = self.find(from, ">").unwrap_or(self.end)
    let tag = slice(self.src, from, end)
    self.close_to(matched)
    self.add(Details(tag.contains(" open")), self.line) |> ignore
    self.cut_close(end + 1)
    return self.after_tag(end + 1)
  }
  if self.depth(matched) < max_depth {
    let (pos, col, tab) = (self.pos, self.col, self.tab)
    match self.read_marker(in_paragraph) {
      Some(marker) => {
        self.close_to(matched)
        let same = container.kind is List(list) &&
          list.ch == marker.ch &&
          (list.start is None) == (marker.start is None)
        if !same {
          self.add(List(marker), self.line) |> ignore
        }
        self.add(Item(marker), self.line) |> ignore
        return Block
      }
      None => {
        self.pos = pos
        self.col = col
        self.tab = tab
        self.look()
      }
    }
  }
  if in_paragraph && (c == '|' || c == ':' || c == '-') {
    if self.read_delimiters() is Some(align) &&
      self.start_table(container, align) {
      return Line
    }
  }
  Nothing
}

///|
/// Shows the start of a table as one, in a text that grows: a paragraph that ends in a line with a
/// `|` in front, which the line under it has yet to make a header.
fn Blocks::expect_table(self : Blocks) -> Unit {
  let tip = self.tip()
  guard tip.kind is Paragraph &&
    tip.lines.last() is Some(row) &&
    at(self.src, row.start) == '|' else {
    return
  }
  let columns = split_row(self.src, row, max_columns).length()
  if columns > 0 && self.start_table(tip, Array::make(columns, Natural)) {
    self.tip().growing = true
  }
}

///|
/// The text of a heading whose marks end at `from`, without the marks that may close it.
fn Blocks::heading_text(self : Blocks, from : Int32) -> Range {
  let mut start = from
  let mut end = self.end
  while start < end && is_blank(at(self.src, start)) {
    start += 1
  }
  while end > start && is_blank(at(self.src, end - 1)) {
    end -= 1
  }
  let mut p = end
  while p > start && at(self.src, p - 1) == '#' {
    p -= 1
  }
  if p == start || is_blank(at(self.src, p - 1)) {
    end = p
    while end > start && is_blank(at(self.src, end - 1)) {
      end -= 1
    }
  }
  { start, end, }
}

///|
/// Whether the line is inside a formula that began on a line of the paragraph before it.
fn Blocks::in_formula(self : Blocks) -> Bool {
  self.line < self.formula_end && self.tip().kind is Paragraph
}

///|
/// Adds the rest of the line to a paragraph. A formula of several lines that begins here takes them
/// all, up to its end or, in a text that grows, up to where the text ends for now.
fn Blocks::add_text(self : Blocks, node : Node, growing : Bool) -> Unit {
  if self.in_formula() {
    // With its indent, which a copy of the formula has as well.
    node.lines.push({ start: self.pos, end: self.end, })
    return
  }
  node.lines.push({ start: self.next, end: self.end, })
  guard self.math is Some(math) else { return }
  let search : MathSearch = {
    text: self.src,
    start: self.next,
    first: true,
    lines: true,
    quoted: self.open.iter().any(node => node.kind is Quote),
    growing,
    missing: self.missing,
  }
  match (math.read)(search) {
    Closed(_, end) if end > self.end => self.formula_end = end
    Unclosed => self.formula_end = self.src.length()
    _ => ()
  }
}

///|
/// Whether a formula looked for its end up to the end of the text. What stands behind its mark is
/// then read as something else, which more text can change.
fn Blocks::awaits_formula(self : Blocks) -> Bool {
  let end = self.src.length()
  end > 0 && self.missing.iter().any(offset => offset >= end)
}

///|
fn Blocks::read_line(self : Blocks, growing : Bool) -> Unit {
  self.pos = self.line
  self.col = 0
  self.tab = 0
  let mut matched = 1
  while matched < self.open.length() {
    match self.goes_on(matched) {
      Some(true) => matched += 1
      Some(false) => break
      None => {
        self.close_to(matched)
        return
      }
    }
  }
  // A line that begins with a closing tag ends the nearest details that the containers before it
  // allow.
  while self.indent() <= 3 &&
        self.starts(self.next, details_end) &&
        self.close_details(matched) {
    if self.after_tag(self.next + details_end.length()) is Line {
      return
    }
    self.resumed = self.line
    self.look()
    matched = self.open.length()
  }
  let unmatched = matched < self.open.length()
  let mut started = false
  while !(self.open[matched - 1].kind is (Fenced(_, _, _, _) | Indented)) &&
        !self.in_formula() {
    self.look()
    match self.start_block(matched) {
      Nothing => break
      Line => return
      Block => ()
    }
    started = true
    matched = self.open.length()
  }
  self.look()
  let blank = self.blank()
  if unmatched && !started && !blank && self.tip().kind is Paragraph {
    self.add_text(self.tip(), growing)
    return
  }
  self.close_to(matched)
  let tip = self.tip()
  if blank && tip.children.last() is Some(last) {
    last.blank_after = true
  }
  // A blank line in a quote or in code is theirs. The one that an empty item begins with is no gap.
  let gap = blank &&
    !(tip.kind is (Quote | Fenced(_, _, _, _))) &&
    !(tip.kind is Item(_) && tip.children.is_empty() && tip.start == self.line)
  tip.blank_after = gap
  for i in 0..<(self.open.length() - 1) {
    self.open[i].blank_after = false
  }
  match tip.kind {
    Fenced(_, _, _, _) | Indented => {
      for _ in 0..<self.tab {
        tip.code.write_char(' ')
      }
      let from = if self.tab > 0 { self.pos + 1 } else { self.pos }
      tip.code.write_string(slice(self.src, from, self.end))
      tip.code.write_char('\n')
    }
    Paragraph => self.add_text(tip, growing)
    Table(_, _) => {
      tip.lines.push({ start: self.next, end: self.end, })
      tip.growing = self.partial
    }
    _ => if !blank { self.add_text(self.add(Paragraph, self.line), growing) }
  }
}

///|
/// Whether the rest of the last line has yet to tell what it is, so that nothing of it is shown:
/// a marker alone, a line that may underline the one above, or a fence that opens or closes.
fn Blocks::undecided(self : Blocks) -> Bool {
  let past = (from : Int32, passes : (Int32) -> Bool) => {
    let mut p = from
    while p < self.end && passes(at(self.src, p)) {
      p += 1
    }
    p
  }
  let lead = c => is_blank(c) || c == '>'
  let mut p = past(self.line, lead)
  if self.tip().kind is Fenced(ch, _, _, _) {
    let q = past(p, c => c == ch)
    return q > p && self.only_blanks(q)
  }
  // Past the markers of items that have content after them.
  while true {
    let c = self.peek(p)
    let mut q = if c == '-' || c == '+' || c == '*' {
      p + 1
    } else {
      past(p, is_digit)
    }
    if self.only_blanks(q) {
      return true
    }
    if q > p && is_digit(c) {
      guard self.peek(q) == '.' || self.peek(q) == ')' else { break }
      q += 1
    }
    if self.only_blanks(q) {
      return true
    }
    guard q > p && is_blank(self.peek(q)) else { break }
    p = past(q, lead)
  }
  let c = self.peek(p)
  match c {
    '#' => self.only_blanks(past(p, x => x == c))
    '=' | '_' | '*' => past(p, x => x == c || is_blank(x)) >= self.end
    // An underline, a rule, or the line under a table's header.
    '-' | '|' | ':' =>
      past(p, x => x == '-' || x == '|' || x == ':' || is_blank(x)) >= self.end
    '`' | '~' => {
      let q = past(p, x => x == c)
      q >= self.end ||
      (q - p >= 3 && !(c == '`' && past(q, x => x != '`') < self.end))
    }
    // A task's box, or a definition.
    '[' => {
      let q = past(p, x => x != ']')
      (q - p <= 2 && self.only_blanks(q + 1)) || self.peek(q + 1) == ':'
    }
    _ => false
  }
}

///|
/// Takes footnote definitions off the head of a paragraph: lines that
/// open `[^id]:`, with any following lines up to the next definition,
/// into `footnotes` (the first definition of an id wins).
fn Blocks::take_footnotes(self : Blocks, node : Node) -> Unit {
  let mut i = 0
  while i < node.lines.length() {
    let raw = slice(self.src, node.lines[i].start, node.lines[i].end)
    let line = raw.trim().to_owned()
    let found = footnote_def_at(line)
    guard found is Some((id, rest_at)) else { break }
    let text = StringBuilder()
    text.write_string(slice(line, rest_at, line.length()).trim().to_owned())
    i += 1
    while i < node.lines.length() {
      let next = slice(self.src, node.lines[i].start, node.lines[i].end)
        .trim()
        .to_owned()
      if footnote_def_at(next) is Some(_) {
        break
      }
      text.write_char('\n')
      text.write_string(next)
      i += 1
    }
    if !self.footnotes.contains(id) {
      self.footnotes[id] = text.to_string()
    }
  }
  if i > 0 {
    let rest = node.lines[i:].to_owned()
    node.lines.clear()
    node.lines.append(rest)
  }
}

///|
/// The id and text offset of a footnote definition opening, if `line`
/// (already trimmed) is one: `[^id]: rest`.
fn footnote_def_at(line : String) -> (String, Int32)? {
  guard line.has_prefix("[^") else { return None }
  let mut p = 2
  while p < line.length() {
    let c = at(line, p)
    if is_alnum(c) || c == '-' || c == '_' {
      p += 1
    } else {
      break
    }
  }
  guard p > 2 && at(line, p) == ']' && at(line, p + 1) == ':' else {
    return None
  }
  Some((slice(line, 2, p), p + 2))
}

///|
/// Takes the link definitions off the start of a paragraph, after any
/// footnote definitions there.
fn Blocks::take_definitions(self : Blocks, node : Node) -> Unit {
  self.take_footnotes(node)
  guard node.lines is [first, ..] && at(self.src, first.start) == '[' else {
    return
  }
  let text = join_lines(self.src, node.lines)
  let mut p = 0
  while at(text, p) == '[' &&
        read_definition(text, p) is Some((label, link, next)) {
    if !self.definitions.contains(label) {
      self.definitions[label] = link
    }
    p = next
  }
  guard p > 0 else { return }
  let mut taken = 0
  while p > 0 && taken < node.lines.length() {
    let line = node.lines[taken]
    p -= line.end - line.start + 1
    taken += 1
  }
  let rest = node.lines[taken:].to_owned()
  node.lines.clear()
  node.lines.append(rest)
}

///|
fn join_lines(src : String, lines : Array[Range]) -> String {
  if lines is [line] {
    return slice(src, line.start, line.end)
  }
  let out = StringBuilder()
  for i, line in lines {
    if i > 0 {
      out.write_char('\n')
    }
    out.write_string(slice(src, line.start, line.end))
  }
  out.to_string()
}

///|
/// Reads the whole text. Returns where its tail begins: the blocks that begin before are the same
/// whatever is added to the text, except for the definitions their links may need.
fn Blocks::read(self : Blocks, growing~ : Bool) -> Int32 {
  let src = self.src
  let mut settled = 0
  while self.line < src.length() {
    let mut end = self.line
    while end < src.length() && !(at(src, end) is ('\n' | '\r')) {
      end += 1
    }
    self.end = end
    if end >= src.length() && growing {
      self.partial = true
      if !self.in_formula() && self.undecided() {
        break
      }
    }
    let tip = self.tip()
    self.read_line(growing)
    self.close_cut()
    if self.partial && tip.kind is (Fenced(_, _, _, _) | Indented) {
      // What this line may become still decides whether it ends the code.
      tip.growing = true
    }
    let whole = end < src.length()
    self.line = end +
      (if at(src, end) == '\r' && at(src, end + 1) == '\n' { 2 } else { 1 })
    if whole {
      if self.open.length() == 1 {
        settled = self.line
      } else if self.open[1].start != self.resumed {
        settled = self.open[1].start
      }
    }
  }
  if growing && self.tip().kind is (Paragraph | Fenced(_, _, _, _) | Indented) {
    self.tip().growing = true
    self.expect_table()
  }
  self.close_to(1)
  if self.awaits_formula() {
    0
  } else {
    settled.min(src.length())
  }
}
