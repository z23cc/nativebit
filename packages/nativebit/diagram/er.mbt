///|
fn Reader::entity_node(self : Reader, g : Graph) -> Int32 raise Refused {
  let name = if self.has("\"") { self.quoted() } else { self.record_id() }
  guard name != "" else { raise Refused }
  let i = g.mention(name)
  if self.take("[") {
    self.blanks()
    let title = if self.has("\"") { self.quoted() } else { self.record_id() }
    guard title != "" && self.take("]") else { raise Refused }
    g.nodes[i].label = title
    self.blanks()
  }
  g.styles.suffix(name, self)
  if !g.nodes[i].group {
    ignore(g.table(i))
  }
  i
}

///|
fn Reader::column_word(self : Reader) -> String raise Refused {
  guard self.peek().is_ascii_alphabetic() || self.peek().to_int() >= 128 else {
    raise Refused
  }
  let word = self.run(c => {
    c.is_ascii_alphabetic() ||
    c.is_ascii_digit() ||
    "_-[]()*?".contains_char(c) ||
    (c.to_int() >= 128 && !is_blank(c))
  })
  guard word != "" &&
    word.length() <= max_label &&
    !(word is ("PK" | "FK" | "UK")) else {
    raise Refused
  }
  self.blanks()
  word
}

///|
fn Reader::attribute(self : Reader) -> Array[String] raise Refused {
  let ty = self.column_word()
  let name = self.column_word()
  let keys = []
  if self.has("PK") || self.has("FK") || self.has("UK") {
    for ;; {
      let key = self.record_id()
      guard key is ("PK" | "FK" | "UK") && !keys.contains(key) else {
        raise Refused
      }
      keys.push(key)
      if !self.take(",") {
        break
      }
    }
  }
  let comment = if self.has("\"") { self.quoted() } else { "" }
  [ty, name, keys.join(", "), comment]
}

///|
fn Reader::cardinality(self : Reader, left : Bool) -> Tip raise Refused {
  self.blanks()
  if self.take("||") || self.take("only one") {
    Relation("1")
  } else if self.take("|o") ||
    self.take("o|") ||
    self.take("one or zero") ||
    self.take("zero or one") {
    Relation("0..1")
  } else if self.take(if left { "}|" } else { "|{" }) ||
    self.take("one or more") ||
    self.take("one or many") ||
    self.take("many(1)") ||
    self.take("1+") {
    Relation("1..*")
  } else if self.take("}o") ||
    self.take("o{") ||
    self.take("zero or more") ||
    self.take("zero or many") ||
    self.take("many(0)") ||
    self.take("0+") {
    Relation("0..*")
  } else if self.take("1") {
    Relation("1")
  } else {
    raise Refused
  }
}

///|
fn read_er(r : Reader) -> Graph raise Refused {
  let g = Graph::new()
  guard r.id() == "erDiagram" else { raise Refused }
  r.blanks()
  guard r.is_done() else { raise Refused }
  let mut rows = 0
  for ;; {
    r.skip_lines()
    guard r.at < r.text.length() else { break }
    if r.record_directive(g, er=true) {
      continue
    }
    if r.take("subgraph ") {
      guard g.open.length() < max_depth else { raise Refused }
      g.read_group(r)
      continue
    }
    if !g.open.is_empty() && r.take("end") {
      guard r.is_done() else { raise Refused }
      ignore(g.open.pop())
      continue
    }
    if r.take("direction ") {
      r.record_direction(g)
      continue
    }
    let from = r.entity_node(g)
    if r.take("{") {
      guard !g.nodes[from].group else { raise Refused }
      let t = g.table(from)
      for ;; {
        r.skip_lines()
        if r.take("}") {
          break
        }
        rows += 1
        guard rows <= 1000 else { raise Refused }
        t.fields.push(r.attribute())
      }
    } else if !r.is_done() {
      guard g.edges.length() < max_links else { raise Refused }
      let start = r.cardinality(true)
      r.blanks()
      let pen : Pen = if r.take("optionally to ") {
        Dotted
      } else if r.take("to ") {
        Solid
      } else {
        r.relation_pen()
      }
      let end = r.cardinality(false)
      r.blanks()
      let to = r.entity_node(g)
      guard r.take(":") else { raise Refused }
      r.blanks()
      let label = if r.has("\"") { r.quoted() } else { r.record_id() }
      g.edges.push({ from, to, label, pen, start, end, })
    }
    r.blanks()
    guard r.is_done() else { raise Refused }
  }
  g.check()
  g
}

///|
fn crow(mark : String, line : (Double, Double, Double, Double) -> Unit) -> Unit {
  if mark.has_suffix("*") {
    line(0.47, 0, 1, -5)
    line(0.47, 0, 1, 5)
  } else {
    line(0.8, -5, 0.8, 5)
  }
  if mark.has_prefix("0") {
    let rim = [
      (0.0, 0.0),
      (0.07, 2.2),
      (0.25, 3.0),
      (0.43, 2.2),
      (0.5, 0.0),
      (0.43, -2.2),
      (0.25, -3.0),
      (0.07, -2.2),
      (0.0, 0.0),
    ]
    for i in 1..<rim.length() {
      line(rim[i - 1].0, rim[i - 1].1, rim[i].0, rim[i].1)
    }
    line(0.5, 0, 1, 0)
  } else {
    line(0.38, -5, 0.38, 5)
    line(0, 0, 1, 0)
  }
}
