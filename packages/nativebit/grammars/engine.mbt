///|
#derive(Eq, Debug)
pub(all) enum Kind {
  Keyword
  Literal
  Number
  Comment
  TypeName
  Function
  Property
  Tag
  Constant
}

///|
#derive(Eq, Debug)
pub struct Token {
  start : Int32
  end : Int32
  kind : Kind
}

///|
pub struct Language {
  name : String
  comment : String
  priv words : Map[String, Kind]
  priv lines : Array[String]
  priv block : (String, String)?
  priv nested : Bool
  priv strings : Array[Mode]
  priv suffix : Array[StringView]
  priv separator : UInt16
  priv member_kind : Kind?
  priv labels : Bool
  priv prefixes : String
  priv declares : Map[String, Kind]
  priv modules : Array[StringView]
  priv extras : (Cursor, Language) -> Bool
  priv prepare : (Cursor, Language) -> Language
  priv fold : Bool
  priv embedded : Array[Language]
  priv resolve : ((String) -> Language)?
}

///|
fn language(
  spec : String,
  types~ : String = "",
  calls~ : String = "",
  constants~ : String = "true false null",
  nested~ : Bool = false,
  strings~ : Array[Mode] = [double, single],
  suffix~ : String = "",
  separator~ : UInt16 = 95,
  member_kind~ : Kind? = Some(Property),
  labels~ : Bool = false,
  prefixes~ : String = "",
  modules~ : String = "",
  extras~ : (Cursor, Language) -> Bool = (_, _) => false,
  prepare~ : (Cursor, Language) -> Language = (_, l) => l,
  fold~ : Bool = false,
  embedded~ : Array[Language] = [],
  block~ : (String, String)? = if spec.contains("|//") {
    Some(("/*", "*/"))
  } else {
    None
  },
) -> Language {
  let fields = spec.split("|").to_array()
  let comment = fields[1]
  let words = Map([])
  let declares = Map([])
  fn put(map : Map[String, Kind], list : String, k : Kind) -> Unit {
    for w in list.split(" ") {
      if !w.is_empty() {
        map[w.to_owned()] = k
      }
    }
  }
  put(words, fields[2].to_owned(), Keyword)
  put(words, types, TypeName)
  put(words, calls, Function)
  put(words, constants, Constant)
  put(declares, "class struct enum interface trait", TypeName)
  put(declares, "fn func fun def function", Function)
  let lines = comment
    .split(" ")
    .filter(x => !x.is_empty())
    .map(x => x.to_owned())
    .to_array()
  {
    name: fields[0].to_owned(),
    comment: lines.get(0).unwrap_or(""),
    words,
    lines,
    block,
    nested,
    strings,
    suffix: suffix.split(" ").to_array(),
    separator,
    member_kind,
    labels,
    prefixes,
    declares,
    modules: modules.split(" ").to_array(),
    extras,
    prepare,
    fold,
    embedded,
    resolve: None,
  }
}

///|
pub let plain : Language = language("||", strings=[], constants="")

///|
#derive(Eq, Hash)
priv enum Mode {
  Region(String, String)
  Block(String)
  Quote(String, Bool, Bool, String)
  Here(String, String)
  Percent(UInt16, String, String)
  Document
  Splice
  Paren(Int32)
  Expr(Int32)
  Element(Bool, String)
  Body
  Script(Int32)
  Sheet(Bool)
  Data
}

///|
let double : Mode = Quote("\"", false, false, "")

///|
let single : Mode = Quote("'", false, false, "")

///|
/// A state number belongs to one scanner. Replacing it also invalidates all stored line states.
struct Scanner {
  lang : Language
  states : Array[Array[Mode]]
  ids : Map[Array[Mode], Int32]
}

///|
pub fn Language::scanner(self : Language, path~ : String = "") -> Scanner {
  {
    lang: match self.resolve {
      Some(f) => f(path)
      None => self
    },
    states: [[]],
    ids: Map([]),
  }
}

///|
pub fn Scanner::states(self : Scanner) -> Int32 {
  self.states.length()
}

///|
fn word(c : UInt16) -> Bool {
  c == 95 || c >= 128 || (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
}

///|
fn digit(c : UInt16) -> Bool {
  c >= 48 && c <= 57
}

///|
fn space(s : StringView, at : Int32) -> Int32 {
  let mut i = at
  while i < s.length() && (s[i] == 32 || s[i] == 9) {
    i += 1
  }
  i
}

///|
priv struct Cursor {
  s : StringView
  mut i : Int32
  stack : Array[Mode]
  tokens : Array[Token]
  mut failed : Bool
  mut value : Bool
  mut expect : Kind?
  mut path : Bool
  mut pending : Mode?
}

///|
fn Cursor::take(x : Cursor, j : Int32, k : Kind?) -> Bool {
  if k is Some(kind) && j > x.i {
    x.tokens.push({ start: x.i, end: j, kind, })
  }
  x.i = j
  true
}

///|
fn Cursor::has(x : Cursor, t : StringView) -> Bool {
  x.s[x.i:].has_prefix(t)
}

///|
fn Cursor::pop(x : Cursor) -> Unit {
  x.stack.pop() |> ignore
}

///|
fn at(s : StringView, i : Int32) -> UInt16 {
  if i < 0 || i >= s.length() {
    0
  } else {
    s[i]
  }
}

///|
fn number_end(s : StringView, at_ : Int32, l : Language) -> Int32 {
  let n = s.length()
  let mut i = at_
  let hex = s[i] == 48 && (at(s, i + 1) == 120 || at(s, i + 1) == 88)
  if hex || (s[i] == 48 && at(s, i + 1) is (98 | 66 | 111 | 79)) {
    i += 2
  }
  let mut dot = false
  while i < n {
    let c = s[i]
    if digit(c) ||
      (c == l.separator && i + 1 < n && (digit(s[i + 1]) || hex)) ||
      (hex && ((c >= 65 && c <= 70) || (c >= 97 && c <= 102))) {
      i += 1
    } else if c == 46 && !dot && digit(at(s, i + 1)) {
      dot = true
      i += 1
    } else {
      break
    }
  }
  let exponent = at(s, i)
  if (hex && exponent is (112 | 80)) || (!hex && exponent is (101 | 69)) {
    let mut j = i + 1
    if at(s, j) is (43 | 45) {
      j += 1
    }
    if digit(at(s, j)) {
      i = j
      while i < n && (digit(s[i]) || s[i] == l.separator) {
        i += 1
      }
    }
  }
  let mut end = i
  for suffix in l.suffix {
    if s[i:].has_prefix(suffix) {
      end = end.max(i + suffix.length())
    }
  }
  end
}

///|
fn Cursor::identifier(x : Cursor, l : Language) -> Unit {
  let s = x.s
  let a = x.i
  let mut j = a
  let mut caps = s[a] >= 65 && s[a] <= 90
  while j < s.length() && (word(s[j]) || digit(s[j])) {
    if s[j] >= 97 {
      caps = false
    }
    j += 1
  }
  let name = s[a:j].to_owned()
  let key = if l.fold { name.to_lower() } else { name }
  let prev = at(s, a - 1)
  let next = at(s, space(s, j))
  let decl = x.expect
  x.expect = None
  let kind = match prev {
    _ if x.path => None
    _ if decl is Some(_) => decl
    _ if l.labels && next == 58 && at(s, j + 1) != 58 => Some(Property)
    46 if next == 40 => Some(Function)
    46 => l.member_kind
    62 if at(s, a - 2) == 45 =>
      Some(if next == 40 { Function } else { Property })
    64 if l.prefixes.contains("@") => Some(Function)
    91 if at(s, a - 2) == 35 && l.prefixes.contains("#") => Some(Function)
    36 if l.prefixes.contains("$") => None
    _ if at(s, j) == 33 &&
      l.prefixes.contains("!") &&
      at(s, j + 1) is (40 | 91 | 123) => {
      j += 1
      Some(Function)
    }
    _ if l.words.contains(key) => {
      let k = l.words[key]
      if k is Keyword {
        x.expect = l.declares.get(key)
        x.path = l.modules.contains(s[a:j])
      }
      Some(k)
    }
    _ if caps && j > a + 1 => Some(Constant)
    _ if next == 40 => Some(Function)
    _ if s[a] >= 65 && s[a] <= 90 => Some(TypeName)
    _ => None
  }
  x.value = kind != Some(Keyword) || key == "this" || key == "self"
  x.take(j, kind) |> ignore
}

///|
fn Cursor::quoted(
  x : Cursor,
  end : String,
  multi : Bool,
  raw : Bool,
  hole : String,
) -> Unit {
  let s = x.s
  let mut j = x.i
  while j < s.length() {
    if end != "" && s[j:].has_prefix(end[:]) {
      if raw && end == "\"" && at(s, j + 1) == 34 {
        j += 2
        continue
      }
      j += end.length()
      if raw && end == "\"\"\"" {
        while at(s, j) == 34 {
          j += 1
        }
      }
      x.pop()
      x.value = true
      break
    }
    if x.stack.last() is Some(Percent(open, _, _)) && open == s[j] {
      x.stack.push(Percent(open, end, hole))
      j += 1
      break
    }
    if (hole == "$" || hole == "{$") && s[j] == 36 && word(at(s, j + 1)) {
      x.take(j, Some(Literal)) |> ignore
      j += 2
      while word(at(s, j)) || digit(at(s, j)) {
        j += 1
      }
      x.i = j
      return
    }
    let marker = if hole == "$" { "${" } else { hole }
    if marker != "" && s[j:].has_prefix(marker[:]) {
      if hole == "{" && s[j:].has_prefix("{{") {
        j += 2
        continue
      }
      x.take(j, Some(Literal)) |> ignore
      x.stack.push(if hole.has_suffix("(") { Paren(0) } else { Expr(0) })
      x.i += marker.length()
      x.value = false
      return
    }
    if !raw && s[j] == 92 {
      if j + 1 == s.length() && !multi {
        x.take(j + 1, Some(Literal)) |> ignore
        return
      }
      j += if j + 1 < s.length() { 2 } else { 1 }
    } else {
      j += 1
    }
  }
  if !multi && j == s.length() && x.stack.last() is Some(Quote(_, false, _, _)) {
    x.pop()
  }
  x.take(j, Some(Literal)) |> ignore
}

///|
fn Cursor::step(x : Cursor, l : Language) -> Unit {
  let s = x.s
  let i = x.i
  let c = s[i]
  let n = s.length()
  let stack = x.stack
  if (stack.last() is Some(Script(0)) && x.has("</script")) ||
    (stack.last() is Some(Script(1)) && x.has("</style")) {
    x.pop()
    return
  }
  match stack.last() {
    Some(Block(end)) => {
      let mut j = i
      while j < n {
        if s[j:].has_prefix(end[:]) {
          j += end.length()
          x.pop()
          break
        }
        if l.nested && l.block is Some((open, _)) && s[j:].has_prefix(open[:]) {
          stack.push(Block(end))
          j += open.length()
          break
        }
        j += 1
      }
      x.take(j, Some(Comment)) |> ignore
      return
    }
    Some(Percent(_, end, hole)) => {
      x.quoted(end, true, false, hole)
      return
    }
    Some(Quote(end, multi, raw, hole)) => {
      x.quoted(end, multi, raw, hole)
      return
    }
    Some(Expr(depth)) | Some(Paren(depth)) if (if stack.last() is Some(Paren(_)) {
        c is (40 | 41 | 91 | 93)
      } else {
        c is (123 | 125)
      }) => {
      let paren = c is (40 | 41 | 91 | 93)
      x.pop()
      let d = depth + (if c is (40 | 91 | 123) { 1 } else { -1 })
      if d >= 0 {
        stack.push(if paren { Paren(d) } else { Expr(d) })
      }
      if d < 0 &&
        stack.last() is Some(Quote(_, _, _, "{{")) &&
        at(s, i + 1) == 125 {
        x.i += 1
      }
      x.value = c == 125 || c == 41
      x.i += 1
      return
    }
    _ => ()
  }
  if c == 32 || c == 9 {
    x.i += 1
    return
  }
  guard !(l.extras)(x, l) else { return }
  if l.block is Some((open, end)) && x.has(open[:]) {
    stack.push(Block(end))
    x.take(i + open.length(), Some(Comment)) |> ignore
    return
  }
  for mark in l.lines {
    if x.has(mark[:]) {
      x.take(n, Some(Comment)) |> ignore
      return
    }
  }
  for q in l.strings {
    if q is Quote(open, multi, _, _) && x.has(open[:]) {
      if multi || i + open.length() < n {
        stack.push(q)
      }
      x.take(i + open.length(), Some(Literal)) |> ignore
      return
    }
  }
  if digit(c) || (c == 46 && digit(at(s, i + 1))) {
    x.value = true
    x.take(number_end(s, i, l), Some(Number)) |> ignore
  } else if word(c) {
    x.identifier(l)
  } else {
    if c == 59 || c == 123 {
      x.path = false
    }
    x.value = c == 41 || c == 93 || c == 125
    x.i += 1
  }
}

///|
/// States are local to this scanner. On overflow the remaining suffix stays plain.
pub fn Scanner::line(
  self : Scanner,
  s : StringView,
  initial : Int32,
) -> (Array[Token], Int32) {
  let tokens = []
  if self.lang.strings.is_empty() ||
    s.length() > 8192 ||
    initial < 0 ||
    initial >= self.states.length() {
    return (tokens, initial)
  }
  let stack = self.states[initial].copy()
  if space(s, 0) == s.length() {
    match stack.last() {
      Some(Quote(_, false, _, _)) | Some(Splice) => stack.pop() |> ignore
      _ => ()
    }
  }
  let x : Cursor = {
    s,
    i: 0,
    stack,
    tokens,
    failed: false,
    value: false,
    expect: None,
    path: false,
    pending: None,
  }
  let lang = (self.lang.prepare)(x, self.lang)
  let base = if stack.get(0) is Some(Region(_, _)) { 1 } else { 0 }
  while x.i >= 0 && x.i < s.length() {
    let l = match stack.get(base) {
      Some(Script(k)) => lang.embedded[k]
      _ => lang
    }
    x.step(l)
    guard x.i >= 0 && stack.length() <= 16 else { return (tokens, -1) }
  }
  if x.i < 0 {
    return (tokens, -1)
  }
  if x.pending is Some(m) {
    if stack.length() >= 16 {
      return (tokens, -1)
    }
    stack.push(m)
  }
  guard !stack.is_empty() else { return (tokens, 0) }
  let id = self.ids.get_or_init(stack, () => {
    self.states.push(stack)
    self.states.length() - 1
  })
  (tokens, id)
}
