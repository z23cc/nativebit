///|
let max_block_cols : Int32 = 100

///|
priv enum BlockKind {
  Space
  Item(Shape)
  BlockArrow(Int32)
  Composite(Int32?, Array[Int32])
}

///|
priv struct BlockNode {
  id : String
  mut label : String
  mut kind : BlockKind
  mut span : Int32
  parent : Int32
}

///|
priv struct BlockItem {
  id : String
  label : String?
  kind : BlockKind?
  span : Int32?
}

///|
priv struct BlockDiagram {
  blocks : Array[BlockNode]
  edges : Array[Edge]
  index : Map[String, Int32]
  open : Array[Int32]
  styles : Styles
}

///|
fn is_block_header(r : Reader) -> Bool {
  if r.has("block-beta") {
    let c = r.peek(ahead=10)
    c == '\u{0}' || c == '\n' || c == ';' || is_blank(c)
  } else if r.has("block") {
    let c = r.peek(ahead=5)
    c == '\u{0}' || c == '\n' || c == ';' || is_blank(c)
  } else {
    false
  }
}

///|
fn Reader::block_int(self : Reader) -> Int32 raise Refused {
  let mut n = 0
  let mut digits = 0
  while self.peek().is_ascii_digit() {
    guard n <= max_block_cols else { raise Refused }
    n = n * 10 + (self.peek().to_int() - 48)
    self.at += 1
    digits += 1
  }
  guard digits > 0 && n >= 1 && n <= max_block_cols else { raise Refused }
  n
}

///|
fn arrow_dir_mask(raw : String) -> Int32 raise Refused {
  let mut mask = 0
  for part in raw.split(",") {
    let d = part.trim()
    guard d != "" else { raise Refused }
    let bit = match d {
      "right" => 1
      "left" => 2
      "up" => 4
      "down" => 8
      "x" => 3
      "y" => 12
      _ => raise Refused
    }
    mask = mask | bit
  }
  guard mask != 0 else { raise Refused }
  mask
}

///|
fn BlockDiagram::read_item(
  self : BlockDiagram,
  r : Reader,
) -> BlockItem raise Refused {
  r.blanks()
  let id = r.id()
  guard id != "" && id.length() <= max_label else { raise Refused }
  let mut label : String? = None
  let mut kind : BlockKind? = None
  if r.take("<[") {
    let text = flow_label(r.label(["]>"]).0)
    guard text.length() <= max_label else { raise Refused }
    r.blanks()
    guard r.take("(") else { raise Refused }
    let dirs = r.run(c => c != ')' && c != '\n')
    guard r.take(")") else { raise Refused }
    label = Some(text)
    kind = Some(BlockArrow(arrow_dir_mask(dirs)))
  } else {
    for shape in shapes {
      if r.take(shape.0) {
        let same = shapes.filter(s => s.0 == shape.0)
        let (raw_label, k) = r.label(same.map(s => s.1))
        let text = flow_label(raw_label)
        guard text.length() <= max_label else { raise Refused }
        let chosen = if shape.0 == "(((" && same[k].1 == ")))" {
          Outline("double")
        } else {
          same[k].2
        }
        label = Some(text)
        kind = Some(Item(chosen))
        break
      }
    }
  }
  if r.peek() == '@' && r.peek(ahead=1) == '{' {
    r.at += 2
    let tmp : Node = {
      label: label.unwrap_or(id),
      shape: Rect,
      parent: -1,
      group: false,
      flow: None,
    }
    r.attributes(tmp)
    let text = flow_label(tmp.label)
    guard text.length() <= max_label else { raise Refused }
    label = Some(text)
    kind = Some(Item(tmp.shape))
  }
  let mut span : Int32? = None
  for _ in 0..<2 {
    if span is None && r.peek() == ':' && r.peek(ahead=1).is_ascii_digit() {
      r.at += 1
      span = Some(r.block_int())
    } else if r.has(":::") {
      self.styles.suffix(id, r)
    }
  }
  { id, label, kind, span, }
}

///|
fn BlockDiagram::add_child(
  self : BlockDiagram,
  parent : Int32,
  child : Int32,
) -> Unit {
  if self.blocks[parent].kind is Composite(_, children) {
    children.push(child)
  }
}

///|
fn BlockDiagram::is_within(
  self : BlockDiagram,
  node : Int32,
  group : Int32,
) -> Bool {
  let mut at = self.blocks[node].parent
  while at > 0 {
    if at == group {
      return true
    }
    at = self.blocks[at].parent
  }
  false
}

///|
fn BlockDiagram::leaf_count(self : BlockDiagram) -> Int32 {
  self.blocks[1:].iter().filter(b => !(b.kind is Composite(_, _))).count()
}

///|
fn BlockDiagram::group_count(self : BlockDiagram) -> Int32 {
  self.blocks[1:].iter().filter(b => b.kind is Composite(_, _)).count()
}

///|
fn BlockDiagram::place_or_find(
  self : BlockDiagram,
  it : BlockItem,
) -> Int32 raise Refused {
  if self.index.get(it.id) is Some(i) {
    let b = self.blocks[i]
    if it.label is Some(l) {
      b.label = l
    }
    if it.kind is Some(k) && !(b.kind is Composite(_, _)) {
      b.kind = k
    }
    if it.span is Some(s) {
      b.span = s
    }
    return i
  }
  guard self.leaf_count() < max_nodes else { raise Refused }
  let parent = self.open.last().unwrap()
  let i = self.blocks.length()
  self.index[it.id] = i
  self.blocks.push({
    id: it.id,
    label: it.label.unwrap_or(flow_label(it.id)),
    kind: it.kind.unwrap_or(Item(Rect)),
    span: it.span.unwrap_or(1),
    parent,
  })
  self.add_child(parent, i)
  i
}

///|
fn read_block(r : Reader) -> BlockDiagram raise Refused {
  guard r.take("block-beta") || r.take("block") else { raise Refused }
  r.blanks()
  guard r.is_done() else { raise Refused }
  let root : BlockNode = {
    id: "",
    label: "",
    kind: Composite(None, []),
    span: 1,
    parent: -1,
  }
  let d : BlockDiagram = {
    blocks: [root],
    edges: [],
    index: Map([]),
    open: [0],
    styles: Styles::new(),
  }
  for ;; {
    r.run(c => is_blank(c) || c is ('\n' | ';')) |> ignore
    guard r.at < r.text.length() else { break }
    let start = r.at
    let word = r.id()
    let next = r.peek()
    let boundary = r.is_done() || is_blank(next)
    match word {
      "accTitle" | "accDescr" =>
        if r.skip_told(brace=word == "accDescr") {
          continue
        }
      "style" | "classDef" | "linkStyle" | "class" | "click" if is_blank(next) => {
        r.blanks()
        let mut line = r.statement()
        if word == "classDef" && line.has_prefix("DEFAULT ") {
          line = "default " + line[8:].to_owned()
        }
        d.styles.read(word.to_lower(), line)
        continue
      }
      "columns" if is_blank(next) => {
        r.blanks()
        let cols = if r.take("auto") && (r.is_done() || is_blank(r.peek())) {
          None
        } else {
          let n = r.block_int()
          guard r.is_done() || is_blank(r.peek()) else { raise Refused }
          Some(n)
        }
        let g = d.open.last().unwrap()
        if d.blocks[g].kind is Composite(_, children) {
          d.blocks[g].kind = Composite(cols, children)
        }
        continue
      }
      "end" if boundary => {
        guard d.open.length() > 1 else { raise Refused }
        d.open.pop() |> ignore
        continue
      }
      "space" if boundary || next == ':' => {
        let count = if r.take(":") {
          let n = r.block_int()
          guard r.is_done() || is_blank(r.peek()) else { raise Refused }
          n
        } else {
          1
        }
        let parent = d.open.last().unwrap()
        for _ in 0..<count {
          guard d.leaf_count() < max_nodes else { raise Refused }
          let idx = d.blocks.length()
          d.blocks.push({ id: "", label: "", kind: Space, span: 1, parent, })
          d.add_child(parent, idx)
        }
        continue
      }
      "block" if boundary || next == ':' => {
        guard d.open.length() <= max_depth && d.group_count() < max_groups else {
          raise Refused
        }
        let parent = d.open.last().unwrap()
        let (id, label, span) = if r.take(":") {
          r.blanks()
          let p0 = r.at
          if r.peek().is_ascii_digit() {
            let n = r.block_int()
            if r.is_done() || is_blank(r.peek()) {
              ("", "", n)
            } else {
              r.at = p0
              let it = d.read_item(r)
              guard it.kind is (None | Some(Item(Rect))) else { raise Refused }
              (it.id, it.label.unwrap_or(""), it.span.unwrap_or(1))
            }
          } else {
            let it = d.read_item(r)
            guard it.kind is (None | Some(Item(Rect))) else { raise Refused }
            (it.id, it.label.unwrap_or(""), it.span.unwrap_or(1))
          }
        } else {
          ("", "", 1)
        }
        guard id == "" || !d.index.contains(id) else { raise Refused }
        let idx = d.blocks.length()
        if id != "" {
          d.index[id] = idx
        }
        d.blocks.push({ id, label, kind: Composite(None, []), span, parent, })
        d.add_child(parent, idx)
        d.open.push(idx)
        continue
      }
      _ => ()
    }
    r.at = start
    let first = d.read_item(r)
    if r.link() is Some(first_link) {
      let mut from = d.place_or_find(first)
      let mut cur_link : Edge? = Some(first_link)
      while cur_link is Some(link) {
        guard link.label.length() <= max_label else { raise Refused }
        r.run(c => is_blank(c) || c == '\n') |> ignore
        let target = d.read_item(r)
        let to = d.place_or_find(target)
        guard from != to &&
          !d.is_within(from, to) &&
          !d.is_within(to, from) &&
          d.edges.length() < max_links else {
          raise Refused
        }
        d.edges.push({ ..link, from, to, label: flow_label(link.label), })
        from = to
        cur_link = r.link()
      }
    } else {
      d.place_or_find(first) |> ignore
    }
  }
  guard d.open.length() == 1 && d.blocks.length() > 1 else { raise Refused }
  let has_visible = d.blocks[1:].iter().any(b => !(b.kind is Space))
  guard has_visible else { raise Refused }
  d
}

///|
fn block_arrow_poly(dirs : Int32, b : Box) -> (Array[(Double, Double)], Bool) {
  let { x, y, w, h, } = b
  let (cx, cy) = (x + w / 2.0, y + h / 2.0)
  let horiz = (dirs & 3) != 0
  let vert = (dirs & 12) != 0
  if horiz && !vert {
    let head = (h * 0.45).min(w * 0.38)
    let sh = h * 0.28
    let pts = match dirs {
      1 =>
        [
          (x, cy - sh),
          (x + w - head, cy - sh),
          (x + w - head, y),
          (x + w, cy),
          (x + w - head, y + h),
          (x + w - head, cy + sh),
          (x, cy + sh),
        ]
      2 =>
        [
          (x, cy),
          (x + head, y),
          (x + head, cy - sh),
          (x + w, cy - sh),
          (x + w, cy + sh),
          (x + head, cy + sh),
          (x + head, y + h),
        ]
      _ =>
        [
          (x, cy),
          (x + head, y),
          (x + head, cy - sh),
          (x + w - head, cy - sh),
          (x + w - head, y),
          (x + w, cy),
          (x + w - head, y + h),
          (x + w - head, cy + sh),
          (x + head, cy + sh),
          (x + head, y + h),
        ]
    }
    (pts, true)
  } else if vert && !horiz {
    let head = (w * 0.45).min(h * 0.38)
    let sw = w * 0.28
    let pts = match dirs {
      8 =>
        [
          (cx - sw, y),
          (cx + sw, y),
          (cx + sw, y + h - head),
          (x + w, y + h - head),
          (cx, y + h),
          (x, y + h - head),
          (cx - sw, y + h - head),
        ]
      4 =>
        [
          (cx, y),
          (x + w, y + head),
          (cx + sw, y + head),
          (cx + sw, y + h),
          (cx - sw, y + h),
          (cx - sw, y + head),
          (x, y + head),
        ]
      _ =>
        [
          (cx, y),
          (x + w, y + head),
          (cx + sw, y + head),
          (cx + sw, y + h - head),
          (x + w, y + h - head),
          (cx, y + h),
          (x, y + h - head),
          (cx - sw, y + h - head),
          (cx - sw, y + head),
          (x, y + head),
        ]
    }
    (pts, false)
  } else {
    let pts = match dirs {
      9 =>
        [(x, y + h * 0.2), (x + w * 0.8, y), (x + w, y + h), (x, y + h * 0.8)]
      5 =>
        [(x, y + h * 0.2), (x + w, y), (x + w * 0.8, y + h), (x, y + h * 0.8)]
      10 =>
        [
          (x + w * 0.2, y),
          (x + w, y + h * 0.2),
          (x + w, y + h * 0.8),
          (x, y + h),
        ]
      6 =>
        [
          (x, y),
          (x + w, y + h * 0.2),
          (x + w, y + h * 0.8),
          (x + w * 0.2, y + h),
        ]
      _ => [(cx, y), (x + w, cy), (cx, y + h), (x, cy)]
    }
    (pts, true)
  }
}

///|
fn box_overlaps(a : Box, b : Box) -> Bool {
  a.x + 0.01 < b.x + b.w &&
  b.x + 0.01 < a.x + a.w &&
  a.y + 0.01 < b.y + b.h &&
  b.y + 0.01 < a.y + a.h
}

///|
fn segment_enters_shrunk(
  p0 : (Double, Double),
  p1 : (Double, Double),
  b : Box,
) -> Bool {
  guard b.w > 2.0 && b.h > 2.0 else { return false }
  let (x0, y0, x1, y1) = (
    b.x + 1.0,
    b.y + 1.0,
    b.x + b.w - 1.0,
    b.y + b.h - 1.0,
  )
  let (dx, dy) = (p1.0 - p0.0, p1.1 - p0.1)
  let mut t0 = 0.0
  let mut t1 = 1.0
  for
    pq in [(-dx, p0.0 - x0), (dx, x1 - p0.0), (-dy, p0.1 - y0), (dy, y1 - p0.1)] {
    let (p, q) = pq
    if p.abs() < 1.0e-9 {
      if q <= 0.0 {
        return false
      }
    } else {
      let r = q / p
      if p < 0.0 {
        t0 = t0.max(r)
      } else {
        t1 = t1.min(r)
      }
      if t0 >= t1 {
        return false
      }
    }
  }
  t0 < t1
}

///|
fn dedup_route_pts(raw : Array[(Double, Double)]) -> Array[(Double, Double)] {
  let out : Array[(Double, Double)] = []
  for pt in raw {
    if out.last() is Some(prev) &&
      (prev.0 - pt.0).abs() + (prev.1 - pt.1).abs() < 0.01 {
      continue
    }
    out.push(pt)
  }
  out
}

///|
fn route_hits(
  pts : Array[(Double, Double)],
  obstacles : Array[Box],
) -> Array[Box] {
  let hit : Array[Box] = []
  for b in obstacles {
    for j in 0..<(pts.length() - 1) {
      if segment_enters_shrunk(pts[j], pts[j + 1], b) {
        hit.push(b)
        break
      }
    }
  }
  hit
}

///|
fn route_length(pts : Array[(Double, Double)]) -> Double {
  let mut total = 0.0
  for j in 0..<(pts.length() - 1) {
    let (dx, dy) = (pts[j + 1].0 - pts[j].0, pts[j + 1].1 - pts[j].1)
    total += (dx * dx + dy * dy).sqrt()
  }
  total
}

///|
fn lane_pts(
  ba : Box,
  bb : Box,
  lane : Double,
  vert : Bool,
) -> Array[(Double, Double)] {
  let tr = (b : Box) => if vert { b } else { box(b.y, b.x, b.h, b.w) }
  let flip = (p : (Double, Double)) => if vert { p } else { (p.1, p.0) }
  let (a, b) = (tr(ba), tr(bb))
  let (ca, cb) = (
    (a.x + a.w / 2.0, a.y + a.h / 2.0),
    (b.x + b.w / 2.0, b.y + b.h / 2.0),
  )
  let raw : Array[(Double, Double)] = []
  if lane >= a.x + 2.0 &&
    lane <= a.x + a.w - 2.0 &&
    (cb.1 >= a.y + a.h || cb.1 <= a.y) {
    raw.push((lane, if cb.1 >= ca.1 { a.y + a.h } else { a.y }))
  } else {
    raw.push((if lane < a.x { a.x } else { a.x + a.w }, ca.1))
    raw.push((lane, ca.1))
  }
  let py = raw.last().unwrap().1
  if lane >= b.x + 2.0 &&
    lane <= b.x + b.w - 2.0 &&
    (py <= b.y || py >= b.y + b.h) {
    raw.push((lane, if py <= b.y { b.y } else { b.y + b.h }))
  } else {
    raw.push((lane, cb.1))
    raw.push((if lane < b.x { b.x } else { b.x + b.w }, cb.1))
  }
  dedup_route_pts(raw.map(flip))
}

///|
fn clip_box_border(b : Box, toward : (Double, Double)) -> (Double, Double) {
  let (cx, cy) = (b.x + b.w / 2.0, b.y + b.h / 2.0)
  let (dx, dy) = (toward.0 - cx, toward.1 - cy)
  if dx.abs() < 0.001 && dy.abs() < 0.001 {
    return (cx, cy)
  }
  let hw = (b.w / 2.0).max(0.5)
  let hh = (b.h / 2.0).max(0.5)
  let tx = if dx.abs() > 0.001 { hw / dx.abs() } else { 1.0e9 }
  let ty = if dy.abs() > 0.001 { hh / dy.abs() } else { 1.0e9 }
  let t = tx.min(ty)
  (cx + dx * t, cy + dy * t)
}

///|
fn BlockDiagram::diagram(
  self : BlockDiagram,
  say : (Said) -> String,
) -> Diagram {
  let n = self.blocks.length()
  // Sort drawn (non-space) blocks outer-to-inner so group fills sit under their children.
  let layers : Array[(Int32, Int32)] = []
  for i in 1..<n {
    let b = self.blocks[i]
    guard !(b.kind is Space) else { continue }
    let depth = if b.kind is Composite(_, _) {
      let mut d = 0
      let mut at = b.parent
      while at > 0 {
        d += 1
        at = self.blocks[at].parent
      }
      d
    } else {
      max_depth + 1
    }
    layers.push((depth, i))
  }
  layers.sort()
  let box_of : Map[Int32, Int32] = Map([])
  for k, pair in layers {
    box_of[pair.1] = k
  }
  let shown = self.edges.filter(e => !(e.pen is Hidden))
  let said_links : Array[Array[NodeLink]] = Array::makei(n, _ => [])
  let spoken_name = (i : Int32) => {
    let b = self.blocks[i]
    if b.label != "" {
      b.label
    } else if b.id != "" {
      b.id
    } else {
      "block"
    }
  }
  for e in shown {
    let way = e.way()
    if !(way is To && e.end is Plain) {
      said_links[e.from].push({ node: spoken_name(e.to), label: e.label, way, })
    }
    if !(way is To && e.start is Plain) {
      said_links[e.to].push({ node: spoken_name(e.from), label: e.label, way, })
    }
  }
  // Remap style index from block_idx to drawn slot `k` so `texts[k]` and `boxes[k]` share index `k`.
  let slot_index : Map[String, Int32] = Map([])
  for name, idx in self.index {
    if box_of.get(idx) is Some(k) {
      slot_index[name] = k
    }
  }
  let slot_layers = Array::makei(layers.length(), k => (layers[k].0, k))
  let texts : Array[Label] = layers.map(pair => {
    let i = pair.1
    let b = self.blocks[i]
    let is_group = b.kind is Composite(_, _)
    let said = if is_group && b.label == "" && said_links[i].is_empty() {
      ""
    } else {
      say(Node(spoken_name(i), said_links[i]))
    }
    {
      text: b.label,
      size: if is_group {
        12.0
      } else {
        13.0
      },
      muted: is_group,
      width: if is_group {
        280.0
      } else {
        180.0
      },
      said,
      within: -1,
    }
  })
  let named = self.edges.map(e => {
    guard e.label != "" && !(e.pen is Hidden) else { return -1 }
    texts.push({
      text: e.label,
      size: 12.0,
      muted: true,
      width: 160.0,
      said: "",
      within: -1,
    })
    texts.length() - 1
  })
  let pens = self.styles.resolve(slot_index, slot_layers, named)
  for k, pair in layers {
    let b = self.blocks[pair.1]
    if b.kind is Composite(_, _) &&
      self.styles.labels.get(k) is Some(ink) &&
      (ink.fill is Some(_) || ink.color is Some(_)) {
      texts[k] = { ..texts[k], muted: false, }
    }
    if b.kind is Item(shape) &&
      shape.open_label() &&
      self.styles.labels.get(k) is Some(ink) {
      self.styles.labels[k] = { ..ink, fill: None, color: None, }
    }
  }
  // Precompute wrapped rows for every Composite group (including root 0).
  let group_cols = Array::make(n, 1)
  let group_rows : Array[Array[Array[(Int32, Int32, Int32)]]] = Array::makei(
    n,
    _ => [],
  )
  for i in 0..<n {
    if self.blocks[i].kind is Composite(cols_opt, children) {
      let sum_span = children.fold(init=0, (a, c) => a + self.blocks[c].span)
      let cols = match cols_opt {
        Some(c) => c.min(sum_span.max(1))
        None => sum_span.max(1)
      }
      group_cols[i] = cols
      let rows : Array[Array[(Int32, Int32, Int32)]] = []
      let mut cur : Array[(Int32, Int32, Int32)] = []
      let mut at = 0
      for c in children {
        let sp = self.blocks[c].span.min(cols)
        if at > 0 && at + sp > cols {
          rows.push(cur)
          cur = []
          at = 0
        }
        cur.push((c, at, sp))
        at += sp
      }
      if !cur.is_empty() {
        rows.push(cur)
      }
      group_rows[i] = rows
    }
  }
  let d = self
  let place : (Array[(Double, Double)]) -> Placed raise Refused = sizes => {
    let mut max_ew = 0.0
    let mut max_eh = 0.0
    for idx in named {
      if idx >= 0 {
        max_ew = max_ew.max(sizes[idx].0)
        max_eh = max_eh.max(sizes[idx].1)
      }
    }
    let col_gap = if shown.is_empty() {
      10.0
    } else if max_ew > 0.0 {
      (max_ew + 24.0).min(120.0)
    } else {
      18.0
    }
    let row_gap = if shown.is_empty() {
      10.0
    } else if max_eh > 0.0 {
      max_eh + 24.0
    } else {
      28.0
    }
    let gpad = 12.0
    let nat_w = Array::make(n, 0.0)
    let nat_h = Array::make(n, 0.0)
    let head_h = Array::make(n, 0.0)
    letrec measure = (i : Int32) => {
      let b = d.blocks[i]
      let lsize = box_of.get(i).map_or((0.0, 0.0), k => sizes[k])
      match b.kind {
        Space => {
          nat_w[i] = 0.0
          nat_h[i] = 0.0
        }
        Item(shape) => {
          let (w, h) = shape.around(lsize.0, lsize.1)
          nat_w[i] = w
          nat_h[i] = h
        }
        BlockArrow(dirs) => {
          let horiz = (dirs & 3) != 0
          let vert = (dirs & 12) != 0
          let (w, h) = if horiz && !vert {
            (lsize.0 + 56.0, (lsize.1 + 22.0).max(34.0))
          } else if vert && !horiz {
            ((lsize.0 + 30.0).max(42.0), lsize.1 + 48.0)
          } else {
            (lsize.0 + 56.0, lsize.1 + 44.0)
          }
          nat_w[i] = w
          nat_h[i] = h
        }
        Composite(_, _) => {
          let cols = group_cols[i]
          let rows = group_rows[i]
          let mut cell = 0.0
          let mut total_h = 0.0
          for row in rows {
            let mut rh = 0.0
            for item in row {
              let (c, _, sp) = item
              measure(c)
              if !(d.blocks[c].kind is Space) {
                let need = (nat_w[c] - (sp - 1).to_double() * col_gap) /
                  sp.to_double()
                cell = cell.max(need)
                rh = rh.max(nat_h[c])
              }
            }
            if rh == 0.0 {
              rh = 24.0
            }
            total_h += rh
          }
          if !rows.is_empty() {
            total_h += (rows.length() - 1).to_double() * row_gap
          } else {
            cell = 48.0
            total_h = 28.0
          }
          let grid_w = cols.to_double() * cell +
            (cols - 1).to_double() * col_gap
          if i == 0 {
            nat_w[i] = grid_w + 4.0
            nat_h[i] = total_h + 4.0
          } else {
            let hh = if b.label != "" { lsize.1 + 10.0 } else { 0.0 }
            head_h[i] = hh
            let min_title_w = if b.label != "" {
              lsize.0 + 2.0 * gpad
            } else {
              0.0
            }
            nat_w[i] = (grid_w + 2.0 * gpad).max(min_title_w)
            nat_h[i] = hh + total_h + 2.0 * gpad
          }
        }
      }
    }
    measure(0)
    let rects = Array::make(n, box(0.0, 0.0, 0.0, 0.0))
    letrec assign = (i : Int32, r : Box) => {
      rects[i] = r
      guard d.blocks[i].kind is Composite(_, _) else { return }
      let cols = group_cols[i]
      let rows = group_rows[i]
      let pad = if i == 0 { 2.0 } else { gpad }
      let inner_w = (r.w - 2.0 * pad).max(1.0)
      let cell = ((inner_w - (cols - 1).to_double() * col_gap) /
      cols.to_double()).max(1.0)
      let content_h = rows.fold(init=0.0, (acc, row) => {
          let rh = row.fold(init=0.0, (m, it) => m.max(nat_h[it.0]))
          acc + (if rh == 0.0 { 24.0 } else { rh })
        }) +
        (rows.length() - 1).max(0).to_double() * row_gap
      let avail_h = (r.h - 2.0 * pad - head_h[i]).max(content_h)
      let mut y = r.y + pad + head_h[i] + (avail_h - content_h) / 2.0
      for row in rows {
        let mut rh = row.fold(init=0.0, (m, it) => m.max(nat_h[it.0]))
        if rh == 0.0 {
          rh = 24.0
        }
        for item in row {
          let (c, at, sp) = item
          let x = r.x + pad + at.to_double() * (cell + col_gap)
          let w = sp.to_double() * cell + (sp - 1).to_double() * col_gap
          assign(c, box(x, y, w, rh))
        }
        y += rh + row_gap
      }
    }
    assign(0, box(0.0, 0.0, nat_w[0], nat_h[0]))
    let frame = (i : Int32) => {
      let r = rects[i]
      match d.blocks[i].kind {
        Item(Circle | Outline("double")) => {
          let side = nat_w[i].min(r.w).min(r.h)
          box(r.x + (r.w - side) / 2.0, r.y + (r.h - side) / 2.0, side, side)
        }
        BlockArrow(dirs) => {
          let horiz = (dirs & 3) != 0
          let vert = (dirs & 12) != 0
          let w = if horiz { r.w } else { nat_w[i].min(r.w) }
          let h = if vert { r.h } else { nat_h[i].min(r.h) }
          box(r.x + (r.w - w) / 2.0, r.y + (r.h - h) / 2.0, w, h)
        }
        _ => r
      }
    }
    let boxes = layers.map(pair => frame(pair.1))
    let middles : Array[(Double, Double)] = layers.mapi((k, pair) => {
      let i = pair.1
      let b = boxes[k]
      let lsize = sizes[k]
      match d.blocks[i].kind {
        Composite(_, _) => (b.x + b.w / 2.0, b.y + 7.0 + lsize.1 / 2.0)
        Item(Cylinder) => (b.x + b.w / 2.0, b.y + b.h / 2.0 + 4.0)
        Item(Symbol(_, _, sh, top)) =>
          (
            b.x + b.w / 2.0,
            if top {
              b.y + b.h / 2.0 - sh / 2.0
            } else {
              b.y + b.h / 2.0 + sh / 2.0
            },
          )
        Item(Outline("tri")) => (b.x + b.w / 2.0, b.y + b.h * 0.75)
        Item(Outline("flip")) => (b.x + b.w / 2.0, b.y + b.h * 0.25)
        Item(Outline("stack" | "docs")) =>
          (b.x + b.w / 2.0 - 5.0, b.y + b.h / 2.0 + 3.0)
        Item(Outline("div" | "pane" | "disk" | "slope")) =>
          (b.x + b.w / 2.0, b.y + b.h / 2.0 + 6.0)
        _ => (b.x + b.w / 2.0, b.y + b.h / 2.0)
      }
    })
    let leaf_boxes : Array[Box] = []
    for k, pair in layers {
      if !(d.blocks[pair.1].kind is Composite(_, _)) {
        leaf_boxes.push(boxes[k])
      }
    }
    let taken_labels : Array[Box] = []
    for k in 0..<layers.length() {
      let (w, h) = sizes[k]
      if w > 0.0 && h > 0.0 {
        let (mx, my) = middles[k]
        taken_labels.push(box(mx - w / 2.0, my - h / 2.0, w, h))
      }
    }
    let mut width = nat_w[0]
    let mut height = nat_h[0]
    let routes : Array[Array[Curve]] = []
    let edge_middles : Array[(Int32, (Double, Double))] = []
    for ei, e in d.edges {
      if e.pen is Hidden {
        routes.push([])
        continue
      }
      let ba = frame(e.from)
      let bb = frame(e.to)
      let ca = (ba.x + ba.w / 2.0, ba.y + ba.h / 2.0)
      let cb = (bb.x + bb.w / 2.0, bb.y + bb.h / 2.0)
      let obstacles : Array[Box] = []
      for k, pair in layers {
        let m = pair.1
        if m != e.from &&
          m != e.to &&
          !d.is_within(e.from, m) &&
          !d.is_within(e.to, m) &&
          !d.is_within(m, e.from) &&
          !d.is_within(m, e.to) {
          obstacles.push(boxes[k])
        }
      }
      let (ew, eh) = if named[ei] >= 0 { sizes[named[ei]] } else { (0.0, 0.0) }
      let direct = dedup_route_pts([
        clip_box_border(ba, cb),
        clip_box_border(bb, ca),
      ])
      let first_hits = route_hits(direct, obstacles)
      let mut best_pts = direct
      if !first_hits.is_empty() {
        let mut best_hits = first_hits.length()
        let mut best_len = route_length(direct)
        let (ux0, uy0, ux1, uy1) = first_hits[1:].fold(
          init=(
            first_hits[0].x,
            first_hits[0].y,
            first_hits[0].x + first_hits[0].w,
            first_hits[0].y + first_hits[0].h,
          ),
          (u, hb) => {
            (
              u.0.min(hb.x),
              u.1.min(hb.y),
              u.2.max(hb.x + hb.w),
              u.3.max(hb.y + hb.h),
            )
          },
        )
        let hx = (col_gap / 2.0).max(
          if named[ei] >= 0 {
            ew / 2.0 + 8.0
          } else {
            0.0
          },
        )
        let hy = (row_gap / 2.0).max(
          if named[ei] >= 0 {
            eh / 2.0 + 8.0
          } else {
            0.0
          },
        )
        for
          spec in [
            (ux0 - hx, true),
            (ux1 + hx, true),
            (uy0 - hy, false),
            (uy1 + hy, false),
          ] {
          if spec.0 >= 2.0 {
            let pts = lane_pts(ba, bb, spec.0, spec.1)
            if pts.length() >= 2 {
              let (hc, len) = (
                route_hits(pts, obstacles).length(),
                route_length(pts),
              )
              if hc < best_hits || (hc == best_hits && len < best_len) {
                best_pts = pts
                best_hits = hc
                best_len = len
              }
            }
          }
        }
      }
      let path : Array[Curve] = []
      for pt in best_pts {
        width = width.max(pt.0 + 6.0)
        height = height.max(pt.1 + 6.0)
      }
      for j in 0..<(best_pts.length() - 1) {
        path.push(straight(best_pts[j], best_pts[j + 1]))
      }
      routes.push(path)
      if named[ei] >= 0 {
        let mut mid = (ca.0, ca.1)
        let mut best_seg = -1.0
        for j in 0..<(best_pts.length() - 1) {
          let (p0, p1) = (best_pts[j], best_pts[j + 1])
          let seg_len = ((p1.0 - p0.0) * (p1.0 - p0.0) +
          (p1.1 - p0.1) * (p1.1 - p0.1)).sqrt()
          if seg_len > best_seg {
            best_seg = seg_len
            mid = ((p0.0 + p1.0) / 2.0, (p0.1 + p1.1) / 2.0)
          }
        }
        let candidates = [
          mid,
          (mid.0, mid.1 - eh - 6.0),
          (mid.0, mid.1 + eh + 6.0),
          (mid.0 + ew / 2.0 + 10.0, mid.1),
          (mid.0 - ew / 2.0 - 10.0, mid.1),
          (mid.0, mid.1 - 2.0 * eh - 10.0),
          (mid.0, mid.1 + 2.0 * eh + 10.0),
        ]
        let mut chosen = (mid.0.max(ew / 2.0 + 2.0), mid.1.max(eh / 2.0 + 2.0))
        let mut placed_ok = false
        for avoid_leaves in [true, false] {
          if placed_ok {
            break
          }
          for cand in candidates {
            let cx = cand.0.max(ew / 2.0 + 2.0)
            let cy = cand.1.max(eh / 2.0 + 2.0)
            let cb_box = box(cx - ew / 2.0, cy - eh / 2.0, ew, eh)
            let hits_leaf = avoid_leaves &&
              leaf_boxes.any(lb => box_overlaps(lb, cb_box))
            if !hits_leaf &&
              !taken_labels.any(prev => box_overlaps(prev, cb_box)) {
              chosen = (cx, cy)
              placed_ok = true
              break
            }
          }
        }
        taken_labels.push(box(chosen.0 - ew / 2.0, chosen.1 - eh / 2.0, ew, eh))
        width = width.max(chosen.0 + ew / 2.0 + 4.0)
        height = height.max(chosen.1 + eh / 2.0 + 4.0)
        middles.push(chosen)
        edge_middles.push((ei, chosen))
      }
    }
    let strokes = (p : @widgets.Palette) => {
      let out : Array[@engine.Stroke] = []
      for k, pair in layers {
        let i = pair.1
        let b = boxes[k]
        let ink = d.styles.labels.get(k).unwrap_or(theme)
        match d.blocks[i].kind {
          Item(shape) => {
            let tmp : Node = {
              label: d.blocks[i].label,
              shape,
              parent: -1,
              group: false,
              flow: None,
            }
            ink.draw(tmp, b, p, out)
          }
          Composite(_, _) =>
            if ink.dash is Some(_) {
              let tmp : Node = {
                label: d.blocks[i].label,
                shape: Rect,
                parent: -1,
                group: true,
                flow: None,
              }
              ink.draw(tmp, b, p, out)
            }
          BlockArrow(dirs) => {
            let colors = ink.palette(p)
            let (pts, cols) = block_arrow_poly(dirs, b)
            let rim : Array[@engine.Stroke] = []
            for j, pt in pts {
              let nxt = pts[(j + 1) % pts.length()]
              rim.push(
                @engine.Stroke::line(
                  pt.0,
                  pt.1,
                  nxt.0,
                  nxt.1,
                  width=1.0,
                  color=colors.text_muted,
                ).round_ends(),
              )
            }
            fill_sides(rim, cols, colors.bg_input, out)
            if ink.dash is Some((dash, gap)) {
              out.append(@engine.dash_route(rim, dash, gap))
            } else {
              out.append(rim)
            }
          }
          Space => ()
        }
      }
      for ei, e in d.edges {
        if !(e.pen is Hidden) {
          e.draw(routes[ei], p.text_muted, out, ink=pens[ei])
        }
      }
      for pair in edge_middles {
        let (ei, (lx, ly)) = pair
        let (ew, eh) = sizes[named[ei]]
        if ew > 0.0 {
          let bg = pens[ei].fill.unwrap_or(p.bg_surface)
          out.push(
            @engine.Stroke::line(
              lx - ew / 2.0 - 4.0,
              ly,
              lx + ew / 2.0 + 4.0,
              ly,
              width=eh + 2.0,
              color=bg,
            ),
          )
        }
      }
      out
    }
    Placed::{ width, height, boxes, middles, strokes, behind: _ => [], }
  }
  let paints = layers.mapi((k, pair) => {
    let b = self.blocks[pair.1]
    let depth = pair.0
    (p : @widgets.Palette, bx : Box) => {
      let ink = self.styles.labels.get(k).unwrap_or(theme)
      let paint = match b.kind {
        Item(shape) => shape.paint(ink.palette(p), bx)
        Composite(_, _) =>
          {
            ..@engine.PaintStyle::default(),
            bg: ink.fill.unwrap_or(
              if depth % 2 == 0 {
                p.bg_hover
              } else {
                p.bg_surface
              },
            ),
            border_color: ink.stroke.unwrap_or(p.border),
            radius: @nb.Corners::all(6.0),
          }
        _ => @engine.PaintStyle::default()
      }
      if ink.dash is Some(_) {
        { ..paint, border_color: @nb.Color::transparent(), }
      } else {
        paint
      }
    }
  })
  let leaf_blocks = layers
    .iter()
    .filter(pair => !(self.blocks[pair.1].kind is Composite(_, _)))
    .count()
  let count = if leaf_blocks > 0 { leaf_blocks } else { layers.length() }
  let said = say(Blocks(blocks=count, links=shown.length()))
  { said, texts, groups: [], paints, place, }
}
