///|
/// The room between two rows.
let row_gap : Double = 14

///|
/// Half of the width of the bar on a lifeline where its participant is active. Another one on top of
/// it stands a little to the right.
let bar : Double = 5

///|
let bar_step : Double = 4

///|
/// How high a bar is at least. It is less than `row_gap`, so a bar that begins between two rows does
/// not reach the one above.
let bar_height : Double = 10

///|
/// Into how many pieces the texts may cut the lifelines and the bars. 50 lifelines alone stay below it.
let max_pieces : Int32 = 30000

///|
/// Room around lifelines: how far it reaches past the first of them and the last, and how wide it is
/// at least.
priv struct Span {
  mut first : Int32
  mut last : Int32
  mut left : Double
  mut right : Double
  mut width : Double
}

///|
/// Makes this the room of a box around others, with 12 between them.
fn Span::around(self : Span, others : ArrayView[Span]) -> Unit {
  if !others.is_empty() {
    self.first = others.fold(init=self.last, (i, s) => i.min(s.first))
    self.last = others.fold(init=0, (i, s) => i.max(s.last))
  }
  for s in others {
    if s.first == self.first {
      self.left = self.left.max(s.left + 12)
    }
    if s.last == self.last {
      self.right = self.right.max(s.right + 12)
    }
  }
  if self.first == self.last {
    self.right = self.right.max(self.width - self.left)
  }
}

///|
/// Where something is, before the lifelines have their places.
priv struct Place {
  span : Span
  y : Double
  mut h : Double
  /// It takes only a part of the span: how far that is from the left side, and how wide.
  part : (Double, Double)?
}

///|
/// The rows of a sequence diagram, one below the other. All that it shows is added here, and nowhere
/// else.
priv struct Rows {
  people : Array[Person]
  say : (Said) -> String
  size : (Int32, Label) -> (Double, Double)
  /// Which of the texts are notes over several participants.
  wide : Array[Int32]
  /// What needs room. The heads come first, and then the boxes around them.
  spans : Array[Span]
  texts : Array[Label]
  sizes : Array[(Double, Double)]
  /// A text is in the middle of its place.
  places : Array[Place]
  groups : Array[Group]
  /// Whether the lifelines stop at it comes with each box.
  boxes : Array[(Place, Bool)]
  paints : Array[(@widgets.Palette, Box) -> @engine.PaintStyle]
  drawn : Array[(Place, (Box, @widgets.Palette, Array[@engine.Stroke]) -> Unit)]
  /// Where the bars that go on begin, for each lifeline.
  on : Array[Array[Double]]
  /// Each bar: its lifeline, how many are below it, its top and its bottom. The lifeline itself is
  /// below the first.
  bars : Array[(Int32, Int32, Double, Double)]
  mut messages : Int32
  /// How many pieces of lines there are if each text cuts all of them. A bar has two lines.
  mut pieces : Int32
  /// Where the next row begins, and where a bar ends that ends before it: at the message above, or
  /// below what else is above.
  mut y : Double
  mut end : Double
}

///|
/// Adds a text. The answer is its size. Its place comes next.
fn Rows::text(
  self : Rows,
  text : String,
  said~ : String = "",
  within~ : Int32 = -1,
  size~ : Float = 12,
  width~ : Double = label_width,
) -> (Double, Double) {
  let label = { text, size, muted: false, width, said, within, }
  let size = if text == "" {
    (0.0, 0.0)
  } else {
    (self.size)(self.texts.length(), label)
  }
  self.texts.push(label)
  self.sizes.push(size)
  self.pieces = self.on.fold(init=self.pieces, (n, on) => {
    n + 1 + 2 * on.length()
  })
  size
}

///|
fn Rows::box(
  self : Rows,
  place : Place,
  stops~ : Bool = true,
  colors : (@widgets.Palette) -> (@nb.Color, @nb.Color),
) -> Unit {
  self.boxes.push((place, stops))
  self.paints.push((p, _) => {
    let (bg, border_color) = colors(p)
    let radius = @nb.Corners::all(4)
    { ..@engine.PaintStyle::default(), bg, border_color, radius, }
  })
}

///|
fn Rows::draw(
  self : Rows,
  place : Place,
  draw : (Box, @widgets.Palette, Array[@engine.Stroke]) -> Unit,
) -> Unit {
  self.drawn.push((place, draw))
}

///|
/// Its upper side.
fn Box::top(self : Box) -> Curve {
  straight((self.x, self.y), (self.x + self.w, self.y))
}

///|
/// Begins a box around what comes next. Without anything in it, it is as wide as the diagram.
fn Rows::frame(
  self : Rows,
  colors : (@widgets.Palette) -> (@nb.Color, @nb.Color),
) -> Place {
  let last = self.people.length() - 1
  let span = { first: 0, last, left: 20, right: 20, width: 0, }
  let place = { span, y: self.y, h: 0, part: None, }
  self.box(place, stops=false, colors)
  place
}

///|
/// Adds the head of each lifeline, with their lower sides on one line.
fn Rows::heads(self : Rows, said~ : Bool) -> Unit {
  let none = @nb.Color::transparent()
  let names = self.people.map(person => {
    let said = if said { person.name } else { "" }
    self.text(person.name, said~, size=13, width=150)
  })
  let heads = names.mapi((i, name) => {
    if self.people[i].actor {
      (name.0.max(24), name.1 + 38)
    } else {
      Rect.around(name.0, name.1)
    }
  })
  self.y += heads.fold(init=0.0, (high, head) => high.max(head.1))
  for i, head in heads {
    let (w, h) = head
    let span = { first: i, last: i, left: w / 2, right: w / 2, width: 0, }
    let place = { span, y: self.y - h, h, part: None, }
    self.spans.push(span)
    if self.people[i].actor {
      self.box(place, _ => (none, none))
      self.draw(place, draw_person)
      self.places.push({ ..place, y: place.y + 38, h: h - 38, })
    } else {
      self.box(place, p => (p.bg_input, p.text_muted))
      self.places.push(place)
    }
  }
}

///|
/// From the middle of a lifeline to the right side of its last bar.
fn Rows::reach(self : Rows, i : Int32) -> Double {
  let count = self.on[i].length()
  if count == 0 {
    0
  } else {
    bar + bar_step * (count - 1).to_double()
  }
}

///|
/// From the middle of a lifeline to the side of its bars at `y`.
fn Rows::reach_at(self : Rows, i : Int32, y : Double, right~ : Bool) -> Double {
  self.bars.fold(init=0.0, (reach, b) => {
    let (on, below, top, bottom) = b
    guard on == i && below >= 0 && top <= y && y <= bottom else { reach }
    reach.max(if right { bar + bar_step * below.to_double() } else { bar })
  })
}

///|
/// Adds the rows for these events, in the group `within`.
fn Rows::add(
  self : Rows,
  events : Array[Event],
  within : Int32,
) -> Unit raise Refused {
  for event in events {
    match event {
      Start(i) => {
        self.on[i].push(self.y - bar_height)
        let right = self.reach(i)
        self.spans.push({ first: i, last: i, left: bar, right, width: 0, })
        continue
      }
      End(i) => {
        guard self.on[i].pop() is Some(from) else { raise Refused }
        if self.end < from + bar_height {
          self.end = from + bar_height
          self.y = self.y.max(self.end + row_gap)
        }
        self.bars.push((i, self.on[i].length(), from, self.end))
        continue
      }
      Message(edge) => self.message(edge, within)
      Note(first, last, side~, text) => {
        let names = [self.people[first].name]
        if last != first {
          names.push(self.people[last].name)
          self.wide.push(self.texts.length())
        }
        let said = (self.say)(Note(names, text))
        let (w, h) = self.text(text, said~, within~)
        let width = w + 16
        let away = self.reach(first) + 8
        let (left, right) : (Double, Double) = match side {
          -1 => (bar + 8 + width, -bar - 8)
          1 => (-away, away + width)
          _ => if first == last { (width / 2, width / 2) } else { (20, 20) }
        }
        let span = { first, last, left, right, width, }
        let place = { span, y: self.y, h: h + 10, part: None, }
        self.spans.push(span)
        self.places.push(place)
        self.box(place, p => (p.bg_elevated, p.warning))
        self.y += place.h
      }
      Frame(parts) => self.parts(parts, within)
    }
    self.end = self.y
    self.y += row_gap
  }
}

///|
fn Rows::message(self : Rows, edge : Edge, within : Int32) -> Unit {
  let { from, to, label, .. } = edge
  let link = { node: self.people[to].name, label, way: edge.way(), }
  let said = (self.say)(Message(self.people[from].name, link))
  let (w, h) = self.text(label, said~, within~)
  let top = self.y
  let line = top + h + 7
  let (first, last) = (from.min(to), from.max(to))
  let left = -self.reach(first)
  if from == to {
    // It goes out and back beside the bars, below its text.
    let right = w.max(40) + 12 - left
    let span = { first, last, left, right, width: 0, }
    self.spans.push(span)
    self.places.push({ span, y: top, h, part: Some((6, w)), })
    self.y = line + 24
    self.draw({ span, y: line, h: 24, part: Some((0, 40)), }, (at, p, out) => {
      let { x, y, w, h, } = at
      let end = y => (x + left + self.reach_at(to, y, right=true), y)
      let (b, c) = ((x + w, y), (x + w, y + h))
      let path = { a: end(y), b, c, d: end(y + h), }
      edge.draw([path], p.text_muted, out)
    })
  } else {
    let right = -self.reach(last).min(bar)
    let span = { first, last, left, right, width: w.max(24) + 20, }
    self.spans.push(span)
    self.places.push({ span, y: top, h, part: None, })
    self.y = line
    self.draw({ span, y: line, h: 0, part: None, }, (at, p, out) => {
      let { x, y, w, .. } = at
      let a = x + left + self.reach_at(first, y, right=true)
      let b = x + w - right - self.reach_at(last, y, right=false)
      let path = [straight((a, y), (b, y))]
      if from > to {
        turn(path)
      }
      edge.draw(path, p.text_muted, out)
    })
  }
  // A bar that begins with this message begins at its line.
  for i, y in self.on[to] {
    if y == top - bar_height {
      self.on[to][i] = self.y
    }
  }
  self.messages += 1
}

///|
/// Adds a frame around the rows of its parts.
fn Rows::parts(
  self : Rows,
  parts : Array[Part],
  around : Int32,
) -> Unit raise Refused {
  let none = @nb.Color::transparent()
  let is_rect = parts[0].word == "rect"
  let (box, from) = (self.boxes.length(), self.spans.length())
  let frame = self.frame(p => {
    if is_rect {
      (p.bg_active, none)
    } else {
      (none, p.text_disabled)
    }
  })
  let { span, .. } = frame
  for i, part in parts {
    let { word, text, events, } = part
    let mut within = around
    if !is_rect {
      within = self.groups.length()
      let said = (self.say)(Frame(word, text))
      self.groups.push({ said, within: around, box, })
      let title = if text == "" { word } else { "\{word} [\{text}]" }
      let (w, h) = self.text(title, within~)
      let tab = { span, y: self.y, h: h + 4, part: Some((0, w + 12)), }
      self.box(tab, p => (p.bg_input, p.text_disabled))
      self.places.push(tab)
      span.width = span.width.max(w + 20)
      if i > 0 {
        self.draw({ ..tab, y: self.y - 0.5, part: None, }, (at, p, out) => {
          out.push(at.top().stroke(1, p.text_disabled).dashed(4, 4))
        })
      }
      self.y += tab.h
    }
    self.y += row_gap
    self.end = self.y
    self.add(events, within)
  }
  self.y += 10 - row_gap
  frame.h = self.y - frame.y
  span.around(self.spans[from:])
  self.spans.push(span)
}

///|
/// Draws a person at the top of a place.
fn draw_person(
  place : Box,
  p : @widgets.Palette,
  out : Array[@engine.Stroke],
) -> Unit {
  let (x, y) = (place.x + place.w / 2, place.y)
  let line = (a, b, c, d, width) => {
    let line = @engine.Stroke::line(
      x + a,
      y + b,
      x + c,
      y + d,
      width~,
      color=p.text_muted,
    )
    out.push(line.round_ends())
  }
  line(0, 7, 0, 7, 12)
  line(0, 13, 0, 24, 1.4)
  line(-10, 18, 10, 18, 1.4)
  line(0, 24, -8, 34, 1.4)
  line(0, 24, 8, 34, 1.4)
}

///|
fn Sequence::rows(
  self : Sequence,
  say : (Said) -> String,
  size : (Int32, Label) -> (Double, Double),
) -> Rows raise Refused {
  let { people, boxes, events, .. } = self
  let all : Rows = {
    people,
    say,
    size,
    wide: [],
    spans: [],
    texts: [],
    sizes: [],
    places: [],
    groups: [],
    boxes: [],
    paints: [],
    drawn: [],
    on: people.map(_ => []),
    bars: [],
    messages: 0,
    pieces: 0,
    y: 2,
    end: 0,
  }
  // Their titles are above the heads.
  let mut high = 0.0
  let frames = boxes.map(title => {
    let frame = all.frame(p => (p.bg_hover, @nb.Color::transparent()))
    let (w, h) = all.text(title, said=title)
    all.places.push({ ..frame, y: 9, h, })
    frame.span.width = w + 20
    high = high.max(h + 4)
    frame
  })
  let room = if boxes.is_empty() { 0.0 } else { 10.0 }
  all.y += room + high
  all.heads(said=true)
  for k, frame in frames {
    let first = people.search_by(p => p.box == k).unwrap_or(0)
    let count = people.iter().filter(p => p.box == k).count()
    frame.span.around(all.spans[first:first + count])
    all.spans.push(frame.span)
  }
  let top = all.y
  all.y += row_gap
  all.end = all.y
  all.add(events, -1)
  // What is still active stays so to the end.
  for i, on in all.on {
    for k, from in on {
      all.bars.push((i, k, from, all.y))
    }
  }
  // Far from their heads, the lifelines have them at their ends, too.
  if all.messages > 12 {
    all.heads(said=false)
  }
  for i, _ in people {
    all.bars.push((i, -1, top, all.y))
  }
  all.bars.sort()
  guard all.pieces <= max_pieces else { raise Refused }
  all.y += room
  for frame in frames {
    frame.h = all.y - frame.y
  }
  all
}

///|
/// Finds the places of the lifelines. So many of the spans are those of the heads and their boxes.
fn Rows::columns(self : Rows, heads : Int32) -> Array[Double] {
  let n = self.people.length()
  let reach = Array::make(n, bar)
  for b in self.bars {
    reach[b.0] = reach[b.0].max(bar + bar_step * b.1.to_double())
  }
  // First the room between two lifelines. The heads and their boxes have others beside them, and the
  // rest only lifelines.
  let lefts = Array::make(n, 0.0)
  let rights = Array::make(n, 0.0)
  for s in self.spans[:heads] {
    lefts[s.first] = lefts[s.first].max(s.left)
    rights[s.last] = rights[s.last].max(s.right)
  }
  let gaps = Array::makei(n - 1, i => rights[i] + lefts[i + 1] + 24)
  for s in self.spans {
    if s.first > 0 {
      let i = s.first - 1
      gaps[i] = gaps[i].max(reach[i] + s.left + 10)
    }
    if s.last < n - 1 {
      gaps[s.last] = gaps[s.last].max(s.right + bar + 10)
    }
  }
  // Then what still lacks across several, in even parts.
  let wide = self.spans.copy()
  wide.sort_by_key(s => s.last - s.first)
  for s in wide {
    let { first, last, left, right, width, } = s
    let has = gaps[first:last].fold(init=left + right, (a, b) => a + b)
    for i in first..<last {
      gaps[i] += (width - has).max(0) / (last - first).to_double()
    }
  }
  let xs = [0.0]
  for gap in gaps {
    xs.push(xs[xs.length() - 1] + gap)
  }
  let least = self.spans.fold(init=0.0, (x, s) => x.min(xs[s.first] - s.left))
  xs.map(x => x + 2 - least)
}

///|
/// What is left of a line down between `x0` and `x1`, from `top` to `bottom`, without what is over it.
fn uncovered(
  over : Array[Box],
  x0 : Double,
  x1 : Double,
  top : Double,
  bottom : Double,
) -> Array[(Double, Double)] {
  let parts = []
  let mut y = top
  for box in over {
    if box.x < x1 && x0 < box.x + box.w && box.y + box.h > y && box.y < bottom {
      if box.y > y {
        parts.push((y, box.y))
      }
      y = box.y + box.h
    }
  }
  if y < bottom {
    parts.push((y, bottom))
  }
  parts
}

///|
fn Rows::placed(self : Rows, xs : Array[Double]) -> Placed {
  let find = (place : Place) => {
    let { span: { first, last, left, right, .. }, y, h, part, } = place
    let x = xs[first] - left
    match part {
      None => Box::{ x, y, w: xs[last] + right - x, h, }
      Some((from, w)) => { x: x + from, y, w, h, }
    }
  }
  // What the lifelines and their bars stop at, from the top.
  let over = []
  let boxes = self.boxes.map(box => {
    let at = find(box.0)
    if box.1 {
      over.push(at)
    }
    at
  })
  let middles = self.places.mapi((i, place) => {
    let at = find(place)
    let (x, y) = (at.x + at.w / 2, at.y + at.h / 2)
    let (w, h) = self.sizes[i]
    if w > 0 {
      over.push({ x: x - w / 2 - 2, y: y - h / 2 - 1, w: w + 4, h: h + 2, })
    }
    (x, y)
  })
  over.sort_by_key(box => box.y)
  let lines = self.bars.map(line => {
    let (i, below, top, bottom) = line
    let half = if below < 0 { 0.5 } else { bar }
    let x = xs[i] + bar_step * below.max(0).to_double()
    (x, half, uncovered(over, x - half, x + half, top, bottom))
  })
  let drawn = self.drawn.map(one => (find(one.0), one.1))
  let strokes = (p : @widgets.Palette) => {
    let out = []
    for line in lines {
      let (x, half, parts) = line
      for part in parts {
        let (a, b) = part
        let line = (a, b, width, color) => {
          out.push(@engine.Stroke::line(x, a, x, b, width~, color~))
        }
        if half < bar {
          line(a, b, 1, p.text_disabled)
        } else {
          line(a, b, half * 2, p.text_muted)
          line(a + 1, b - 1, half * 2 - 2, p.bg_elevated)
        }
      }
    }
    for one in drawn {
      (one.1)(one.0, p, out)
    }
    out
  }
  let width = self.spans.fold(init=0.0, (x, s) => x.max(xs[s.last] + s.right))
  {
    width: width + 2,
    height: self.y + 2,
    boxes,
    middles,
    strokes,
    behind: _ => [],
  }
}

///|
fn Sequence::diagram(
  self : Sequence,
  say : (Said) -> String,
) -> Diagram raise Refused {
  let participants = self.people.length()
  let heads = participants + self.boxes.length()
  let rows = self.rows(say, (_, label) => guess_size(label))
  let { texts, groups, paints, messages, .. } = rows
  // Notes over several participants may be as wide as the way between these.
  let xs = rows.columns(heads)
  for i in rows.wide {
    let { first, last, left, right, .. } = rows.places[i].span
    let width = xs[last] - xs[first] + left + right - 16
    texts[i] = { ..texts[i], width: width.max(label_width), }
  }
  let place : (Array[(Double, Double)]) -> Placed raise Refused = sizes => {
    let rows = self.rows(_ => "", (i, _) => sizes[i])
    rows.placed(rows.columns(heads))
  }
  let said = say(Sequence(participants~, messages~))
  { said, texts, groups, paints, place, }
}
