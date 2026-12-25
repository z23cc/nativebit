///|
priv struct Table {
  fields : Array[Array[String]]
  methods : Array[Array[String]]
  mut annotation : String
}

///|
fn Graph::table(self : Graph, i : Int32) -> Table {
  if self.tables.get(i) is Some(t) {
    return t
  }
  let t : Table = { fields: [], methods: [], annotation: "", }
  self.tables[i] = t
  t
}

///|
fn Reader::quoted(self : Reader, mark~ : String = "\"") -> String raise Refused {
  guard self.take(mark) else { raise Refused }
  let text = self.run(c => !self.has(mark) && c != '\n')
  guard self.take(mark) && text.length() <= max_label else { raise Refused }
  self.blanks()
  clean(text)
}

///|
fn Reader::skip_lines(self : Reader) -> Unit {
  self.run(c => is_blank(c) || c is ('\n' | ';')) |> ignore
}

///|
fn Reader::record_id(self : Reader) -> String raise Refused {
  self.blanks()
  let id = self.run(c => {
    c.is_ascii_alphabetic() ||
    c.is_ascii_digit() ||
    c == '_' ||
    (c == '-' && !self.has("--")) ||
    (c == '.' && !self.has("..")) ||
    (c.to_int() >= 128 && !is_blank(c))
  })
  guard !id.is_empty() && id.length() <= max_label else { raise Refused }
  self.blanks()
  id
}

///|
fn Reader::relation_pen(self : Reader) -> Pen raise Refused {
  if self.take("--") {
    Solid
  } else if self.take("..") {
    Dotted
  } else {
    raise Refused
  }
}

///|
fn Reader::record_direction(self : Reader, g : Graph) -> Unit raise Refused {
  guard flow_of(self.statement()) is Some(flow) else { raise Refused }
  if g.open.last() is Some(i) {
    g.nodes[i].flow = Some(flow)
  } else {
    g.flow = flow
  }
}

///|
/// Column widths and row heights come from the measured labels of this placement.
priv struct Grid {
  first : Int32
  cols : Array[Double]
  heights : Array[Double]
  split : Int32
}

///|
fn Grid::measure(
  self : Grid,
  sizes : Array[(Double, Double)],
  head : (Double, Double),
) -> (Double, Double) {
  self.cols.fill(0.0)
  self.heights.fill(0.0)
  let mut width = 0.0
  let mut height = head.1 + 14
  for i in 0..<self.heights.length() {
    for j in 0..<self.cols.length() {
      let (w, h) = sizes[self.first + i * self.cols.length() + j]
      self.cols[j] = self.cols[j].max(if w > 0 { w + 18 } else { 0 })
      self.heights[i] = self.heights[i].max(h + 8)
    }
    height += self.heights[i]
  }
  for w in self.cols {
    width += w
  }
  (width.max(head.0 + pad_x), height)
}

///|
fn Grid::place(
  self : Grid,
  b : Box,
  sizes : Array[(Double, Double)],
  middles : Array[(Double, Double)],
  rules : Array[Curve],
) -> Unit {
  let mut y = b.y + b.h
  for h in self.heights {
    y -= h
  }
  let mut at = self.first
  for i, h in self.heights {
    if i == 0 || i == self.split || self.cols.length() > 1 {
      rules.push(straight((b.x, y), (b.x + b.w, y)))
    }
    let mut x = b.x
    for j, w in self.cols {
      if i == 0 && j > 0 && w > 0 {
        rules.push(straight((x, y), (x, b.y + b.h)))
      }
      middles.push((x + 9 + sizes[at].0 / 2, y + h / 2))
      x += w
      at += 1
    }
    y += h
  }
}

///|
fn Graph::cells(self : Graph, texts : Array[Label]) -> Array[(Int32, Grid)] {
  let grids = []
  for i, t in self.tables {
    let rows = t.fields + t.methods
    guard !rows.is_empty() else { continue }
    let cols = Array::make(rows[0].length(), 0.0)
    let heights = Array::make(rows.length(), 0.0)
    grids.push(
      (
        i,
        Grid::{
          first: texts.length(),
          cols,
          heights,
          split: t.fields.length(),
        },
      ),
    )
    for row in rows {
      for j, text in row {
        if self.styles.labels.get(i) is Some(ink) {
          self.styles.labels[texts.length()] = ink
        }
        texts.push({
          text,
          size: 12,
          muted: j > 1,
          width: label_width,
          said: "",
          within: -1,
        })
      }
    }
  }
  grids
}

///|
fn Table::describe(self : Table, name : String) -> String {
  let rows = self.fields + self.methods
  ([name] + rows.map(row => row.filter(s => s != "").join(" "))).join(", ")
}

///|
/// Local coordinates along the last part of the curve work in all four directions.
fn record_tip(
  mark : String,
  base : (Double, Double),
  end : (Double, Double),
  color : @nb.Color,
  out : Array[@engine.Stroke],
) -> Unit {
  let (dx, dy) = (end.0 - base.0, end.1 - base.1)
  let norm = (dx * dx + dy * dy).sqrt().max(0.01)
  let point = (a : Double, b : Double) => {
    (base.0 + a * dx - b * dy / norm, base.1 + a * dy + b * dx / norm)
  }
  let line = (x, y, u, v) => {
    let (a, b) = point(x, y)
    let (c, d) = point(u, v)
    out.push(@engine.Stroke::line(a, b, c, d, width=1.3, color~).round_ends())
  }
  match mark {
    "1" | "0..1" | "1..*" | "0..*" => crow(mark, line)
    "o" | "*" => {
      let (x, y) = point(0.5, 0)
      for s in [-1.0, 1.0] {
        line(0, 0, 0.5, s * 4)
        line(0.5, s * 4, 1, 0)
      }
      if mark == "*" {
        for p in [end, base] {
          out.push(
            @engine.Stroke::line(x, y, p.0, p.1, width=8, color~).tapered(0),
          )
        }
      }
    }
    "()" => {
      let (x, y) = point(0.67, 0)
      line(0, 0, 0.34, 0)
      out.push(@engine.Stroke::line(x, y, x, y, width=8, color~).round_ends())
    }
    "contains" => {
      let rim = [
        (0.15, 0.0),
        (0.25, 2.5),
        (0.5, 3.5),
        (0.75, 2.5),
        (0.85, 0.0),
        (0.75, -2.5),
        (0.5, -3.5),
        (0.25, -2.5),
        (0.15, 0.0),
      ]
      for i in 1..<rim.length() {
        line(rim[i - 1].0, rim[i - 1].1, rim[i].0, rim[i].1)
      }
      line(0.0, 0.0, 0.15, 0.0)
      line(0.25, 0.0, 0.75, 0.0)
      line(0.5, -2.6, 0.5, 2.6)
      line(0.85, 0.0, 1.0, 0.0)
    }
    _ => {
      line(0, -5, 1, 0)
      line(0, 5, 1, 0)
      if mark == "triangle" {
        line(0, -5, 0, 5)
      } else {
        line(0, 0, 1, 0)
      }
    }
  }
}

///|
fn Reader::record_directive(
  self : Reader,
  g : Graph,
  er~ : Bool = false,
) -> Bool raise Refused {
  let before = self.at
  if (self.take("accTitle") && self.skip_told(brace=false)) ||
    (self.take("accDescr") && self.skip_told(brace=true)) {
    return true
  }
  self.at = before
  for word in ["classDef", "style"] {
    if self.take(word + " ") {
      // The ER grammar joins whitespace-separated style tokens before dispatch.
      let line = if er {
        self.blanks()
        let target = self.id()
        target + " " + self.statement().replace_all(old=" ", new="")
      } else {
        self.statement()
      }
      g.styles.read(word.to_lower(), line)
      return true
    }
  }
  false
}
