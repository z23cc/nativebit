///|
priv struct SankeyLink {
  from : Int32
  to : Int32
  value : Double
}

///|
priv struct Sankey {
  nodes : Array[String]
  links : Array[SankeyLink]
  cols : Array[Int32]
}

///|
fn Reader::sankey_field(self : Reader, last~ : Bool) -> String raise Refused {
  let out = if self.take("\"") {
    let buf = StringBuilder()
    for ;; {
      guard self.at < self.text.length() else { raise Refused }
      let c = self.peek()
      self.at += 1
      if c == '"' {
        if self.take("\"") {
          buf.write_char('"')
        } else {
          break
        }
      } else {
        buf.write_char(c)
      }
    }
    buf.to_string()
  } else {
    let raw = self.run(c => !(c is (',' | '\n' | '"')))
    guard raw != "" else { raise Refused }
    raw
  }
  if last {
    guard self.at >= self.text.length() || self.peek() == '\n' else {
      raise Refused
    }
  } else {
    guard self.take(",") else { raise Refused }
  }
  out
}

///|
fn sankey_value(raw : StringView) -> Double raise Refused {
  let t = raw.trim()
  let rest = if t.has_prefix("+") { t[1:] } else { t }
  let r : Reader = { text: rest.to_array(), at: 0, }
  let mut whole = 0.0
  let mut digits = 0
  while r.peek().is_ascii_digit() {
    whole = whole * 10 + (r.peek().to_int() - 48).to_double()
    r.at += 1
    digits += 1
  }
  let mut frac = 0.0
  let mut fdigits = 0
  if r.take(".") {
    let mut place = 0.1
    while r.peek().is_ascii_digit() {
      frac += (r.peek().to_int() - 48).to_double() * place
      place /= 10
      r.at += 1
      fdigits += 1
    }
    guard digits > 0 || fdigits > 0 else { raise Refused }
  } else {
    guard digits > 0 else { raise Refused }
  }
  let mut value = whole + frac
  if r.take("e") || r.take("E") {
    let neg = if r.take("-") {
      true
    } else {
      r.take("+") |> ignore
      false
    }
    let mut exp = 0
    let mut edigits = 0
    while r.peek().is_ascii_digit() {
      guard exp < 1000 else { raise Refused }
      exp = exp * 10 + (r.peek().to_int() - 48)
      r.at += 1
      edigits += 1
    }
    guard edigits > 0 && exp <= 100 else { raise Refused }
    value *= @math.pow(
      10.0,
      if neg {
        -exp.to_double()
      } else {
        exp.to_double()
      },
    )
  }
  guard r.at >= r.text.length() &&
    !value.is_nan() &&
    !value.is_inf() &&
    value >= 0.0 &&
    value <= 1.0e100 else {
    raise Refused
  }
  value
}

///|
fn sankey_columns(
  n : Int32,
  links : Array[SankeyLink],
) -> Array[Int32] raise Refused {
  let indeg = Array::make(n, 0)
  let out : Array[Array[Int32]] = Array::makei(n, _ => [])
  for l in links {
    guard l.from != l.to else { raise Refused }
    indeg[l.to] += 1
    out[l.from].push(l.to)
  }
  let col = Array::make(n, 0)
  let queue = []
  for i in 0..<n {
    if indeg[i] == 0 {
      queue.push(i)
    }
  }
  let mut head = 0
  while head < queue.length() {
    let a = queue[head]
    head += 1
    for b in out[a] {
      if col[b] < col[a] + 1 {
        col[b] = col[a] + 1
      }
      indeg[b] -= 1
      if indeg[b] == 0 {
        queue.push(b)
      }
    }
  }
  guard queue.length() == n else { raise Refused }
  let last = col.fold(init=0, (m, c) => m.max(c))
  for i in 0..<n {
    if out[i].is_empty() {
      col[i] = last
    }
  }
  col
}

///|
fn read_sankey(r : Reader) -> Sankey raise Refused {
  guard r.take("sankey-beta") || r.take("sankey") else { raise Refused }
  r.blanks()
  guard r.at >= r.text.length() || r.peek() == '\n' else { raise Refused }
  let nodes : Array[String] = []
  let ids : Map[String, Int32] = Map([])
  let links : Array[SankeyLink] = []
  let node_of = (raw : String) => {
    let name = clean(raw.trim())
    guard name != "" && name.length() <= max_label else { raise Refused }
    if ids.get(name) is Some(id) {
      id
    } else {
      guard nodes.length() < max_nodes else { raise Refused }
      let id = nodes.length()
      ids[name] = id
      nodes.push(name)
      id
    }
  }
  for ;; {
    r.run(c => c == '\n') |> ignore
    guard r.at < r.text.length() else { break }
    guard links.length() < max_links else { raise Refused }
    let src = r.sankey_field(last=false)
    let dst = r.sankey_field(last=false)
    let val = r.sankey_field(last=true)
    let from = node_of(src)
    let to = node_of(dst)
    let value = sankey_value(val)
    links.push({ from, to, value, })
  }
  guard !links.is_empty() else { raise Refused }
  let total = links.fold(init=0.0, (sum, l) => sum + l.value)
  guard total > 0.0 && !total.is_inf() else { raise Refused }
  let cols = sankey_columns(nodes.length(), links)
  { nodes, links, cols, }
}

///|
fn Sankey::diagram(self : Sankey, say : (Said) -> String) -> Diagram {
  let n = self.nodes.length()
  let ins = Array::make(n, 0.0)
  let outs = Array::make(n, 0.0)
  let out_said : Array[Array[NodeLink]] = Array::makei(n, _ => [])
  for l in self.links {
    outs[l.from] += l.value
    ins[l.to] += l.value
    out_said[l.from].push({
      node: self.nodes[l.to],
      label: show_number(l.value),
      way: To,
    })
  }
  let flow = Array::makei(n, i => ins[i].max(outs[i]))
  let texts = Array::makei(n, i => {
    let text = "\{self.nodes[i]} \{show_number(flow[i])}"
    chart_label(
      text,
      size=12.0,
      width=160,
      said=say(Node(self.nodes[i], out_said[i])),
    )
  })
  let paints = bg_paints(n, 2, (i, p) => series_color(p, i))
  let s = self
  let place : (Array[(Double, Double)]) -> Placed raise Refused = sizes => {
    let cols = s.cols.fold(init=0, (m, c) => m.max(c)) + 1
    let members : Array[Array[Int32]] = Array::makei(cols, _ => [])
    for i in 0..<n {
      members[s.cols[i]].push(i)
    }
    let pad = 14.0
    let base_h = (100.0 + n.to_double() * 14.0).min(300.0)
    let plot_h = members.fold(init=base_h, (h, m) => {
      let lh = m.fold(init=0.0, (a, i) => a + sizes[i].1 + 6.0)
      h.max(lh).max(m.length().to_double() * (pad + 4.0))
    })
    let mut ky = 1.0e300
    for m in members {
      let sum = m.fold(init=0.0, (a, i) => a + flow[i])
      if sum > 0.0 {
        let avail = (plot_h - pad * (m.length() - 1).to_double()).max(
          m.length().to_double() * 2.0,
        )
        ky = ky.min(avail / sum)
      }
    }
    if ky >= 1.0e299 {
      ky = 1.0
    }
    let bar_h = Array::makei(n, i => {
      if flow[i] > 0.0 {
        (flow[i] * ky).max(2.0)
      } else {
        2.0
      }
    })
    let stack_h = (m : Array[Int32]) => {
      m.fold(init=0.0, (a, i) => a + bar_h[i]) +
      pad * (m.length() - 1).max(0).to_double()
    }
    let full_h = members.fold(init=plot_h, (h, m) => h.max(stack_h(m)))
    let y = Array::make(n, 0.0)
    let stack_col = (m : Array[Int32]) => {
      let mut at = 8.0 + (full_h - stack_h(m)) / 2.0
      for i in m {
        y[i] = at
        at += bar_h[i] + pad
      }
    }
    for m in members {
      stack_col(m)
    }
    for pass in 0..<4 {
      let forward = pass % 2 == 0
      for step in 0..<cols {
        let c = if forward { step } else { cols - 1 - step }
        let m = members[c]
        guard m.length() > 1 else { continue }
        let wanted = m.mapi((pos, i) => {
          let mut sum = 0.0
          let mut w = 0.0
          for l in s.links {
            if forward && l.to == i {
              let v = l.value.max(0.001)
              sum += (y[l.from] + bar_h[l.from] / 2.0) * v
              w += v
            } else if !forward && l.from == i {
              let v = l.value.max(0.001)
              sum += (y[l.to] + bar_h[l.to] / 2.0) * v
              w += v
            }
          }
          let mid = if w > 0.0 { sum / w } else { y[i] + bar_h[i] / 2.0 }
          (mid, pos, i)
        })
        wanted.sort_by((a, b) => {
          let cmp = a.0.compare(b.0)
          if cmp == 0 {
            a.1.compare(b.1)
          } else {
            cmp
          }
        })
        for k, item in wanted {
          m[k] = item.2
        }
        stack_col(m)
      }
    }
    // Keep every column's labels apart vertically while staying near their bars.
    let ly = Array::make(n, 0.0)
    for m in members {
      guard !m.is_empty() else { continue }
      let before = Array::make(m.length(), 0.0)
      for r in 1..<m.length() {
        before[r] = before[r - 1] +
          (sizes[m[r - 1]].1 + sizes[m[r]].1) / 2.0 +
          4.0
      }
      let blocks : Array[(Double, Int32)] = []
      for r, idx in m {
        let want = y[idx] + bar_h[idx] / 2.0 - before[r]
        let mut blk = (want, 1)
        while blocks.last() is Some(prev) &&
              prev.0 / prev.1.to_double() > blk.0 / blk.1.to_double() {
          blocks.pop() |> ignore
          blk = (blk.0 + prev.0, blk.1 + prev.1)
        }
        blocks.push(blk)
      }
      let mut r = 0
      for blk in blocks {
        let base = blk.0 / blk.1.to_double()
        for _ in 0..<blk.1 {
          ly[m[r]] = base + before[r]
          r += 1
        }
      }
      let min_top = 4.0 + sizes[m[0]].1 / 2.0
      if ly[m[0]] < min_top {
        let shift = min_top - ly[m[0]]
        for idx in m {
          ly[idx] += shift
        }
      }
    }
    let mut height = full_h + 16.0
    for i in 0..<n {
      height = height
        .max(y[i] + bar_h[i] + 8.0)
        .max(ly[i] + sizes[i].1 / 2.0 + 6.0)
    }
    let bar_w = 12.0
    let right_w = Array::make(cols, 0.0)
    let left_w = Array::make(cols, 0.0)
    for i in 0..<n {
      let c = s.cols[i]
      if c < cols - 1 {
        right_w[c] = right_w[c].max(sizes[i].0)
      } else {
        left_w[c] = left_w[c].max(sizes[i].0)
      }
    }
    let col_x = Array::make(cols, 8.0)
    for c in 0..<(cols - 1) {
      let gap = (right_w[c] + left_w[c + 1] + 28.0).max(88.0)
      col_x[c + 1] = col_x[c] + bar_w + gap
    }
    let width = col_x[cols - 1] + bar_w + 8.0
    let boxes = Array::makei(n, i => {
      box(col_x[s.cols[i]], y[i], bar_w, bar_h[i])
    })
    let middles = Array::makei(n, i => {
      let c = s.cols[i]
      let w = sizes[i].0
      let mx = if c < cols - 1 {
        col_x[c] + bar_w + 6.0 + w / 2.0
      } else {
        col_x[c] - 6.0 - w / 2.0
      }
      (mx, ly[i])
    })
    let out_scale = Array::makei(n, i => {
      if outs[i] > 0.0 && flow[i] > 0.0 {
        bar_h[i] / flow[i]
      } else {
        0.0
      }
    })
    let in_scale = Array::makei(n, i => {
      if ins[i] > 0.0 && flow[i] > 0.0 {
        bar_h[i] / flow[i]
      } else {
        0.0
      }
    })
    let order = Array::makei(s.links.length(), k => k)
    let out_at = y.copy()
    let in_at = y.copy()
    let sy = Array::make(s.links.length(), 0.0)
    let ty = Array::make(s.links.length(), 0.0)
    let thick = Array::make(s.links.length(), 1.0)
    order.sort_by((p, q) => {
      let cmp = y[s.links[p].to].compare(y[s.links[q].to])
      if cmp == 0 {
        p.compare(q)
      } else {
        cmp
      }
    })
    for k in order {
      let l = s.links[k]
      let t = l.value * out_scale[l.from]
      sy[k] = out_at[l.from] + t / 2.0
      out_at[l.from] += t
      thick[k] = (l.value * ky).max(1.0)
    }
    order.sort_by((p, q) => {
      let c1 = y[s.links[p].from].compare(y[s.links[q].from])
      if c1 != 0 {
        c1
      } else {
        let c2 = y[s.links[p].to].compare(y[s.links[q].to])
        if c2 != 0 {
          c2
        } else {
          p.compare(q)
        }
      }
    })
    for k in order {
      let l = s.links[k]
      let t = l.value * in_scale[l.to]
      ty[k] = in_at[l.to] + t / 2.0
      in_at[l.to] += t
    }
    let behind = (p : @widgets.Palette) => {
      s.links.mapi((k, l) => {
        let c = series_color(p, l.from)
        let color = @nb.Color::rgba(c.r(), c.g(), c.b(), 84)
        let sx = col_x[s.cols[l.from]] + bar_w
        let tx = col_x[s.cols[l.to]]
        let mx = (sx + tx) / 2.0
        curve(
          (sx, sy[k]),
          (mx, sy[k]),
          (mx, ty[k]),
          (tx, ty[k]),
          thick[k],
          color,
        )
      })
    }
    Placed::{ width, height, boxes, middles, strokes: _ => [], behind, }
  }
  let said = say(Sankey(nodes=n, links=self.links.length()))
  { said, texts, groups: [], paints, place, }
}
