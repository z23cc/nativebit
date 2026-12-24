///|
fn Reader::class_node(self : Reader, g : Graph) -> Int32 raise Refused {
  self.blanks()
  let name = if self.peek() == '\u{60}' {
    self.quoted(mark="\u{60}")
  } else {
    self.record_id()
  }
  guard name != "" else { raise Refused }
  let i = g.mention(name)
  if self.peek() == '~' {
    let param = self.quoted(mark="~")
    guard param != "" && !param.contains(",") else { raise Refused }
    g.nodes[i].label = "\{name}<\{param}>"
  } else if self.take("[") {
    g.nodes[i].label = self.label(["]"]).0
    self.blanks()
  }
  g.styles.suffix(name, self)
  ignore(g.table(i))
  i
}

///|
fn Reader::annotation(self : Reader) -> String raise Refused {
  guard self.take("<<") else { raise Refused }
  let text = self.record_id()
  guard self.take(">>") else { raise Refused }
  self.blanks()
  "«\{text}»"
}

///|
fn Table::add_member(self : Table, text : String) -> Unit raise Refused {
  guard text != "" &&
    text.length() <= max_label &&
    !text.contains("{") &&
    !text.contains("}") else {
    raise Refused
  }
  let out = StringBuilder()
  let mut depth = 0
  let parts = text.split("~").to_array()
  for i, part in parts {
    if i > 0 {
      if i == 1 && parts[0].is_empty() {
        out.write_char('~')
      } else if part.is_empty() ||
        " ,)]".contains_char(part.iter().next().unwrap()) {
        depth -= 1
        guard depth >= 0 else { raise Refused }
        out.write_char('>')
      } else {
        depth += 1
        guard depth <= max_depth else { raise Refused }
        out.write_char('<')
      }
    }
    out.write_string(part.to_owned())
  }
  guard depth == 0 else { raise Refused }
  let rows = if text.contains("(") { self.methods } else { self.fields }
  rows.push([out.to_string()])
}

///|
fn Reader::class_tip(self : Reader, left : Bool) -> Tip {
  if self.take(if left { "<|" } else { "|>" }) {
    Relation("triangle")
  } else if self.take(if left { "<" } else { ">" }) {
    Relation("arrow")
  } else if self.take("*") {
    Relation("*")
  } else if self.take("o") {
    Relation("o")
  } else if self.take("()") {
    Relation("()")
  } else {
    Plain
  }
}

///|
fn Reader::class_link(
  self : Reader,
  g : Graph,
  from : Int32,
) -> Unit raise Refused {
  let a = if self.has("\"") { self.quoted() } else { "" }
  let start = self.class_tip(true)
  let pen = self.relation_pen()
  let end = self.class_tip(false)
  self.blanks()
  let b = if self.has("\"") { self.quoted() } else { "" }
  let to = self.class_node(g)
  // A lollipop names a fresh interface on each relation.
  for pair in [(from, start), (to, end)] {
    let (i, tip) = pair
    if tip is Relation("()") {
      let name = g.nodes[i].label
      guard g.index.get(name) == Some(i) else { raise Refused }
      g.index.remove(name)
      g.index[":interface:\{i}"] = i
    }
  }
  let text = if self.take(":") { clean(self.statement()) } else { "" }
  let label = if a == "" && b == "" {
    text
  } else {
    "\{a} → \{b}\n\{text}".trim().to_owned()
  }
  guard g.edges.length() + g.notes.length() < max_links else { raise Refused }
  g.edges.push({ from, to, label, pen, start, end, })
}

///|
fn read_classes(r : Reader) -> Graph raise Refused {
  let g = Graph::new()
  guard r.id() == "classDiagram" else { raise Refused }
  r.blanks()
  guard r.is_done() else { raise Refused }
  let mut count = 0
  let outer : Array[Int32] = []
  let paths = [":"]
  for ;; {
    r.skip_lines()
    guard r.at < r.text.length() else { break }
    if g.open.is_empty() && r.record_directive(g) {
      continue
    }
    let pos = r.at
    let word = r.id()
    r.blanks()
    guard g.open.is_empty() || word is ("class" | "namespace") || r.has("}") else {
      raise Refused
    }
    match word {
      "direction" => r.record_direction(g)
      "namespace" => {
        outer.push(g.open.length())
        for part in r.record_id().split(".") {
          guard !part.is_empty() && g.open.length() < max_depth else {
            raise Refused
          }
          let path = paths.last().unwrap() + "." + part.to_owned()
          paths.push(path)
          let i = g.mention(path)
          let n = g.nodes[i]
          if !n.group {
            n.group = true
            n.label = part.to_owned()
          }
          g.open.push(i)
        }
        if r.take("[") {
          g.nodes[g.open.last().unwrap()].label = r.label(["]"]).0
        }
        r.blanks()
        guard r.take("{") else { raise Refused }
        continue
      }
      "class" => {
        let i = r.class_node(g)
        let t = g.table(i)
        if r.has("<<") {
          guard t.annotation == "" else { raise Refused }
          t.annotation = r.annotation()
        }
        if r.take("{") {
          for ;; {
            r.skip_lines()
            if r.take("}") {
              break
            }
            if r.has("<<") {
              guard t.annotation == "" else { raise Refused }
              t.annotation = r.annotation()
            } else {
              t.add_member(
                r.run(c => !(c is ('\n' | ';' | '}'))).trim().to_owned(),
              )
            }
            count += 1
            guard count <= 1000 else { raise Refused }
          }
        }
      }
      "note" =>
        if r.take("for ") {
          let i = r.class_node(g)
          guard g.notes.length() + g.edges.length() < max_links else {
            raise Refused
          }
          g.notes.push((i, false, r.quoted()))
        } else {
          let i = g.mention(":note:\{pos}")
          g.nodes[i].label = r.quoted()
        }
      "" if r.take("}") => {
        guard outer.pop() is Some(before) else { raise Refused }
        while g.open.length() > before {
          ignore(g.open.pop())
          ignore(paths.pop())
        }
      }
      "" if r.has("<<") => {
        let text = r.annotation()
        let name = r.record_id()
        guard g.index.get(name) is Some(i) else { raise Refused }
        let t = g.table(i)
        guard t.annotation == "" else { raise Refused }
        t.annotation = text
      }
      _ => {
        r.at = pos
        let from = r.class_node(g)
        if r.take(":") {
          count += 1
          guard count <= 1000 else { raise Refused }
          g.table(from).add_member(r.statement())
        } else if !r.is_done() {
          r.class_link(g, from)
        }
      }
    }
    r.blanks()
    guard r.is_done() else { raise Refused }
  }
  for i, t in g.tables {
    if t.annotation != "" {
      g.nodes[i].label = t.annotation + "\n" + g.nodes[i].label
    }
  }
  g.check()
  g
}
