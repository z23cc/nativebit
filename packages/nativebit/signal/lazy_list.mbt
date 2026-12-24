///|
/// Snap after user scrolling (including system momentum) settles. Omit item_pt for paging.
pub fn Scroll::snap(
  self : Scroll,
  item_pt? : Double,
  children? : ScrollAlign,
  near? : Double,
  vertical~ : Bool = true,
) -> Unit {
  let mut seen = self.user_scrolls()
  if self.driver.wheel_slot(self.node) is Some(slot) {
    slot.touch = Some(() => {
      seen = self.user_scrolls()
      self.timer.stop()
    })
  }
  self.node
  .scope()
  .effect(() => {
    let (x, y) = self.offset()
    guard self.at_rest() && seen != self.user_scrolls() else { return }
    seen = self.user_scrolls()
    let axis = (v : (Double, Double)) => if vertical { v.1 } else { v.0 }
    let page = axis(self.viewport())
    let step = item_pt.unwrap_or(page)
    guard page > 0 else { return }
    let at = if vertical { y } else { x }
    let end = axis(self.content()) - page
    guard end > 0 else { return }
    let to = if children is Some(align) {
      let scene = self.driver.scene
      let port = self.node.id()
      let mut best = at
      let mut distance = end + 1
      for id in scene.children_ids(port) {
        guard scene.rect_within(id, port) is Some(r) && !r.is_empty() else {
          continue
        }
        let len = (if vertical { r.h } else { r.w }).to_double()
        let pos = if vertical {
          r.y.to_double()
        } else {
          self.direction().offset(r.x.to_double(), page - len)
        }
        let target = (at + scroll_delta(pos, len, page, align)).clamp(
          min=0,
          max=end,
        )
        let d = (target - at).abs()
        if d < distance {
          best = target
          distance = d
        }
      }
      best
    } else {
      guard step.is_finite() && step >= 1.0 else { return }
      let target = (at / step).round() * step
      if end - at < (target - at).abs() {
        end
      } else {
        target
      }
    }
    if near is Some(limit) && (!limit.is_finite() || (to - at).abs() > limit) {
      return
    }
    if to != at {
      if vertical {
        self.set_offset(x, to, smooth=true)
      } else {
        self.set_offset(to, y, smooth=true)
      }
    }
  })
}

///|
pub struct LazyListHandle {
  node : NodeHandle
  scroll : Scroll
  priv vertical : Bool
  priv bottom : Bool
  priv mut extent : Double
  priv mut distance : Double
  priv mut limit : Double
  priv index : @engine.VarHeightIndex
  priv rows : Map[Int32, (NodeHandle, NodeHandle)]
  priv wanted : Signal[Array[UInt64]]
  priv visible : Signal[(Int32, Int32)]
  priv mut headers : Array[Int32]
  priv mut origin : Double
  priv mut owns_top : Bool
  priv mut correction : Double
  priv mut reveal : Int32?
}

///|
/// The intersecting range, end exclusive, before the header covers any rows.
pub fn LazyListHandle::window(self : LazyListHandle) -> (Int32, Int32) {
  self.visible.get()
}

///|
/// A page advances by the fully visible rows below the header, at least one.
pub fn LazyListHandle::page_rows(self : LazyListHandle) -> Int32 {
  let (first, end) = self.window()
  guard first < end else { return 1 }
  let axis = (p : (Double, Double)) => if self.vertical { p.1 } else { p.0 }
  let start = if self.bottom {
    self.distance
  } else {
    axis(self.scroll.offset()) - self.origin
  }
  let bottom = start + axis(self.scroll.viewport())
  let (pin, next) = self.section(first)
  let index = self.index
  let top = if pin >= 0 && start >= 0 {
    (start + index.row_h_pt(pin)).min(index.prefix_pt(next))
  } else {
    start
  }
  let i = index.row_at_y(top)
  let lo = if index.prefix_pt(i) < top { i + 1 } else { i }
  let hi = if index.prefix_pt(end) > bottom { end - 1 } else { end }
  (hi - lo).max(1)
}

///|
pub fn LazyListHandle::mounted_rows(self : LazyListHandle) -> Int32 {
  self.rows.length()
}

///|
pub fn LazyListHandle::row(self : LazyListHandle, i : Int32) -> NodeHandle? {
  self.rows.get(i).map(pair => pair.1)
}

///|
/// Request a reveal after layout. The target can be outside the current window.
pub fn LazyListHandle::into_view(self : LazyListHandle, i : Int32) -> Unit {
  if i >= 0 && self.node.is_alive() {
    self.reveal = Some(i)
    self.node.scene().mark_dirty(@engine.dirty_view)
  }
}

///|
/// The header at or before i and the exclusive section end.
fn LazyListHandle::section(self : LazyListHandle, i : Int32) -> (Int32, Int32) {
  let a = self.headers
  let mut l = 0
  let mut r = a.length()
  while l < r {
    let m = l + (r - l) / 2
    if a[m] <= i {
      l = m + 1
    } else {
      r = m
    }
  }
  let n = self.index.len()
  let pin = if l > 0 { a[l - 1].max(-1) } else { -1 }
  let next = if l < a.length() { a[l].min(n) } else { n }
  (pin, next)
}

///|
fn LazyListHandle::gap(self : LazyListHandle, i : Int32) -> Double {
  let (header, _) = self.section(i)
  if header >= 0 && i != header {
    self.index.row_h_pt(header)
  } else {
    0.0
  }
}

///|
fn LazyListHandle::resize(self : LazyListHandle) -> Unit {
  let span = Float::from_double(self.index.total_h_pt())
  let base = @engine.LayoutStyle::default()
  let layout = if self.vertical {
    base.with_h(Pt(span))
  } else {
    base.with_w(Pt(span)).with_h(Pct(100.0))
  }
  self.node.write_layout({
    ..layout,
    flex_shrink: 0.0,
    direction: if self.vertical {
      Column
    } else {
      Row
    },
    align_items: Stretch,
  })
  |> ignore
}

///|
/// Each row has a permanent clip. Pinning changes only geometry, including while a
/// descendant has focus, marked text, a spring or an anchored layer.
fn LazyListHandle::place(
  self : LazyListHandle,
  pin : Int32,
  next : Int32,
  start : Double,
  scale : Double,
) -> Unit {
  let scene = self.node.scene()
  let index = self.index
  let insets = self.scroll.driver.layout_hook().insets
  let y = scene.abs_rect(self.node.id()).map_or(0.0, r => r.y.to_double())
  let snap = (p : Double) => ((p + y) * scale).round() / scale - y
  let edge = if pin < 0 {
    0.0
  } else {
    snap((start + index.row_h_pt(pin)).min(index.prefix_pt(next)))
  }
  for i, (box, row) in self.rows {
    guard scene.layout_rect(box.id()) is Some(b) &&
      scene.layout_rect(row.id()) is Some(r) else {
      continue
    }
    let p = index.prefix_pt(i)
    if !self.vertical {
      scene.set_layout_rect(box.id(), {
        ..b,
        x: Float::from_double(
          self.scroll
          .direction()
          .offset(p, index.total_h_pt() - b.w.to_double()),
        ),
        content_w: b.w,
        content_h: b.h,
      })
      continue
    }
    insets[engine_pack(row.id())] = self.gap(i)
    let top = if self.bottom {
      self.extent - index.prefix_pt(i + 1)
    } else if i == pin {
      edge - index.row_h_pt(i)
    } else {
      p
    }
    let cut = if i == pin { top } else { top.max(edge) }
    let h = Float::from_double((top + index.row_h_pt(i) - cut).max(0.0))
    scene.set_layout_rect(box.id(), {
      ..b,
      y: Float::from_double(cut),
      h,
      content_h: h,
      content_w: b.w,
    })
    scene.set_layout_rect(row.id(), { ..r, y: Float::from_double(top - cut), })
  }
}

///|
fn LazyListHandle::focus_index(self : LazyListHandle) -> Int32 {
  if self.node.scene().focused_child(self.node.id()) is Some(id) {
    for i, pair in self.rows {
      if pair.0.id() == id {
        return i
      }
    }
  }
  -1
}

///|
fn LazyListHandle::layout(
  self : LazyListHandle,
  measure : Bool,
  scale : Double,
) -> Bool {
  let scene = self.node.scene()
  let port = self.scroll.node.id()
  guard scene.layout_rect(port) is Some(view) &&
    scene.scroll_offset_d(port) is Some((x, y)) &&
    scene.rect_within(self.node.id(), port) is Some(at) else {
    return false
  }
  let index = self.index
  let n = index.len()
  let size = if self.vertical { view.h.to_double() } else { view.w.to_double() }
  // Layout hooks run before Scroll observes this frame. Convert the live scene coordinates.
  let inline = (v : Double) => {
    self.scroll.direction().offset(v, scene.scroll_limits(port).0)
  }
  let pos = if self.vertical { y } else { inline(x) }
  let origin = pos +
    (if self.vertical {
      at.y.to_double()
    } else {
      self.scroll
      .direction()
      .offset(at.x.to_double(), (view.w - at.w).to_double())
    })
  let delta = if self.owns_top { origin - self.origin } else { 0.0 }
  self.origin = origin
  let mut start = pos - origin + delta + self.correction
  // In a bottom list the index grows upwards. Reuse its prefix arithmetic
  // in that space, converting only at the scroll port and row placement.
  let extent = index.total_h_pt().max(size)
  let limit = extent - size
  if self.bottom {
    start = if limit != self.limit {
      self.distance.min(limit)
    } else {
      limit - pos
    }
  }
  self.correction = 0.0
  if measure && start < index.total_h_pt() && start + size > 0.0 && n > 0 {
    // Anchor what the reader sees below a pinned header, not a covered row.
    let first = index.row_at_y(start)
    let anchor = index.row_at_y(start + self.gap(first))
    let before = index.prefix_pt(anchor)
    let mut changed = false
    for i, (_, row) in self.rows {
      if scene.layout_rect(row.id()) is Some(r) &&
        index.set_measured(i, r.h.to_double().max(1.0)) {
        changed = true
      }
    }
    if changed {
      // Reflow first: only the new page extent can clamp this correction.
      self.correction = start -
        (pos - origin) +
        index.prefix_pt(anchor) -
        before
      if self.bottom {
        self.distance = start + index.prefix_pt(anchor) - before
        self.limit = -1
      }
      self.resize()
      return true
    }
  }
  if self.reveal is Some(i) && i < n {
    let gap = self.gap(i)
    start += scroll_delta(
      index.prefix_pt(i) - start - gap,
      index.row_h_pt(i),
      size - gap,
      Nearest,
    )
  }
  if self.bottom {
    self.limit = limit
    self.extent = extent
    self.distance = start.clamp(min=0.0, max=limit)
    start = self.distance
    if (limit - start - pos).abs() > 0.0001 {
      scene.set_scroll_offset_d(port, x, limit - start)
    }
  } else if (start + origin - pos).abs() > 0.0001 {
    if self.vertical {
      scene.set_scroll_offset_d(port, x, start + origin)
    } else {
      scene.set_scroll_offset_d(port, inline(start + origin), y)
    }
    let actual = scene.scroll_offset_d(port).unwrap()
    start = (if self.vertical { actual.1 } else { inline(actual.0) }) - origin
  }
  self.owns_top = start >= 0.0 && start < index.total_h_pt()
  let a = start.max(0.0)
  let b = (start + size).min(index.total_h_pt())
  let (first, end) = if b > a && size > 0.0 {
    (index.row_at_y(a), index.row_at_y((b - 0.000001).max(a)) + 1)
  } else {
    (0, 0)
  }
  let (pin, next) = if end > first && start >= 0.0 {
    self.section(first)
  } else {
    (-1, n)
  }
  let ids : Array[UInt64] = []
  if pin >= 0 {
    ids.push(pin.to_uint64())
  }
  for i in first..<end {
    if i != pin {
      ids.push(i.to_uint64())
    }
  }
  let keep = parked(self.focus_index(), first, end, n)
  if keep >= 0 && keep != pin {
    ids.push(keep.to_uint64())
  }
  let mounted = self.wanted.set_if_changed(ids)
  if mounted || self.visible.set_if_changed((first, end)) {
    self.node.scope().graph().flush() |> ignore
  }
  if !mounted {
    self.reveal = None
    self.place(pin, next, start, scale.max(0.01))
  }
  mounted || scene.needs_layout()
}

///|
/// Pass row_items=false when the renderer supplies individual accessible cells.
pub fn mount_lazy_list(
  owner : Scope,
  parent : NodeHandle,
  key : UInt64,
  scroll : Scroll,
  total : () -> Int32,
  item_pt~ : Double,
  vertical~ : Bool = true,
  measured~ : Bool = false,
  anchor_mode~ : @engine.VarListAnchorMode = TopAnchor,
  headers~ : () -> Array[Int32] = () => [],
  row_items~ : Bool = true,
  render_row : (Scope, NodeHandle, Int32) -> Unit,
) -> LazyListHandle {
  let driver = scroll.driver
  let scene = driver.scene
  let node = NodeHandle::box(owner, scene, key)
  parent.append(node) |> ignore
  let index = @engine.VarHeightIndex::new(0, initial_est_pt=item_pt)
  let h : LazyListHandle = {
    node,
    scroll,
    vertical,
    bottom: vertical &&
    anchor_mode is BottomAnchor &&
    parent.id() == scroll.node.id(),
    extent: 0,
    limit: -1,
    distance: 0,
    index,
    rows: Map([]),
    wanted: owner.signal([]),
    visible: owner.signal((0, 0)),
    headers: [],
    origin: 0.0,
    owns_top: false,
    correction: 0.0,
    reveal: None,
  }
  owner.effect(() => {
    let n = total().max(0)
    if n > index.len() {
      index.push(n - index.len())
    } else if n < index.len() {
      index.splice(n, index.len() - n, 0)
    }
    if vertical && !h.bottom {
      h.headers = headers()
    }
    h.resize()
  })
  let pitch = index.est_pt()
  let layout = if !vertical {
    {
      ..@engine.LayoutStyle::default()
      .with_w(Pt(Float::from_double(pitch)))
      .with_h(Pct(100.0)),
      flex_shrink: 0.0,
    }
  } else if measured {
    var_row_layout()
  } else {
    virtual_list_row_layout(pitch)
  }
  let hook = driver.layout_hook()
  for_each_in(owner, node, () => h.wanted.get(), (sc, k) => {
    let i = k.to_int()
    let box = NodeHandle::box(sc, scene, 0UL, layout={
      ..layout,
      overflow: Clip,
    })
    let row = NodeHandle::box(sc, scene, virtual_list_row_key(key, i), layout~)
    box.append(row) |> ignore
    h.rows[i] = (box, row)
    sc.on_cleanup(() => {
      h.rows.remove(i)
      hook.insets.remove(engine_pack(row.id()))
    })
    if row_items {
      sc.effect(() => {
        driver.set_ax_role(
          row,
          AxPosition::new(i + 1, total()).map(p => AxRole::ListItem(p)),
        )
        |> ignore
      })
    }
    render_row(sc, row, i)
    box
  })
  driver.follow_row(
    node,
    () => h.focus_index(),
    i => h.row(i).map(r => r.id()),
    total,
    i => h.into_view(i),
    () => false,
    fallback=if scroll.node.id() == parent.id() { parent } else { node },
  )
  driver.on_layout(node, _ => {
    let again = h.layout(vertical && measured, driver.scale.to_double())
    if again {
      hook.remeasure = true
    }
    again
  })
  |> ignore
  if !vertical {
    driver.on_wheel(scroll.node, ev => {
      guard ev.mods == 0U && ev.dx == 0.0 && !ev.precise && ev.dy != 0.0 else {
        return false
      }
      let id = scroll.node.id()
      // Consecutive ticks can arrive before the next Scroll snapshot.
      guard scene.scroll_offset_d(id) is Some((physical, _)) else {
        return false
      }
      let limit = scene.scroll_limits(id).0
      let x = scroll.direction().offset(physical, limit)
      if (ev.dy < 0.0 && x <= 0.0) || (ev.dy > 0.0 && x >= limit) {
        return false
      }
      scroll.scroll_by(ev.dy.to_double(), 0.0)
      scroll.wheels += 1
      true
    })
    |> ignore
  }
  h
}
