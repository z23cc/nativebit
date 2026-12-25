///|
/// An outer closing fence wins even when the embedded line has an open quote.
fn markup_line(x : Cursor, l : Language, pod~ : Bool = false) -> Language {
  let s = x.s
  let a = space(s, 0)
  let n = s.length()
  let t = s[a:].trim_end()
  let base = if l.resolve is None &&
    x.stack.get(0) is Some(Region(_, f)) &&
    f != "" {
    1
  } else {
    0
  }
  if x.stack.get(base) is Some(Region(end, tag)) {
    let marker = at(end[:], 0)
    let closed = if marker is (96 | 126) {
      a <= 3 &&
      t.length() >= end.length() &&
      t.iter().all(c => c.to_int() == marker.to_int())
    } else {
      t == end[:]
    }
    if closed {
      while x.stack.length() > base {
        x.pop()
      }
      x.take(n, Some(if pod { Comment } else { Keyword })) |> ignore
    } else if pod {
      x.take(n, Some(Comment)) |> ignore
    } else if tag != "" && l.resolve is Some(lookup) {
      let lang = lookup(tag)
      if !lang.strings.is_empty() {
        return (lang.prepare)(x, lang)
      }
      x.i = n
    } else {
      x.i = n
    }
    return l
  }
  guard x.stack.length() == base && a < n else { return l }
  if pod {
    if a == 0 && s[0] == 61 && word(at(s, 1)) && !s.has_prefix("=cut") {
      x.stack.push(Region("=cut", ""))
      x.take(n, Some(Comment)) |> ignore
    }
    return l
  }
  if !l.lines.is_empty() {
    if t == "\\begin{verbatim}" {
      x.stack.push(Region("\\end{verbatim}", ""))
      x.take(n, Some(Keyword)) |> ignore
    }
    return l
  }
  if a <= 3 && s[a] is (96 | 126) {
    let mut j = a
    while j < n && s[j] == s[a] {
      j += 1
    }
    if j - a >= 3 {
      let b = space(s, j)
      let mut k = b
      while k < n && s[k] > 32 {
        k += 1
      }
      if j - a > 64 || k - b > 64 {
        x.i = -1
        return l
      }
      x.stack.push(
        Region(
          s[a:j].to_owned(),
          if l.resolve is None {
            ""
          } else {
            s[b:k].to_owned()
          },
        ),
      )
      x.take(n, Some(Keyword)) |> ignore
    }
  } else if s[a] == 35 {
    paint_line(x, [("#", TypeName)], a)
  }
  l
}

///|
fn prose(x : Cursor, l : Language) -> Bool {
  let i = x.i
  let s = x.s
  if !l.lines.is_empty() {
    if s[i] == 37 {
      return false
    }
    if s[i] == 92 {
      let mut j = i + 1
      while word(at(s, j)) {
        j += 1
      }
      return x.take(
        if j == i + 1 && j < s.length() {
          j + 1
        } else {
          j
        },
        Some(Function),
      )
    }
  } else {
    if x.has("<!--") {
      x.stack.push(Block("-->"))
      return x.take(i + 4, Some(Comment))
    }
    if s[i] == 96 {
      let mut j = i + 1
      while j < s.length() && s[j] != 96 {
        j += 1
      }
      return if j < s.length() {
        x.take(j + 1, Some(Literal))
      } else {
        x.take(j, None)
      }
    }
  }
  x.take(i + 1, None)
}

///|
fn paint_line(x : Cursor, styles : Array[(String, Kind)], a : Int32) -> Unit {
  for (marker, k) in styles {
    if x.s[a:].has_prefix(marker[:]) {
      x.take(x.s.length(), Some(k)) |> ignore
      return
    }
  }
  x.i = x.s.length()
}

///|
fn bracket_string(x : Cursor, l : Language) -> Bool {
  let i = x.i
  let s = x.s
  if i == 0 && x.has("#!") {
    return x.take(s.length(), Some(Comment))
  }
  let comment = x.has(l.comment[:])
  let a = i + (if comment { l.comment.length() } else { 0 })
  guard at(s, a) == 91 else { return false }
  let mut j = a + 1
  while at(s, j) == 61 {
    j += 1
  }
  guard at(s, j) == 91 else { return false }
  guard j - a < 64 else { return x.take(-1, None) }
  let end = "]" + s[a + 1:j].to_owned() + "]"
  x.stack.push(if comment { Block(end) } else { Quote(end, true, true, "") })
  x.take(j + 1, Some(if comment { Comment } else { Literal }))
}

///|
fn apostrophe(x : Cursor, l : Language) -> Bool {
  if l.block is Some(("(*", _)) && x.has("(*)") {
    return x.take(x.i + 3, None)
  }
  let i = x.i
  let s = x.s
  guard s[i] == 39 && at(s, i + 1) != 92 && at(s, i + 2) != 39 else {
    return false
  }
  x.take(i + 1, None)
}

///|
fn yaml_line(x : Cursor, l : Language) -> Language {
  if x.stack.last() is Some(Region(indent, "")) {
    if space(x.s, 0) > indent.length() || x.s.trim().is_empty() {
      x.take(x.s.length(), Some(Literal)) |> ignore
    } else {
      x.pop()
    }
  }
  l
}

///|
fn config_value(x : Cursor, l : Language) -> Bool {
  let i = x.i
  let s = x.s
  if l.labels && s[i] is (124 | 62) && (i == 0 || at(s, i - 1) <= 32) {
    let indent = space(s, 0)
    if indent > 64 {
      return x.take(-1, None)
    }
    x.pending = Some(Region(s[:indent].to_owned(), ""))
    return x.take(i + 1, Some(Keyword))
  }
  if l.prefixes.contains("@") && x.has("\\\\") {
    return x.take(s.length(), Some(Literal))
  }
  if l.fold && s[i] == 91 {
    return x.take(s.length(), Some(TypeName))
  }
  guard word(s[i]) else { return false }
  let mut j = i + 1
  while word(at(s, j)) || digit(at(s, j)) {
    j += 1
  }
  if at(s, space(s, j)) is (61 | 58) {
    return x.take(j, Some(Property))
  }
  false
}

///|
fn shell_text(
  x : Cursor,
  hash_in_word~ : Bool = false,
  here_at~ : Bool = false,
  shift~ : Bool = true,
) -> Bool {
  let s = x.s
  let i = x.i
  if x.stack.last() is Some(Here(end, hole)) {
    if i == 0 && end.has_suffix("@") && x.has(end[:]) {
      x.pop()
      return x.take(end.length(), Some(Literal))
    }
    if x.tokens.is_empty() &&
      i == space(s, 0) &&
      s[i:].trim_end(chars=";\r \t") == end[:] {
      x.pop()
      return x.take(s.length(), Some(Literal))
    }
    x.quoted("", true, hole == "", hole)
    return true
  }
  if i == 0 && x.has("#!") {
    return x.take(s.length(), Some(Comment))
  }
  if here_at && s[i] == 64 && at(s, i + 1) is (34 | 39) {
    x.pending = Some(Here(s[i + 1:i + 2].to_owned() + "@", ""))
    return x.take(i + 2, Some(Literal))
  }
  if hash_in_word && x.has("$((") {
    x.stack.push(Paren(1))
    return x.take(i + 3, None)
  }
  if shift &&
    !(x.stack.last() is Some(Paren(_))) &&
    x.has("<<") &&
    !x.has("<<<") &&
    (i == 0 || s[i - 1] != 60) {
    let mut a = space(s, i + 2)
    if at(s, a) is (45 | 126) {
      a = space(s, a + 1)
    }
    let q = at(s, a)
    if q is (34 | 39 | 92) {
      a += 1
    }
    guard word(at(s, a)) else { return false }
    let mut j = a + 1
    while word(at(s, j)) || digit(at(s, j)) {
      j += 1
    }
    if j - a > 64 {
      return x.take(-1, None)
    }
    x.pending = Some(
      Here(s[a:j].to_owned(), if q is (39 | 92) { "" } else { "$" }),
    )
    return x.take(
      j + (if q is (34 | 39) && at(s, j) == q { 1 } else { 0 }),
      Some(Literal),
    )
  }
  if s[i] == 35 &&
    i > 0 &&
    (
      at(s, i - 1) is (36 | 123 | 92) ||
      (hash_in_word && s[i - 1] > 32 && !(s[i - 1] is (38 | 40 | 59 | 124)))
    ) {
    return x.take(i + 1, None)
  }
  escaped(x)
}

///|
fn escaped(x : Cursor) -> Bool {
  let s = x.s
  let i = x.i
  if s[i] == 92 && i + 1 < s.length() {
    return x.take(i + 2, None)
  }
  false
}
