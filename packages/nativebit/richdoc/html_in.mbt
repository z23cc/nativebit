///|
/// Something in HTML that says it is the app's own, as `write_html` marks it. Any page can say so.
pub(all) enum Claim {
  Mention(Mention)
  Custom(Custom)
}

///|
/// The document in HTML from the clipboard: text, styles, links, lists, quotes, code, tables, pictures
/// and what `write_html` marks as its own. What is in a cell becomes lines of text, and a cell over
/// several rows or columns is the first one of them, with the others empty.
///
/// It is safe for any text. Nothing of a script, a style sheet or a frame comes in, links go to
/// http, https or mailto and pictures come from http or https. It looks at each character once and
/// has at most 128 elements open. A block with more than 4000 changes of style is cut there. All
/// tables together have at most `max_blocks` cells. A mention or a custom block comes in only when
/// `allow` says so, for the page that was copied chose what is in it. Else it is its text.
///
/// Grays are left out: a page has them on all its text, and they would not follow the theme.
pub fn read_html(
  text : String,
  allow~ : (Claim) -> Bool = _ => false,
  max_units~ : Int32 = max_units,
  max_blocks~ : Int32 = max_blocks,
) -> Imported {
  let (text, cut) = capped(text, max_units)
  let out = Collector(max_blocks, text.length())
  out.html_blocks(text, [], allow)
  out.cut = out.cut || cut
  out.done()
}

///|
/// Adds what the HTML has inside of `levels`.
fn Collector::html_blocks(
  self : Collector,
  text : String,
  levels : Array[Level],
  allow : (Claim) -> Bool,
) -> Unit {
  let reader : HtmlReader = {
    text,
    at: 0,
    out: self,
    allow,
    open: [],
    unopened: Map([]),
    lists: [],
    levels,
    now: { style: plain_style, heading: None, spaces: false, inline: false, },
    line: InlinesBuilder(),
    space: None,
    fresh: true,
    broken: false,
    parted: false,
    code: None,
    table: None,
  }
  reader.run()
}

///|
/// Enough for what `write_html` makes of 32 levels, two elements for each, and what a browser puts
/// around it.
let max_open : Int32 = 128

///|
priv struct HtmlReader {
  text : String
  mut at : Int32
  out : Collector
  allow : (Claim) -> Bool
  open : Array[HtmlOpen]
  /// How many elements of each name did not open, so that their ends close no other ones.
  unopened : Map[String, Int32]
  lists : Array[HtmlList]
  levels : Array[Level]
  mut now : HtmlContext
  /// The text of the block so far.
  mut line : InlinesBuilder
  /// A space that shows only when text follows, with its style.
  mut space : Style?
  /// Whether a space here shows nothing: at the start of a line or after another one.
  mut fresh : Bool
  /// Whether there was a `br` in the block.
  mut broken : Bool
  /// Whether a block in a cell ended or starts here, so that what follows is in another line.
  mut parted : Bool
  /// In a `pre`, its language, its text and how many elements are around it.
  mut code : (String, StringBuilder, Int32)?
  mut table : HtmlTable?
}

///|
/// What an element changes for what is in it.
priv struct HtmlContext {
  style : Style
  heading : HeadingLevel?
  /// Whether all spaces show.
  spaces : Bool
  /// Whether a picture alone stays in its paragraph.
  inline : Bool
}

///|
priv struct HtmlOpen {
  name : String
  /// What was there before it.
  before : HtmlContext
  levels : Int32
  lists : Int32
  /// How many blocks there were.
  blocks : Int32
  /// What `write_html` says of its block, see `write_html_block`.
  mut edge : String?
}

///|
priv struct HtmlList {
  marker : Marker
  /// The last item, which a list right in this one belongs to.
  mut last : Level?
}

///|
priv struct HtmlTag {
  name : String
  closes : Bool
  /// The first of each name.
  attributes : Map[String, String]
}

///|
fn HtmlReader::run(self : HtmlReader) -> Unit {
  let text = self.text
  while self.at < text.length() && !self.out.cut {
    let start = self.at
    while self.at < text.length() && text.code_unit_at(self.at) != '<' {
      self.at += 1
    }
    if start < self.at {
      self.put_text(html_decoded(text[start:self.at]))
    }
    if self.at >= text.length() {
      break
    }
    let next = if self.at + 1 < text.length() {
      text.code_unit_at(self.at + 1).to_int()
    } else {
      0
    }
    match next {
      '!' if text[self.at:].has_prefix("<!--") => self.skip_past("-->", 4)
      '!' | '?' => self.skip_past(">", 2)
      '/' | 'a'..<='z' | 'A'..<='Z' =>
        if self.read_tag() is Some(tag) {
          if tag.closes {
            self.end(tag.name)
          } else {
            self.start(tag)
          }
        }
      _ => {
        self.put_text("<")
        self.at += 1
      }
    }
  }
  while !self.open.is_empty() {
    self.pop()
  }
  self.flush()
}

///|
/// Goes on behind the next `end`, or at the end of the text.
fn HtmlReader::skip_past(self : HtmlReader, end : String, from : Int32) -> Unit {
  let from = (self.at + from).min(self.text.length())
  self.at = match self.text[from:].find(end) {
    Some(i) => from + i + end.length()
    None => self.text.length()
  }
}

///|
/// Reads the tag here. A tag without its end takes the rest of the text.
fn HtmlReader::read_tag(self : HtmlReader) -> HtmlTag? {
  let text = self.text
  let length = text.length()
  let unit = (i : Int32) => {
    if i < length {
      text.code_unit_at(i).to_int()
    } else {
      0
    }
  }
  let closes = unit(self.at + 1) == '/'
  let mut i = self.at + (if closes { 2 } else { 1 })
  let is_end = (c : Int32) => {
    c is (0x20 | 0x09 | 0x0A | 0x0C | 0x0D | '/' | '>')
  }
  let start = i
  while i < length && !is_end(unit(i)) {
    i += 1
  }
  let name = text[start:i].to_owned().to_lower()
  let attributes : Map[String, String] = Map([])
  while true {
    while i < length && is_end(unit(i)) && unit(i) != '>' {
      i += 1
    }
    if i >= length {
      self.at = length
      return None
    }
    if unit(i) == '>' {
      break
    }
    let start = i
    // A name may start with "=".
    i += 1
    while i < length && !is_end(unit(i)) && unit(i) != '=' {
      i += 1
    }
    let key = text[start:i].to_owned().to_lower()
    let blank = (c : Int32) => c is (0x20 | 0x09 | 0x0A | 0x0C | 0x0D)
    let mut value_at = i
    while value_at < length && blank(unit(value_at)) {
      value_at += 1
    }
    let mut value = ""
    if unit(value_at) == '=' {
      i = value_at + 1
      while i < length && blank(unit(i)) {
        i += 1
      }
      let quote = unit(i)
      if quote is ('"' | '\'') {
        i += 1
        let start = i
        while i < length && unit(i) != quote {
          i += 1
        }
        value = html_decoded(text[start:i])
        i += 1
      } else {
        let start = i
        while i < length && !blank(unit(i)) && unit(i) != '>' {
          i += 1
        }
        value = html_decoded(text[start:i])
      }
    }
    if !attributes.contains(key) {
      attributes[key] = value
    }
  }
  self.at = i + 1
  // Names are compared at many places, so a long one, which is none of HTML, is left out.
  if name.is_empty() || name.length() > 40 {
    None
  } else {
    Some({ name, closes, attributes, })
  }
}

///|
/// Goes behind the end of the element that has just started, with all that is in it.
fn HtmlReader::skip_element(self : HtmlReader, name : String) -> Unit {
  let is_text = name
    is ("script"
    | "style"
    | "title"
    | "textarea"
    | "iframe"
    | "noframes"
    | "xmp")
  let mut depth = 1
  let text = self.text
  while depth > 0 {
    guard text[self.at:].find("<") is Some(i) else {
      self.at = text.length()
      return
    }
    self.at += i
    let from = self.at + 1
    let closes = text[from:].has_prefix("/")
    let start = if closes { from + 1 } else { from }
    let end = start + name.length()
    let is_name = end <= text.length() &&
      text[start:end].to_owned().to_lower() == name &&
      (
        end == text.length() ||
        text.code_unit_at(end).to_int()
        is (0x20 | 0x09 | 0x0A | 0x0C | 0x0D | '/' | '>')
      )
    if is_name && closes {
      depth -= 1
      self.skip_past(">", 1)
    } else if is_text {
      self.at += 1
    } else if text[from:].has_prefix("!--") {
      self.skip_past("-->", 4)
    } else if is_name {
      depth += 1
      self.at = end
    } else {
      self.at += 1
    }
  }
}

///|
fn is_html_block(name : String) -> Bool {
  match name {
    "p"
    | "div"
    | "section"
    | "article"
    | "header"
    | "footer"
    | "main"
    | "nav" => true
    "aside" | "address" | "figure" | "figcaption" | "dl" | "dt" | "dd" => true
    "details" | "summary" | "fieldset" | "legend" | "form" | "center" => true
    "html" | "body" | "ul" | "ol" | "menu" | "li" | "blockquote" | "pre" => true
    "h1" | "h2" | "h3" | "h4" | "h5" | "h6" | "hr" => true
    "table" | "caption" | "thead" | "tbody" | "tfoot" | "tr" | "td" | "th" =>
      true
    _ => false
  }
}

///|
fn HtmlReader::start(self : HtmlReader, tag : HtmlTag) -> Unit {
  let { name, attributes, .. } = tag
  let css = css_of(attributes.get("style").unwrap_or(""))
  let hidden = css.get("visibility") is Some("hidden" | "collapse") ||
    (match css.get("display") {
      Some(display) => display == "none"
      None => attributes.contains("hidden")
    })
  match name {
    // A hidden picture is there to see who opens the page.
    "br" | "img" | "input" | "hr" | "col" if hidden => return
    "script"
    | "style"
    | "title"
    | "textarea"
    | "iframe"
    | "noframes"
    | "xmp"
    | "template" => return self.skip_element(name)
    "noscript"
    | "object"
    | "svg"
    | "math"
    | "audio"
    | "video"
    | "canvas"
    | "select" => return self.skip_element(name)
    "br" => {
      let class = attributes.get("class").unwrap_or("")
      if !class.contains("Apple-interchange-newline") {
        self.put_break()
      }
      return
    }
    "img" => {
      self.put_picture(attributes)
      return
    }
    "input" => {
      if attributes.get("type").map(kind => kind.to_lower()) == Some("checkbox") {
        self.tick(attributes.contains("checked"))
      }
      return
    }
    "hr" => {
      if self.code is None && !self.in_cell() {
        self.flush()
        self.out.add(self.levels[:], Divider)
      }
      return
    }
    "col" => {
      if self.table is Some(table) && !self.in_cell() {
        table.add_columns(attributes, css)
      }
      return
    }
    "meta"
    | "link"
    | "base"
    | "wbr"
    | "source"
    | "track"
    | "area"
    | "param"
    | "embed" => return
    _ => ()
  }
  if hidden {
    return self.skip_element(name)
  }
  if self.code is Some((language, code, depth)) {
    // The language is on the `code` in the `pre`.
    if language.is_empty() && code.is_empty() {
      self.code = Some((html_language(attributes), code, depth))
    }
    if is_html_block(name) {
      self.end_code_line()
    }
    ignore(self.push(name))
    return
  }
  // A browser has this for a plain space next to another element. It counts at the edges as well, but
  // not behind the box of a task.
  if name == "span" &&
    (
      attributes.is_empty() ||
      attributes.get("class") is Some("Apple-converted-space")
    ) {
    for space in (["\u{a0}</span>", "&nbsp;</span>"] : Array[String]) {
      if self.text[self.at:].has_prefix(space) {
        if self.in_cell() ||
          (
            self.line.length == 0 &&
            self.levels.last() is Some(Item(_, Task(_)))
          ) {
          self.put_space()
        } else {
          self.settle_space()
          self.line.add_text(" ", self.now.style)
          self.fresh = false
        }
        self.at += space.length()
        return
      }
    }
  }
  if attributes.get("data-mention") is Some(kind) {
    let mention : Mention = {
      kind,
      id: attributes.get("data-id").unwrap_or(""),
      label: attributes.get("data-label").unwrap_or(""),
    }
    if (self.allow)(Mention(mention)) {
      self.put_atom(Mention(mention))
    } else {
      self.put_text(mention.label)
    }
    return self.skip_element(name)
  }
  if attributes.get("data-custom") is Some(kind) && !self.in_cell() {
    let custom : Custom = {
      kind,
      data: attributes.get("data-custom-data").unwrap_or(""),
      text: attributes.get("data-custom-text").unwrap_or(""),
    }
    if (self.allow)(Custom(custom)) {
      self.flush()
      self.out.add(self.levels[:], Custom(custom))
      return self.skip_element(name)
    }
  }
  if is_html_block(name) {
    if !self.start_block(name, attributes, css) {
      return
    }
    // What VS Code copies.
    if name == "div" &&
      !self.in_cell() &&
      css.get("white-space") is Some("pre") &&
      css.get("font-family") is Some(fonts) &&
      fonts.contains("monospace") {
      self.start_code("")
    }
  } else {
    if !self.push(name) {
      return
    }
    let style = styled_by(self.now.style, name, attributes, css)
    self.now = { ..self.now, style, }
  }
  if css.get("white-space") is Some(space) {
    let spaces = space is ("pre" | "pre-wrap" | "break-spaces")
    self.now = { ..self.now, spaces, }
  }
}

///|
/// Opens an element, unless too many are open.
fn HtmlReader::push(self : HtmlReader, name : String) -> Bool {
  if self.open.length() >= max_open {
    self.unopened[name] = self.unopened.get(name).unwrap_or(0) + 1
    return false
  }
  self.open.push({
    name,
    before: self.now,
    levels: self.levels.length(),
    lists: self.lists.length(),
    blocks: self.out.blocks.length(),
    edge: None,
  })
  true
}

///|
/// The nearest open element with one of the names, not looking outside of `within`.
fn HtmlReader::find_open(
  self : HtmlReader,
  names : ArrayView[String],
  within : ArrayView[String],
) -> Int32? {
  let mut i = self.open.length() - 1
  while i >= 0 {
    let name = self.open[i].name
    if names.contains(name) {
      return Some(i)
    }
    if within.contains(name) {
      return None
    }
    i -= 1
  }
  None
}

///|
/// Closes elements until `count` are open.
fn HtmlReader::close_to(self : HtmlReader, count : Int32) -> Unit {
  while self.open.length() > count {
    self.pop()
  }
}

///|
/// Whether the element is open now. It is not when too many are.
fn HtmlReader::start_block(
  self : HtmlReader,
  name : String,
  attributes : Map[String, String],
  css : Map[String, String],
) -> Bool {
  // The elements that end where another one starts.
  let ends = match name {
    "li" => self.find_open(["li"], ["ul", "ol", "menu"])
    "dt" | "dd" => self.find_open(["dt", "dd"], ["dl"])
    "td" | "th" => self.find_open(["td", "th"], ["table"])
    "tr" => self.find_open(["tr"], ["table"])
    _ => self.find_open(["p"], ["li", "td", "th", "blockquote", "table"])
  }
  if self.table is Some({ cell: Some(depth), .. }) {
    // A cell has only text. The cells of a table in it are words.
    if ends is Some(i) && (i > depth || name is ("td" | "th" | "tr")) {
      self.close_to(i)
      if i <= depth {
        return self.start_block(name, attributes, css)
      }
    }
    if name is ("td" | "th") {
      self.put_space()
    } else {
      self.part()
    }
    let opens = self.push(name)
    if opens && name == "pre" {
      self.now = { ..self.now, spaces: true, }
    }
    return opens
  }
  if ends is Some(i) {
    self.close_to(i)
  }
  if name is ("td" | "th") &&
    self.table is Some(_) &&
    self.find_open(["tr"], ["table"]) is None {
    // As a browser does it.
    ignore(self.start_block("tr", Map([]), Map([])))
  }
  self.flush()
  if !self.push(name) {
    return false
  }
  self.open[self.open.length() - 1].edge = attributes.get("data-nativebit")
  match name {
    "h1" | "h2" | "h3" | "h4" | "h5" | "h6" => {
      let level = HeadingLevel::of(name.code_unit_at(1).to_int() - '0')
      self.now = { ..self.now, heading: Some(level), }
    }
    "pre" => {
      self.start_code(html_language(attributes))
      // The parser of a browser drops a line break right behind the tag.
      if self.text[self.at:].has_prefix("\r\n") {
        self.at += 2
      } else if self.text[self.at:].has_prefix("\n") {
        self.at += 1
      }
    }
    "blockquote" => self.levels.push(Quote(self.out.id()))
    "details" => self.levels.push(Fold(self.out.id()))
    "ul" | "ol" | "menu" => {
      // Some apps put a list right into a list, and not into its item.
      if self.lists.last() is Some({ last: Some(item), .. }) &&
        self.find_open(["ul", "ol", "menu"], ["li"]) is Some(_) &&
        self.open.length() > 1 &&
        self.open[self.open.length() - 2].name is ("ul" | "ol" | "menu") {
        self.levels.push(item)
      }
      let marker : Marker = if name == "ol" {
        let start = attributes.get("start").bind(text => whole_number(text))
        Ordered(start.unwrap_or(1))
      } else {
        Bullet
      }
      self.lists.push({ marker, last: None, })
    }
    "li" => {
      let marker = match self.lists.last() {
        Some(list) => list.marker
        None => Bullet
      }
      let item = Level::Item(self.out.id(), marker)
      self.levels.push(item)
      if self.lists.last() is Some(list) {
        list.last = Some(item)
      }
    }
    "table" if self.table is None =>
      self.table = Some(HtmlTable(self.open.length() - 1))
    "thead" | "tbody" | "tfoot" if self.table is Some(table) =>
      table.end_group()
    "tr" if self.table is Some(table) => table.rows.push([])
    "td" | "th" if self.table is Some(table) => {
      if name == "td" && self.find_open(["thead"], ["table"]) is None {
        table.header = table.header && table.rows.length() > 1
      }
      table.start_cell(attributes, css)
      table.cell = Some(self.open.length() - 1)
    }
    "p" =>
      self.now = { ..self.now, inline: attributes.contains("data-inline"), }
    _ => ()
  }
  true
}

///|
/// A table that is open. One in a cell of it is not known as one.
priv struct HtmlTable {
  /// How many elements are around it.
  depth : Int32
  columns : Array[Column]
  rows : Array[Array[Inlines]]
  /// For each column the row in which the cells from above it have ended.
  until : Array[Int32]
  /// Whether the first row has only names, so far.
  mut header : Bool
  /// How many elements are around the cell that is open, and how many columns that takes.
  mut cell : Int32?
  mut span : Int32
  /// How many cells there are.
  mut count : Int32
}

///|
fn HtmlTable::HtmlTable(depth : Int32) -> HtmlTable {
  {
    depth,
    columns: [],
    rows: [],
    until: [],
    header: true,
    cell: None,
    span: 1,
    count: 0,
  }
}

///|
/// What a `col` says of one column or several.
fn HtmlTable::add_columns(
  self : HtmlTable,
  attributes : Map[String, String],
  css : Map[String, String],
) -> Unit {
  // The attribute is in pixels, unless it is a part of the whole. The style can be in points.
  let width = match css.get("width") {
    Some(text) if text.has_suffix("px") => whole_number(text)
    _ =>
      attributes
      .get("width")
      .filter(text => !text.contains("%"))
      .bind(text => whole_number(text))
  }
  let width = width.bind(picture_size)
  for _ in 0..<span_of(attributes, "span") {
    if self.columns.length() < max_columns {
      self.columns.push({ id: 0UL, align: None, width, })
    }
  }
}

///|
/// How many columns something takes. No table has more than 64.
fn span_of(attributes : Map[String, String], name : String) -> Int32 {
  attributes
  .get(name)
  .bind(text => whole_number(text))
  .unwrap_or(1)
  .clamp(min=1, max=max_columns)
}

///|
/// Begins a cell of the last row, behind those of the rows above that go on in this one.
fn HtmlTable::start_cell(
  self : HtmlTable,
  attributes : Map[String, String],
  css : Map[String, String],
) -> Unit {
  let at = self.rows.length() - 1
  let row = self.rows[at]
  while self.until.get(row.length()) is Some(end) && end > at {
    row.push(no_inlines)
    self.count += 1
  }
  self.span = span_of(attributes, "colspan")
  // None is for all the rows that follow.
  let high = match attributes.get("rowspan").bind(text => whole_number(text)) {
    Some(0) => max_cells
    Some(n) => n
    None => 1
  }
  if high > 1 {
    for k in row.length()..<(row.length() + self.span).min(max_columns) {
      while self.until.length() <= k {
        self.until.push(0)
      }
      self.until[k] = at + high
    }
  }
  if at == 0 && row.length() < max_columns {
    while self.columns.length() <= row.length() {
      self.columns.push({ id: 0UL, align: None, width: None, })
    }
    let align : Align? = match
      css.get("text-align").unwrap_or(attributes.get("align").unwrap_or("")) {
      "left" => Some(Left)
      "center" => Some(Center)
      "right" => Some(Right)
      _ => None
    }
    let k = row.length()
    self.columns[k] = { ..self.columns[k], align, }
  }
}

///|
/// Ends the cells that go on in the rows that follow, as they do with their group of rows.
fn HtmlTable::end_group(self : HtmlTable) -> Unit {
  self.until.clear()
}

///|
/// Ends the cell with its text. A row has one cell more than it may have when there are others: see
/// `Collector::add_table`.
fn HtmlTable::end_cell(self : HtmlTable, text : Inlines) -> Unit {
  let row = self.rows[self.rows.length() - 1]
  for i in 0..<self.span {
    if row.length() <= max_columns {
      row.push(if i == 0 { text } else { no_inlines })
      self.count += 1
    }
  }
  self.cell = None
}

///|
fn HtmlReader::in_cell(self : HtmlReader) -> Bool {
  self.table is Some({ cell: Some(_), .. })
}

///|
/// Makes what follows in the cell another line.
fn HtmlReader::part(self : HtmlReader) -> Unit {
  if self.line.length > 0 && !self.fresh {
    self.parted = true
    self.space = None
    self.fresh = true
  }
}

///|
/// All of the element that was opened last is code.
fn HtmlReader::start_code(self : HtmlReader, language : String) -> Unit {
  self.code = Some((language, StringBuilder(), self.open.length() - 1))
}

///|
/// A block in code is lines of their own.
fn HtmlReader::end_code_line(self : HtmlReader) -> Unit {
  if self.code is Some((_, code, _)) && !self.fresh {
    code.write_char('\n')
    self.fresh = true
  }
}

///|
/// Makes the item that starts here a task.
fn HtmlReader::tick(self : HtmlReader, done : Bool) -> Unit {
  guard !self.in_cell() &&
    self.line.length == 0 &&
    self.find_open(["li"], ["ul", "ol", "menu", "blockquote"]) is Some(i) &&
    self.open[i].blocks == self.out.blocks.length() &&
    self.levels.last() is Some(Item(id, _)) else {
    return
  }
  let item = Level::Item(id, Task(done))
  self.levels[self.levels.length() - 1] = item
  if self.lists.last() is Some(list) {
    list.last = Some(item)
  }
}

///|
fn HtmlReader::end(self : HtmlReader, name : String) -> Unit {
  if name == "br" {
    return self.put_break()
  }
  if self.unopened.get(name) is Some(n) && n > 0 {
    self.unopened[name] = n - 1
    return
  }
  let within : ArrayView[String] = match name {
    "li" => ["ul", "ol", "menu"][:]
    "p" => ["li", "td", "th", "blockquote", "table"][:]
    "td" | "th" | "tr" => ["table"][:]
    _ => [][:]
  }
  if self.find_open([name], within) is Some(i) {
    self.close_to(i)
  }
}

///|
/// Closes the innermost element.
fn HtmlReader::pop(self : HtmlReader) -> Unit {
  guard self.open.pop() is Some(element) else { return }
  self.close(element)
  // One that gave no block of its own says nothing of any other.
  let count = element.blocks + 1
  guard self.out.blocks.length() == count else { return }
  match element.edge {
    Some("open") => self.out.end = (count, false)
    Some("whole") if count == 1 => self.out.whole = true
    Some("whole") => self.out.end = (count, true)
    _ => ()
  }
}

///|
fn HtmlReader::close(self : HtmlReader, element : HtmlOpen) -> Unit {
  let { name, before, levels, lists, blocks, .. } = element
  if self.code is Some((language, code, depth)) {
    if self.open.length() > depth {
      if is_html_block(name) {
        self.end_code_line()
      }
    } else {
      self.code = None
      self.fresh = true
      let code = clean(code.to_string())
      let code = if code.has_suffix("\n") {
        code[:code.length() - 1].to_owned()
      } else {
        code
      }
      self.out.add(self.levels[:], Code(language, code))
      self.now = before
    }
    return
  }
  if self.table is Some({ cell: Some(depth), .. } as table) {
    if self.open.length() == depth {
      table.end_cell(self.take_line())
      if table.count > max_cells {
        self.out.cut = true
      }
    } else if name is ("td" | "th") {
      self.put_space()
    } else if is_html_block(name) {
      self.part()
    }
  } else if is_html_block(name) {
    self.flush()
    if name is ("li" | "blockquote" | "details" | "summary") &&
      self.out.blocks.length() == blocks {
      self.out.add(self.levels[:], Paragraph(no_inlines))
    }
    self.levels.truncate(levels)
    self.lists.truncate(lists)
    if self.table is Some({ rows, columns, header, until, depth, .. } as table) {
      if name is ("thead" | "tbody" | "tfoot") {
        table.end_group()
      }
      // A row without cells is none, unless cells from above it go through it.
      let last = rows.length() - 1
      if name == "tr" &&
        last >= 0 &&
        rows[last].is_empty() &&
        !until.any(end => end > last) {
        ignore(rows.pop())
      }
      if self.open.length() == depth {
        self.table = None
        if !rows.is_empty() {
          self.out.add_table(self.levels[:], columns, rows, header~)
        }
      }
    }
  }
  self.now = before
}

///|
/// Ends the block that the text so far is in, if there is any.
fn HtmlReader::flush(self : HtmlReader) -> Unit {
  let is_empty = self.line.length == 0
  let text = self.take_line()
  // A line with a break alone is an empty one.
  if is_empty {
    return
  }
  let body : Body = match self.now.heading {
    Some(level) => Heading(level, text)
    None =>
      match text.runs {
        [{ atom: Some(Picture(picture)), style, .. }] if style.link is None &&
          !self.now.inline => Picture(picture)
        _ => Paragraph(text)
      }
  }
  self.out.add(self.levels[:], body)
}

///|
/// The text of the block or cell so far. The next one starts.
fn HtmlReader::take_line(self : HtmlReader) -> Inlines {
  let line = self.line.done()
  let broken = self.broken
  self.line = InlinesBuilder()
  self.space = None
  self.fresh = true
  self.broken = false
  self.parted = false
  let line = match line.runs.get(max_runs) {
    Some(run) => {
      self.out.cut = true
      line.slice(0, run.start)
    }
    None => line
  }
  // A break at the end only ends the line.
  let text = if broken && line.text.has_suffix("\n") {
    line.slice(0, line.length() - 1)
  } else {
    line
  }
  let fits = text.runs.all(run => {
    match run.style.link {
      Some(link) => self.out.affords(link.url, link.title)
      None => true
    }
  })
  if fits {
    text
  } else {
    text.restyled(0, text.length(), style => { ..style, link: None, })
  }
}

///|
fn HtmlReader::put_text(self : HtmlReader, text : String) -> Unit {
  if self.code is Some((_, code, _)) {
    code.write_string(text)
    if !text.is_empty() {
      self.fresh = text.has_suffix("\n")
    }
    return
  }
  let style = self.now.style
  if self.now.spaces {
    let in_cell = self.in_cell()
    // What is between the cells shows nothing.
    if text.is_empty() ||
      (self.table is Some(_) && !in_cell && text.trim().is_empty()) {
      return
    }
    self.settle_space()
    self.line.add_text(text, style)
    self.fresh = in_cell && text.has_suffix("\n")
    self.broken = self.broken || self.fresh
    return
  }
  let mut at = 0
  let length = text.length()
  let blank = (i : Int32) => {
    text.code_unit_at(i).to_int() is (0x20 | 0x09 | 0x0A | 0x0C | 0x0D)
  }
  while at < length {
    if blank(at) {
      self.put_space()
      at += 1
      continue
    }
    let start = at
    while at < length && !blank(at) {
      at += 1
    }
    self.settle_space()
    self.line.add_text(text[start:at].to_owned(), style)
    self.fresh = false
  }
}

///|
/// A space, which shows when there is text on both sides.
fn HtmlReader::put_space(self : HtmlReader) -> Unit {
  if !self.fresh && self.space is None {
    self.space = Some(self.now.style)
  }
}

///|
fn HtmlReader::settle_space(self : HtmlReader) -> Unit {
  if self.parted {
    self.line.add_text("\n", plain_style)
    self.parted = false
  }
  if self.space is Some(style) {
    self.line.add_text(" ", style)
    self.space = None
  }
}

///|
fn HtmlReader::put_break(self : HtmlReader) -> Unit {
  if self.code is Some((_, code, _)) {
    code.write_char('\n')
    self.fresh = true
  } else {
    self.space = None
    self.settle_space()
    self.line.add_text("\n", self.now.style)
    self.fresh = true
    self.broken = true
  }
}

///|
fn HtmlReader::put_atom(self : HtmlReader, atom : Atom) -> Unit {
  self.settle_space()
  self.line.add_atom(atom, self.now.style)
  self.fresh = false
}

///|
fn HtmlReader::put_picture(
  self : HtmlReader,
  attributes : Map[String, String],
) -> Unit {
  let of = (name : String) => attributes.get(name).unwrap_or("")
  let size = (name : String) => whole_number(of(name))
  let own = attributes.contains("data-relative")
  let url = match picture_url(of("src")) {
    // Where a relative one leads is known in the page alone.
    Some(url) if own || (Link::new(url) is Some(link) && link.is_absolute()) =>
      Some(url)
    // As `write_html` says that a picture has no address.
    None if own && of("src").is_empty() => Some("")
    _ => None
  }
  match url {
    Some(url) if self.code is None =>
      self.put_atom(
        Picture(
          Picture::new(
            url,
            alt=of("alt"),
            title=of("title"),
            width?=size("width"),
            height?=size("height"),
          ),
        ),
      )
    _ => self.put_text(of("alt"))
  }
}

///|
/// The number at the start of a text.
fn whole_number(text : String) -> Int32? {
  let mut n = 0
  let mut digits = 0
  for c in text.trim() {
    guard c is ('0'..<='9') && digits < 9 else { break }
    n = n * 10 + (c.to_int() - '0')
    digits += 1
  }
  if digits > 0 {
    Some(n)
  } else {
    None
  }
}

///|
fn html_language(attributes : Map[String, String]) -> String {
  if attributes.get("data-language") is Some(language) {
    return language
  }
  for class in attributes.get("class").unwrap_or("").split(" ") {
    match class {
      [.. "language-", .. name] | [.. "lang-", .. name] =>
        return name.to_owned()
      _ => ()
    }
  }
  ""
}

///|
/// The style of what is in an inline element.
fn styled_by(
  style : Style,
  name : String,
  attributes : Map[String, String],
  css : Map[String, String],
) -> Style {
  let mut style = match name {
    "b" | "strong" => { ..style, bold: true, }
    "i" | "em" | "cite" | "dfn" | "var" => { ..style, italic: true, }
    "u" | "ins" => { ..style, underline: true, }
    "s" | "strike" | "del" => { ..style, strike: true, }
    "code" | "kbd" | "samp" | "tt" => { ..style, code: true, }
    "a" => {
      let link = attributes
        .get("href")
        .bind(url => Link::new(url, title=attributes.get("title").unwrap_or("")))
      let relative = attributes.contains("data-relative")
      // Browsers write the color and the line that links have on the page into what they copy.
      return {
        ..style,
        link: link.filter(link => relative || link.is_absolute()),
      }
    }
    _ => style
  }
  match css.get("font-weight") {
    Some("bold" | "bolder") => style = { ..style, bold: true, }
    Some("normal" | "lighter") => style = { ..style, bold: false, }
    Some(weight) =>
      if whole_number(weight) is Some(weight) {
        style = { ..style, bold: weight >= 600, }
      }
    None => ()
  }
  match css.get("font-style") {
    Some("normal") => style = { ..style, italic: false, }
    Some(slant) =>
      if slant.has_prefix("italic") || slant.has_prefix("oblique") {
        style = { ..style, italic: true, }
      }
    None => ()
  }
  for property in ["text-decoration", "text-decoration-line"] {
    if css.get(property) is Some(lines) {
      style = {
        ..style,
        underline: style.underline || lines.contains("underline"),
        strike: style.strike || lines.contains("line-through"),
      }
    }
  }
  let own = attributes.get("data-ink").bind(name => Ink::named(name))
  if name == "mark" {
    let back = css_color(css.get("background-color").unwrap_or(""))
    let ink = own.unwrap_or(back.unwrap_or(Tone(Yellow)))
    return { ..style, highlight: Some(ink), }
  }
  if own is Some(_) {
    return { ..style, color: own, }
  }
  let color = css.get("color").unwrap_or(attributes.get("color").unwrap_or(""))
  if css_color(color) is Some(color) {
    style = { ..style, color: Some(color), }
  }
  let back = css
    .get("background-color")
    .unwrap_or(css.get("background").unwrap_or(""))
  if css_color(back) is Some(color) {
    style = { ..style, highlight: Some(color), }
  }
  style
}

///|
/// The properties in a `style` attribute, in lower case.
fn css_of(text : String) -> Map[String, String] {
  let out : Map[String, String] = Map([])
  if text.is_empty() {
    return out
  }
  // The names whose value no later one takes the place of.
  let fixed : Map[String, Unit] = Map([])
  for part in text.split(";") {
    if part.find(":") is Some(i) {
      let name = part[:i].trim().to_owned().to_lower()
      let value = part[i + 1:].trim().to_owned().to_lower()
      let (value, important) = if value is [.. rest, .. "important"] &&
        rest.trim_end() is [.. rest, '!'] {
        (rest.trim_end().to_owned(), true)
      } else {
        (value, false)
      }
      if important || !fixed.contains(name) {
        out[name] = value
      }
      if important {
        fixed[name] = ()
      }
    }
  }
  out
}

///|
/// A color of CSS, `None` for one that is gray, transparent or not known.
fn css_color(text : String) -> Ink? {
  let text = text.trim()
  let parts : Array[Int32] = match text {
    "red" => [255, 0, 0]
    "orange" => [255, 165, 0]
    "yellow" => [255, 255, 0]
    "green" => [0, 128, 0]
    "blue" => [0, 0, 255]
    "purple" => [128, 0, 128]
    "pink" => [255, 192, 203]
    ['#', .. digits] => {
      let digits = digits.iter().map(hex_digit).collect()
      if digits.length() > 8 || digits.contains(None) {
        return None
      }
      let digits = digits.map(digit => digit.unwrap_or(0))
      match digits {
        [r, g, b] | [r, g, b, _] => [r * 17, g * 17, b * 17]
        [a, b, c, d, e, f] | [a, b, c, d, e, f, _, _] =>
          [a * 16 + b, c * 16 + d, e * 16 + f]
        _ => return None
      }
    }
    [.. "rgb(", .. rest] | [.. "rgba(", .. rest] => {
      let numbers = []
      for part in rest[:60].split(")").next().unwrap_or("").split(" ") {
        for part in part.split(",") {
          for part in part.split("/") {
            if !part.is_empty() {
              numbers.push(part.to_owned())
            }
          }
        }
      }
      match numbers {
        [_, _, _, "0" | "0%" | "0.0"] => return None
        [r, g, b] | [r, g, b, _] => {
          guard whole_number(r) is Some(r) &&
            whole_number(g) is Some(g) &&
            whole_number(b) is Some(b) else {
            return None
          }
          [r, g, b]
        }
        _ => return None
      }
    }
    _ => return None
  }
  guard parts is [r, g, b] else { return None }
  if r.max(g).max(b) - r.min(g).min(b) < 24 {
    None
  } else {
    Some(rgb(r, g, b))
  }
}

///|
/// The text with its character references read. An unknown one stays as it is.
fn html_decoded(text : StringView) -> String {
  guard text.contains_char('&') else { return text.to_owned() }
  let out = StringBuilder()
  let length = text.length()
  let mut kept = 0
  let mut i = 0
  while i < length {
    if text.code_unit_at(i) == '&' {
      let mut end = i + 1
      while end < length &&
            end - i < 12 &&
            !(text.code_unit_at(end) is (';' | '&' | ' ' | '<')) {
        end += 1
      }
      if html_reference(text[i + 1:end]) is Some(c) {
        out.write_view(text[kept:i])
        out.write_char(c)
        i = if end < length && text.code_unit_at(end) == ';' {
          end + 1
        } else {
          end
        }
        kept = i
        continue
      }
    }
    i += 1
  }
  out.write_view(text[kept:])
  out.to_string()
}

///|
fn html_reference(name : StringView) -> Char? {
  match name {
    "amp" => Some('&')
    "lt" => Some('<')
    "gt" => Some('>')
    "quot" => Some('"')
    "apos" => Some('\'')
    "nbsp" => Some('\u{A0}')
    "ensp" => Some('\u{2002}')
    "emsp" => Some('\u{2003}')
    "thinsp" => Some('\u{2009}')
    "zwnj" => Some('\u{200C}')
    "zwj" => Some('\u{200D}')
    "shy" => Some('\u{AD}')
    "copy" => Some('©')
    "reg" => Some('®')
    "trade" => Some('™')
    "hellip" => Some('…')
    "mdash" => Some('—')
    "ndash" => Some('–')
    "lsquo" => Some('‘')
    "rsquo" => Some('’')
    "ldquo" => Some('“')
    "rdquo" => Some('”')
    "laquo" => Some('«')
    "raquo" => Some('»')
    "bull" => Some('•')
    "middot" => Some('·')
    "times" => Some('×')
    "deg" => Some('°')
    "euro" => Some('€')
    "pound" => Some('£')
    "yen" => Some('¥')
    "sect" => Some('§')
    "larr" => Some('←')
    "rarr" => Some('→')
    ['#', 'x' | 'X', .. digits] => reference_of(digits, 16)
    ['#', .. digits] => reference_of(digits, 10)
    _ => None
  }
}

///|
fn reference_of(digits : StringView, base : Int32) -> Char? {
  if digits.is_empty() || digits.length() > 8 {
    return None
  }
  let mut n = 0
  for c in digits {
    guard hex_digit(c) is Some(digit) && digit < base else { return None }
    n = n * base + digit
    if n > 0x10FFFF {
      return Some('\u{FFFD}')
    }
  }
  if n == 0 {
    Some('\u{FFFD}')
  } else {
    Some(n.to_char().unwrap_or('\u{FFFD}'))
  }
}
