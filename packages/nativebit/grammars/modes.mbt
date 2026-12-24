///|
fn rust_extra(x : Cursor, _ : Language) -> Bool {
  let s = x.s
  let i = x.i
  if s[i] == 39 && word(at(s, i + 1)) && at(s, i + 2) != 39 {
    return x.take(i + 1, None)
  }
  guard s[i] == 114 else { return false }
  let mut j = i + 1
  while at(s, j) == 35 {
    j += 1
  }
  guard at(s, j) == 34 else { return false }
  guard j - i <= 64 else { return x.take(-1, None) }
  x.stack.push(Quote("\"" + s[i + 1:j].to_owned(), true, true, ""))
  x.take(j + 1, Some(Literal))
}

///|
fn pattern(x : Cursor, _ : Language) -> Bool {
  let s = x.s
  let i = x.i
  guard !x.value && !x.failed && s[i] == 47 && !x.has("//") && !x.has("/*") else {
    return false
  }
  let mut j = i + 1
  let mut set = false
  while j < s.length() {
    let c = s[j]
    j += 1
    if c == 92 {
      j += 1
      continue
    }
    if c == 91 || c == 93 {
      set = c == 91
    }
    if c == 47 && !set {
      while j < s.length() && word(s[j]) {
        j += 1
      }
      x.value = true
      return x.take(j, Some(Literal))
    }
  }
  x.failed = true // Never rescan a failed pattern suffix on this line.
  false
}

///|
fn here(x : Cursor, l : Language, ruby : Bool) -> Bool {
  let s = x.s
  let i = x.i
  if x.stack.last() is Some(Here(end)) {
    if s[i:].trim_end(chars=";\r \t") == end[:] {
      x.pop()
    }
    return x.take(s.length(), Some(Literal))
  }
  if ruby {
    if pattern(x, l) {
      return true
    }
    if s[i] == 58 && at(s, i - 1) != 58 && word(at(s, i + 1)) {
      let mut j = i + 1
      while word(at(s, j)) || digit(at(s, j)) {
        j += 1
      }
      return x.take(j, Some(Constant))
    }
  }
  guard (if ruby { x.has("<<") } else { x.has("<<<") }) else { return false }
  let mut a = i + (if ruby { 2 } else { 3 })
  if at(s, a) is (45 | 126) {
    a += 1
  }
  if at(s, a) is (34 | 39) {
    a += 1
  }
  let mut j = a
  while word(at(s, j)) || digit(at(s, j)) {
    j += 1
  }
  guard j > a else { return false }
  guard j - a <= 64 else { return x.take(-1, None) }
  x.stack.push(Here(s[a:j].to_owned()))
  x.take(s.length(), Some(Literal))
}

///|
fn include_file(x : Cursor, _ : Language) -> Bool {
  guard x.has("#include") else { return false }
  let a = space(x.s, x.i + 8)
  guard at(x.s, a) == 60 else { return false }
  x.take(x.i + 8, Some(Keyword)) |> ignore
  x.i = a
  let end = x.s[a:].find(">").unwrap_or(x.s.length() - a - 1)
  x.take(a + end + 1, Some(Literal))
}

///|
fn json_string(x : Cursor, _ : Language) -> Bool {
  let s = x.s
  guard s[x.i] == 34 else { return false }
  let mut j = x.i + 1
  while j < s.length() {
    let c = s[j]
    j += 1
    if c == 34 {
      break
    }
    if c == 92 && j < s.length() {
      j += 1
    }
  }
  x.take(j, Some(if at(s, space(s, j)) == 58 { Property } else { Literal }))
}

///|
fn markup(x : Cursor, l : Language, jsx : Bool) -> Bool {
  let s = x.s
  let i = x.i
  let c = s[i]
  let stack = x.stack
  let n = s.length()
  match stack.last() {
    Some(Data) => {
      let j = s[i:].find("]]>")
      if j is Some(end) {
        x.pop()
        return x.take(i + end + 3, Some(Literal))
      }
      return x.take(n, Some(Literal))
    }
    Some(Element(close, tag)) => {
      if c == 62 || x.has("/>") {
        x.pop()
        if c == 62 {
          if close {
            if stack.last() is Some(Body) {
              x.pop()
            }
            x.value = true
          } else if jsx {
            stack.push(Body)
          } else if !l.embedded.is_empty() &&
            (tag == "script" || tag == "style") {
            stack.push(Script(if tag == "script" { 0 } else { 1 }))
          }
        }
        return x.take(i + (if c == 62 { 1 } else { 2 }), None)
      }
      if jsx && c == 123 {
        stack.push(Expr(0))
        x.value = false
        return x.take(i + 1, None)
      }
      if tag == "script" && (x.has("\"text/html\"") || x.has("'text/html'")) {
        x.pop()
        stack.push(Element(false, ""))
      }
      if c == 34 || c == 39 || (jsx && c == 47) {
        return false
      }
      if c == 61 && !jsx {
        let a = space(s, i + 1)
        if at(s, a) is (34 | 39) {
          return x.take(a, None)
        }
        x.i = a
        let mut j = a
        while j < n && s[j] > 32 && s[j] != 62 {
          j += 1
        }
        return x.take(j, Some(Literal))
      }
      if word(c) {
        let mut j = i + 1
        while word(at(s, j)) || digit(at(s, j)) || at(s, j) is (45 | 58 | 46) {
          j += 1
        }
        return x.take(j, Some(Property))
      }
      return x.take(i + 1, None)
    }
    Some(Body) if c == 123 => {
      stack.push(Expr(0))
      x.value = false
      return x.take(i + 1, None)
    }
    _ => ()
  }
  if !jsx && x.has("<![CDATA[") {
    stack.push(Data)
    return x.take(i + 9, Some(Literal))
  }
  if !jsx && x.has("<!--") {
    stack.push(Block("-->"))
    return x.take(i + 4, Some(Comment))
  }
  if c == 60 &&
    (!jsx || !x.value || stack.last() is Some(Body)) &&
    (word(at(s, i + 1)) || at(s, i + 1) is (47 | 62 | 63 | 33)) {
    let close = at(s, i + 1) == 47
    let a = i + (if at(s, i + 1) is (47 | 63 | 33) { 2 } else { 1 })
    let mut j = a
    while word(at(s, j)) || digit(at(s, j)) || at(s, j) is (45 | 58 | 46) {
      j += 1
    }
    let tag = if j - a <= 64 { s[a:j].to_owned().to_lower() } else { "" }
    stack.push(Element(close, tag))
    x.i = a
    return x.take(j, Some(Tag))
  }
  if jsx && !(stack.last() is Some(Body)) {
    pattern(x, l)
  } else {
    x.take(i + 1, None)
  }
}

///|
fn sheet(x : Cursor, l : Language) -> Bool {
  let s = x.s
  let i = x.i
  let c = s[i]
  let stack = x.stack
  let current = stack.last()
  if c == 123 {
    stack.push(Sheet(false))
    return x.take(i + 1, None)
  }
  if current is Some(Sheet(_)) && c is (58 | 59 | 125) {
    x.pop()
    if c != 125 {
      stack.push(Sheet(c == 58))
    }
    return x.take(i + 1, None)
  }
  guard word(c) || (c == 45 && !digit(at(s, i + 1))) else { return false }
  let mut j = i + 1
  while word(at(s, j)) || digit(at(s, j)) || at(s, j) == 45 {
    j += 1
  }
  let prev = at(s, i - 1)
  let k : Kind = match current {
    _ if prev == 64 && l.words.contains(s[i:j].to_owned()) => Keyword
    Some(Sheet(true)) if at(s, j) == 40 => Function
    Some(Sheet(true)) => Constant
    Some(Sheet(false)) => Property
    _ if prev is (35 | 46 | 58 | 36) => Property
    _ => Tag
  }
  x.take(j, Some(k))
}

///|
fn interpolated(x : Cursor, l : Language, letters : String) -> Bool {
  let s = x.s
  let i = x.i
  let mut j = i
  while j < s.length() && j - i < 2 && letters[:].find(s[j:j + 1]) is Some(_) {
    j += 1
  }
  guard i != j && at(s, j) is (34 | 39) else { return false }
  let prefix = s[i:j].to_owned().to_lower()
  for q in l.strings {
    if q is Quote(open, multi, _, _) && s[j:].has_prefix(open[:]) {
      let hole = if prefix.contains("f") || prefix.contains("$") {
        "{"
      } else {
        ""
      }
      let raw = prefix.contains("@")
      x.stack.push(Quote(open, multi || raw, raw, hole))
      return x.take(j + open.length(), Some(Literal))
    }
  }
  false
}
