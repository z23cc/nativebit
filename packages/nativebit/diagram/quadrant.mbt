///|
priv struct QPoint {
  name : String
  x : Double
  y : Double
}

///|
priv struct Quadrant {
  mut title : String
  x_words : Array[String]
  y_words : Array[String]
  quarters : Array[String]
  points : Array[QPoint]
}

///|
fn read_quadrant(r : Reader) -> Quadrant raise Refused {
  guard r.take("quadrantChart") else { raise Refused }
  guard r.is_done() else { raise Refused }
  let q : Quadrant = {
    title: "",
    x_words: ["", ""],
    y_words: ["", ""],
    quarters: ["", "", "", ""],
    points: [],
  }
  for ;; {
    r.run(c => is_blank(c) || c is ('\n' | ';')) |> ignore
    guard r.at < r.text.length() else { break }
    let ahead = r.at
    let word = r.word()
    if word == "title" {
      r.blanks()
      q.title = bare(r.statement())
      guard q.title.length() <= max_label else { raise Refused }
      continue
    }
    if (word == "x" || word == "y") && r.take("-axis") {
      r.blanks()
      let text = r.statement()
      let parts : Array[String] = []
      for part in text.split("-->") {
        parts.push(bare(part.trim()))
      }
      guard parts.length() is (1 | 2) && parts.all(s => s.length() <= max_label) else {
        raise Refused
      }
      let words = if word == "x" { q.x_words } else { q.y_words }
      words[0] = parts[0]
      words[1] = if parts.length() == 2 { parts[1] } else { "" }
      continue
    }
    if word == "quadrant" && r.take("-") {
      let n = r.number()
      guard n >= 1 && n <= 4 && n == n.to_int().to_double() else {
        raise Refused
      }
      r.blanks()
      q.quarters[n.to_int() - 1] = bare(r.statement())
      guard q.quarters[n.to_int() - 1].length() <= max_label else {
        raise Refused
      }
      continue
    }
    if word is ("acctitle" | "accdescr") {
      guard r.skip_told(brace=word == "accdescr") else { raise Refused }
      continue
    }
    if word == "classdef" {
      // What a class of points looks like: read over, as elsewhere.
      r.statement() |> ignore
      continue
    }
    // A point: its name, a colon, and its place in brackets.
    r.at = ahead
    guard q.points.length() < max_nodes else { raise Refused }
    let line = r.statement()
    // The colon that goes with the place in brackets (a class may stand before it).
    guard line.find("[") is Some(open) else { raise Refused }
    let colon = line[:open].rev_find(":")
    guard colon is Some(at) else { raise Refused }
    let name = bare(line[:at].split(":::").to_array()[0].trim())
    let rest = line[at + 1:].trim()
    guard rest.has_prefix("[") && rest.find("]") is Some(close) else {
      raise Refused
    }
    let inside = bracket_list(rest[:close + 1])
    guard inside.length() == 2 && !name.is_empty() && name.length() <= max_label else {
      raise Refused
    }
    let x = parse_number(inside[0])
    let y = parse_number(inside[1])
    guard x >= 0 && x <= 1 && y >= 0 && y <= 1 else { raise Refused }
    q.points.push({ name, x, y, })
  }
  q
}

///|
fn Quadrant::diagram(self : Quadrant, say : (Said) -> String) -> Diagram {
  let texts : Array[Label] = []
  if self.title != "" {
    texts.push(chart_title(self.title))
  }
  let base = texts.length()
  [self.x_words, self.y_words].each(words => {
    words.each(w => texts.push(chart_label(w, size=11.0, muted=true, width=160)))
  })
  self.quarters.each(w => {
    texts.push(chart_label(w, size=12.0, muted=true, width=130))
  })
  self.points.each(point => {
    texts.push(
      chart_label(
        point.name,
        size=11.0,
        width=120,
        said=say(Point(point.name, show_number(point.x), show_number(point.y))),
      ),
    )
  })
  let paints = bg_paints(self.points.length(), 5, (i, p) => series_color(p, i))
  let q = self
  let place : (Array[(Double, Double)]) -> Placed raise Refused = sizes => {
    let title_h = if base > 0 { sizes[0].1 + 8 } else { 0.0 }
    let side = 280.0
    let left = 44.0
    let top = title_h + 20
    let middles = []
    if base > 0 {
      middles.push(((left + side) / 2 + 20, sizes[0].1 / 2 + 2))
    }
    // x words below the plot, y words beside it, the quarters in their corners.
    middles.push((left + sizes[base].0 / 2, top + side + 16))
    middles.push((left + side - sizes[base + 1].0 / 2, top + side + 16))
    middles.push((sizes[base + 2].0 / 2 + 2, top + side - 6))
    middles.push((sizes[base + 3].0 / 2 + 2, top + 12))
    let corners = [
      (left + side * 0.75, top + side * 0.25),
      (left + side * 0.25, top + side * 0.25),
      (left + side * 0.25, top + side * 0.75),
      (left + side * 0.75, top + side * 0.75),
    ]
    corners.each(c => middles.push(c))
    let boxes = q.points.map(point => {
      box(left + point.x * side - 5, top + (1 - point.y) * side - 5, 10, 10)
    })
    q.points
    .mapi((i, point) => {
      (
        left + point.x * side + 10 + sizes[base + 8 + i].0 / 2,
        top + (1 - point.y) * side,
      )
    })
    .each(m => middles.push(m))
    let strokes = (p : @widgets.Palette) => {
      [
        seg(left, top, left + side, top, 1, p.text_muted),
        seg(left, top + side, left + side, top + side, 1, p.text_muted),
        seg(left, top, left, top + side, 1, p.text_muted),
        seg(left + side, top, left + side, top + side, 1, p.text_muted),
        seg(left + side / 2, top, left + side / 2, top + side, 0.7, p.border),
        seg(left, top + side / 2, left + side, top + side / 2, 0.7, p.border),
      ]
    }
    Placed::{
      width: left + side + 130,
      height: top + side + 30,
      boxes,
      middles,
      strokes,
    }
  }
  let said = say(Quadrant(points=self.points.length()))
  { said, texts, groups: [], paints, place, }
}
