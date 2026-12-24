///|
/// Parentheses in a link's target nest this deep, as in cmark.
let max_parentheses : Int32 = 32

///|
/// A label of a link definition is shorter than this, as CommonMark says.
let max_label : Int32 = 1000

///|
/// A piece of the text, or a mark in it. Marks say what begins after them and what ends before
/// them, so a style costs the same however long its text is.
priv struct Token {
  mut text : String
  /// A character of emphasis, how many of it are still text, and which styles they carry.
  ch : Int32
  mut count : Int32
  code : Bool
  /// The target of a bare address.
  auto : Link?
  mut strong : Int32
  mut emphasis : Int32
  mut strike : Int32
  mut strong_end : Int32
  mut emphasis_end : Int32
  mut strike_end : Int32
  mut link : Link?
  mut link_end : Bool
  /// The target is empty for an image that is still being written, which does not show.
  mut image : Link?
  mut image_end : Bool
  math : Formula?
  /// An inline tag from the short list opens (1 to 5) or closes here.
  tag_open : Int32
  tag_close : Int32
  /// A footnote id this token stands for, or "".
  note : String
}

///|
/// A run of `*`, `_` or `~~` that may still open or close emphasis, in a list by offset.
priv struct Delimiter {
  token : Token
  length : Int32
  opens : Bool
  closes : Bool
  mut before : Int32
  mut after : Int32
}

///|
priv struct Bracket {
  token : Token
  image : Bool
  /// Where its text begins.
  start : Int32
  /// The last delimiter before it.
  below : Int32
}

///|
/// Reads the inline content of one block. Time is linear in its length: each scan ahead either
/// uses up what it read or remembers that there is nothing.
priv struct Inlines {
  s : String
  definitions : Map[String, Link]
  footnotes : Map[String, String]
  /// The text goes on: what is open at its end shows as if it were closed.
  growing : Bool
  tokens : Array[Token]
  delimiters : Array[Delimiter]
  mut last : Int32
  brackets : Array[Bracket]
  /// How many of the brackets, from the first on, hold a link and so open none themselves.
  mut taken : Int32
  /// Where the last run of so many backticks is.
  mut ticks : Map[Int32, Int32]?
  /// The offset up to which no address with an `@` begins.
  mut no_mail : Int32
  math : MathSyntax?
  missing : FixedArray[Int32]
  mut pos : Int32
}

///|
fn token(
  text : String,
  ch~ : Int32 = 0,
  count~ : Int32 = 0,
  code~ : Bool = false,
  auto? : Link,
  math? : Formula,
) -> Token {
  {
    text,
    ch,
    count,
    code,
    auto,
    strong: 0,
    emphasis: 0,
    strike: 0,
    strong_end: 0,
    emphasis_end: 0,
    strike_end: 0,
    link: None,
    link_end: false,
    image: None,
    image_end: false,
    math,
    tag_open: 0,
    tag_close: 0,
    note: "",
  }
}

///|
fn read_inlines(
  s : String,
  definitions : Map[String, Link],
  math : MathSyntax?,
  growing~ : Bool,
  footnotes~ : Map[String, String] = Map([]),
) -> Array[Inline] {
  let r : Inlines = {
    s,
    definitions,
    footnotes,
    growing,
    tokens: [],
    delimiters: [],
    last: -1,
    brackets: [],
    taken: 0,
    ticks: None,
    no_mail: 0,
    math,
    missing: FixedArray::make(4, 0),
    pos: 0,
  }
  while r.pos < s.length() {
    r.step()
  }
  let end = token("")
  if growing {
    r.close_all(end)
  } else {
    r.match_delimiters(-1)
  }
  r.tokens.push(end)
  let out = r.collect()
  // A link without a title of its own is hovered by its address; an
  // internationalized host of mixed scripts says its punycode too.
  out.map(inline => {
    match inline {
      Text(span) =>
        match span.link {
          Some(link) if link.title == "" =>
            match idn_hover(link.url) {
              Some(hover) =>
                Text({ ..span, link: Some({ ..link, title: hover, }), })
              None => inline
            }
          _ => inline
        }
      _ => inline
    }
  })
}

///|
fn Inlines::push(self : Inlines, start : Int32, end : Int32) -> Unit {
  if end > start {
    self.tokens.push(token(slice(self.s, start, end)))
  }
}

///|
fn Inlines::step(self : Inlines) -> Unit {
  let s = self.s
  let start = self.pos
  let mut p = start
  while p < s.length() {
    let c = at(s, p)
    match c {
      '\n' | '\\' | '`' | '*' | '_' | '~' | '[' | ']' | '!' | '<' | '&' => break
      '$' if self.math is Some(_) => break
      _ =>
        if is_alnum(c) && !is_alnum(at(s, p - 1)) {
          match self.read_address(p) {
            Some((end, url)) => {
              self.push(start, p)
              let text = slice(s, p, end)
              self.tokens.push(token(text, auto=Link::new(url)))
              self.pos = end
              return
            }
            None => ()
          }
        }
    }
    p += 1
  }
  let c = at(s, p)
  if c == '\n' {
    self.break_line(start, p)
    return
  }
  self.push(start, p)
  self.pos = p + 1
  if (c == '$' || c == '\\') && self.math is Some(math) {
    let search : MathSearch = {
      text: s,
      start: p,
      first: p == 0 || at(s, p - 1) == '\n',
      lines: false,
      quoted: false,
      growing: self.growing,
      missing: self.missing,
    }
    match (math.read)(search) {
      Closed(formula, end) => {
        self.tokens.push(token("", math=formula))
        self.pos = end
        return
      }
      Unclosed => {
        self.push(p, s.length())
        self.pos = s.length()
        return
      }
      NoMath =>
        if c == '$' {
          // Of two signs that open nothing the second opens nothing either.
          self.pos = if at(s, p + 1) == '$' { p + 2 } else { p + 1 }
          self.push(p, self.pos)
          return
        }
    }
  }
  match c {
    '\\' => {
      let next = at(s, p + 1)
      if next == '\n' {
        self.tokens.push(token("\n"))
        self.pos = p + 2
      } else if is_ascii_punctuation(next) {
        self.push(p + 1, p + 2)
        self.pos = p + 2
      } else if !(self.growing && next < 0) {
        self.push(p, p + 1)
      }
    }
    '`' => self.read_code(p)
    '*' | '_' | '~' => self.read_delimiter(p, c)
    '[' =>
      if at(s, p + 1) == '^' && self.read_footnote(p) {
        return
      } else {
        self.open_bracket(p, p + 1, false)
      }
    '!' =>
      if at(s, p + 1) == '[' {
        self.open_bracket(p, p + 2, true)
      } else {
        self.push(p, p + 1)
      }
    ']' => self.close_bracket(p)
    '<' => self.read_angle(p)
    '&' =>
      match read_entity(s, p) {
        Some((text, next)) => {
          self.tokens.push(token(text))
          self.pos = next
        }
        None => self.push(p, p + 1)
      }
    _ => ()
  }
}

///|
/// The line that ends at `end`: two blanks before the end ask for a break, otherwise the lines
/// join with a blank, or with nothing between two CJK characters.
fn Inlines::break_line(self : Inlines, start : Int32, end : Int32) -> Unit {
  let s = self.s
  let mut p = end
  while p > start && is_blank(at(s, p - 1)) {
    p -= 1
  }
  self.push(start, p)
  let mut next = end + 1
  while is_blank(at(s, next)) {
    next += 1
  }
  self.pos = next
  let hard = end - p >= 2 && at(s, end - 1) == ' ' && at(s, end - 2) == ' '
  if hard {
    self.tokens.push(token("\n"))
  } else if next < s.length() &&
    !(is_cjk(point_before(s, p)) && is_cjk(point_at(s, next))) {
    self.tokens.push(token(" "))
  }
}

///|
fn Inlines::read_code(self : Inlines, start : Int32) -> Unit {
  let s = self.s
  let run = (from : Int32) => {
    let mut p = from
    while at(s, p) == '`' {
      p += 1
    }
    p - from
  }
  let length = run(start)
  let from = start + length
  let ticks = match self.ticks {
    Some(ticks) => ticks
    None => {
      let ticks : Map[Int32, Int32] = Map([])
      let mut p = start
      while p < s.length() {
        if at(s, p) == '`' {
          let n = run(p)
          ticks[n] = p
          p += n
        } else {
          p += 1
        }
      }
      self.ticks = Some(ticks)
      ticks
    }
  }
  self.pos = from
  if ticks.get(length).unwrap_or(-1) > start {
    let mut p = from
    while true {
      let n = run(p)
      if n == length {
        break
      }
      p += n.max(1)
    }
    self.pos = p + length
    self.push_code(from, p)
  } else if self.growing {
    let mut end = s.length()
    while end > from && at(s, end - 1) == '`' {
      end -= 1
    }
    self.pos = s.length()
    self.push_code(from, end)
  } else {
    self.push(start, from)
  }
}

///|
fn Inlines::push_code(self : Inlines, start : Int32, end : Int32) -> Unit {
  let mut code = slice(self.s, start, end)
  if code.contains("\n") {
    code = code.replace_all(old="\n", new=" ")
  }
  let n = code.length()
  if n > 2 &&
    at(code, 0) == ' ' &&
    at(code, n - 1) == ' ' &&
    !code.trim(chars=" ").is_empty() {
    code = slice(code, 1, n - 1)
  }
  if !code.is_empty() {
    self.tokens.push(token(code, code=true))
  }
}

///|
/// Reads a run of emphasis marks. Whether it opens or closes is what CommonMark says, except beside
/// CJK text, where the marks stand between characters without blanks: CJK punctuation counts as a
/// letter, and other punctuation may touch a CJK character outside the marks. This is the
/// CJK-friendly amendment, so `**涨幅：**5%` is bold.
fn Inlines::read_delimiter(self : Inlines, start : Int32, ch : Int32) -> Unit {
  let s = self.s
  let mut end = start
  while at(s, end) == ch {
    end += 1
  }
  self.pos = end
  let length = end - start
  if ch == '~' && length != 2 {
    if !(self.growing && end >= s.length() && length == 1) {
      self.push(start, end)
    }
    return
  }
  let before = point_before(s, start)
  let after = point_at(s, end)
  let stop = (c : Int32) => is_punctuation(c) && !is_cjk(c)
  let edge = (c : Int32) => is_space(c) || is_punctuation(c) || is_cjk(c)
  let left = !is_space(after) && (!stop(after) || edge(before))
  let right = !is_space(before) && (!stop(before) || edge(after))
  let (opens, closes) = if ch == '_' {
    (
      left && (!right || is_punctuation(before)),
      right && (!left || is_punctuation(after)),
    )
  } else {
    (left, right)
  }
  let mark = token("", ch~, count=length)
  self.tokens.push(mark)
  let at = self.delimiters.length()
  self.delimiters.push({
    token: mark,
    length,
    opens,
    closes,
    before: self.last,
    after: -1,
  })
  if self.last >= 0 {
    self.delimiters[self.last].after = at
  }
  self.last = at
}

///|
fn Inlines::remove(self : Inlines, i : Int32) -> Unit {
  let d = self.delimiters[i]
  if d.before >= 0 {
    self.delimiters[d.before].after = d.after
  }
  if d.after >= 0 {
    self.delimiters[d.after].before = d.before
  } else {
    self.last = d.before
  }
}

///|
/// Pairs the delimiters after `bottom`, and forgets those that open nothing. This is CommonMark's
/// procedure "process emphasis", with `~~` as one more mark.
fn Inlines::match_delimiters(self : Inlines, bottom : Int32) -> Unit {
  let list = self.delimiters
  // The delimiter up to which a closer of a kind found no opener.
  let floor : FixedArray[Int32] = FixedArray::make(18, bottom)
  let mut i = if self.last == bottom { -1 } else { self.last }
  while i >= 0 && list[i].before != bottom {
    i = list[i].before
  }
  while i >= 0 {
    let closer = list[i]
    if !closer.closes {
      i = closer.after
      continue
    }
    let ch = closer.token.ch
    let kind = (match ch {
        '*' => 0
        '_' => 1
        _ => 2
      }) *
      6 +
      (if closer.opens { 3 } else { 0 }) +
      closer.length % 3
    let mut o = closer.before
    let mut found = false
    while o > floor[kind] {
      let d = list[o]
      if d.opens && d.token.ch == ch {
        let odd = (d.closes || closer.opens) &&
          closer.length % 3 != 0 &&
          (d.length + closer.length) % 3 == 0
        if !odd {
          found = true
          break
        }
      }
      o = d.before
    }
    if !found {
      floor[kind] = closer.before
      let next = closer.after
      if !closer.opens {
        self.remove(i)
      }
      i = next
      continue
    }
    let opener = list[o]
    let used = if opener.token.count >= 2 && closer.token.count >= 2 {
      2
    } else {
      1
    }
    style(opener.token, closer.token, ch, used)
    opener.token.count -= used
    closer.token.count -= used
    // What stands between the two pairs with nothing any more.
    opener.after = i
    closer.before = o
    if opener.token.count == 0 {
      self.remove(o)
    }
    if closer.token.count == 0 {
      let next = closer.after
      self.remove(i)
      i = next
    }
  }
}

///|
fn style(from : Token, to : Token, ch : Int32, used : Int32) -> Unit {
  if ch == '~' {
    from.strike += 1
    to.strike_end += 1
  } else if used == 2 {
    from.strong += 1
    to.strong_end += 1
  } else {
    from.emphasis += 1
    to.emphasis_end += 1
  }
}

///|
/// Ends what is still open where the text ends for now. A mark that is the last thing written
/// waits for more and does not show.
fn Inlines::close_all(self : Inlines, end : Token) -> Unit {
  let mut last_ch = 0
  if self.last >= 0 &&
    self.tokens.last() is Some(t) &&
    physical_equal(t, self.delimiters[self.last].token) {
    last_ch = t.ch
    t.count = 0
    self.remove(self.last)
  }
  self.match_delimiters(-1)
  let mut i = self.last
  while i >= 0 {
    let d = self.delimiters[i]
    let t = d.token
    // A single mark inside a word, as in `a*b`, is more likely no emphasis.
    if d.opens && (t.count >= 2 || !d.closes || last_ch == t.ch) {
      if t.count >= 2 {
        style(t, end, t.ch, 2)
      }
      if t.count % 2 == 1 {
        style(t, end, t.ch, 1)
      }
      t.count = 0
    }
    i = d.before
  }
  for i, bracket in self.brackets {
    guard bracket.image || i >= self.taken else { continue }
    bracket.token.text = ""
    if bracket.image {
      bracket.token.image = Some(Link::new(""))
      end.image_end = true
      break
    }
  }
}

///|
fn Inlines::open_bracket(
  self : Inlines,
  start : Int32,
  end : Int32,
  image : Bool,
) -> Unit {
  let mark = token(slice(self.s, start, end))
  self.tokens.push(mark)
  self.brackets.push({ token: mark, image, start: end, below: self.last, })
  self.pos = end
}

///|
fn Inlines::close_bracket(self : Inlines, p : Int32) -> Unit {
  let s = self.s
  let bracket = self.brackets.pop()
  let around = self.brackets.length()
  let open = around >= self.taken
  self.taken = self.taken.min(around)
  guard bracket is Some(bracket) && (bracket.image || open) else {
    self.push(p, p + 1)
    return
  }
  let mut target = None
  if at(s, p + 1) == '(' {
    match read_target(s, p + 1) {
      Found(link, next) => target = Some((link, next))
      Open if self.growing => target = Some((Link::new(""), s.length()))
      _ => ()
    }
  }
  if target is None && !self.definitions.is_empty() {
    // A longer label names nothing, and copying it for every bracket would add up.
    let mut label = if p - bracket.start < max_label {
      slice(s, bracket.start, p)
    } else {
      ""
    }
    let mut next = p + 1
    if at(s, next) == '[' && read_label(s, next) is Some((name, end)) {
      if !name.is_empty() {
        label = name
      }
      next = end
    }
    if self.definitions.get(normalize_label(label)) is Some(link) {
      target = Some((link, next))
    }
  }
  if target is None && self.growing && p + 1 >= s.length() {
    target = Some((Link::new(""), p + 1))
  }
  guard target is Some((link, next)) else {
    self.push(p, p + 1)
    return
  }
  self.pos = next
  let end = token("")
  self.tokens.push(end)
  self.match_delimiters(bracket.below)
  self.forget_delimiters(bracket.below)
  bracket.token.text = ""
  if bracket.image {
    bracket.token.image = Some(link)
    end.image_end = true
  } else if link.url != "" ||
    link.title != "" ||
    next < s.length() ||
    !self.growing {
    bracket.token.link = Some(link)
    end.link_end = true
    // A link holds no link.
    self.taken = around
  }
}

///|
fn Inlines::forget_delimiters(self : Inlines, below : Int32) -> Unit {
  self.last = below
  if below >= 0 {
    self.delimiters[below].after = -1
  }
}

///|
/// The inline tags that are read as styles, with their number.
let inline_tags : Array[(String, Int32)] = [
  ("<kbd>", 1),
  ("<sub>", 2),
  ("<sup>", 3),
  ("<mark>", 4),
  ("<u>", 5),
]

///|
/// An address or an HTML tag between `<` and `>`. Tags outside `inline_tags` stay text.
fn Inlines::read_angle(self : Inlines, start : Int32) -> Unit {
  let s = self.s
  let at_text = (name : String) => {
    slice(s, start, start + name.length()) == name
  }
  for (name, id) in inline_tags {
    if at_text(name) {
      self.tokens.push({ ..token(""), tag_open: id, })
      self.pos = start + name.length()
      return
    }
    let close = "</" + slice(name, 1, name.length())
    if at_text(close) {
      self.tokens.push({ ..token(""), tag_close: id, })
      self.pos = start + close.length()
      return
    }
  }
  if at_text("<br>") || at_text("<br/>") {
    self.tokens.push(token("\n"))
    self.pos = start + (if at(s, start + 4) == '/' { 5 } else { 4 })
    return
  }
  let mut p = start + 1
  if is_letter(at(s, p)) {
    // An address: a scheme, a colon, and no blank.
    while is_alnum(at(s, p)) || at(s, p) is ('+' | '.' | '-') {
      p += 1
    }
    let scheme = p - start - 1
    if at(s, p) == ':' && scheme >= 2 && scheme <= 32 {
      while at(s, p) > ' ' && !(at(s, p) is ('<' | '>')) {
        p += 1
      }
      if at(s, p) == '>' {
        self.push_auto(start + 1, p, "")
        self.pos = p + 1
        return
      }
    }
  }
  if read_mail(s, start + 1) is Some(end) && at(s, end) == '>' {
    self.push_auto(start + 1, end, "mailto:")
    self.pos = end + 1
    return
  }
  let end = read_tag(s, start).unwrap_or(start + 1)
  self.push(start, end)
  self.pos = end
}

///|
/// A footnote reference `[^id]` whose definition exists. The token
/// carries the id; the number is filled in when the document is read
/// whole. Returns false (the text stands) for anything else.
fn Inlines::read_footnote(self : Inlines, start : Int32) -> Bool {
  let s = self.s
  let mut p = start + 2
  while p < s.length() {
    let c = at(s, p)
    if is_alnum(c) || c == '-' || c == '_' {
      p += 1
    } else {
      break
    }
  }
  guard p > start + 2 && at(s, p) == ']' else { return false }
  let id = slice(s, start + 2, p)
  guard self.footnotes.contains(id) else { return false }
  self.tokens.push({ ..token(""), note: id, })
  self.pos = p + 1
  true
}

///|
fn Inlines::push_auto(
  self : Inlines,
  start : Int32,
  end : Int32,
  scheme : String,
) -> Unit {
  let text = slice(self.s, start, end)
  self.tokens.push(token(text, auto=Link::new(scheme + text)))
}

///|
/// The end of the HTML tag at `start`, where a `<` is.
fn read_tag(s : String, start : Int32) -> Int32? {
  let mut p = start + 1
  let closing = at(s, p) == '/'
  if closing {
    p += 1
  }
  guard is_letter(at(s, p)) else { return None }
  while is_alnum(at(s, p)) || at(s, p) == '-' {
    p += 1
  }
  while true {
    let from = p
    while at(s, p) >= 0 && is_space(at(s, p)) {
      p += 1
    }
    if !closing && at(s, p) == '/' && at(s, p + 1) == '>' {
      return Some(p + 2)
    }
    if at(s, p) == '>' {
      return Some(p + 1)
    }
    let c = at(s, p)
    guard !closing && p > from && (is_letter(c) || c == '_' || c == ':') else {
      return None
    }
    while is_alnum(at(s, p)) || at(s, p) is ('_' | ':' | '.' | '-') {
      p += 1
    }
    let name = p
    while at(s, p) >= 0 && is_space(at(s, p)) {
      p += 1
    }
    if at(s, p) != '=' {
      p = name
      continue
    }
    p += 1
    while at(s, p) >= 0 && is_space(at(s, p)) {
      p += 1
    }
    let quote = at(s, p)
    if quote == '"' || quote == '\'' {
      p += 1
      while at(s, p) >= 0 && at(s, p) != quote {
        p += 1
      }
      guard at(s, p) == quote else { return None }
      p += 1
    } else {
      let from = p
      while at(s, p) > ' ' &&
            !(at(s, p) is ('"' | '\'' | '=' | '<' | '>' | '`')) {
        p += 1
      }
      guard p > from else { return None }
    }
  }
  None
}

///|
/// The end of the mail address at `start`.
fn read_mail(s : String, start : Int32) -> Int32? {
  let mut p = start
  while is_alnum(at(s, p)) || at(s, p) is ('.' | '_' | '-' | '+') {
    p += 1
  }
  guard p > start && at(s, p) == '@' else { return None }
  p += 1
  let mut end = p
  let mut dots = 0
  while true {
    let from = p
    while is_alnum(at(s, p)) || at(s, p) is ('_' | '-') {
      p += 1
    }
    guard p > from && !(at(s, p - 1) is ('_' | '-')) else { break }
    end = p
    if at(s, p) == '.' && is_alnum(at(s, p + 1)) {
      dots += 1
      p += 1
    } else {
      break
    }
  }
  if dots > 0 && end == p {
    Some(end)
  } else {
    None
  }
}

///|
/// The end of the bare address at the start of a word, and its target.
fn Inlines::read_address(self : Inlines, start : Int32) -> (Int32, String)? {
  let s = self.s
  let c = at(s, start)
  let host = if c == 'h' || c == 'H' {
    if has_word(s, start, "https://") {
      start + 8
    } else if has_word(s, start, "http://") {
      start + 7
    } else {
      0
    }
  } else if (c == 'w' || c == 'W') && has_word(s, start, "www.") {
    start + 4
  } else {
    0
  }
  if host > 0 && is_alnum(at(s, host)) {
    let end = self.address_end(host)
    let text = slice(s, start, end)
    return Some((end, if host == start + 4 { "http://" + text } else { text }))
  }
  guard start >= self.no_mail else { return None }
  let mut p = start
  while is_alnum(at(s, p)) || at(s, p) is ('.' | '_' | '-' | '+') {
    p += 1
  }
  self.no_mail = p
  guard at(s, p) == '@' && read_mail(s, start) is Some(end) else { return None }
  Some((end, "mailto:" + slice(s, start, end)))
}

///|
/// A bare address ends at a blank, at `<`, and where CJK text or a curly quote goes on. Marks at
/// its end belong to the sentence, and so does a `)` that nothing in it opened.
fn Inlines::address_end(self : Inlines, from : Int32) -> Int32 {
  let s = self.s
  let mut opened = 0
  let mut closed = 0
  let mut p = from
  while p < s.length() {
    let c = point_at(s, p)
    if is_space(c) ||
      c == '<' ||
      is_cjk(c) ||
      (c >= 0x2018 && c <= 0x201D) ||
      (c == ']' && !self.brackets.is_empty()) {
      break
    }
    if c == '(' {
      opened += 1
    } else if c == ')' {
      closed += 1
    }
    p += if c >= 0x10000 { 2 } else { 1 }
  }
  while p > from {
    match at(s, p - 1) {
      '?' | '!' | '.' | ',' | ':' | '*' | '_' | '~' | '\'' | '"' => p -= 1
      ')' if closed > opened => {
        closed -= 1
        p -= 1
      }
      ';' => {
        let mut q = p - 1
        while is_alnum(at(s, q - 1)) {
          q -= 1
        }
        p = if q < p - 1 && at(s, q - 1) == '&' { q - 1 } else { p - 1 }
      }
      _ => break
    }
  }
  p
}

///|
priv enum Target {
  Found(Link, Int32)
  /// The text ends before the target does.
  Open
  Not
}

///|
fn past_space(s : String, start : Int32) -> Int32 {
  let mut p = start
  while at(s, p) is (' ' | '\t' | '\n') {
    p += 1
  }
  p
}

///|
/// The target in parentheses at `start`.
fn read_target(s : String, start : Int32) -> Target {
  let mut p = past_space(s, start + 1)
  let mut url = ""
  if at(s, p) != ')' {
    guard read_destination(s, p) is Some((text, next)) else { return Not }
    guard next >= 0 else { return Open }
    url = text
    p = next
  }
  let gap = p
  p = past_space(s, p)
  let mut title = ""
  if p > gap && at(s, p) is ('"' | '\'' | '(') {
    guard read_title(s, p) is Some((text, next)) else { return Not }
    guard next >= 0 else { return Open }
    title = text
    p = past_space(s, next)
  }
  if at(s, p) == ')' {
    Found(Link::new(url, title~), p + 1)
  } else if p >= s.length() {
    Open
  } else {
    Not
  }
}

///|
/// The destination at `start` and where it ends, or -1 when the text ends first.
fn read_destination(s : String, start : Int32) -> (String, Int32)? {
  let mut p = start
  if at(s, p) < 0 {
    return Some(("", -1))
  }
  if at(s, p) == '<' {
    p += 1
    while true {
      match at(s, p) {
        -1 => return Some(("", -1))
        '\n' | '<' => return None
        '>' => break
        '\\' if is_ascii_punctuation(at(s, p + 1)) => p += 2
        _ => p += 1
      }
    }
    return Some((unescape(slice(s, start + 1, p)), p + 1))
  }
  let mut depth = 0
  while at(s, p) > ' ' {
    match at(s, p) {
      '\\' if is_ascii_punctuation(at(s, p + 1)) => p += 1
      '(' => {
        depth += 1
        guard depth <= max_parentheses else { return None }
      }
      ')' => {
        if depth == 0 {
          break
        }
        depth -= 1
      }
      _ => ()
    }
    p += 1
  }
  if p == start {
    None
  } else if depth > 0 {
    if p < s.length() {
      None
    } else {
      Some(("", -1))
    }
  } else {
    Some((unescape(slice(s, start, p)), p))
  }
}

///|
/// The title at `start` and where it ends, or -1 when the text ends first.
fn read_title(s : String, start : Int32) -> (String, Int32)? {
  let open = at(s, start)
  let close = if open == '(' { 41 } else { open }
  let mut p = start + 1
  while at(s, p) != close {
    let c = at(s, p)
    if c < 0 {
      return Some(("", -1))
    }
    guard !(open == '(' && c == '(') else { return None }
    p += if c == '\\' && is_ascii_punctuation(at(s, p + 1)) { 2 } else { 1 }
  }
  Some((unescape(slice(s, start + 1, p)), p + 1))
}

///|
/// The label in brackets at `start`.
fn read_label(s : String, start : Int32) -> (String, Int32)? {
  let mut p = start + 1
  while p - start <= max_label {
    match at(s, p) {
      -1 | '[' => return None
      ']' => return Some((slice(s, start + 1, p), p + 1))
      '\\' if is_ascii_punctuation(at(s, p + 1)) => p += 2
      _ => p += 1
    }
  }
  None
}

///|
/// Labels are the same whatever the case of their letters and the blanks between their words.
fn normalize_label(label : String) -> String {
  guard label.length() < max_label else { return "" }
  let out = StringBuilder()
  let mut gap = false
  for c in label.to_lower() {
    if is_space(c.to_int()) {
      gap = true
    } else {
      if gap && !out.is_empty() {
        out.write_char(' ')
      }
      gap = false
      out.write_char(c)
    }
  }
  out.to_string()
}

///|
/// The link definition at `start` of a paragraph: its label, its target and where the next line
/// begins.
fn read_definition(s : String, start : Int32) -> (String, Link, Int32)? {
  guard read_label(s, start) is Some((label, p)) && at(s, p) == ':' else {
    return None
  }
  let label = normalize_label(label)
  guard label != "" else { return None }
  let from = past_space(s, p + 1)
  guard read_destination(s, from) is Some((url, end)) && end >= 0 else {
    return None
  }
  let line_end = (from : Int32) => {
    let mut p = from
    while is_blank(at(s, p)) {
      p += 1
    }
    match at(s, p) {
      -1 => Some(p)
      '\n' => Some(p + 1)
      _ => None
    }
  }
  let p = past_space(s, end)
  if p > end && at(s, p) is ('"' | '\'' | '(') {
    if read_title(s, p) is Some((title, next)) &&
      next >= 0 &&
      line_end(next) is Some(next) {
      return Some((label, Link::new(url, title~), next))
    }
  }
  match line_end(end) {
    Some(next) => Some((label, Link::new(url), next))
    None => None
  }
}

///|
/// The pieces between the marks, each with the styles in force there.
fn Inlines::collect(self : Inlines) -> Array[Inline] {
  let out : Array[Inline] = []
  let text = StringBuilder()
  let mut strong = 0
  let mut emphasis = 0
  let mut strike = 0
  let tags : Array[Int32] = []
  let mut link : Link? = None
  // How many links have begun, which tells two links with one target apart.
  let mut links = 0
  let mut images = 0
  let mut image : Link = Link::new("")
  // The style of what is in `text`.
  let mut held = Span::new("")
  let mut held_no = 0
  let flush = () => {
    if !text.is_empty() {
      out.push(Text({ ..held, text: text.to_string(), }))
      text.reset()
    }
  }
  for t in self.tokens {
    if t.note != "" && images == 0 {
      flush()
      out.push(
        Text(Span::new(t.note, tag=Footnote, link=Link::new("#fn-" + t.note))),
      )
    }
    if t.tag_open > 0 {
      tags.push(t.tag_open)
    }
    if t.tag_close > 0 {
      // A close ends the nearest open of its kind, and any inside it.
      let mut i = tags.length() - 1
      while i >= 0 && tags[i] != t.tag_close {
        i -= 1
      }
      while tags.length() > i && i >= 0 {
        tags.pop() |> ignore
      }
    }
    if images > 0 {
      if t.image_end {
        images -= 1
        if images == 0 {
          let alt = text.to_string()
          text.reset()
          if image.url != "" || !self.growing {
            out.push(Image({ url: image.url, title: image.title, alt, link, }))
          }
        }
      }
    } else {
      strong -= t.strong_end
      emphasis -= t.emphasis_end
      strike -= t.strike_end
      if t.link_end {
        link = None
      }
    }
    if t.math is Some(formula) {
      if images == 0 {
        flush()
        out.push(Math({ ..formula, link, }))
      } else {
        text.write_string(formula.source)
      }
    }
    if t.count > 0 || t.text != "" {
      if images == 0 {
        let here = match (link, t.auto) {
          (None, Some(address)) => {
            links += 1
            Some({ ..address, number: links, })
          }
          _ => link
        }
        let here_no = here.map_or(0, link => link.number)
        let tag = match tags.last() {
          Some(1) => Keyboard
          Some(2) => Subscript
          Some(3) => Superscript
          Some(4) => Marked
          Some(5) => Underlined
          _ => Plain
        }
        if held.strong != (strong > 0) ||
          held.emphasis != (emphasis > 0) ||
          held.strikethrough != (strike > 0) ||
          held.code != t.code ||
          held.tag != tag ||
          held_no != here_no {
          flush()
          held = {
            text: "",
            strong: strong > 0,
            emphasis: emphasis > 0,
            strikethrough: strike > 0,
            code: t.code,
            link: here,
            tag,
          }
          held_no = here_no
        }
      }
      for _ in 0..<t.count {
        text.write_char(t.ch.unsafe_to_char())
      }
      text.write_string(t.text)
    }
    if images == 0 {
      strong += t.strong
      emphasis += t.emphasis
      strike += t.strike
      if t.link is Some(target) {
        links += 1
        link = Some({ ..target, number: links, })
      }
      if t.image is Some(target) {
        flush()
        image = target
      }
    }
    if t.image is Some(_) {
      images += 1
    }
  }
  flush()
  out
}
