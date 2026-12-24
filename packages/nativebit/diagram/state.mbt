///|
/// Reads a state diagram as Mermaid does. Clicks have no effect.
fn read_states(r : Reader) -> Graph raise Refused {
  let g = Graph::new()
  guard r.id() is ("stateDiagram-v2" | "stateDiagram") else { raise Refused }
  r.blanks()
  guard r.is_done() else { raise Refused }
  // Those with a description. The first takes the place of the name.
  let described : Map[Int32, Unit] = Map([])
  let describe = (i : Int32, text) => {
    let node = g.nodes[i]
    guard text != "" else { return }
    guard node.shape is Round else { raise Refused }
    node.label = if described.contains(i) {
      "\{node.label}\n\{text}"
    } else {
      text
    }
    guard node.label.length() <= max_label else { raise Refused }
    described[i] = ()
  }
  for ;; {
    r.run(c => is_blank(c) || c == '\n') |> ignore
    guard r.at < r.text.length() else { break }
    if r.peek() == '#' {
      r.end_state()
      continue
    }
    if r.take("}") {
      guard g.open.pop() is Some(_) else { raise Refused }
      continue
    }
    let start = r.at
    let word = r.word()
    let blank = is_blank(r.peek())
    r.blanks()
    // Before a colon or an arrow, any word is the name of a state.
    match word {
      _ if r.peek() is ':' || r.has("--") =>
        if word is ("acctitle" | "accdescr") && r.skip_told(brace=false) {
          continue
        }
      "accdescr" if r.skip_told(brace=true) => continue
      "style" | "classdef" | "class" | "linkstyle" | "click" if blank => {
        let raw = r.run(c => c != '\n')
        if word != "click" {
          g.styles.read(word, raw.trim(chars=" ;").to_owned())
        }
        guard !g.styles.defs.contains("default") else { raise Refused }
        continue
      }
      "direction" if blank => {
        guard flow_of(r.id()) is Some(flow) else { raise Refused }
        if g.open.last() is Some(group) {
          g.nodes[group].flow = Some(flow)
        } else {
          g.flow = flow
        }
        r.end_state()
        continue
      }
      "note" if blank => {
        g.read_note(r)
        continue
      }
      "state" if blank => {
        let mut title = ""
        if r.take("\"") {
          title = clean(r.run(c => !(c is ('"' | '\n'))))
          guard r.take("\"") else { raise Refused }
          r.blanks()
          guard r.word() == "as" else { raise Refused }
          r.blanks()
        }
        let name = r.state_name(dashes=true)
        let i = g.state(name)
        g.styles.suffix(name, r)
        describe(i, title)
        g.read_kind(r, i, described.contains(i))
        continue
      }
      _ => ()
    }
    r.at = start
    let from = g.read_state(r, "start")
    if r.take("-->") {
      let to = g.read_state(r, "end")
      let label = r.told()
      guard g.edges.length() + g.notes.length() < max_links else {
        raise Refused
      }
      g.edges.push({ from, to, label, pen: Solid, start: Plain, end: Arrow, })
    } else {
      describe(from, r.told())
    }
    r.end_state()
  }
  g.check()
  g
}

///|
/// The name of a state. Mermaid takes more characters, which mean something else to who writes them.
/// Only a declaration takes dashes.
fn Reader::state_name(
  self : Reader,
  dashes~ : Bool = false,
) -> String raise Refused {
  let name = self.run(c => {
    !is_blank(c) &&
    !":\n{}<".contains_char(c) &&
    (dashes || c != '-') &&
    !(c == '%' && self.peek(ahead=1) == '%')
  })
  guard name != "" &&
    !name.has_prefix("#") &&
    !name.iter().any(c => ";\">[]".contains_char(c)) else {
    raise Refused
  }
  name
}

///|
/// What follows a colon to the end of the line, or "" without one.
fn Reader::told(self : Reader) -> String raise Refused {
  self.blanks()
  guard self.take(":") else { return "" }
  let start = self.at
  while self.at < self.text.length() && self.peek() != '\n' {
    if self.take("#") {
      if self.word() != "" {
        self.take(";") |> ignore
      }
    } else {
      // Mermaid ends the text here, and what follows is a state.
      guard self.peek() != ';' else { raise Refused }
      self.at += 1
    }
  }
  clean(self.since(start))
}

///|
/// Nothing but a comment follows in the line, or the end of a composite state.
fn Reader::end_state(self : Reader) -> Unit raise Refused {
  self.blanks()
  if self.peek() == '#' || self.has("%%") {
    self.run(c => c != '\n') |> ignore
  }
  guard self.at >= self.text.length() || self.peek() is ('\n' | '}') else {
    raise Refused
  }
}

///|
/// The state with this name, which is new or has been there before. It belongs to the last composite
/// state that names it.
fn Graph::state(self : Graph, name : String) -> Int32 raise Refused {
  let parent = self.open.last().unwrap_or(-1)
  let i = self.index.get_or_init(name, () => {
    let node = { label: name, shape: Round, parent, group: false, flow: None, }
    self.nodes.push(node)
    self.nodes.length() - 1
  })
  guard self.nodes.length() <= max_nodes + max_groups else { raise Refused }
  if parent >= 0 {
    // No state is in itself, and none too deep.
    let mut at = parent
    for _ in 0..<max_depth {
      guard at != i else { raise Refused }
      at = if at < 0 { at } else { self.nodes[at].parent }
    }
    guard at < 0 else { raise Refused }
    self.nodes[i].parent = parent
  }
  i
}

///|
/// A state before or after an arrow. `[*]` is the start of the composite state it is in, or its end.
fn Graph::read_state(
  self : Graph,
  r : Reader,
  mark : String,
) -> Int32 raise Refused {
  r.blanks()
  let i = if r.take("[*]") {
    // No name has a blank.
    let i = self.state("\{self.open.last().unwrap_or(-1)} \{mark}")
    self.nodes[i].shape = Mark(mark)
    self.nodes[i].label = ""
    i
  } else {
    let name = r.state_name()
    let i = self.state(name)
    self.styles.suffix(name, r)
    i
  }
  r.blanks()

  i
}

///|
/// What follows the name in a declaration: that it is a choice, a fork or a join, or what is in it.
fn Graph::read_kind(
  self : Graph,
  r : Reader,
  i : Int32,
  described : Bool,
) -> Unit raise Refused {
  let node = self.nodes[i]
  r.blanks()
  if r.take("<<") || r.take("[[") {
    let word = r.word()
    guard word is ("choice" | "fork" | "join") &&
      (r.take(">>") || r.take("]]")) &&
      !described &&
      !node.group else {
      raise Refused
    }
    node.shape = Mark(word)
    node.label = ""
    r.end_state()
    return
  }
  let alone = r.is_done()
  r.run(c => is_blank(c) || c == '\n') |> ignore
  if r.take("{") {
    guard node.shape is Round && self.open.length() < max_depth else {
      raise Refused
    }
    if !node.group {
      node.group = true
      node.flow = Some(Down)
    }
    self.open.push(i)
  } else {
    guard alone else { raise Refused }
  }
}

///|
/// Reads a note: its text follows a colon, or stands in the lines before `end note`.
fn Graph::read_note(self : Graph, r : Reader) -> Unit raise Refused {
  let side = r.word()
  r.blanks()
  guard side is ("left" | "right") && r.word() == "of" else { raise Refused }
  r.blanks()
  let i = self.state(r.state_name())
  let mut text = r.told()
  guard r.is_done() else { raise Refused }
  if text == "" {
    let start = r.at
    let mut end = start
    while r.run(c => c != '\n').to_lower() != "end note" {
      guard r.take("\n") else { raise Refused }
      end = r.at
    }
    text = clean(String::from_array(r.text[start:end]))
  }
  guard text != "" &&
    text.length() <= max_label &&
    self.edges.length() + self.notes.length() < max_links else {
    raise Refused
  }
  self.notes.push((i, side == "left", text))
}
