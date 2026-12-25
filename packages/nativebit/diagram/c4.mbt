///|
fn c4_header_of(r : Reader) -> String? {
  for
    kind in [
      "C4Context", "C4Container", "C4Component", "C4Dynamic", "C4Deployment",
    ] {
    if r.has(kind) {
      let c = r.peek(ahead=kind.length())
      if c == '\u{0}' || c == '\n' || c == ';' || is_blank(c) {
        return Some(kind)
      }
    }
  }
  None
}

///|
priv struct C4Rel {
  from : String
  to : String
  label : String
  techn : String
  both : Bool
  way : Int32
}

///|
priv struct C4RelStyle {
  from : String
  to : String
  text_color : String
  line_color : String
}

///|
fn Reader::c4_args(
  self : Reader,
) -> (Array[String], Map[String, String]) raise Refused {
  self.blanks()
  guard self.take("(") else { raise Refused }
  let pos : Array[String] = []
  let named : Map[String, String] = Map([])
  for ;; {
    self.run(c => is_blank(c) || c == '\n') |> ignore
    if self.take(")") {
      break
    }
    if self.take(",") {
      pos.push("")
      continue
    }
    if self.take("$") {
      let key = self
        .run(c => !(c is ('=' | ',' | ')' | '\n')) && !is_blank(c))
        .trim()
        .to_owned()
      self.blanks()
      guard key != "" && self.take("=") else { raise Refused }
      self.blanks()
      let val = if self.take("\"") {
        let raw = self.run(c => c != '"')
        guard self.take("\"") else { raise Refused }
        clean(raw)
      } else {
        clean(self.run(c => !(c is (',' | ')' | '\n'))).trim())
      }
      guard val.length() <= max_label else { raise Refused }
      named[key] = val
    } else {
      let val = if self.take("\"") {
        let raw = self.run(c => c != '"')
        guard self.take("\"") else { raise Refused }
        clean(raw)
      } else {
        let raw = self.run(c => !(c is (',' | ')' | '"' | '\n')))
        clean(raw.trim())
      }
      guard val.length() <= max_label else { raise Refused }
      pos.push(val)
    }
    self.run(c => is_blank(c) || c == '\n') |> ignore
    if self.take(",") {
      continue
    }
    guard self.take(")") else { raise Refused }
    break
  }
  (pos, named)
}

///|
fn c4_boundary_default(name : String) -> String? {
  match name {
    "Enterprise_Boundary" => Some("Enterprise")
    "System_Boundary" => Some("System")
    "Container_Boundary" => Some("Container")
    "Boundary" => Some("Boundary")
    "Deployment_Node" | "Node" | "Node_L" | "Node_R" => Some("Node")
    _ => None
  }
}

///|
/// Returns `(base, store, external)` where `base` is `"person" | "system" | "container" | "component"`,
/// and `store` is `"" | "db" | "queue"`.
fn c4_element_kind(name : String) -> (String, String, Bool)? {
  let (stem, ext1) = if name.has_suffix("_Ext") {
    (name[:name.length() - 4].to_owned(), true)
  } else {
    (name, false)
  }
  let bases = ["Person", "System", "Container", "Component"]
  for b in bases {
    if stem.has_prefix(b) {
      let mut rest = stem[b.length():].to_owned()
      let mut ext = ext1
      if rest.has_prefix("_Ext") {
        ext = true
        rest = rest[4:].to_owned()
      }
      let low = b.to_lower()
      let store = match rest {
        "" => ""
        "Db" | "_Db" if low != "person" => "db"
        "Queue" | "_Queue" if low != "person" => "queue"
        _ => return None
      }
      return Some((low, store, ext))
    }
  }
  None
}

///|
/// `(both, way, indexed)` where `way`: `0` = normal, `1` = up (`to` above `from`), `2` = back.
fn c4_relation_kind(name : String) -> (Bool, Int32, Bool)? {
  let (both, rest) = if name.has_prefix("BiRel") {
    (true, name[5:].to_owned())
  } else if name.has_prefix("Rel") {
    (false, name[3:].to_owned())
  } else {
    return None
  }
  match rest {
    "Index" | "_Index" => Some((both, 0, true))
    "_Back" | "_B" => Some((both, 2, false))
    "_U" | "_Up" => Some((both, 1, false))
    "" | "_D" | "_Down" | "_L" | "_Left" | "_R" | "_Right" | "_Neighbor" =>
      Some((both, 0, false))
    _ => None
  }
}

///|
fn c4_shape_of(store : String, explicit : String?) -> Shape {
  if explicit is Some(kw) {
    match kw.to_lower() {
      "cylinder" | "database" | "db" => return Cylinder
      "queue" | "pipe" => return Outline("das")
      "component" => return Subroutine
      _ => ()
    }
  }
  match store {
    "db" => Cylinder
    "queue" => Outline("das")
    _ => Round
  }
}

///|
fn c4_parse_link(url : String, title : String) -> @markdown.Link? {
  let u = url.trim().to_owned()
  guard u != "" &&
    u.length() <= max_label &&
    !u.iter().any(c => c.to_int() <= 32 || c == '\\' || is_blank(c)) else {
    return None
  }
  let low = u.to_lower()
  guard ["https://", "http://", "mailto:"].any(p => {
    low.has_prefix(p) && low.length() > p.length()
  }) else {
    return None
  }
  Some(@markdown.Link::new(u, title~))
}

///|
fn c4_apply_ink(
  table : Map[String, Ink],
  key : String,
  fill_s : String,
  font_s : String,
  border_s : String,
) -> Unit {
  let mut ink = table.get(key).unwrap_or(theme)
  if fill_s != "" && @nb.parse_color(fill_s) is Some(c) && c.a() == 255 {
    ink = { ..ink, fill: Some(c), }
  }
  if font_s != "" && @nb.parse_color(font_s) is Some(c) && c.a() == 255 {
    ink = { ..ink, color: Some(c), }
  }
  if border_s != "" && @nb.parse_color(border_s) is Some(c) && c.a() == 255 {
    ink = { ..ink, stroke: Some(c), }
  }
  table[key] = ink
}

///|
fn c4_one_line(s : String) -> String {
  s.split("\n").map(p => p.trim().to_owned()).filter(p => p != "").join(" ")
}

///|
fn c4_set_spoken(
  g : Graph,
  idx : Int32,
  label : String,
  extra : String,
  descr : String,
) -> Unit {
  let short = c4_one_line(label)
  let head = if extra != "" {
    "\{short} [\{c4_one_line(extra)}]"
  } else {
    short
  }
  let full = if descr != "" { "\{head}, \{c4_one_line(descr)}" } else { head }
  while g.c4_names.length() <= idx {
    g.c4_names.push(("", ""))
  }
  g.c4_names[idx] = (short, full)
}

///|
fn read_c4(r : Reader) -> Graph raise Refused {
  guard c4_header_of(r) is Some(header) else { raise Refused }
  r.at += header.length()
  r.blanks()
  guard r.is_done() else { raise Refused }
  let dynamic = header == "C4Dynamic"
  let g = Graph::new()
  let rels : Array[C4Rel] = []
  let rel_styles : Array[C4RelStyle] = []
  for ;; {
    r.run(c => is_blank(c) || c is ('\n' | ';')) |> ignore
    guard r.at < r.text.length() else { break }
    if r.take("}") {
      guard g.open.pop() is Some(_) else { raise Refused }
      continue
    }
    let start = r.at
    let word = r.run(c => {
      c.is_ascii_alphabetic() || c.is_ascii_digit() || c == '_'
    })
    guard word != "" else { raise Refused }
    let low = word.to_lower()
    if low is ("acctitle" | "accdescr") {
      guard r.skip_told(brace=low == "accdescr") else { raise Refused }
      continue
    }
    if (word == "title" || word == "accDescription") && is_blank(r.peek()) {
      r.blanks()
      let text = bare(r.statement())
      guard text.length() <= max_label else { raise Refused }
      if word == "title" {
        g.title = text
      }
      continue
    }
    if word == "direction" && is_blank(r.peek()) {
      r.blanks()
      guard flow_of(r.statement()) is Some(flow) else { raise Refused }
      if g.open.last() is Some(grp) {
        g.nodes[grp].flow = Some(flow)
      } else {
        g.flow = flow
      }
      continue
    }
    if c4_boundary_default(word) is Some(def_type) {
      let (pos, named) = r.c4_args()
      let bound_id = pos.get(0).unwrap_or("").trim().to_owned()
      let label = named.get("label").unwrap_or(pos.get(1).unwrap_or(bound_id))
      guard bound_id != "" && label != "" else { raise Refused }
      let ty = named
        .get("type")
        .unwrap_or(
          match pos.get(2) {
            Some(s) if s != "" => s
            _ => def_type
          },
        )
      let descr = named.get("descr").unwrap_or(pos.get(3).unwrap_or(""))
      let mut title = if ty != "" { "\{label} [\{ty}]" } else { label }
      if descr != "" {
        title = title + "\n" + descr
      }
      guard title.length() <= max_label else { raise Refused }
      r.run(c => is_blank(c) || c == '\n') |> ignore
      guard r.take("{") else { raise Refused }
      guard g.open.length() < max_depth &&
        g.nodes.iter().filter(n => n.group).count() < max_groups &&
        !g.index.contains(bound_id) else {
        raise Refused
      }
      let idx = g.mention(bound_id)
      g.nodes[idx].group = true
      g.nodes[idx].label = title
      c4_set_spoken(g, idx, label, ty, descr)
      if named.get("link") is Some(url) &&
        c4_parse_link(url, label) is Some(lnk) {
        g.styles.urls[bound_id] = lnk
      }
      g.open.push(idx)
      continue
    }
    if c4_element_kind(word) is Some((base, store, external)) {
      let (pos, named) = r.c4_args()
      let elem_id = pos.get(0).unwrap_or("").trim().to_owned()
      let label = named.get("label").unwrap_or(pos.get(1).unwrap_or(""))
      guard elem_id != "" && label != "" else { raise Refused }
      let has_tech_slot = base is ("container" | "component")
      let pos_tech = if has_tech_slot { pos.get(2).unwrap_or("") } else { "" }
      let pos_descr = if has_tech_slot {
        pos.get(3).unwrap_or("")
      } else {
        pos.get(2).unwrap_or("")
      }
      let techn = named.get("techn").unwrap_or(pos_tech)
      let descr = named.get("descr").unwrap_or(pos_descr)
      let link_pos = if has_tech_slot {
        pos.get(6).unwrap_or("")
      } else {
        pos.get(5).unwrap_or("")
      }
      let link_url = named.get("link").unwrap_or(link_pos)
      let stereo = "«" +
        (if external { "external_" } else { "" }) +
        base +
        (if store != "" { "_" + store } else { "" }) +
        "»"
      let lines = [stereo, label]
      if techn != "" {
        lines.push("[\{techn}]")
      }
      if descr != "" {
        lines.push(descr)
      }
      let card_text = lines.join("\n")
      guard card_text.length() <= max_label else { raise Refused }
      let idx = g.mention(elem_id)
      guard !g.nodes[idx].group else { raise Refused }
      g.nodes[idx].label = card_text
      c4_set_spoken(g, idx, label, techn, descr)
      let explicit_shape = match named.get("shape") {
        Some(s) => Some(s)
        None => named.get("sprite")
      }
      g.nodes[idx].shape = c4_shape_of(store, explicit_shape)
      if external && !g.styles.direct.contains(elem_id) {
        g.styles.direct[elem_id] = { ..theme, dash: Some((4.0, 3.0)), }
      }
      if link_url != "" && c4_parse_link(link_url, label) is Some(lnk) {
        g.styles.urls[elem_id] = lnk
      }
      continue
    }
    if c4_relation_kind(word) is Some((both, way, indexed)) {
      let (pos, named) = r.c4_args()
      let off = if indexed { 1 } else { 0 }
      let from = named
        .get("from")
        .unwrap_or(pos.get(off).unwrap_or(""))
        .trim()
        .to_owned()
      let to = named
        .get("to")
        .unwrap_or(pos.get(off + 1).unwrap_or(""))
        .trim()
        .to_owned()
      let label = named.get("label").unwrap_or(pos.get(off + 2).unwrap_or(""))
      let techn = named.get("techn").unwrap_or(pos.get(off + 3).unwrap_or(""))
      guard from != "" && to != "" && rels.length() < max_links else {
        raise Refused
      }
      rels.push({ from, to, label, techn, both, way, })
      continue
    }
    if word == "UpdateElementStyle" {
      let (pos, named) = r.c4_args()
      let target = named
        .get("elementName")
        .unwrap_or(pos.get(0).unwrap_or(""))
        .trim()
        .to_owned()
      if target != "" {
        let bg = named.get("bgColor").unwrap_or(pos.get(1).unwrap_or(""))
        let fg = named.get("fontColor").unwrap_or(pos.get(2).unwrap_or(""))
        let bd = named.get("borderColor").unwrap_or(pos.get(3).unwrap_or(""))
        c4_apply_ink(g.styles.direct, target, bg, fg, bd)
      }
      continue
    }
    if word == "UpdateRelStyle" {
      let (pos, named) = r.c4_args()
      let from = named
        .get("from")
        .unwrap_or(pos.get(0).unwrap_or(""))
        .trim()
        .to_owned()
      let to = named
        .get("to")
        .unwrap_or(pos.get(1).unwrap_or(""))
        .trim()
        .to_owned()
      let tc = named.get("textColor").unwrap_or(pos.get(2).unwrap_or(""))
      let lc = named.get("lineColor").unwrap_or(pos.get(3).unwrap_or(""))
      if from != "" && to != "" {
        rel_styles.push({ from, to, text_color: tc, line_color: lc, })
      }
      continue
    }
    if word == "UpdateLayoutConfig" {
      r.c4_args() |> ignore
      continue
    }
    r.at = start
    raise Refused
  }
  guard g.open.is_empty() else { raise Refused }
  let elem_count = g.nodes.iter().filter(n => !n.group).count()
  guard elem_count > 0 else { raise Refused }
  let mut step = 0
  let edge_lookup : Map[(String, String), Array[Int32]] = Map([])
  for rel in rels {
    guard g.index.get(rel.from) is Some(a) && g.index.get(rel.to) is Some(b) else {
      continue
    }
    guard !g.is_within(a, b) && !g.is_within(b, a) else { raise Refused }
    step += 1
    let mut text = if dynamic { "\{step}: \{rel.label}" } else { rel.label }
    if rel.techn != "" {
      text = if text != "" {
        "\{text}\n[\{rel.techn}]"
      } else {
        "[\{rel.techn}]"
      }
    }
    guard text.length() <= max_label && g.edges.length() < max_links else {
      raise Refused
    }
    let other : Tip = if rel.both { Arrow } else { Plain }
    let (from, to, start_tip, end_tip) = match rel.way {
      1 => (b, a, Arrow, other)
      2 => (a, b, Arrow, other)
      _ => (a, b, other, Arrow)
    }
    let ei = g.edges.length()
    g.edges.push({
      from,
      to,
      label: text,
      pen: Solid,
      start: start_tip,
      end: end_tip,
    })
    edge_lookup.get_or_init((rel.from, rel.to), () => []).push(ei)
  }
  for rs in rel_styles {
    if edge_lookup.get((rs.from, rs.to)) is Some(indices) {
      for ei in indices {
        c4_apply_ink(
          g.styles.links,
          ei.to_string(),
          "",
          rs.text_color,
          rs.line_color,
        )
      }
    }
  }
  g.check()
  g
}
