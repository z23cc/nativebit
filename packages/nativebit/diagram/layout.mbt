///|
/// Which way the ranks follow each other.
priv enum Flow {
  Down
  Up
  Right
  Left
}

///|
/// A node, or a group with other items in it. Sizes are in points. A group is as large as what is in
/// it asks for: its `width` is the least one, and its `height` is what its title takes.
priv struct Item {
  /// The group it is in, or -1.
  parent : Int32
  group : Bool
  width : Double
  height : Double
  flow : Flow?
  /// All of its links end in the middle: of its top and its bottom, and of its left and its right.
  pointed : (Bool, Bool)
  /// How much of its width is left at a quarter of its height, where its links to itself end.
  waist : Double
  /// It lies across the flow: its size is that in a graph that goes down.
  bar : Bool
}

///|
/// A link between two items. The size is that of its label, and 0 without one.
priv struct Link {
  from : Int32
  to : Int32
  /// It is no link but a note of this size, which stands left of `from` at -1 and right of it at 1.
  side : Int32
  width : Double
  height : Double
}

///|
priv struct Box {
  x : Double
  y : Double
  w : Double
  h : Double
}

///|
/// A cubic from the first point to the last.
priv struct Curve {
  a : (Double, Double)
  b : (Double, Double)
  c : (Double, Double)
  d : (Double, Double)
}

///|
/// A link as it runs from its first node to its second, and the middle of its label.
priv struct Route {
  curves : Array[Curve]
  mut label : (Double, Double)
}

///|
priv struct Layout {
  width : Double
  height : Double
  boxes : Array[Box]
  routes : Array[Route]
}

///|
let max_places : Int32 = 5000

///|
let node_gap : Double = 32

///|
/// How far a link goes straight out of a node, so that its mark there points at the node.
let stub : Double = 8

///|
/// Beside a link that passes.
let link_gap : Double = 14

///|
let rank_gap : Double = 40

///|
/// Above and below a rank without nodes.
let label_gap : Double = 24

///|
let group_pad : Double = 16

///|
/// Between the ends of links on one side of a node.
let end_gap : Double = 18

///|
/// The room beside a node for the links that begin and end there. Their labels stand past it.
let loop_width : Double = 26

///|
/// From the border of a group to its title.
let title_top : Double = 7

///|
/// A node of one level, or the place of a link in a rank that it crosses. Sizes and places are those
/// of a graph whose ranks go down.
priv struct Spot {
  item : Int32
  w : Double
  h : Double
  /// What its links to itself and its notes take beside it, and how high they stand at most.
  left : Double
  right : Double
  tall : Double
  mut rank : Int32
  mut at : Int32
  mut x : Double
}

///|
/// A link within one level, from its upper end to its lower.
priv struct Wire {
  link : Int32
  /// Which item each end names, or -1 where the link comes in from above the level or leaves it below.
  mut top : Int32
  mut low : Int32
  /// It goes up.
  mut flip : Bool
  /// Where it is in the route of the link: 0 where both ends are, less towards the first end.
  part : Int32
  /// The spot of each end, and where the link meets it.
  mut upper : Int32
  mut lower : Int32
  mut start : Double
  mut end : Double
  /// The spots it goes through, with those of its ends.
  chain : Array[Int32]
}

///|
fn Wire::new(
  link : Int32,
  top : Int32,
  low : Int32,
  flip : Bool,
  part : Int32,
) -> Wire {
  let (upper, lower, start, end) = (-1, -1, 0.0, 0.0)
  { link, top, low, flip, part, upper, lower, start, end, chain: [], }
}

///|
/// A part of a route, in the coordinates of a group.
priv struct Piece {
  link : Int32
  part : Int32
  group : Int32
  curves : Array[Curve]
  label : (Double, Double)?
}

///|
priv struct Work {
  items : Array[Item]
  links : Array[Link]
  inside : Array[Array[Int32]]
  /// Where each item is among those of its group.
  place : Array[Int32]
  /// The links with both ends in a group, but not both in one group within it.
  levels : Array[Array[Int32]]
  boxes : Array[Box]
  pieces : Array[Piece]
  /// Where a link crosses the border of a group: how far from its middle.
  ports : Map[(Int32, Int32), Double]
  mut places : Int32
}

///|
/// Lays out a graph. No link may lead from a group to an item in it.
///
/// Every group is laid out on its own and is one box in the group around it, so an item is never in
/// a group that it does not belong to. Links bend between the ranks only and pass a rank in a place of
/// their own, so they do not run through nodes.
fn lay_out(
  items : Array[Item],
  links : Array[Link],
  flow~ : Flow,
) -> Layout raise Refused {
  let n = items.length()
  let w : Work = {
    items,
    links,
    inside: Array::makei(n + 1, _ => []),
    place: [],
    levels: Array::makei(n + 1, _ => []),
    boxes: Array::make(n, { x: 0.0, y: 0.0, w: 0.0, h: 0.0, }),
    pieces: [],
    ports: Map([]),
    places: 0,
  }
  // The graph itself is the group -1, kept at the end.
  let slot = group => if group < 0 { n } else { group }
  for i, item in items {
    w.place.push(w.inside[slot(item.parent)].length())
    w.inside[slot(item.parent)].push(i)
  }
  for i, link in links {
    let mut around = items[link.from].parent
    while around >= 0 && w.part_of(link.to, around) < 0 {
      around = items[around].parent
    }
    w.levels[slot(around)].push(i)
  }
  let (width, height) = w.level(-1, flow, [])
  let origin = Array::make(n + 1, (0.0, 0.0))
  for i in 0..<n {
    let mut at = i
    let mut x = 0.0
    let mut y = 0.0
    while at >= 0 {
      x += w.boxes[at].x
      y += w.boxes[at].y
      at = items[at].parent
    }
    origin[i] = (x, y)
  }
  let boxes = w.boxes.mapi((i, b) => { ..b, x: origin[i].0, y: origin[i].1, })
  let routes : Array[Route] = links.map(_ => { curves: [], label: (0.0, 0.0), })
  w.pieces.sort_by_key(piece => piece.part)
  for piece in w.pieces {
    let (dx, dy) = origin[slot(piece.group)]
    let put = (p : (Double, Double)) => (p.0 + dx, p.1 + dy)
    let route = routes[piece.link]
    for c in piece.curves {
      route.curves.push({ a: put(c.a), b: put(c.b), c: put(c.c), d: put(c.d), })
    }
    if piece.label is Some(label) {
      route.label = put(label)
    }
  }
  { width, height, boxes, routes, }
}

///|
/// The item in `group` that is or has `item`, or -1 when it is not in that group.
fn Work::part_of(self : Work, item : Int32, group : Int32) -> Int32 {
  let mut at = item
  while at >= 0 && self.items[at].parent != group {
    at = self.items[at].parent
  }
  at
}

///|
/// Lays out what is in `group` and answers with the size of its box. `into` has the links that cross
/// its border.
fn Work::level(
  self : Work,
  group : Int32,
  flow : Flow,
  into : Array[Wire],
) -> (Double, Double) raise Refused {
  let slot = if group < 0 { self.items.length() } else { group }
  let members = self.inside[slot]
  let find = item => {
    if item < 0 {
      -1
    } else {
      self.place[self.part_of(item, group)]
    }
  }
  let wires : Array[Wire] = []
  let loops : Array[Array[Int32]] = members.map(_ => [])
  for i in self.levels[slot] {
    let link = self.links[i]
    let wire = Wire::new(i, link.from, link.to, false, 0)
    wire.upper = find(wire.top)
    wire.lower = find(wire.low)
    if wire.upper == wire.lower {
      loops[wire.upper].push(i)
    } else {
      wires.push(wire)
    }
  }
  turn_cycles(members.length(), wires)
  for wire in into {
    wire.upper = find(wire.top)
    wire.lower = find(wire.low)
    wires.push(wire)
  }
  let across = flow is (Right | Left)
  let turned = (w : Double, h : Double) => if across { (h, w) } else { (w, h) }
  let spots : Array[Spot] = members.mapi((i, item) => {
    let it = self.items[item]
    let (width, height) = if it.group {
      // It is known now on which side each link comes in.
      let into = []
      for wire in wires {
        for upper in [true, false] {
          let (at, names) = if upper {
            (wire.upper, wire.top)
          } else {
            (wire.lower, wire.low)
          }
          if at == i && names != item {
            let part = wire.part + (if upper == wire.flip { 1 } else { -1 })
            let (top, low) = if upper { (names, -1) } else { (-1, names) }
            into.push(Wire::new(wire.link, top, low, wire.flip, part))
          }
        }
      }
      let flow = if into.is_empty() { it.flow.unwrap_or(flow) } else { flow }
      self.level(item, flow, into)
    } else if it.bar {
      turned(it.width, it.height)
    } else {
      (it.width, it.height)
    }
    let (w, h) = turned(width, height)
    let beside = left => {
      self
      .loop_rooms(loops[i], left, h, across)
      .fold(init=(0.0, 0.0), (all, room) => {
        (all.0.max(loop_width + room.1), all.1 + room.2)
      })
    }
    let (left, right) = (beside(true), beside(false))
    let tall = left.1.max(right.1)
    { item, w, h, left: left.0, right: right.0, tall, rank: 0, at: 0, x: 0.0, }
  })
  let ranks = self.rank(spots, wires, turned)
  let near = self.neighbours(spots, wires)
  order(spots, ranks, wires, near)
  place_ranks(spots, ranks, near)
  self.draw(group, flow, spots, ranks, wires, loops)
}

///|
/// Turns links around until none leads back: those that a walk along the links finds to end at a node
/// it came through.
fn turn_cycles(n : Int32, wires : Array[Wire]) -> Unit {
  let out : Array[Array[Wire]] = Array::makei(n, _ => [])
  for wire in wires {
    out[wire.upper].push(wire)
  }
  // 1 on the way to where the walk is, and 2 when it is done with a node.
  let state = Array::make(n, 0)
  letrec walk = at => {
    state[at] = 1
    for wire in out[at] {
      if state[wire.lower] == 1 {
        let { top, low, upper, lower, .. } = wire
        wire.top = low
        wire.low = top
        wire.upper = lower
        wire.lower = upper
        wire.flip = true
      } else if state[wire.lower] == 0 {
        walk(wire.lower)
      }
    }
    state[at] = 2
  }
  for i in 0..<n {
    if state[i] == 0 {
      walk(i)
    }
  }
}

///|
/// Gives every node a rank below those that lead to it, and every wire a place in each rank it
/// crosses. A label is one of these places, in the middle.
fn Work::rank(
  self : Work,
  spots : Array[Spot],
  wires : Array[Wire],
  turned : (Double, Double) -> (Double, Double),
) -> Array[Array[Int32]] raise Refused {
  let n = spots.length()
  let out : Array[Array[(Int32, Int32)]] = Array::makei(n, _ => [])
  let into : Array[Array[(Int32, Int32)]] = Array::makei(n, _ => [])
  let pairs : Map[(Int32, Int32), Unit] = Map([])
  for wire in wires {
    guard wire.upper >= 0 && wire.lower >= 0 else { continue }
    let link = self.links[wire.link]
    // The second link between two nodes goes beside the first, whichever way they lead.
    let pair = (link.from.min(link.to), link.from.max(link.to))
    let long = link.height > 0 || pairs.contains(pair)
    pairs[pair] = ()
    let least = if long { 2 } else { 1 }
    out[wire.upper].push((wire.lower, least))
    into[wire.lower].push((wire.upper, least))
  }
  let left = into.map(a => a.length())
  let sorted = []
  for i in 0..<n {
    if left[i] == 0 {
      sorted.push(i)
    }
  }
  for k = 0; k < sorted.length(); k = k + 1 {
    for (to, least) in out[sorted[k]] {
      spots[to].rank = spots[to].rank.max(spots[sorted[k]].rank + least)
      left[to] -= 1
      if left[to] == 0 {
        sorted.push(to)
      }
    }
  }
  // Down again to what it leads to, where that makes more links shorter than longer.
  for k = n - 1; k >= 0; k = k - 1 {
    let at = sorted[k]
    if out[at].length() > into[at].length() {
      let mut low = 0x7FFFFFFF
      for (to, least) in out[at] {
        low = low.min(spots[to].rank - least)
      }
      spots[at].rank = low
    }
  }
  let mut last = 0
  for spot in spots {
    last = last.max(spot.rank)
  }
  for wire in wires {
    let first = if wire.upper < 0 { 0 } else { spots[wire.upper].rank + 1 }
    let end = if wire.lower < 0 { last + 1 } else { spots[wire.lower].rank }
    self.places += (end - first).max(0)
    guard self.places <= max_places else { raise Refused }
    if wire.upper >= 0 {
      wire.chain.push(wire.upper)
    }
    for rank in first..<end {
      let link = self.links[wire.link]
      let labelled = wire.part == 0 && rank == (first + end - 1) / 2
      let (w, h) = if labelled {
        turned(link.width, link.height)
      } else {
        (0, 0)
      }
      wire.chain.push(spots.length())
      spots.push({
        item: -1,
        w,
        h,
        left: 0.0,
        right: 0.0,
        tall: 0.0,
        rank,
        at: 0,
        x: 0.0,
      })
    }
    if wire.lower >= 0 {
      wire.chain.push(wire.lower)
    }
  }
  let ranks = Array::makei(last + 1, _ => [])
  for i, spot in spots {
    ranks[spot.rank].push(i)
  }
  ranks
}

///|
/// Another spot in the next rank or the one before: how much it pulls, and where it wants the middle
/// of this one to be from its own.
priv struct Near {
  spot : Int32
  pull : Double
  off : Double
  /// Where the link ends there, as a part of a place in the order.
  part : Double
}

///|
/// What each spot is linked to in the rank above, and in the rank below.
fn Work::neighbours(
  self : Work,
  spots : Array[Spot],
  wires : Array[Wire],
) -> Array[(Array[Near], Array[Near])] {
  let near : Array[(Array[Near], Array[Near])] = spots.map(_ => ([], []))
  for wire in wires {
    for k in 1..<wire.chain.length() {
      let a = wire.chain[k - 1]
      let b = wire.chain[k]
      let port = at => {
        self.ports.get((wire.link, spots[at].item)).unwrap_or(0.0)
      }
      let (from, to) = (port(a), port(b))
      let pull = match (spots[a].item, spots[b].item) {
        (-1, -1) => 40.0
        (-1, _) | (_, -1) => 2.0
        _ => 1.0
      }
      let part = (spot, off : Double) => {
        if off == 0 {
          0.0
        } else {
          off / spots[spot].w
        }
      }
      near[a].1.push({ spot: b, pull, off: to - from, part: part(b, to), })
      near[b].0.push({ spot: a, pull, off: from - to, part: part(a, from), })
    }
  }
  near
}

///|
/// Puts the spots of each rank in the order with the fewest crossings that a few rounds find. In a
/// round each goes to the middle of what it is linked to in the rank before.
fn order(
  spots : Array[Spot],
  ranks : Array[Array[Int32]],
  wires : Array[Wire],
  near : Array[(Array[Near], Array[Near])],
) -> Unit {
  // To begin with, in the order of a walk along the links, so that what hangs together is together.
  let seen = Array::make(spots.length(), false)
  let rows : Array[Array[Int32]] = ranks.map(_ => [])
  letrec walk = at => {
    guard !seen[at] else { return }
    seen[at] = true
    rows[spots[at].rank].push(at)
    for next in near[at].1 {
      walk(next.spot)
    }
  }
  for wire in wires {
    if wire.upper < 0 {
      walk(wire.chain[0])
    }
  }
  for rank in ranks {
    for at in rank {
      walk(at)
    }
  }
  let number = () => {
    for row in rows {
      for k, at in row {
        spots[at].at = k
      }
    }
  }
  number()
  let mut best = rows.map(row => row.copy())
  let mut least = crossings(spots, rows, near)
  for round in 0..<12 {
    guard least > 0 else { break }
    let down = round % 2 == 0
    for k in 1..<rows.length() {
      let row = rows[if down { k } else { rows.length() - 1 - k }]
      let want = row.map(at => {
        let to = if down { near[at].0 } else { near[at].1 }
        let mut sum = 0.0
        for n in to {
          sum += spots[n.spot].at.to_double() + n.part
        }
        if to.is_empty() {
          (spots[at].at.to_double(), at)
        } else {
          (sum / to.length().to_double(), at)
        }
      })
      want.sort_by((a, b) => {
        let by = a.0.compare(b.0)
        if by == 0 {
          spots[a.1].at.compare(spots[b.1].at)
        } else {
          by
        }
      })
      for k, w in want {
        row[k] = w.1
        spots[w.1].at = k
      }
    }
    let now = crossings(spots, rows, near)
    if now < least {
      least = now
      best = rows.map(row => row.copy())
    }
  }
  for r, row in best {
    for k, at in row {
      ranks[r][k] = at
      spots[at].at = k
    }
  }
}

///|
/// How many pairs of links between neighbouring ranks cross.
fn crossings(
  spots : Array[Spot],
  rows : Array[Array[Int32]],
  near : Array[(Array[Near], Array[Near])],
) -> Int32 {
  let mut count = 0
  for r in 0..<(rows.length() - 1) {
    // The lower ends of the links so far.
    let seen = []
    for at in rows[r] {
      let ends = near[at].1.map(n => spots[n.spot].at)
      for end in ends {
        for other in seen {
          if other > end {
            count += 1
          }
        }
      }
      seen.append(ends)
    }
  }
  count
}

///|
/// Moves the spots sideways towards what they are linked to, most of all the links that pass many
/// ranks, so that these are straight. The order and the gaps stay.
fn place_ranks(
  spots : Array[Spot],
  ranks : Array[Array[Int32]],
  near : Array[(Array[Near], Array[Near])],
) -> Unit {
  let mut widest = 0.0
  let widths = ranks.map(row => {
    let mut x = 0.0
    for k, at in row {
      if k > 0 {
        x += space(spots[row[k - 1]], spots[at])
      }
      spots[at].x = x
    }
    widest = widest.max(x)
    x
  })
  for r, row in ranks {
    for at in row {
      spots[at].x += (widest - widths[r]) / 2
    }
  }
  let mut moved = 0.0
  let settle = (row : Array[Int32], up, down) => {
    // The nearest places that keep the gaps: where two wishes clash, both give way together.
    let blocks : Array[(Double, Double, Int32)] = []
    let mut sum = 0.0
    let before = row.mapi((k, at) => {
      if k > 0 {
        sum += space(spots[row[k - 1]], spots[at])
      }
      let mut pull = 0.0
      let mut want = 0.0
      let add = (side : Array[Near]) => {
        for n in side {
          pull += n.pull
          want += n.pull * (spots[n.spot].x + n.off)
        }
      }
      if up {
        add(near[at].0)
      }
      if down {
        add(near[at].1)
      }
      if pull == 0 {
        pull = 0.01
        want = pull * spots[at].x
      }
      let mut block = (want - pull * sum, pull, 1)
      while blocks.last() is Some(last) && last.0 / last.1 > block.0 / block.1 {
        blocks.pop() |> ignore
        block = (block.0 + last.0, block.1 + last.1, block.2 + last.2)
      }
      blocks.push(block)
      sum
    })
    let mut k = 0
    for block in blocks {
      for _ in 0..<block.2 {
        let x = block.0 / block.1 + before[k]
        moved = moved.max((x - spots[row[k]].x).abs())
        spots[row[k]].x = x
        k += 1
      }
    }
  }
  for _ in 0..<6 {
    for r in 1..<ranks.length() {
      settle(ranks[r], true, false)
    }
    for r = ranks.length() - 2; r >= 0; r = r - 1 {
      settle(ranks[r], false, true)
    }
  }
  for _ in 0..<24 {
    moved = 0
    for row in ranks {
      settle(row, true, true)
    }
    guard moved > 0.05 else { break }
  }
}

///|
/// From the middle of a spot to that of the next.
fn space(a : Spot, b : Spot) -> Double {
  let gap = if a.item < 0 || b.item < 0 { link_gap } else { node_gap }
  a.w / 2 + a.right + gap + b.left + b.w / 2
}

///|
/// Writes down the boxes in `group`, the routes in it and where links cross its border, and answers
/// with its size.
fn Work::draw(
  self : Work,
  group : Int32,
  flow : Flow,
  spots : Array[Spot],
  ranks : Array[Array[Int32]],
  wires : Array[Wire],
  loops : Array[Array[Int32]],
) -> (Double, Double) {
  let mut left = 1.0e9
  let mut right = -1.0e9
  for spot in spots {
    left = left.min(spot.x - spot.w / 2 - spot.left)
    right = right.max(spot.x + spot.w / 2 + spot.right)
  }
  // The top and the bottom of each rank.
  let bands : Array[(Double, Double)] = []
  let mut deep = 0.0
  let mut bare = false
  for r, row in ranks {
    let empty = row.all(at => spots[at].item < 0)
    if r > 0 {
      deep += if bare || empty { label_gap } else { rank_gap }
    }
    bare = empty
    let high = row.fold(init=0.0, (h, at) => {
      h.max(spots[at].h).max(spots[at].tall)
    })
    bands.push((deep, deep + high))
    deep += high
  }
  let wide = (right - left).max(0)
  let across = flow is (Right | Left)
  let (w, h) = if across { (deep, wide) } else { (wide, deep) }
  let (pad, title, least) = if group < 0 {
    // Room for half of a line.
    (2.0, 0.0, 0.0)
  } else {
    (group_pad, self.items[group].height, self.items[group].width)
  }
  let crossed = title > 0 &&
    wires.any(wire => {
      (flow is Down && wire.upper < 0) || (flow is Up && wire.lower < 0)
    })
  let head = pad + title + (if crossed { 12.0 } else { 0.0 })
  let box_w = (w + pad * 2).max(least)
  let box_h = h + pad + head
  let dx = (box_w - w) / 2
  let dy = head
  let real = (x : Double, y : Double) => {
    let x = x - left
    match flow {
      Down => (x + dx, y + dy)
      Up => (x + dx, deep - y + dy)
      Right => (y + dx, x + dy)
      Left => (deep - y + dx, x + dy)
    }
  }
  let middle = (spot : Spot) => {
    let (top, bottom) = bands[spot.rank]
    (top + bottom) / 2
  }
  for spot in spots {
    guard spot.item >= 0 else { continue }
    let (x, y) = real(spot.x, middle(spot))
    let (w, h) = if across { (spot.h, spot.w) } else { (spot.w, spot.h) }
    self.boxes[spot.item] = { x: x - w / 2, y: y - h / 2, w, h, }
  }
  self.meet(spots, wires, across)
  // From the first rank to the border before it, and from the last to the one after it.
  let (before, after) = match flow {
    Down => (dy, pad)
    Up => (pad, dy)
    _ => (dx, dx)
  }
  for wire in wires {
    let path : Array[Curve] = []
    let mut label = None
    // Kept when it has no length, too: a route begins and ends with a point.
    let line = (x, from, to) => path.push(straight(real(x, from), real(x, to)))
    // From the border to `to`, or back, with a gap at the title.
    let enter = (x, border : Double, to) => {
      let inner = if border < 0 { 1.0 } else { -1.0 }
      let parts = if crossed &&
        (border < 0) == (flow is Down) &&
        (real(x, 0).0 - box_w / 2).abs() < least / 2 - 8 {
        let far = border + inner * (title_top + title + 2)
        [(border, border + inner * (title_top - 2)), (far, to)]
      } else {
        [(border, to)]
      }
      if border < 0 {
        for part in parts {
          line(x, part.0, part.1)
        }
      } else {
        for part in parts.rev() {
          line(x, part.1, part.0)
        }
      }
    }
    // Where the link is when it leaves the rank before.
    let mut at = (0.0, 0.0)
    for k, s in wire.chain {
      let spot = spots[s]
      let (top, bottom) = bands[spot.rank]
      let half = spot.h / 2
      let is_node = spot.item >= 0
      let first = k == 0 && wire.upper >= 0
      let x = if !is_node {
        spot.x
      } else if first {
        wire.start
      } else {
        wire.end
      }
      if k > 0 {
        let to = if is_node { top - stub } else { top }
        let mid = (to + at.1) / 2
        path.push({
          a: real(at.0, at.1),
          b: real(at.0, mid),
          c: real(x, mid),
          d: real(x, to),
        })
      } else if wire.upper < 0 {
        enter(x, -before, if is_node { -stub } else { 0 })
      }
      at = (x, if is_node { bottom + stub } else { bottom })
      if first {
        line(x, middle(spot) + half, at.1)
      } else if is_node {
        line(x, top - stub, middle(spot) - half)
      } else {
        // The line leaves room for a label.
        line(x, top, middle(spot) - half)
        line(x, middle(spot) + half, bottom)
        if half > 0 {
          label = Some(real(x, middle(spot)))
        }
      }
    }
    if wire.lower < 0 {
      enter(at.0, deep + after, at.1)
    }
    if wire.upper < 0 || wire.lower < 0 {
      let x = if wire.upper < 0 { path[0].a } else { path[path.length() - 1].d }
      self.ports[(wire.link, group)] = if across {
        x.1 - box_h / 2
      } else {
        x.0 - box_w / 2
      }
    }
    if wire.flip {
      turn(path)
    }
    let { link, part, .. } = wire
    self.pieces.push({ link, part, group, curves: path, label, })
  }
  // The links of each node to itself, one below the other beside it, and its notes among them.
  for i, own in loops {
    for left in [false, true] {
      let spot = spots[i]
      let rooms = self.loop_rooms(own, left, spot.h, across)
      let count = rooms.length().to_double()
      let out = if left { -1.0 } else { 1.0 }
      let far = spot.x + out * spot.w / 2 + out * loop_width
      let tall = rooms.fold(init=0.0, (sum, room) => sum + room.2)
      let mut low = middle(spot) - tall / 2
      for k, room in rooms {
        let (link, w, h) = room
        let y = low + h / 2
        low += h
        let meet = (end : Double) => {
          // From the upper quarter of the node to its lower.
          let part = (k.to_double() * 2 + end) / (count * 2 - 1) - 0.5
          let waist = self.items[spot.item].waist
          let half = spot.w / 2 * (1 - (1 - waist) * part.abs() * 2)
          real(spot.x + out * half, middle(spot) + part * spot.h / 2)
        }
        let curve = if self.links[link].side != 0 {
          straight(meet(0.5), real(far, y))
        } else {
          let bend = spot.h / 4 / count + 10
          let (b, c) = (real(far, y - bend), real(far, y + bend))
          { a: meet(0), b, c, d: meet(1), }
        }
        let label = Some(real(far + out * w / 2, y))
        self.pieces.push({ link, part: 0, group, curves: [curve], label, })
      }
    }
  }
  (box_w, box_h)
}

///|
/// The links from a node to itself on one side of it, how wide the label of each is, and how high the
/// link stands with it. Notes have some room between them.
fn Work::loop_rooms(
  self : Work,
  own : Array[Int32],
  left : Bool,
  h : Double,
  across : Bool,
) -> Array[(Int32, Double, Double)] {
  let own = own.filter(i => (self.links[i].side < 0) == left)
  let least = h / 2 / own.length().to_double() + 12
  own.map(i => {
    let { width, height, side, .. } = self.links[i]
    let (w, h) = if across { (height, width) } else { (width, height) }
    (i, w, (if side == 0 { h } else { h + 8 }).max(least))
  })
}

///|
fn straight(a : (Double, Double), d : (Double, Double)) -> Curve {
  let part = t => (a.0 + (d.0 - a.0) * t, a.1 + (d.1 - a.1) * t)
  { a, b: part(1.0 / 3), c: part(2.0 / 3), d, }
}

///|
/// Finds where each wire meets its upper and its lower node: side by side, in the order of what is at
/// the other ends.
fn Work::meet(
  self : Work,
  spots : Array[Spot],
  wires : Array[Wire],
  across : Bool,
) -> Unit {
  let sides : Map[(Int32, Bool), Array[(Double, Int32)]] = Map([])
  let set = (wire : Wire, upper, x) => {
    if upper {
      wire.start = x
    } else {
      wire.end = x
    }
  }
  for i, wire in wires {
    let chain = wire.chain
    for upper in [true, false] {
      let end = if upper { wire.upper } else { wire.lower }
      guard end >= 0 else { continue }
      let spot = spots[end]
      let other = if chain.length() < 2 {
        end
      } else if upper {
        chain[1]
      } else {
        chain[chain.length() - 2]
      }
      let next = spots[other].x
      if self.ports.get((wire.link, spot.item)) is Some(off) {
        set(wire, upper, spot.x + off)
      } else if self.items[spot.item].group {
        // Straight on to the border of a group.
        let far = (spot.w / 2 - group_pad).max(0)
        set(wire, upper, next.clamp(min=spot.x - far, max=spot.x + far))
      } else {
        sides.get_or_init((end, upper), () => []).push((next, i))
      }
    }
  }
  for side, all in sides {
    let spot = spots[side.0]
    all.sort()
    let last = (all.length() - 1).to_double()
    let pointed = self.items[spot.item].pointed
    let step = if last == 0 || (if across { pointed.1 } else { pointed.0 }) {
      0.0
    } else {
      end_gap.min(spot.w * 0.7 / last)
    }
    for k, one in all {
      set(wires[one.1], side.1, spot.x + (k.to_double() - last / 2) * step)
    }
  }
}

///|
/// Turns a path around.
fn turn(path : Array[Curve]) -> Unit {
  path.rev_in_place()
  for k, c in path {
    path[k] = { a: c.d, b: c.c, c: c.b, d: c.a, }
  }
}
