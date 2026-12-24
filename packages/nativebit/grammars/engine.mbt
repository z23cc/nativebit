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
  priv words : Map[String, Bool]
  priv embedded : Array[Language]
  priv resolve : ((String) -> Language)?
}

///|
fn language(
  name : String,
  comment : String,
  w : String,
  embedded~ : Array[Language] = [],
) -> Language {
  let words = Map([])
  for word in w.split(" ") {
    words[word.to_owned()] = true
  }
  { name, comment, words, embedded, resolve: None, }
}

///|
pub let plain : Language = language("", "", "")

///|
#derive(Eq, Hash)
priv enum Mode {
  Block(String)
  Quote(String, Bool, Bool, String)
  Here(String)
  Expr(Int32)
  Element(Bool, String)
  Body
  Script(Int32)
}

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
fn number_end(s : StringView, at : Int32) -> Int32 {
  let n = s.length()
  let mut i = at
  let hex = s[at] == 48 && at + 1 < n && (s[at + 1] == 120 || s[at + 1] == 88)
  if hex ||
    (
      s[at] == 48 &&
      at + 1 < n &&
      (
        s[at + 1] == 98 ||
        s[at + 1] == 66 ||
        s[at + 1] == 111 ||
        s[at + 1] == 79
      )
    ) {
    i += 2
  }
  let mut dot = false
  while i < n {
    let c = s[i]
    if digit(c) ||
      c == 95 ||
      (hex && ((c >= 65 && c <= 70) || (c >= 97 && c <= 102))) {
      i += 1
    } else if c == 46 && !dot && i + 1 < n && digit(s[i + 1]) {
      dot = true
      i += 1
    } else {
      break
    }
  }
  if i < n &&
    (if hex { s[i] == 112 || s[i] == 80 } else { s[i] == 101 || s[i] == 69 }) {
    let mut a = i + 1
    if a < n && (s[a] == 43 || s[a] == 45) {
      a += 1
    }
    if a < n && digit(s[a]) {
      i = a
      while i < n && (digit(s[i]) || s[i] == 95) {
        i += 1
      }
    }
  }
  i
}

///|
fn class_of(
  lang : Language,
  key : String,
  prev : UInt16,
  next : UInt16,
) -> Kind? {
  let name = lang.name
  if (name == "css" || name == "scss") && next == 58 {
    return Some(Property)
  }
  if prev == 46 {
    return Some(if next == 40 { Function } else { Property })
  }
  match key {
    "true"
    | "false"
    | "null"
    | "nil"
    | "nullptr"
    | "undefined"
    | "YES"
    | "NO"
    | "NULL" => Some(Constant)
    "True" | "False" | "None" if name == "python" => Some(Constant)
    _ if lang.words.contains(key) => Some(Keyword)
    _ if next == 40 => Some(Function)
    _ if key[0] >= 65 && key[0] <= 90 => Some(TypeName)
    _ if next == 58 &&
      (
        name == "javascript" ||
        name == "typescript" ||
        name == "tsx" ||
        name == "jsx"
      ) => Some(Property)
    _ => None
  }
}

///|
/// Scan one line. A negative state means the nesting limit was exceeded.
/// Keep the suffix plain rather than treating closing quotes as new openings.
pub fn Scanner::line(
  self : Scanner,
  s : StringView,
  initial : Int32,
) -> (Array[Token], Int32) {
  let n = s.length()
  let tokens : Array[Token] = []
  if self.lang.name == "" ||
    n > 8192 ||
    initial < 0 ||
    initial >= self.states.length() {
    return (tokens, initial)
  }
  let stack = self.states[initial].copy()
  fn pop() -> Unit {
    stack.pop() |> ignore
  }
  fn emit(a : Int32, b : Int32, k : Kind) -> Unit {
    if a < b {
      tokens.push({ start: a, end: b, kind: k, })
    }
  }
  outer~: for i = 0; i < n; {
    if stack.length() > 16 {
      return (tokens, -1)
    }
    let c = s[i]
    let mut j = i + 1
    let prev : UInt16 = if i == 0 { 0 } else { s[i - 1] }
    let next = if j < n { s[j] } else { 0 }
    let lang = match stack.get(0) {
      Some(Script(k)) => self.lang.embedded[k]
      _ => self.lang
    }
    let name = lang.name
    let jsx = name == "jsx" || name == "tsx"
    let js = jsx || name == "javascript" || name == "typescript"
    let markup = name == "html" || name == "xml"
    fn has(x : StringView) -> Bool {
      s[i:].has_prefix(x)
    }
    match stack.last() {
      Some(Here(end)) => {
        if s[space(s, 0):].trim_end(chars=";\r \t") == end[:] {
          pop()
        }
        emit(i, n, Literal)
        break outer~
      }
      Some(Block(end)) => {
        let nested = end == "*/" &&
          (
            name == "rust" ||
            name == "swift" ||
            name == "kotlin" ||
            name == "scala" ||
            name == "dart"
          )
        j = i
        while j < n {
          if s[j:].has_prefix(end[:]) {
            j += end.length()
            pop()
            break
          }
          if nested && s[j:].has_prefix("/*") {
            stack.push(Block(end))
            j += 2
            break
          }
          j += 1
        }
        emit(i, j, Comment)
        continue outer~ j
      }
      Some(Quote(end, multi, raw, hole)) => {
        j = i
        while j < n {
          if s[j:].has_prefix(end[:]) {
            j += end.length()
            pop()
            break
          }
          if hole != "" && s[j:].has_prefix(hole[:]) {
            if hole == "{" && s[j:].has_prefix("{{") {
              j += 2
              continue
            }
            emit(i, j, Literal)
            stack.push(Expr(0))
            continue outer~ j + hole.length()
          }
          j += if !raw && s[j] == 92 && j + 1 < n { 2 } else { 1 }
        }
        if !multi && j == n && stack.last() is Some(Quote(_, false, _, _)) {
          pop()
        }
        emit(i, j, Literal)
        continue outer~ j
      }
      Some(Expr(depth)) if c == 125 || c == 123 => {
        pop()
        if c == 123 || depth > 0 {
          stack.push(Expr(if c == 123 { depth + 1 } else { depth - 1 }))
        }
        continue outer~ j
      }
      Some(Element(close, tag)) => {
        if c == 62 || has("/>") {
          pop()
          if c != 62 {
            j += 1
          } else if close {
            if stack.last() is Some(Body) {
              pop()
            }
          } else if name == "html" && (tag == "script" || tag == "style") {
            stack.push(Script(if tag == "script" { 0 } else { 1 }))
          } else if jsx {
            stack.push(Body)
          }
          continue outer~ j
        }
        if word(c) {
          while j < n && (word(s[j]) || digit(s[j]) || s[j] == 45 || s[j] == 58) {
            j += 1
          }
          emit(i, j, Property)
          continue outer~ j
        }
        if jsx && c == 123 {
          stack.push(Expr(0))
          continue outer~ j
        }
        if c != 34 && c != 39 {
          continue outer~ j
        }
      }
      Some(Script(k)) if (k == 0 && has("</script")) ||
        (k == 1 && has("</style")) => {
        pop()
        continue outer~ i
      }
      _ => ()
    }
    if markup && stack.last() is None && has("<!--") {
      stack.push(Block("-->"))
      emit(i, i + 4, Comment)
      continue outer~ i + 4
    }
    if (markup || jsx) && c == 60 && (word(next) || next == 47 || next == 62) {
      let close = next == 47
      if close {
        j += 1
      }
      let a = j
      while j < n &&
            (
              word(s[j]) ||
              digit(s[j]) ||
              s[j] == 45 ||
              s[j] == 46 ||
              s[j] == 58
            ) {
        j += 1
      }
      let tag = if j - a <= 64 { s[a:j].to_owned().to_lower() } else { "" }
      stack.push(Element(close, tag))
      emit(a, j, Tag)
      continue outer~ j
    }
    if stack.last() is Some(Body) {
      if c == 123 {
        stack.push(Expr(0))
      }
      continue outer~ j
    }
    if markup && stack.is_empty() {
      continue outer~ j
    }
    if (lang.comment != "" && has(lang.comment[:])) ||
      (name == "php" && c == 35 && next != 91) {
      emit(i, n, Comment)
      break outer~
    }
    if name == "moonbit" && (c == 35 || c == 36) && next == 124 {
      emit(i, n, Literal)
      break outer~
    }
    if ((lang.comment == "//" && name != "moonbit") || name == "css") &&
      has("/*") {
      stack.push(Block("*/"))
      emit(i, i + 2, Comment)
      continue outer~ i + 2
    }
    if (name == "ruby" && has("<<")) || (name == "php" && has("<<<")) {
      j = i + (if name == "php" { 3 } else { 2 })
      if j < n && (s[j] == 45 || s[j] == 126) {
        j += 1
      }
      let quoted = j < n && (s[j] == 34 || s[j] == 39)
      if quoted {
        j += 1
      }
      let a = j
      while j < n && (word(s[j]) || digit(s[j])) {
        j += 1
      }
      if j - a > 64 {
        return (tokens, -1)
      }
      if j > a {
        stack.push(Here(s[a:j].to_owned()))
        emit(i, n, Literal)
        break outer~
      }
    }
    if name == "rust" && c == 114 && (next == 35 || next == 34) {
      while j < n && s[j] == 35 {
        j += 1
      }
      if j < n && s[j] == 34 {
        if j - i > 64 {
          return (tokens, -1)
        }
        stack.push(Quote("\"" + s[i + 1:j].to_owned(), true, true, ""))
        emit(i, j + 1, Literal)
        continue outer~ j + 1
      }
    }
    if name == "rust" && c == 39 && word(next) && (i + 2 >= n || s[i + 2] != 39) {
      continue outer~ j
    }
    if c == 34 ||
      (c == 39 && name != "json" && name != "jsonc") ||
      (c == 96 && (js || name == "go" || name == "ruby" || name == "php")) {
      let triple = next == c &&
        j + 1 < n &&
        s[j + 1] == c &&
        (
          name == "python" ||
          name == "java" ||
          name == "kotlin" ||
          name == "swift" ||
          name == "scala" ||
          name == "dart" ||
          name == "csharp"
        )
      if triple {
        j += 2
      }
      let hole = if (js && c == 96) || name == "kotlin" || name == "dart" {
        "${"
      } else if name == "ruby" && c != 39 {
        "#{"
      } else if (name == "python" && (prev == 102 || prev == 70)) ||
        (name == "csharp" && prev == 36) {
        "{"
      } else {
        ""
      }
      let multi = triple ||
        c == 96 ||
        markup ||
        name == "rust" ||
        name == "ruby" ||
        name == "php" ||
        (name == "csharp" && prev == 64)
      if j < n || multi {
        stack.push(
          Quote(
            s[i:j].to_owned(),
            multi,
            (name == "go" && c == 96) || (name == "kotlin" && triple),
            hole,
          ),
        )
      }
      emit(i, j, Literal)
      continue outer~ j
    }
    if digit(c) || (c == 46 && digit(next) && name != "json" && name != "jsonc") {
      j = number_end(s, i)
      emit(i, j, Number)
    } else if word(c) || (js && c == 36) {
      while j < n && (word(s[j]) || digit(s[j]) || (js && s[j] == 36)) {
        j += 1
      }
      let after = space(s, j)
      if class_of(
          lang,
          s[i:j].to_owned(),
          prev,
          if after < n {
            s[after]
          } else {
            0
          },
        )
        is Some(k) {
        emit(i, j, k)
      }
    }
    continue outer~ j
  }
  if stack.length() > 16 {
    return (tokens, -1)
  }
  if stack.is_empty() {
    return (tokens, 0)
  }
  let id = self.ids.get_or_init(stack, () => {
    self.states.push(stack)
    self.states.length() - 1
  })
  (tokens, id)
}
