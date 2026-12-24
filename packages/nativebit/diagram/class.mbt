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
  let parts = text.split("~").to_array()
  guard parts.length() % 2 == 1 else { raise Refused }
  let out = StringBuilder()
  for i, part in parts {
    if i > 0 {
      out.write_string(if i % 2 == 1 { "<" } else { ">" })
    }
    out.write_string(part.to_owned())
  }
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
  for ;; {
    r.skip_lines()
    guard r.at < r.text.length() else { break }
    let pos = r.at
    let word = r.id()
    r.blanks()
    guard g.open.is_empty() || word is ("class" | "namespace") || r.has("}") else {
      raise Refused
    }
    match word {
      "direction" => r.record_direction(g)
      "namespace" => {
        guard g.open.length() < max_depth else { raise Refused }
        let name = r.record_id()
        let i = g.mention(":" + name)
        let n = g.nodes[i]
        guard !n.group else { raise Refused }
        n.group = true
        n.label = if r.take("[") { r.label(["]"]).0 } else { name }
        r.blanks()
        guard r.take("{") else { raise Refused }
        g.open.push(i)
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
        guard g.open.pop() is Some(_) else { raise Refused }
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
