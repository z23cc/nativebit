///|
pub(all) struct Flow {
  source : Int32
  target : Int32
  value : Double
}

///|
pub fn sankey_mark(links : Array[Flow], color? : (Int32) -> @nb.Color) -> Mark {
  mark(Sankey(links), _ => None, color?)
}

///|
pub fn treemap_mark(
  value : Value,
  parent~ : (Int32) -> Int32? = _ => None,
  color? : (Int32) -> @nb.Color,
) -> Mark {
  mark(Treemap(parent), value, color?)
}

///|
pub fn sankey(rows : Int32, links : Array[Flow]) -> Plot {
  plot(rows, [sankey_mark(links)])
}

///|
pub fn treemap(
  rows : Int32,
  value : Value,
  parent~ : (Int32) -> Int32? = _ => None,
) -> Plot {
  plot(rows, [treemap_mark(value, parent~)])
}

///|
fn Frame::block(
  self : Frame,
  p : Plot,
  i : Int32,
  rect : @vector.VectorRect,
  color : @nb.Color,
  target : Target,
) -> Unit {
  guard rect.w > 0 && rect.h > 0 else { return }
  let path = @vector.Path::new()
  path.rect(rect)
  self.shape(path, color)
  let x = rect.x + rect.w / 2
  let y = rect.y + rect.h / 2
  self.hits.push({
    mark: self.drawing,
    row: i,
    x,
    y,
    w: rect.w,
    h: rect.h,
    color,
    target,
  })
  guard p.label is Some(label) && rect.h >= 18 else { return }
  let text = label(i)
  let w = (self.measure)(text, 11)
  if target is Leaf {
    if rect.w >= w + 8 {
      self.caption(rect.x + 4, y - 8, w, text, ink=contrast(color))
    }
  } else {
    let b = self.box
    let left = rect.x - w - 5
    let right = rect.x + rect.w + 5
    let start = if x > b.x + b.w / 2 { left } else { right }
    if start >= b.x && start + w <= b.x + b.w {
      self.caption(start, y - 8, w, text)
    }
  }
}

///|
/// Sum the leaves first. Cyclic components never reach the synthetic root.
fn Frame::tree(
  self : Frame,
  p : Plot,
  m : Mark,
  parent : (Int32) -> Int32?,
  dark : Bool,
) -> Unit {
  let n = p.rows
  let children : Array[Array[Int32]] = Array::makei(n + 1, _ => [])
  let parents = Array::makei(n, i => {
    if parent(i) is Some(k) && k >= 0 && k < n {
      k
    } else {
      n
    }
  })
  for i, k in parents {
    children[k].push(i)
  }
  let left = children.map(xs => xs.length())
  let total = Array::make(n + 1, 0.0)
  let queue = []
  for i in 0..<n {
    if left[i] == 0 {
      total[i] = positive((m.value)(i))
      queue.push(i)
    }
  }
  for j = 0; j < queue.length(); j = j + 1 {
    let i = queue[j]
    let k = parents[i]
    total[k] += total[i]
    left[k] -= 1
    if k != n && left[k] == 0 {
      queue.push(k)
    }
  }
  let pending = [(n, self.box, self.box.w >= self.box.h)]
  while pending.pop() is Some((group, b, horizontal)) {
    guard total[group] > 0 && finite(total[group]) else { continue }
    let mut offset = 0.0
    for i in children[group] {
      if total[i] <= 0 {
        continue
      }
      let size = (if horizontal { b.w } else { b.h }) *
        (total[i] / total[group])
      let rect = if horizontal {
        { ..b, x: b.x + offset, w: size, }
      } else {
        { ..b, y: b.y + offset, h: size, }
      }
      if children[i].is_empty() {
        self.block(p, i, rect, m.ink(i, dark), Leaf)
      } else {
        pending.push((i, rect, !horizontal))
      }
      offset += size
    }
  }
}

///|
/// Longest-path columns in a DAG. All columns use the same points per unit.
fn Frame::flow(
  self : Frame,
  p : Plot,
  m : Mark,
  links : Array[Flow],
  dark : Bool,
) -> Unit {
  let n = p.rows
  let edges : Array[Array[Flow]] = Array::makei(n, _ => [])
  let incoming = Array::make(n, 0.0)
  let outgoing = Array::make(n, 0.0)
  let degree = Array::make(n, 0)
  for e in links {
    let a = e.source
    let z = e.target
    if a < 0 ||
      z < 0 ||
      a >= n ||
      z >= n ||
      a == z ||
      !finite(e.value) ||
      e.value <= 0 {
      continue
    }
    edges[a].push(e)
    degree[z] += 1
    incoming[z] += e.value
    outgoing[a] += e.value
  }
  let queue = []
  let depth = Array::make(n, 0)
  let mut last = 0
  for i in 0..<n {
    if degree[i] == 0 {
      queue.push(i)
    }
  }
  for j = 0; j < queue.length(); j = j + 1 {
    let i = queue[j]
    for e in edges[i] {
      let z = e.target
      depth[z] = depth[z].max(depth[i] + 1)
      last = last.max(depth[z])
      degree[z] -= 1
      if degree[z] == 0 {
        queue.push(z)
      }
    }
  }
  guard queue.length() == n && last > 0 else { return }
  let b = self.box
  let weights = Array::makei(n, i => incoming[i].max(outgoing[i]))
  let sums = Array::make(last + 1, 0.0)
  let counts = Array::make(last + 1, 0)
  let mut max_count = 1
  for i, v in weights {
    if v > 0 {
      let k = depth[i]
      sums[k] += v
      counts[k] += 1
      max_count = max_count.max(counts[k])
    }
  }
  let gap = 10.0.min(b.h / max_count.to_double() / 3)
  let mut scale = @double.infinity
  for k, v in sums {
    if v > 0 {
      scale = scale.min((b.h - gap * (counts[k] - 1).to_double()) / v)
    }
  }
  guard scale > 0 && finite(scale) else { return }
  let top = Array::makei(last + 1, k => {
    b.y + (b.h - sums[k] * scale - gap * (counts[k] - 1).to_double()) / 2
  })
  let width = 14.0.min(b.w / (last + 1).to_double() / 2)
  let nodes = Array::makei(n, i => {
    let k = depth[i]
    let y = top[k]
    let h = weights[i] * scale
    if weights[i] > 0 {
      top[k] += h + gap
    }
    @vector.VectorRect::{
      x: b.x + (b.w - width) * k.to_double() / last.to_double(),
      y,
      w: width,
      h,
    }
  })
  let start = nodes.map(r => r.y)
  let end = nodes.map(r => r.y)
  for i, list in edges {
    for e in list {
      let j = e.target
      let h = e.value * scale
      let path = @vector.Path::new()
      let a = nodes[i].x + width
      let z = nodes[j].x
      let mid = (a + z) / 2
      let y = start[i]
      let t = end[j]
      path.move_to(a, y)
      path.cubic_to(mid, y, mid, t, z, t)
      path.line_to(z, t + h)
      path.cubic_to(mid, t + h, mid, y + h, a, y + h)
      path.close()
      self.shape(
        path,
        m.ink(i, dark).with_opacity(if dark { 0.19 } else { 0.38 }),
      )
      start[i] += h
      end[j] += h
    }
  }
  for i, r in nodes {
    self.block(p, i, r, m.ink(i, dark), Node)
  }
}
