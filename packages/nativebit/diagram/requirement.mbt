///|
fn is_req_header(r : Reader) -> Bool {
  let target = "requirementdiagram"
  let mut i = 0
  for c in target {
    let p = r.peek(ahead=i)
    let low = if p >= 'A' && p <= 'Z' {
      (p.to_int() + 32).unsafe_to_char()
    } else {
      p
    }
    guard low == c else { return false }
    i += 1
  }
  let end = r.peek(ahead=i)
  end == '\u{0}' || end == '\n' || end == ';' || is_blank(end)
}

///|
fn req_kind_title(word : String) -> (String, Bool)? {
  match word.to_lower() {
    "requirement" => Some(("«Requirement»", false))
    "functionalrequirement" => Some(("«Functional Requirement»", false))
    "interfacerequirement" => Some(("«Interface Requirement»", false))
    "performancerequirement" => Some(("«Performance Requirement»", false))
    "physicalrequirement" => Some(("«Physical Requirement»", false))
    "designconstraint" => Some(("«Design Constraint»", false))
    "element" => Some(("«Element»", true))
    _ => None
  }
}

///|
fn req_relation(word : StringView) -> String? {
  let w = word.trim().to_lower()
  match w {
    "contains"
    | "copies"
    | "derives"
    | "satisfies"
    | "verifies"
    | "refines"
    | "traces" => Some(w.to_owned())
    _ => None
  }
}

///|
fn req_risk(word : StringView) -> String raise Refused {
  match word.trim().to_lower() {
    "low" => "Low"
    "medium" => "Medium"
    "high" => "High"
    _ => raise Refused
  }
}

///|
fn req_verify(word : StringView) -> String raise Refused {
  match word.trim().to_lower() {
    "analysis" => "Analysis"
    "demonstration" => "Demonstration"
    "inspection" => "Inspection"
    "test" => "Test"
    _ => raise Refused
  }
}

///|
/// Reads a quoted or unquoted requirement/element name and optional `:::c1,c2` classes.
fn parse_req_ref(raw : StringView, styles : Styles) -> String raise Refused {
  let t = raw.trim()
  guard !t.is_empty() else { raise Refused }
  let r : Reader = { text: t.to_array(), at: 0, }
  let name = if r.has("\"") {
    r.quoted()
  } else {
    let s = r
      .run(c => !(c is ('{' | '}' | '<' | '>' | '\n')) && !r.has(":::"))
      .trim()
      .to_owned()
    clean(s)
  }
  guard name != "" && name.length() <= max_label else { raise Refused }
  r.blanks()
  if r.take(":::") {
    for cls in r.run(_ => true).split(",") {
      let c = cls.trim().to_owned()
      guard c != "" else { raise Refused }
      styles.assign(name, c)
    }
  } else {
    guard r.at >= r.text.length() else { raise Refused }
  }
  name
}

///|
fn parse_req_name_list(raw : StringView) -> Array[String] raise Refused {
  let out : Array[String] = []
  let r : Reader = { text: raw.trim().to_array(), at: 0, }
  for ;; {
    r.blanks()
    let name = if r.has("\"") {
      r.quoted()
    } else {
      clean(r.run(c => !(c is (',' | ' ' | '\t' | '\n'))))
    }
    guard name != "" && name.length() <= max_label else { raise Refused }
    out.push(name)
    r.blanks()
    if !r.take(",") {
      break
    }
  }
  guard r.at >= r.text.length() else { raise Refused }
  out
}

///|
fn req_split_ids_and_rest(
  line : String,
) -> (Array[String], String) raise Refused {
  let r : Reader = { text: line.trim().to_array(), at: 0, }
  let ids : Array[String] = []
  for ;; {
    r.blanks()
    let name = if r.has("\"") {
      r.quoted()
    } else {
      clean(r.run(c => !(c is (',' | ' ' | '\t' | '\n'))))
    }
    guard name != "" && name.length() <= max_label else { raise Refused }
    ids.push(name)
    r.blanks()
    if !r.take(",") {
      break
    }
  }
  let rest = String::from_array(r.text[r.at:]).trim().to_owned()
  guard rest != "" else { raise Refused }
  (ids, rest)
}

///|
fn req_mention(g : Graph, name : String) -> Int32 raise Refused {
  let i = g.mention(name)
  ignore(g.table(i))
  i
}

///|
fn req_skip_junk(r : Reader) -> Unit {
  for ;; {
    r.run(c => is_blank(c) || c is ('\n' | ';')) |> ignore
    if r.peek() is ('#' | '%') {
      r.run(c => c != '\n') |> ignore
    } else {
      break
    }
  }
}

///|
fn parse_req_relation(line : String, g : Graph) -> Unit raise Refused {
  // Either `src - rel -> dst` or `dst <- rel - src`, respecting quotes around endpoints.
  let chars = line.to_array()
  let mut quoted = false
  let mut arrow_pos = -1
  let mut forward = true
  for i = 0; i + 1 < chars.length(); i = i + 1 {
    if chars[i] == '"' {
      quoted = !quoted
    } else if !quoted {
      if chars[i] == '-' && chars[i + 1] == '>' {
        arrow_pos = i
        forward = true
        break
      }
      if chars[i] == '<' && chars[i + 1] == '-' {
        arrow_pos = i
        forward = false
        break
      }
    }
  }
  guard !quoted && arrow_pos > 0 else { raise Refused }
  let (src_raw, mid_raw, dst_raw) = if forward {
    let left = String::from_array(chars[:arrow_pos])
    let dash = last_outside_quotes(left, '-', left.to_array().length())
    guard dash > 0 else { raise Refused }
    let lchars = left.to_array()
    (
      String::from_array(lchars[:dash]),
      String::from_array(lchars[dash + 1:]),
      String::from_array(chars[arrow_pos + 2:]),
    )
  } else {
    let dst_s = String::from_array(chars[:arrow_pos])
    let right = String::from_array(chars[arrow_pos + 2:])
    let dash = outside_quotes(right, '-')
    guard dash > 0 else { raise Refused }
    let rchars = right.to_array()
    (
      String::from_array(rchars[dash + 1:]),
      String::from_array(rchars[:dash]),
      dst_s,
    )
  }
  guard req_relation(mid_raw) is Some(rel) else { raise Refused }
  let src_name = parse_req_ref(src_raw, g.styles)
  let dst_name = parse_req_ref(dst_raw, g.styles)
  let from = req_mention(g, src_name)
  let to = req_mention(g, dst_name)
  guard g.edges.length() < max_links else { raise Refused }
  let contains = rel == "contains"
  g.edges.push({
    from,
    to,
    label: "«\{rel}»",
    pen: if contains {
      Solid
    } else {
      Dotted
    },
    start: if contains {
      Relation("contains")
    } else {
      Plain
    },
    end: if contains {
      Plain
    } else {
      Open
    },
  })
}

///|
fn read_requirements(r : Reader) -> Graph raise Refused {
  let g = Graph::new()
  guard r.id().to_lower() == "requirementdiagram" else { raise Refused }
  r.blanks()
  guard r.is_done() else { raise Refused }
  let mut field_count = 0
  for ;; {
    req_skip_junk(r)
    guard r.at < r.text.length() else { break }
    let start = r.at
    let word = r.id()
    let low = word.to_lower()
    if low is ("acctitle" | "accdescr") {
      guard r.skip_told(brace=low == "accdescr") else { raise Refused }
      continue
    }
    if low == "title" && is_blank(r.peek()) {
      r.blanks()
      let t = bare(r.statement())
      guard t.length() <= max_label else { raise Refused }
      g.title = t
      continue
    }
    if low == "direction" && is_blank(r.peek()) {
      r.blanks()
      let dir = r.statement().to_upper()
      guard flow_of(dir) is Some(flow) else { raise Refused }
      g.flow = flow
      continue
    }
    if low is ("classdef" | "class" | "style") && is_blank(r.peek()) {
      r.blanks()
      let line = r.statement()
      let (ids, rest) = req_split_ids_and_rest(line)
      if low == "class" {
        let classes = parse_req_name_list(rest)
        for id in ids {
          for cls in classes {
            g.styles.assign(id, cls)
          }
        }
      } else {
        let dr : Reader = { text: rest.to_array(), at: 0, }
        let ink = declarations(dr)
        let table = if low == "classdef" {
          g.styles.defs
        } else {
          g.styles.direct
        }
        for id in ids {
          let key = if low == "classdef" && id == "DEFAULT" {
            "default"
          } else {
            id
          }
          table[key] = ink.over(table.get(key).unwrap_or(theme))
        }
      }
      continue
    }
    if req_kind_title(word) is Some((stereotype, is_element)) &&
      is_blank(r.peek()) {
      r.blanks()
      // Read header up to `{` outside quotes.
      let mut quoted = false
      let head = r.run(c => {
        if c == '"' {
          quoted = !quoted
        }
        c != '\n' && (quoted || c != '{')
      })
      guard !quoted else { raise Refused }
      r.run(c => is_blank(c) || c == '\n') |> ignore
      guard r.take("{") else { raise Refused }
      let name = parse_req_ref(head, g.styles)
      let idx = req_mention(g, name)
      let t = g.table(idx)
      guard t.annotation == "" else { raise Refused }
      t.annotation = stereotype
      for ;; {
        req_skip_junk(r)
        guard r.at < r.text.length() else { raise Refused }
        if r.take("}") {
          break
        }
        let mut in_q = false
        let raw_entry = r.run(c => {
          if c == '"' {
            in_q = !in_q
          }
          c != '\n' && (in_q || !(c is (';' | '}')))
        })
        guard !in_q else { raise Refused }
        let entry = raw_entry.trim()
        if !entry.is_empty() {
          guard entry.find(":") is Some(colon) else { raise Refused }
          let key = entry[:colon].trim().to_lower()
          let val = bare(entry[colon + 1:])
          guard val != "" && val.length() <= max_label else { raise Refused }
          let row = if !is_element {
            match key {
              "id" => "ID: " + val
              "text" => "Text: " + val
              "risk" => "Risk: " + req_risk(val)
              "verifymethod" => "Verification: " + req_verify(val)
              _ => raise Refused
            }
          } else {
            match key {
              "type" => "Type: " + val
              "docref" => "Doc Ref: " + val
              _ => raise Refused
            }
          }
          field_count += 1
          guard field_count <= 1000 else { raise Refused }
          t.fields.push([row])
        }
        if r.take("}") {
          break
        }
      }
      continue
    }
    r.at = start
    let stmt = r.statement()
    parse_req_relation(stmt, g)
  }
  for i, t in g.tables {
    if t.annotation != "" {
      g.nodes[i].label = t.annotation + "\n" + g.nodes[i].label
    }
  }
  g.check()
  g
}
