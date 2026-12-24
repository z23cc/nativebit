///|
const SvgSpace = "http://www.w3.org/2000/svg"

///|
const LinkSpace = "http://www.w3.org/1999/xlink"

///|
/// Reads the document into nodes. Elements of other namespaces are checked and dropped.
priv struct Reader {
  work : Work
  /// The elements around the file.
  depth : Int32
  entities : Map[String, String]
  open : Array[Node]
  /// What each prefix means, the innermost last. The empty prefix is the default namespace.
  spaces : Map[String, Array[String]]
  /// The prefixes that each open element declares.
  declared : Array[Array[String]]
  /// The `style` elements and the text in each.
  sheets : Array[(Node, StringBuilder)]
  mut root : Node?
  mut count : Int32
  mut expanded : Int32
}

///|
fn read_xml(
  s : String,
  work : Work,
  depth : Int32,
) -> (Node, Array[(Node, StringBuilder)]) raise SvgError {
  let r : Reader = {
    work,
    depth,
    entities: Map([]),
    open: [],
    spaces: Map([]),
    declared: [],
    sheets: [],
    root: None,
    count: 0,
    expanded: 0,
  }
  let t = scan(s)
  ignore(t.take('\u{FEFF}'))
  r.content(t, 0)
  guard r.root is Some(root) else { raise Invalid(t.i) }
  (root, r.sheets)
}

///|
fn Reader::content(
  r : Reader,
  t : Scanner,
  depth : Int32,
) -> Unit raise SvgError {
  let floor = r.open.length()
  while t.peek() >= 0 {
    if !t.take('<') {
      r.text(t, depth)
    } else if t.take('?') {
      t.until("?>")
    } else if t.take('!') {
      if t.has("--") {
        t.until("-->")
      } else if t.has("[CDATA[") {
        let start = t.i
        t.until("]]>")
        r.add_text(t.s[start:t.i - 3].to_owned(), t.i)
      } else {
        r.doctype(t)
      }
    } else if t.take('/') {
      let name = t.name()
      t.space()
      guard r.open.length() > floor &&
        r.open.pop() is Some(n) &&
        n.name == name &&
        t.take('>') else {
        raise Invalid(t.i)
      }
      r.forget(r.declared.pop().unwrap_or([]))
    } else {
      r.element(t, depth)
    }
  }
  if r.open.length() != floor {
    raise Invalid(t.i)
  }
}

///|
/// Entity declarations of the internal subset. Nothing outside the document is ever read.
fn Reader::doctype(r : Reader, t : Scanner) -> Unit raise SvgError {
  let mut depth = 0
  while !(depth == 0 && t.peek() == '>') {
    if t.peek() < 0 {
      raise Invalid(t.i)
    }
    if t.has("<!--") {
      t.until("-->")
    } else if t.has("<!ENTITY") {
      t.space()
      if letter(t.peek()) {
        let name = t.name()
        t.space()
        let q = t.peek()
        if q == '"' || q == '\'' {
          let value = t.quoted()
          if !r.entities.contains(name) {
            r.entities[name] = value
          }
        }
      }
    } else if t.peek() == '"' || t.peek() == '\'' {
      ignore(t.quoted())
    } else {
      if t.peek() == '[' {
        depth += 1
      } else if t.peek() == ']' {
        depth -= 1
      }
      t.i += 1
    }
  }
  t.i += 1
}

///|
fn Scanner::quoted(t : Scanner) -> String raise SvgError {
  let q = t.peek()
  t.i += 1
  let start = t.i
  while t.peek() != q {
    if t.peek() < 0 {
      raise Invalid(t.i)
    }
    t.i += 1
  }
  t.i += 1
  t.s[start:t.i - 1].to_owned()
}

///|
fn Reader::text(r : Reader, t : Scanner, depth : Int32) -> Unit raise SvgError {
  let start = t.i
  while t.peek() >= 0 && t.peek() != '<' && t.peek() != '&' {
    t.i += 1
  }
  if start < t.i {
    r.add_text(t.slice(start), start)
  } else if t.take('&') {
    match r.entity(t, depth) {
      (value, false) => r.add_text(value, start)
      // An entity may hold elements as well as text.
      (value, true) =>
        r.content(scan(value), depth + 1) catch {
          Invalid(_) => raise Invalid(start)
          e => raise e
        }
    }
  }
}

///|
/// The text of a reference, and whether it has to be read again.
fn Reader::entity(
  r : Reader,
  t : Scanner,
  depth : Int32,
) -> (String, Bool) raise SvgError {
  let start = t.i
  if t.take('#') {
    let hex = t.take('x')
    let mut code = 0
    while !t.take(';') {
      let k = t.peek()
      let digit = if digit(k) {
        k - '0'
      } else if hex && letter(k) && (k | 32) <= 'f' {
        (k | 32) - 'a' + 10
      } else {
        raise Invalid(t.i)
      }
      code = code * (if hex { 16 } else { 10 }) + digit
      if code > 0x10ffff {
        raise Invalid(start)
      }
      t.i += 1
    }
    guard code.to_char() is Some(c) && code > 0 else { raise Invalid(start) }
    return (c.to_string(), false)
  }
  let name = t.name()
  if !t.take(';') {
    raise Invalid(t.i)
  }
  match name {
    "lt" => ("<", false)
    "gt" => (">", false)
    "amp" => ("&", false)
    "quot" => ("\"", false)
    "apos" => ("'", false)
    _ => {
      guard r.entities.get(name) is Some(value) else { raise Invalid(start) }
      r.expanded += value.length()
      if depth >= 8 || r.expanded > SourceLimit {
        raise Limit(start, "entities nested too deep or too long")
      }
      (value, true)
    }
  }
}

///|
/// An attribute value with its references resolved and its white space as spaces.
fn Reader::decode(
  r : Reader,
  s : String,
  depth : Int32,
) -> String raise SvgError {
  let t = scan(s)
  let out = StringBuilder()
  while t.peek() >= 0 {
    let start = t.i
    while t.peek() >= 32 && t.peek() != '&' {
      t.i += 1
    }
    out.write_string(t.slice(start))
    if t.take('&') {
      let (value, again) = r.entity(t, depth)
      out.write_string(if again { r.decode(value, depth + 1) } else { value })
    } else if t.peek() >= 0 {
      out.write_char(' ')
      t.i += 1
    }
  }
  out.to_string()
}

///|
fn Reader::add_text(r : Reader, s : String, pos : Int32) -> Unit raise SvgError {
  match r.open.last() {
    None => if !s.trim().is_empty() { raise Invalid(pos) }
    Some(n) =>
      if n.tag == "style" {
        if attr(n.attrs, "type").trim().to_lower() is ("text/css" | "") {
          if r.sheets.last() is Some((k, text)) && physical_equal(k, n) {
            text.write_string(s)
          } else {
            let text = StringBuilder()
            text.write_string(s)
            r.sheets.push((n, text))
          }
        }
      } else if n.tag == "text" ||
        (n.tag is ("tspan" | "a") && r.open.any(k => k.tag == "text")) {
        n.children.push(Node::new("", "#text", Map([("", s)]), pos))
      }
  }
}

///|
fn Reader::element(
  r : Reader,
  t : Scanner,
  depth : Int32,
) -> Unit raise SvgError {
  let pos = t.i
  let name = t.name()
  r.count += 1
  if r.count > 200000 {
    raise Limit(pos, "more than 200000 elements")
  }
  if r.depth + r.open.length() >= MaxDepth {
    raise Limit(pos, "elements nested deeper than \{MaxDepth}")
  }
  if !r.work.spend(64) {
    raise Limit(pos, WorkLimit)
  }
  let declared : Array[String] = []
  let raw : Array[(String, String)] = []
  let mut prefixed = name.contains(":")
  t.space()
  while t.peek() != '/' && t.peek() != '>' {
    let key = t.name()
    t.space()
    if !t.take('=') {
      raise Invalid(t.i)
    }
    t.space()
    let q = t.peek()
    if q != '"' && q != '\'' {
      raise Invalid(t.i)
    }
    t.i += 1
    let start = t.i
    let mut plain = true
    while t.peek() != q {
      let k = t.peek()
      if k < 0 {
        raise Invalid(t.i)
      }
      if k < 32 || k == '&' {
        plain = false
      }
      t.i += 1
    }
    let text = t.slice(start)
    let value = if plain {
      text
    } else {
      r.decode(text, depth) catch {
        Invalid(_) => raise Invalid(start)
        e => raise e
      }
    }
    t.i += 1
    if key == "xmlns" || key.has_prefix("xmlns:") {
      let prefix = key[5:].trim(chars=":").to_owned()
      r.spaces.get_or_init(prefix, () => []).push(value)
      declared.push(prefix)
    } else {
      prefixed = prefixed || key.contains(":")
      raw.push((key, value))
    }
    if t.peek() > 32 && t.peek() != '/' && t.peek() != '>' {
      raise Invalid(t.i)
    }
    t.space()
  }
  let empty = t.take('/')
  if !t.take('>') {
    raise Invalid(t.i)
  }
  let attrs : Map[String, String] = Map([], capacity=raw.length() * 2)
  for item in raw {
    let (key, value) = item
    let key = if prefixed { r.local_attribute(key) } else { key }
    if key == "" {
      continue
    }
    if attrs.contains(key) {
      raise Invalid(pos)
    }
    attrs[key] = value
  }
  // SVG 2 prefers the plain attribute, in any order.
  if attrs.get("xlink:href") is Some(link) && !attrs.contains("href") {
    attrs["href"] = link
  }
  let parent = r.open.last()
  let tag = if parent is Some(p) && p.tag == "" {
    ""
  } else {
    match name.split_once(":") {
      Some((prefix, name)) =>
        if r.space(prefix.to_owned()) is Some(SvgSpace) {
          name.to_owned()
        } else {
          ""
        }
      None =>
        if r.space("") is (None | Some("") | Some(SvgSpace)) {
          name
        } else {
          ""
        }
    }
  }
  let node = Node::new(name, tag, attrs, pos)
  match parent {
    Some(p) => if tag != "" { p.children.push(node) }
    None => {
      if r.root is Some(_) || tag != "svg" {
        raise Invalid(pos)
      }
      r.root = Some(node)
    }
  }
  if empty {
    r.forget(declared)
  } else {
    r.open.push(node)
    r.declared.push(declared)
  }
}

///|
fn Reader::space(r : Reader, prefix : String) -> String? {
  r.spaces.get(prefix).bind(names => names.last())
}

///|
/// The end of an element that declares these prefixes.
fn Reader::forget(r : Reader, declared : Array[String]) -> Unit {
  for prefix in declared {
    ignore(r.spaces.get(prefix).bind(names => names.pop()))
  }
}

///|
/// The key of an attribute without its prefix, or "" for one of another namespace.
fn Reader::local_attribute(r : Reader, key : String) -> String {
  guard key.split_once(":") is Some((prefix, name)) else { return key }
  if prefix == "xml" {
    return key
  }
  match r.space(prefix.to_owned()) {
    Some(LinkSpace) => "xlink:" + name.to_owned()
    Some(SvgSpace) => name.to_owned()
    None if prefix == "xlink" => key
    _ => ""
  }
}
