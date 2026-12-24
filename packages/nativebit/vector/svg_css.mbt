///|
priv enum Test {
  Id(String)
  Class(String)
  /// The attribute, its operator (0 for presence alone) and the value.
  Has(String, Int32, String)
  First
}

///|
priv struct Compound {
  tag : String
  tests : Array[Test]
  /// `>` stands before it, so the one to its left has to match the parent.
  child : Bool
}

///|
priv struct Declaration {
  key : String
  value : String
  important : Bool
}

///|
priv struct Rule {
  parts : Array[Compound]
  weight : Int32
  sets : Array[Declaration]
}

///|
fn without_comments(s : String) -> String {
  if !s.contains("/*") {
    return s
  }
  let out = StringBuilder()
  let mut rest = s[:]
  while rest.find("/*") is Some(i) {
    out.write_view(rest[:i])
    rest = match rest[i + 2:].find("*/") {
      Some(j) => rest[i + j + 4:]
      None => ""
    }
  }
  out.write_view(rest)
  out.to_string()
}

///|
/// Skip to `end`, over brackets and strings.
fn Scanner::skip_to(t : Scanner, end : Int32) -> Unit {
  let mut depth = 0
  let mut quote = 0
  while t.peek() >= 0 && !(depth == 0 && quote == 0 && t.peek() == end) {
    let k = t.peek()
    if quote != 0 {
      if k == quote {
        quote = 0
      }
    } else if k == '"' || k == '\'' {
      quote = k
    } else if k == '(' || k == '{' {
      depth += 1
    } else if k == ')' || k == '}' {
      depth -= 1
    }
    t.i += 1
  }
}

///|
fn declarations(s : String) -> Array[Declaration] {
  let t = scan(without_comments(s))
  let sets : Array[Declaration] = []
  while t.peek() >= 0 {
    let start = t.i
    t.skip_to(';')
    if t.slice(start).split_once(":") is Some((key, v)) {
      let (value, important) = match v.find("!") {
        Some(i) if v[i + 1:].trim() == "important" => (v[:i], true)
        _ => (v, false)
      }
      sets.push({
        key: key.trim().to_owned(),
        value: value.trim().to_owned(),
        important,
      })
    }
    t.i += 1
  }
  sets
}

///|
/// The rules of a sheet from the weakest to the strongest. At-rules are skipped.
fn style_rules(s : String) -> Array[Rule] {
  let t = scan(without_comments(s))
  let rules : Array[Rule] = []
  while ({
          t.space()
          t.peek() >= 0
        }) {
    if t.has("<!--") || t.has("-->") {
      continue
    }
    let start = t.i
    if t.take('@') {
      while t.peek() >= 0 && t.peek() != ';' && t.peek() != '{' {
        t.i += 1
      }
      if t.take('{') {
        t.skip_to('}')
      }
      t.i += 1
      continue
    }
    while t.peek() >= 0 && t.peek() != '{' {
      t.i += 1
    }
    let selectors = t.slice(start)
    t.i += 1
    let body = t.i
    t.skip_to('}')
    if body > t.s.length() {
      break
    }
    let sets = declarations(t.slice(body))
    t.i += 1
    for text in selectors.split(",") {
      if selector(text.to_owned()) is Some((parts, weight)) {
        rules.push({ parts, weight, sets, })
      }
    }
  }
  // The sort is stable, so equal weights keep the order of the sheet.
  rules.sort_by_key(r => r.weight)
  rules
}

///|
fn selector(s : String) -> (Array[Compound], Int32)? {
  let t = scan(s)
  let parts : Array[Compound] = []
  let mut weight = 0
  let mut child = false
  while ({
          t.space()
          t.peek() >= 0
        }) {
    if t.take('>') {
      if child || parts.is_empty() {
        return None
      }
      child = true
      continue
    }
    let start = t.i
    let mut tag = ""
    if !t.take('*') && t.ident() is Some(name) {
      tag = name
      weight += 1
    }
    let tests : Array[Test] = []
    while true {
      if t.take('#') {
        guard t.ident() is Some(id) else { return None }
        tests.push(Id(id))
        weight += 1000000
      } else if t.take('.') {
        guard t.ident() is Some(name) else { return None }
        tests.push(Class(name))
        weight += 1000
      } else if t.has(":first-child") {
        tests.push(First)
        weight += 1000
      } else if t.take('[') {
        guard t.ident() is Some(key) else { return None }
        let op = t.peek()
        if op == ']' {
          tests.push(Has(key, 0, ""))
        } else {
          t.i += 1
          if op != '=' && !t.take('=') {
            return None
          }
          let from = t.i
          t.skip_to(']')
          tests.push(Has(key, op, t.slice(from).trim(chars=" \"'").to_owned()))
        }
        if !t.take(']') {
          return None
        }
        weight += 1000
      } else {
        break
      }
    }
    if t.i == start {
      return None
    }
    parts.push({ tag, tests, child, })
    child = false
  }
  if parts.is_empty() || child {
    None
  } else {
    Some((parts, weight))
  }
}

///|
fn Scanner::ident(t : Scanner) -> String? {
  let start = t.i
  while letter(t.peek()) ||
        digit(t.peek()) ||
        t.peek() is ('-' | '_') ||
        t.peek() >= 128 {
    t.i += 1
  }
  if start == t.i {
    None
  } else {
    Some(t.slice(start))
  }
}

///|
fn has_word(s : String, word : String) -> Bool {
  s.contains(word) && s.split(" ").any(w => w == word)
}

///|
fn Compound::matches(
  c : Compound,
  n : Node,
  parent : Node?,
  work : Work,
) -> Bool {
  (c.tag == "" || c.tag == n.tag) &&
  c.tests.all(test_ => {
    match test_ {
      Id(id) => n.attrs.get("id") is Some(v) && v == id
      Class(name) =>
        n.attrs.get("class") is Some(v) &&
        work.spend(v.length() / 16) &&
        has_word(v, name)
      First =>
        match parent {
          Some(p) => p.children.get(0) is Some(k) && physical_equal(k, n)
          None => true
        }
      Has(key, op, value) =>
        match n.attrs.get(key) {
          None => false
          Some(v) => {
            ignore(work.spend(v.length() / 16))
            match op {
              0 => true
              '=' => v == value
              '~' => has_word(v, value)
              '^' => v.has_prefix(value)
              '$' => v.has_suffix(value)
              '*' => v.contains(value)
              '|' => v == value || v.has_prefix(value + "-")
              _ => false
            }
          }
        }
    }
  })
}

///|
/// Whether the selector matches the last element of `path`, in time that is no more than the
/// length of the path times the length of the selector.
fn Rule::matches(r : Rule, path : Array[Node], work : Work) -> Bool {
  let last = r.parts.length() - 1
  let top = path.length() - 1
  if !r.parts[last].matches(path[top], path.get(top - 1), work) {
    return false
  }
  if last == 0 {
    return true
  }
  // Whether part `p` ends a match at the element just above, or at any above that.
  let here = FixedArray::make(last, false)
  let above = FixedArray::make(last, false)
  let joins = (p : Int32) => {
    p == 0 || (if r.parts[p].child { here[p - 1] } else { above[p - 1] })
  }
  for i in 0..<top {
    for p = last - 1; p >= 0; p = p - 1 {
      here[p] = joins(p) && r.parts[p].matches(path[i], path.get(i - 1), work)
      above[p] = above[p] || here[p]
    }
  }
  ignore(work.spend(top * last))
  joins(last)
}

///|
/// Write the declarations for the last element of `path` over its attributes.
fn cascade(rules : Array[Rule], path : Array[Node], work : Work) -> Unit {
  let n = path[path.length() - 1]
  // Only a sheet or a style attribute can set these.
  n.attrs.remove("mix-blend-mode")
  n.attrs.remove("isolation")
  n.attrs.remove("mask-mode")
  let own = n.attrs.get("style")
  if rules.is_empty() && own is None {
    return
  }
  let found = rules.filter(r => r.matches(path, work)).map(r => r.sets)
  if own is Some(s) {
    found.push(declarations(s))
  }
  for important in [false, true] {
    for sets in found {
      for d in sets {
        if d.important != important {
          continue
        }
        if d.key == "marker" {
          for key in ["marker-start", "marker-mid", "marker-end"] {
            n.attrs[key] = d.value
          }
        } else if is_property(d.key) {
          n.attrs[d.key] = d.value
        }
      }
    }
  }
}

///|
/// The attributes a style may set. Geometry stays with the attributes.
fn is_property(key : String) -> Bool {
  match key {
    "background-color"
    | "clip-path"
    | "clip"
    | "clip-rule"
    | "color"
    | "color-interpolation"
    | "color-interpolation-filters"
    | "display"
    | "enable-background"
    | "fill"
    | "fill-opacity"
    | "fill-rule"
    | "filter"
    | "flood-color"
    | "flood-opacity"
    | "font-family"
    | "font-size"
    | "font-style"
    | "font-weight"
    | "image-rendering"
    | "isolation"
    | "letter-spacing"
    | "marker-end"
    | "marker-mid"
    | "marker-start"
    | "mask"
    | "mask-mode"
    | "mask-type"
    | "mix-blend-mode"
    | "opacity"
    | "overflow"
    | "paint-order"
    | "shape-rendering"
    | "stop-color"
    | "stop-opacity"
    | "stroke"
    | "stroke-dasharray"
    | "stroke-dashoffset"
    | "stroke-linecap"
    | "stroke-linejoin"
    | "stroke-miterlimit"
    | "stroke-opacity"
    | "stroke-width"
    | "text-anchor"
    | "transform"
    | "transform-box"
    | "transform-origin"
    | "vector-effect"
    | "visibility" => true
    _ => false
  }
}
