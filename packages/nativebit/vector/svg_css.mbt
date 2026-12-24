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
/// What an element needs for the last part of a rule to match: an id, a class or a tag.
fn Rule::key(r : Rule) -> String {
  let last = r.parts[r.parts.length() - 1]
  let mut key = if last.tag == "" { "*" } else { last.tag }
  for test_ in last.tests {
    match test_ {
      Id(id) => return "#" + id
      Class(name) => key = "." + name
      _ => ()
    }
  }
  key
}

///|
/// The rules by their keys, each with its place among all of them.
type RuleIndex = Map[String, Array[(Int32, Rule)]]

///|
/// The rules that `n` may match, from the weakest to the strongest.
fn rules_for(index : RuleIndex, n : Node, work : Work) -> Array[Rule] {
  let found : Array[(Int32, Rule)] = []
  let take = (key : String) => {
    if index.get(key) is Some(rules) && work.spend(rules.length()) {
      found.append(rules)
    }
  }
  take("*")
  take(n.tag)
  if n.attrs.get("id") is Some(id) {
    take("#" + id)
  }
  if n.attrs.get("class") is Some(v) && work.spend(v.length() * 4) {
    words(v).each(name => take("." + name.to_owned()))
  }
  found.sort_by_key(r => r.0)
  found.map(r => r.1)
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
/// The declarations of a rule that are right. Another one does not count, so it never takes the
/// place of one that does.
fn declarations(s : String, unsupported : Array[String]) -> Array[Declaration] {
  let t = scan(without_comments(s))
  let sets : Array[Declaration] = []
  while t.peek() >= 0 {
    let start = t.i
    t.skip_to(';')
    if t.slice(start).split_once(":") is Some((key, v)) {
      let key = key.trim().to_lower().to_owned()
      let (value, important) = match v.rev_find("!") {
        Some(i) if v[i + 1:].trim().to_lower() == "important" => (v[:i], true)
        _ => (v, false)
      }
      let value = value.trim().to_owned()
      if value.contains("var(") {
        report(unsupported, "var()")
      }
      let keys = if key == "marker" {
        ["marker-start", "marker-mid", "marker-end"]
      } else {
        [key]
      }
      for key in keys {
        if computed(key, value) is Some(value) {
          sets.push({ key, value, important, })
        }
      }
      if key == "font" {
        let parts = font_parts(value)
        // One wrong part takes the whole of it.
        if parts.all(part => computed(part.0, part.1) is Some(_)) {
          for part in parts {
            sets.push({ key: part.0, value: part.1, important, })
          }
        }
      }
    }
    t.i += 1
  }
  sets
}

///|
/// The rules of all sheets.
fn style_rules(
  sheets : Array[(Node, StringBuilder)],
  unsupported : Array[String],
  work : Work,
) -> RuleIndex {
  let rules : Array[Rule] = []
  for sheet in sheets {
    let (n, text) = sheet
    let size = text.to_string().length()
    work.keep(size * 40)
    if work.spend(size * 16) && for_screen(attr(n.attrs, "media"), unsupported) {
      let t = scan(without_comments(text.to_string()))
      t.rules_into(rules, unsupported, 0)
    }
  }
  // The sort is stable, so equal weights keep the order of the sheets.
  rules.sort_by_key(r => r.weight)
  let index : RuleIndex = Map([])
  for i, r in rules {
    index.get_or_init(r.key(), () => []).push((i, r))
  }
  index
}

///|
/// Whether a list of media includes a screen. Conditions such as a width are not worked out.
fn for_screen(media : StringView, unsupported : Array[String]) -> Bool {
  if media.trim().is_empty() {
    return true
  }
  media
  .split(",")
  .any(one => {
    let one = one.trim().to_lower()
    if one.contains("(") {
      report(unsupported, "media: \{one}")
    }
    one is ("all" | "screen" | "only all" | "only screen" | "not print")
  })
}

///|
/// Read rules up to the end, or up to the `}` of the block they are in.
fn Scanner::rules_into(
  t : Scanner,
  rules : Array[Rule],
  unsupported : Array[String],
  depth : Int32,
) -> Unit {
  while ({
          t.space()
          t.peek() >= 0
        }) {
    if t.has("<!--") || t.has("-->") {
      continue
    }
    if t.take('}') {
      if depth > 0 {
        return
      }
      continue
    }
    let start = t.i
    if t.take('@') {
      let name = t.ident().unwrap_or("").to_lower()
      let start = t.i
      while t.peek() >= 0 && t.peek() != ';' && t.peek() != '{' {
        t.i += 1
      }
      let head = t.slice(start)
      if t.take('{') {
        if name == "media" && depth < 8 && for_screen(head, unsupported) {
          t.rules_into(rules, unsupported, depth + 1)
          continue
        }
        t.skip_to('}')
      }
      if !(name is ("media" | "charset" | "namespace")) {
        report(unsupported, "@\{name}")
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
    let sets = declarations(t.slice(body), unsupported)
    t.i += 1
    let list = selectors.split(",").map(s => s.trim().to_owned()).to_array()
    // One mistake takes the whole list with it.
    if list.any(is_no_selector) {
      continue
    }
    for text in list {
      match selector(text) {
        Some((parts, weight)) => rules.push({ parts, weight, sets, })
        None => report(unsupported, "selector: \{text}")
      }
    }
  }
}

///|
fn is_no_selector(s : String) -> Bool {
  let ends = (k : UInt16) => k is ('>' | '+' | '~')
  s == "" || ends(s[0]) || ends(s[s.length() - 1])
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
        guard t.attribute_test() is Some(has) else { return None }
        tests.push(has)
        weight += 1000
      } else {
        break
      }
    }
    // A part such as `:hover` or `+` is left.
    if t.i == start || !(t.peek() <= 32 || t.peek() == '>') {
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
/// What stands between `[` and `]`, and the bracket.
fn Scanner::attribute_test(t : Scanner) -> Test? {
  t.space()
  guard t.ident() is Some(key) else { return None }
  t.space()
  let op = t.peek()
  if t.take(']') {
    return Some(Has(key, 0, ""))
  }
  t.i += 1
  if op != '=' && !(op is ('~' | '^' | '$' | '*' | '|') && t.take('=')) {
    return None
  }
  t.space()
  let value = if t.peek() is ('"' | '\'') {
    t.quoted() catch {
      _ => return None
    }
  } else {
    guard t.ident() is Some(v) else { return None }
    v
  }
  t.space()
  if t.take(']') {
    Some(Has(key, op, value))
  } else {
    None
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
/// Any white space of XML divides words, also when it is written as a reference.
fn words(s : String) -> Iter[StringView] {
  String::from_iter(s.iter().map(c => if c < ' ' { ' ' } else { c })).split(" ")
}

///|
/// Splitting costs far more for each character than to search or to compare.
fn has_word(s : String, word : String, work : Work) -> Bool {
  s.contains(word) && work.spend(s.length() / 3) && words(s).any(w => w == word)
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
        has_word(v, name, work)
      First =>
        match parent {
          Some(p) => p.children.get(0) is Some(k) && physical_equal(k, n)
          None => true
        }
      Has(key, op, value) =>
        match n.authored.get(key) {
          None => false
          Some(v) => {
            ignore(work.spend(v.length() / 16))
            match op {
              0 => true
              '=' => v == value
              '~' => has_word(v, value, work)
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
  if !work.spend(r.parts.fold(init=6, (n, p) => n + p.tests.length() * 4)) {
    return false
  }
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
fn cascade(
  rules : RuleIndex,
  path : Array[Node],
  work : Work,
  unsupported : Array[String],
) -> Unit {
  let n = path[path.length() - 1]
  if !rules.is_empty() {
    n.authored = n.attrs.copy()
  }
  // Only a sheet or a style attribute can set these.
  n.attrs.remove("mix-blend-mode")
  n.attrs.remove("isolation")
  n.attrs.remove("mask-mode")
  let own = n.attrs.get("style")
  if rules.is_empty() && own is None {
    return
  }
  let found = rules_for(rules, n, work)
    .filter(r => r.matches(path, work))
    .map(r => r.sets)
  if own is Some(s) {
    ignore(work.spend(s.length() * 8))
    found.push(declarations(s, unsupported))
  }
  for important in [false, true] {
    for sets in found {
      if !work.spend(12 + 8 * sets.length()) {
        return
      }
      for d in sets {
        if d.important != important {
          continue
        }
        // Only these take their geometry from CSS.
        if !is_geometry(d.key) ||
          n.tag is ("svg" | "rect" | "circle" | "ellipse" | "image" | "use") {
          n.attrs[d.key] = d.value
        }
      }
    }
  }
}

///|
fn is_geometry(key : String) -> Bool {
  key is ("x" | "y" | "cx" | "cy" | "r" | "rx" | "ry" | "width" | "height")
}

///|
/// The value of a declaration as the rest of the renderer reads it, or nothing for one that is
/// wrong or for a property that no style may set.
fn computed(key : String, value : String) -> String? {
  let low = value.to_lower()
  let word = (words : Array[String]) => {
    if words.contains(low) {
      Some(low)
    } else {
      None
    }
  }
  let check = (ok : Bool) => if ok { Some(value) } else { None }
  let is_length = (s : String) => measure(s, 1, 1) is Some(_)
  let positive = (s : String) => measure(s, 1, 1) is Some(v) && v >= 0
  match low {
    "" => return None
    "inherit" | "unset" | "revert" if inherits(key) || low == "inherit" =>
      return if initial(key) is Some(_) { Some("inherit") } else { None }
    "initial" | "unset" | "revert" => return initial(key)
    _ => ()
  }
  match key {
    "color" | "flood-color" | "stop-color" =>
      check(ink(value) is Some(Color(_) | Current))
    "fill" | "stroke" =>
      check(
        match url(value) {
          Some((_, "")) => true
          Some((_, rest)) => url(rest) is None && ink(rest) is Some(_)
          None => ink(value) is Some(_)
        },
      )
    "fill-opacity"
    | "flood-opacity"
    | "opacity"
    | "stop-opacity"
    | "stroke-opacity" => check(opacity(value) is Some(_))
    "fill-rule" | "clip-rule" => word(["nonzero", "evenodd"])
    "stroke-width" => check(positive(value))
    "stroke-dashoffset" => check(is_length(value))
    "stroke-dasharray" =>
      if low == "none" {
        Some(low)
      } else {
        check(
          value
          .replace_all(old=",", new=" ")
          .split(" ")
          .map(s => s.trim().to_owned())
          .filter(s => s != "")
          .all(positive),
        )
      }
    "stroke-linecap" => word(["butt", "round", "square"])
    "stroke-linejoin" => word(["miter", "miter-clip", "round", "bevel", "arcs"])
    "stroke-miterlimit" => check(ratio(value) is Some(v) && v >= 1)
    "clip-path" | "filter" | "mask" =>
      if low == "none" {
        Some(low)
      } else {
        // Shapes and functions are right, but they are not supported and get reported.
        check(value.contains("("))
      }
    "marker-start" | "marker-mid" | "marker-end" =>
      if low == "none" {
        Some(low)
      } else {
        check(url(value) is Some((_, "")))
      }
    "display" =>
      check(
        low.length() > 0 &&
        low.iter().all(c => letter(c.to_int()) || c is (' ' | '-')),
      ).map(_ => low)
    "visibility" => word(["visible", "hidden", "collapse"])
    "overflow" => word(["visible", "hidden", "scroll", "auto", "clip"])
    "isolation" => word(["auto", "isolate"])
    "mix-blend-mode" =>
      check(low == "normal" || !(blend_mode(low) is Normal)).map(_ => low)
    "mask-mode" => check(value != "").map(_ => low)
    "mask-type" => word(["luminance", "alpha"])
    "color-interpolation" | "color-interpolation-filters" =>
      match low {
        "auto" => Some(low)
        "srgb" => Some("sRGB")
        "linearrgb" => Some("linearRGB")
        _ => None
      }
    "image-rendering" =>
      match low {
        "optimizespeed" => Some("optimizeSpeed")
        "optimizequality" => Some("optimizeQuality")
        _ =>
          word(["auto", "smooth", "high-quality", "crisp-edges", "pixelated"])
      }
    "shape-rendering" =>
      match low {
        "optimizespeed" => Some("optimizeSpeed")
        "crispedges" => Some("crispEdges")
        "geometricprecision" => Some("geometricPrecision")
        _ => word(["auto"])
      }
    "paint-order" =>
      check(
        low == "normal" ||
        low.split(" ").all(w => w is ("" | "fill" | "stroke" | "markers")),
      ).map(_ => low)
    "transform" =>
      check(
        try parse_matrix(value) catch {
          _ => false
        } noraise {
          _ => true
        },
      )
    "vector-effect" => check(value != "").map(_ => low)
    "transform-box" =>
      word(["content-box", "border-box", "fill-box", "stroke-box", "view-box"])
    "font-size" =>
      check(font_size_word(low) is Some(_) || positive(value)).map(_ => low)
    "text-anchor" => word(["start", "middle", "end"])
    "font-style" =>
      check(low is ("normal" | "italic") || low.has_prefix("oblique")).map(_ =>
        low)
    "font-weight" =>
      match ratio(low) {
        Some(v) => check(v >= 1 && v <= 1000)
        None => word(["normal", "bold", "bolder", "lighter"])
      }
    "letter-spacing" | "word-spacing" =>
      check(low == "normal" || is_length(low)).map(_ => low)
    "baseline-shift" =>
      check(low is ("baseline" | "sub" | "super") || is_length(low)).map(_ =>
        low)
    "direction" => word(["ltr", "rtl"])
    "alignment-baseline"
    | "dominant-baseline"
    | "font-kerning"
    | "font-stretch"
    | "font-variant"
    | "text-decoration"
    | "transform-origin"
    | "unicode-bidi"
    | "writing-mode" => Some(low)
    "text-rendering" =>
      match low {
        "optimizespeed" => Some("optimizeSpeed")
        "optimizelegibility" => Some("optimizeLegibility")
        "geometricprecision" => Some("geometricPrecision")
        _ => word(["auto"])
      }
    "background-color"
    | "clip"
    | "enable-background"
    | "font-family"
    | "font-feature-settings"
    | "font-variation-settings" => Some(value)
    "x" | "y" | "cx" | "cy" => check(is_length(value) && has_unit(value))
    "r" => check(positive(value) && has_unit(value))
    "rx" | "ry" | "width" | "height" =>
      if low == "auto" {
        Some(low)
      } else {
        check(positive(value) && has_unit(value))
      }
    _ => None
  }
}

///|
/// CSS takes a length without a unit only where SVG had it before, or when it is 0.
fn has_unit(s : String) -> Bool {
  ratio(s) is (None | Some(0)) || s.contains("%")
}

///|
fn inherits(key : String) -> Bool {
  match key {
    "alignment-baseline"
    | "baseline-shift"
    | "clip-path"
    | "display"
    | "filter"
    | "flood-color"
    | "flood-opacity"
    | "isolation"
    | "mask"
    | "mask-mode"
    | "mask-type"
    | "mix-blend-mode"
    | "opacity"
    | "overflow"
    | "stop-color"
    | "stop-opacity"
    | "text-decoration"
    | "unicode-bidi"
    | "transform"
    | "transform-box"
    | "transform-origin"
    | "vector-effect" => false
    _ => !is_geometry(key)
  }
}

///|
/// What a property is where nobody sets it, for the properties that a style can set.
fn initial(key : String) -> String? {
  match key {
    "color" | "fill" | "flood-color" | "stop-color" => Some("black")
    "fill-opacity"
    | "flood-opacity"
    | "opacity"
    | "stop-opacity"
    | "stroke-opacity"
    | "stroke-width" => Some("1")
    "fill-rule" | "clip-rule" => Some("nonzero")
    "stroke"
    | "stroke-dasharray"
    | "clip-path"
    | "filter"
    | "mask"
    | "marker-start"
    | "marker-mid"
    | "marker-end"
    | "transform"
    | "vector-effect" => Some("none")
    "stroke-dashoffset" | "x" | "y" | "cx" | "cy" | "r" => Some("0")
    "stroke-linecap" => Some("butt")
    "stroke-linejoin" => Some("miter")
    "stroke-miterlimit" => Some("4")
    "display" => Some("inline")
    "visibility" | "overflow" => Some("visible")
    "isolation"
    | "image-rendering"
    | "shape-rendering"
    | "rx"
    | "ry"
    | "width"
    | "height" => Some("auto")
    "mix-blend-mode" | "paint-order" => Some("normal")
    "mask-type" => Some("luminance")
    "color-interpolation" => Some("sRGB")
    "color-interpolation-filters" => Some("linearRGB")
    "font-size" => Some("16px")
    "font-family" => Some("serif")
    "font-style"
    | "font-weight"
    | "letter-spacing"
    | "word-spacing"
    | "font-variant"
    | "font-stretch"
    | "unicode-bidi" => Some("normal")
    "text-anchor" => Some("start")
    "text-decoration" => Some("none")
    "direction" => Some("ltr")
    "baseline-shift" => Some("baseline")
    "dominant-baseline" | "alignment-baseline" => Some("auto")
    "transform-origin" => Some("0 0")
    _ => None
  }
}
