///|
/// A formula with every piece in its place. Lengths are in em of the text around it, and y points up
/// from the baseline.
pub struct Formula {
  width : Double
  ascent : Double
  descent : Double
  /// How far ink stands out of the box at its left and at its right, 0 or more. Slanted letters do,
  /// and what `\!` and `\hspace` move back.
  left : Double
  right : Double
  /// What the host has to draw with its own fonts.
  words : Array[Word]
  priv items : Array[Item]
}

///|
/// A text in a formula that its font has no letters for, such as Chinese.
pub struct Word {
  text : String
  bold : Bool
  italic : Bool
  /// Where its baseline starts.
  x : Double
  y : Double
  /// The size of its letters, 1 for those of the text around the formula.
  size : Double
}

///|
priv enum Item {
  /// Its x, its y and its size.
  Glyph(Int32, Double, Double, Double)
  /// Its left, its bottom, its width and its height.
  Bar(Double, Double, Double, Double)
  /// The text and its width.
  Host(Word, Double)
}

///|
/// Pieces that were laid out, with their origin at the left end of the baseline.
priv struct Box {
  w : Double
  h : Double
  d : Double
  /// How far a slanted letter leans over its right end.
  italic : Double
  /// The x at which an accent is centred.
  accent : Double
  /// One symbol: its scripts stand where the font says, whatever its height.
  single : Bool
  items : Array[Item]
}

///|
priv struct Setting {
  display : Bool
  /// 0 for text, 1 for scripts and 2 for the scripts of scripts.
  level : Int32
  /// Superscripts stand lower here.
  cramped : Bool
  measure : (Word) -> Double?
}

///|
fn Setting::size(self : Setting) -> Double {
  match self.level {
    0 => 1
    1 => 0.7
    _ => 0.55
  }
}

///|
fn Setting::script(self : Setting, cramped~ : Bool = self.cramped) -> Setting {
  { ..self, display: false, level: (self.level + 1).min(2), cramped, }
}

///|
/// The setting of a numerator or a denominator.
fn Setting::part(self : Setting, cramped~ : Bool = self.cramped) -> Setting {
  if self.display {
    { ..self, display: false, cramped, }
  } else {
    self.script(cramped~)
  }
}

///|
fn Setting::styled(self : Setting, style : Int32) -> Setting {
  { ..self, display: style == 0, level: (style - 1).max(0), }
}

///|
/// The value of a pair of constants that holds here.
fn Setting::pick(self : Setting, pair : (Double, Double)) -> Double {
  (if self.display { pair.1 } else { pair.0 }) * self.size()
}

///|
fn blank(w : Double) -> Box {
  { w, h: 0, d: 0, italic: 0, accent: w / 2, single: false, items: [], }
}

///|
/// The glyphs and bars of one box. A long fence or brace is many, and boxes around it copy them all.
let max_items : Int32 = 6000

///|
/// The longest side of a formula in em, and of a piece of one.
let max_side_em : Double = 150

///|
fn check_items(n : Int32) -> Unit raise MathError {
  guard n <= max_items else { raise Unsupported("a formula of this size") }
}

///|
/// Boxes at their places, in one of width `w`.
fn join(
  w : Double,
  parts : Array[(Box, Double, Double)],
) -> Box raise MathError {
  guard parts is [(first, _, y), ..] else { return blank(w) }
  let items = []
  let mut h = first.h + y
  let mut d = first.d - y
  for part in parts {
    let (box, x, y) = part
    check_items(items.length() + box.items.length())
    h = h.max(box.h + y)
    d = d.max(box.d - y)
    for item in box.items {
      items.push(
        match item {
          Glyph(g, a, b, s) => Glyph(g, a + x, b + y, s)
          Bar(a, b, w, h) => Bar(a + x, b + y, w, h)
          Host(word, w) => Host({ ..word, x: word.x + x, y: word.y + y, }, w)
        },
      )
    }
  }
  { w, h, d, italic: 0, accent: w / 2, single: false, items, }
}

///|
/// A line from its lower left corner on.
fn bar(w : Double, h : Double) -> Box {
  { ..blank(w), h, items: [Bar(0, 0, w, h)], }
}

///|
fn glyph_box(glyph : Int32, s : Double) -> Box {
  let m = metrics(glyph)
  {
    w: m.width * s,
    h: m.height * s,
    d: m.depth * s,
    italic: m.italic * s,
    accent: m.accent * s,
    single: true,
    items: [Glyph(glyph, 0, 0, s)],
  }
}

///|
fn code_box(code : Int32, s : Double) -> Box raise MathError {
  guard glyph_of(code) is Some(g) else {
    raise Unsupported("the character \{code.unsafe_to_char()}")
  }
  glyph_box(g, s)
}

///|
/// The glyph for `code` at least `size` em long, upright or `wide`: the first that is long enough,
/// else one put together, else the longest. A mark that has no parts is at most that long.
fn grown(
  code : Int32,
  size : Double,
  s : Double,
  wide~ : Bool = false,
) -> Box raise MathError {
  guard glyph_of(code) is Some(g) else {
    raise Unsupported("the fence \{code.unsafe_to_char()}")
  }
  // Refused in the end, and by then many of them would have been built side by side.
  guard size < max_side_em else { raise Unsupported("a formula of this size") }
  let growth = if wide { metrics(g).wide } else { metrics(g).tall }
  // An accent's glyph has no advance of its own, so its length is what it takes in a row.
  let whole = (one : (Int32, Double)) => {
    let box = glyph_box(one.0, s)
    if wide {
      { ..box, w: one.1 * s, }
    } else {
      box
    }
  }
  if wide && growth.parts.is_empty() {
    // A hat or a tilde stays within what is under it.
    let fits = growth.sizes.filter(one => one.1 * s <= size)
    return fits.last().map_or(glyph_box(g, s), whole)
  }
  for one in growth.sizes {
    if one.1 * s >= size {
      return whole(one)
    }
  }
  if growth.parts.is_empty() {
    return glyph_box(growth.sizes.last().map_or(g, one => one.0), s)
  }
  let want = size / s
  // The length with as few overlaps as may be, and how much each round of extenders adds.
  let mut fixed = connector_overlap
  let mut round = 0.0
  let mut joints = -1
  let mut extenders = 0
  for part in growth.parts {
    let length = part.length - connector_overlap
    if part.extends {
      round += length
      extenders += 1
    } else {
      fixed += length
      joints += 1
    }
  }
  let rounds = if round > 0 {
    ((want - fixed) / round).ceil().to_int().max(0)
  } else {
    0
  }
  check_items(rounds)
  check_items(growth.parts.length() + extenders * rounds)
  let spare = fixed + round * rounds.to_double() - want
  let gaps = joints + extenders * rounds
  // What is too long goes into the overlaps, as far as every connector allows.
  let overlap = connector_overlap +
    (if gaps > 0 {
      (spare / gaps.to_double()).clamp(min=0, max=0.2)
    } else {
      0
    })
  let items = []
  let mut at = 0.0
  let mut across = 0.0
  let mut below = 0.0
  for part in growth.parts {
    let m = metrics(part.glyph)
    for _ in 0..<(if part.extends { rounds } else { 1 }) {
      if wide {
        items.push(Item::Glyph(part.glyph, at * s, 0, s))
      } else {
        items.push(Item::Glyph(part.glyph, 0, (at + m.depth) * s, s))
      }
      at += part.length - overlap
    }
    if wide {
      across = if across == 0 { m.height } else { across.max(m.height) }
      below = if below == 0 { m.depth } else { below.max(m.depth) }
    } else {
      across = across.max(m.width)
    }
  }
  let length = (at + overlap) * s
  if wide {
    { ..blank(length), h: across * s, d: below * s, items, }
  } else {
    { ..blank(across * s), h: length, items, }
  }
}

///|
/// The box moved so that the axis goes through its middle.
fn centred(box : Box, s : Double) -> Box raise MathError {
  let y = axis_height * s - (box.h - box.d) / 2
  { ..join(box.w, [(box, 0, y)]), italic: box.italic, }
}

///|
fn fence_box(code : Int32, size : Double, s : Double) -> Box raise MathError {
  if code == 0 {
    blank(0.12 * s)
  } else {
    centred(grown(code, size, s), s)
  }
}

///|
fn Node::class(self : Node) -> Class {
  match self {
    Sym(_, class) | Sized(_, _, class) | As(class, _) => class
    Middle(_) => Rel
    Big(_, ..) | Name(_, ..) => Op
    Scripts(base, ..) | Stack(base, ..) => base.class()
    Fence(_, _, _) => Inner
    _ => Ord
  }
}

///|
/// TeX's table of the room between two classes: 0 for none, 1 for a thin space, and 2, 3 and 5 for a
/// medium, a thick and a thin one that scripts do without. Rows and columns are in the order of
/// `Class`.
let class_gaps : FixedArray[String] = [
  "01230005", "11030005", "22002002", "33003003", "00000000", "01230005", "55055555",
  "51235055",
]

///|
fn Class::index(self : Class) -> Int32 {
  match self {
    Ord => 0
    Op => 1
    Bin => 2
    Rel => 3
    Open => 4
    Close => 5
    Punct => 6
    Inner => 7
  }
}

///|
fn gap_between(a : Class, b : Class, st : Setting) -> Double {
  let width = match class_gaps[a.index()].get_char(b.index()) {
    Some('1') => 3.0
    Some('5') if st.level == 0 => 3.0
    Some('2') if st.level == 0 => 4.0
    Some('3') if st.level == 0 => 5.0
    _ => 0.0
  }
  width / 18 * st.size()
}

///|
fn row_box(nodes : Array[Node], st : Setting) -> Box raise MathError {
  if nodes is [node] && !(node is Space(_)) {
    return node.layout(st)
  }
  set_row(nodes, nodes.map(node => node.layout(st)), st)
}

///|
/// Sets the boxes of `nodes` side by side.
fn set_row(
  nodes : Array[Node],
  boxes : Array[Box],
  st : Setting,
) -> Box raise MathError {
  // An operator without something on both sides is a sign.
  let classes = nodes.map(node => {
    if node is Space(_) {
      None
    } else {
      Some(node.class())
    }
  })
  let mut before : Class? = None
  for i, class in classes {
    guard class is Some(now) else { continue }
    if now is Bin && before is (None | Some(Op | Bin | Rel | Open | Punct)) {
      classes[i] = Some(Ord)
    } else if now is (Rel | Close | Punct) && before is Some(Bin) {
      for j = i - 1; j >= 0; j = j - 1 {
        if classes[j] is Some(_) {
          classes[j] = Some(Ord)
          break
        }
      }
    }
    before = classes[i]
  }
  if before is Some(Bin) {
    for j = classes.length() - 1; j >= 0; j = j - 1 {
      if classes[j] is Some(_) {
        classes[j] = Some(Ord)
        break
      }
    }
  }
  let parts = []
  let mut x = 0.0
  let mut before : Class? = None
  let mut italic = 0.0
  for i, node in nodes {
    let box = boxes[i]
    if node is Space(_) {
      x += box.w
      italic = 0
      continue
    }
    guard classes[i] is Some(class) else { continue }
    if before is Some(before) {
      x += gap_between(before, class, st)
    }
    parts.push((box, x, 0.0))
    x += box.w
    italic = box.italic
    before = Some(class)
  }
  { ..join(x, parts), italic, }
}

///|
/// A box with others centred over and under it.
fn stack_box(
  base : Box,
  over : Box?,
  under : Box?,
  s : Double,
) -> Box raise MathError {
  let mut w = base.w
  for box in [over, under] {
    if box is Some(box) {
      w = w.max(box.w)
    }
  }
  let parts = [(base, (w - base.w) / 2, 0.0)]
  if over is Some(box) {
    let y = base.h + (upper_limit_gap * s + box.d).max(upper_limit_rise * s)
    parts.push((box, (w - box.w) / 2 + base.italic / 2, y))
  }
  if under is Some(box) {
    let y = base.d + (lower_limit_gap * s + box.h).max(lower_limit_drop * s)
    parts.push((box, (w - box.w) / 2 - base.italic / 2, -y))
  }
  join(w, parts)
}

///|
fn scripts_box(
  base : Box,
  sub : Box?,
  sup : Box?,
  st : Setting,
  large~ : Bool,
) -> Box raise MathError {
  let s = st.size()
  let small = st.script().size()
  let moves = !base.single || large
  let mut up = 0.0
  let mut down = 0.0
  if sup is Some(box) {
    up = (if st.cramped { superscript_up_cramped } else { superscript_up }) * s
    if moves {
      up = up.max(base.h - superscript_drop_max * small)
    }
    up = up.max(box.d + superscript_bottom_min * s)
  }
  if sub is Some(box) {
    down = subscript_down * s
    if moves {
      down = down.max(base.d + subscript_drop_min * small)
    }
    down = down.max(box.h - subscript_top_max * s)
  }
  if (sub, sup) is (Some(low), Some(high)) {
    let between = up - high.d - (low.h - down)
    down += (scripts_gap_min * s - between).max(0)
  }
  let parts = [(base, 0.0, 0.0)]
  let mut w = base.w
  // A letter leans over its superscript, and a large operator back over its subscript.
  if sup is Some(box) {
    let x = base.w + (if large { 0 } else { base.italic })
    parts.push((box, x, up))
    w = w.max(x + box.w)
  }
  if sub is Some(box) {
    let x = base.w - (if large { base.italic } else { 0 })
    parts.push((box, x, -down))
    w = w.max(x + box.w)
  }
  join(w + space_after_script * s, parts)
}

///|
/// How far the letters of a host's font reach, in em. Its own numbers have the space between lines in
/// them, which would push a fraction apart.
let host_ascent : Double = 0.88

///|
let host_descent : Double = 0.2

///|
/// Text letter by letter. The host draws the words that have a letter the font lacks.
fn text_box(text : String, face : Face, st : Setting) -> Box raise MathError {
  let s = st.size()
  let parts = []
  let mut x = 0.0
  let add = (box : Box) => {
    parts.push((box, x, 0.0))
    x += box.w
  }
  for i, word in text.split(" ") {
    if i > 0 {
      x += metrics(0).width * s
    }
    let codes = []
    let mut whole = true
    for c in word {
      let code = if c.to_int() < 128 {
        in_face(c.to_int(), face)
      } else {
        c.to_int()
      }
      codes.push(code)
      whole = whole && glyph_of(code) is Some(_)
    }
    if whole {
      for code in codes {
        add(code_box(code, s))
      }
      continue
    }
    let word : Word = {
      text: word.to_owned(),
      bold: face is Bold,
      italic: face is Italic,
      x: 0,
      y: 0,
      size: s,
    }
    guard (st.measure)(word) is Some(width) else {
      raise Unsupported("the text \{word.text}")
    }
    add({
      ..blank(width),
      h: host_ascent * s,
      d: host_descent * s,
      items: [Host(word, width)],
    })
  }
  join(x, parts)
}

///|
fn Node::layout(self : Node, st : Setting) -> Box raise MathError {
  let s = st.size()
  match self {
    Sym(code, _) => code_box(code, s)
    Row(nodes) => row_box(nodes, st)
    Space(width) => blank(width * s)
    Text(text, face) => text_box(text, face, st)
    As(_, node) => node.layout(st)
    Style(style, node) => node.layout(st.styled(style))
    Name(node, ..) => node.layout({ ..st, cramped: false, })
    Big(code, ..) =>
      centred(
        if st.display {
          grown(code, display_operator_height * s, s)
        } else {
          code_box(code, s)
        },
        s,
      )
    Sized(code, size, _) => fence_box(code, size * s, s)
    // `Fence` sets its own.
    Middle(code) => fence_box(code, 0, s)
    Fence(left, body, right) => {
      let axis = axis_height * s
      let mut reach = axis
      let boxes = body.map(node => {
        guard !(node is Middle(_)) else { return blank(0) }
        let box = node.layout(st)
        reach = reach.max(box.h - axis).max(box.d + axis)
        box
      })
      // TeX lets a fence be a tenth or half an em shorter than what it holds.
      let size = (reach * 2 * 0.901).max(reach * 2 - 0.5 * s)
      for i, node in body {
        if node is Middle(code) {
          boxes[i] = fence_box(code, size, s)
        }
      }
      fenced(
        fence_box(left, size, s),
        set_row(body, boxes, st),
        fence_box(right, size, s),
      )
    }
    Frac(above, below, line~, left~, right~, style~) => {
      let st = if style < 0 { st } else { st.styled(style) }
      let s = st.size()
      let above = above.layout(st.part())
      let below = below.layout(st.part(cramped=true))
      let w = above.w.max(below.w)
      let axis = axis_height * s
      let rule = if line { fraction_rule * s } else { 0 }
      let up = st
        .pick(numerator_up)
        .max(axis + rule / 2 + st.pick(numerator_gap) + above.d)
      let down = st
        .pick(denominator_down)
        .max(below.h - axis + rule / 2 + st.pick(denominator_gap))
      let parts = [
        (above, (w - above.w) / 2, up),
        (below, (w - below.w) / 2, -down),
      ]
      if line {
        parts.push((bar(w, rule), 0.0, axis - rule / 2))
      }
      let box = join(w, parts)
      let size = (if st.display { 2.4 } else { 1.0 }) * s
      fenced(fence_box(left, size, s), box, fence_box(right, size, s))
    }
    Root(body, degree) => {
      let body = body.layout({ ..st, cramped: true, })
      let rule = radical_rule * s
      let gap = st.pick(radical_gap)
      let sign = grown(0x221a, body.h + body.d + gap + rule, s)
      let total = sign.h + sign.d
      // A sign that is too long leaves half of the rest above.
      let spare = ((total - rule - body.h - body.d - gap) / 2).max(0)
      let top = body.h + gap + spare + rule
      let parts = []
      let mut x = 0.0
      if degree is Some(degree) {
        let degree = degree.layout({
          ..st,
          display: false,
          level: 2,
          cramped: true,
        })
        let before = radical_kern_before * s
        x = (before + degree.w + radical_kern_after * s).max(0)
        // The hook of a tall sign begins halfway up, so the degree stands clear of it there.
        parts.push(
          (degree, before, top - total + 0.55 * total + degree.d + 0.12 * s),
        )
      }
      parts.push((sign, x, top - sign.h))
      parts.push((bar(body.w, rule), x + sign.w, top - rule))
      parts.push((body, x + sign.w, 0.0))
      join(x + sign.w + body.w, parts)
    }
    Stack(base, over~, under~) =>
      stack_box(
        base.layout(st),
        over.map(n => n.layout(st.script())),
        under.map(n => n.layout(st.script(cramped=true))),
        s,
      )
    Scripts(node, sub~, sup~) => {
      let base = node.layout(st)
      let sub = sub.map(n => n.layout(st.script(cramped=true)))
      let sup = sup.map(n => n.layout(st.script()))
      let stacked = match node {
        Big(_, limits~) | Name(_, limits~) =>
          limits is Always || (limits is Display && st.display)
        Brace(_, _, ..) => true
        _ => false
      }
      if stacked {
        stack_box(base, sup, sub, s)
      } else {
        scripts_box(base, sub, sup, st, large=node is Big(_, ..))
      }
    }
    Accent(code, body, wide~) => {
      let body = body.layout({ ..st, cramped: true, })
      let mark = if wide {
        grown(code, body.w, s, wide=true)
      } else {
        code_box(code, s)
      }
      let (x, y) = if code == 0x338 {
        ((body.w - mark.w) / 2, 0.0)
      } else {
        // The mark is drawn for a letter as high as `accent_base_height`.
        (body.accent - mark.accent, (body.h - accent_base_height * s).max(0))
      }
      // The shortest arrow is longer than a letter.
      let w = if wide { body.w.max(mark.w) } else { body.w }
      let left = (w - body.w) / 2
      {
        ..join(w, [(body, left, 0), (mark, left + x, y)]),
        italic: body.italic,
        single: body.single,
      }
    }
    Line(body, over~) => {
      let body = body.layout(st)
      let (line, y) = if over {
        (overbar_rule * s, body.h + overbar_gap * s)
      } else {
        let line = underbar_rule * s
        (line, -body.d - underbar_gap * s - line)
      }
      join(body.w, [(body, 0, 0), (bar(body.w, line), 0, y)])
    }
    Brace(code, body, over~) => {
      let body = body.layout(st)
      let brace = grown(code, body.w, s, wide=true)
      let y = if over {
        body.h + brace.d + 0.1 * s
      } else {
        -body.d - brace.h - 0.1 * s
      }
      join(body.w, [(body, 0, 0), (brace, (body.w - brace.w) / 2, y)])
    }
    Boxed(body) => {
      let body = body.layout(st)
      let line = fraction_rule * s
      let pad = 0.3 * s + line
      let w = body.w + pad * 2
      let h = body.h + body.d + pad * 2
      let low = -body.d - pad
      join(w, [
        (body, pad, 0),
        (bar(w, line), 0, low),
        (bar(w, line), 0, low + h - line),
        (bar(line, h), 0, low),
        (bar(line, h), w - line, low),
      ])
    }
    Grid(grid) => grid.layout(st)
  }
}

///|
fn fenced(left : Box, body : Box, right : Box) -> Box raise MathError {
  join(left.w + body.w + right.w, [
    (left, 0, 0),
    (body, left.w, 0),
    (right, left.w + body.w, 0),
  ])
}

///|
fn Grid::layout(self : Grid, st : Setting) -> Box raise MathError {
  let st = if self.small { st.script() } else { st }
  let s = st.size()
  let inner = { ..st, display: self.display, cramped: false, }
  let cells = self.rows.map(row => {
    row.mapi((i, cell) => {
      // The left side of an equation may be empty, and its sign still stands off from it.
      if self.pairs && i % 2 == 1 && cell is Row(nodes) {
        row_box([Row([]), ..nodes], inner)
      } else {
        cell.layout(inner)
      }
    })
  })
  let widths : Array[Double] = []
  for row in cells {
    for i, cell in row {
      if i == widths.length() {
        widths.push(0)
      }
      widths[i] = widths[i].max(cell.w)
    }
  }
  let between = if self.small { 0.4 * s } else { s }
  let lefts = []
  let mut w = 0.0
  for i, width in widths {
    if i > 0 {
      w += if !self.pairs { between } else if i % 2 == 0 { 2 * s } else { 0 }
    }
    lefts.push(w)
    w += width
  }
  let parts = []
  // The top edge of each row, and the bottom of the last.
  let edges = []
  let mut y = 0.0
  let mut below = 0.0
  for i, row in cells {
    let h = row.fold(init=0.84 * s, (h, cell) => h.max(cell.h))
    if i > 0 {
      let room = self.gaps[i - 1] * s + (if self.display { 0.3 * s } else { 0 })
      y -= below + h + room.max(0)
    }
    edges.push(y + h)
    below = row.fold(init=0.36 * s, (d, cell) => d.max(cell.d))
    for k, cell in row {
      let how = if self.pairs {
        if k % 2 == 0 {
          'r'
        } else {
          'l'
        }
      } else {
        self.align.get_char(k).unwrap_or('c')
      }
      let slack = widths[k] - cell.w
      let x = match how {
        'l' => 0.0
        'r' => slack
        _ => slack / 2
      }
      parts.push((cell, lefts[k] + x, y))
    }
  }
  edges.push(y - below)
  let line = fraction_rule * s
  let pad = if self.bars.is_empty() { 0.17 * s } else { 0.5 * s }
  let high = edges[0]
  let low = edges[edges.length() - 1]
  for column in self.bars {
    let x = if column == 0 {
      -pad
    } else if column >= lefts.length() {
      w + pad
    } else {
      lefts[column] - between / 2
    }
    parts.push((bar(line, high - low), x - line / 2, low))
  }
  for row in self.lines {
    parts.push(
      (bar(w + pad * 2, line), -pad, edges[row.min(self.rows.length())]),
    )
  }
  let body = centred(join(w, parts), s)
  let size = body.h + body.d
  let side = code => if code == 0 { blank(0) } else { fence_box(code, size, s) }
  let left = side(self.left)
  let right = side(self.right)
  let pad = if self.pairs { 0.0 } else { pad }
  join(left.w + body.w + right.w + pad * 2, [
    (left, 0, 0),
    (body, left.w + pad, 0),
    (right, left.w + body.w + pad * 2, 0),
  ])
}

///|
/// Lays out the TeX of a formula, `display` for one that has a line of its own.
///
/// It is all or nothing: a formula that comes back has a glyph for every symbol in it. `measure`
/// gives the width, in em of the formula, of a text that the font lacks, such as Chinese in `\text`,
/// and without it a formula with one is refused. So are formulas longer than 4,000 characters, nested
/// deeper than about 40 groups, or larger than about two pages, and TeX that is no formula here.
pub fn typeset(
  tex : String,
  display~ : Bool = false,
  measure~ : (Word) -> Double? = _ => None,
) -> Formula raise MathError {
  let box = row_box(parse(tex), { display, level: 0, cramped: false, measure, })
  let words = []
  let mut left = 0.0
  let mut right = box.w
  for item in box.items {
    let (from, to) = match item {
      Glyph(g, x, _, s) => {
        let (from, to) = ink(g)
        (x + from * s, x + to * s)
      }
      Bar(x, _, w, _) => (x, x + w)
      Host(word, w) => {
        words.push(word)
        (word.x, word.x + w)
      }
    }
    left = left.min(from)
    right = right.max(to)
  }
  // Not a number is refused as well.
  let (w, h) = (right - left, box.h + box.d)
  guard box.w > 0 && w < max_side_em && h > 0 && h < max_side_em && w * h < 3000 else {
    raise Unsupported("a formula of this size")
  }
  {
    width: box.w,
    ascent: box.h,
    descent: box.d,
    left: -left,
    right: right - box.w,
    words,
    items: box.items,
  }
}

///|
/// The outlines of the formula at `size` px per em, with the start of its baseline at (`x`, `y`) and
/// y pointing down. `words` are not in it.
pub fn Formula::path(
  self : Formula,
  x : Double,
  y : Double,
  size : Double,
) -> @vector.Path {
  let path = @vector.Path::new()
  for item in self.items {
    item.add_to(path, x, y, size)
  }
  path
}

///|
/// How many pieces are filled as one path. A path flattens to 65,536 points and no more.
const PIECES : Int32 = 128

///|
/// Fills the outlines.
fn Formula::fill(
  self : Formula,
  canvas : @vector.Canvas,
  x : Double,
  y : Double,
  size : Double,
  ink : @nb.Color,
) -> Unit {
  let path = @vector.Path::new()
  for i, item in self.items {
    item.add_to(path, x, y, size)
    if i % PIECES == PIECES - 1 || i == self.items.length() - 1 {
      canvas.fill(path, Solid(ink))
      path.clear()
    }
  }
}

///|
fn Item::add_to(
  self : Item,
  path : @vector.Path,
  x : Double,
  y : Double,
  size : Double,
) -> Unit {
  match self {
    Glyph(g, a, b, s) =>
      add_outline(path, g, x + a * size, y - b * size, size * s) |> ignore
    Bar(a, b, w, h) => {
      // In the direction of the glyphs' outlines: where a bar runs into one, the two would
      // otherwise cancel each other.
      let (left, right) = (x + a * size, x + (a + w) * size)
      let (top, bottom) = (y - (b + h) * size, y - b * size)
      path.move_to(left, bottom)
      path.line_to(right, bottom)
      path.line_to(right, top)
      path.line_to(left, top)
      path.close()
    }
    Host(_, _) => ()
  }
}
