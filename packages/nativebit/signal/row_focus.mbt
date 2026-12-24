///|
/// Find the row by ancestry, even when the focused descendant is clipped.
fn focus_row(
  scene : @engine.Scene,
  list : NodeHandle,
  rows : Map[Int32, (Scope, @engine.StableId)],
) -> Int32 {
  if scene.focused_child(list.id()) is Some(id) {
    for i, pair in rows {
      if pair.1 == id {
        return i
      }
    }
  }
  -1
}

///|
/// The extra child comes last so it never changes the contiguous slice's layout.
fn parked(i : Int32, first : Int32, end : Int32, count : Int32) -> Int32 {
  if i >= 0 && i < count && (i < first || i >= end) {
    i
  } else {
    -1
  }
}

///|
fn SceneDriver::follow_row(
  self : SceneDriver,
  list : NodeHandle,
  current : () -> Int32,
  row : (Int32) -> @engine.StableId?,
  total : () -> Int32,
  show : (Int32) -> Unit,
  place : () -> Bool,
  fallback? : NodeHandle,
) -> Unit {
  let scene = self.scene
  let owner = list.scope()
  let mut pending : (@engine.StableId, Int32, Bool)? = None
  let tab = (back : Bool) => {
    let i = current()
    guard i >= 0 && row(i) is Some(id) else { return false }
    let stops = scene.row_stops(id, self.vw, self.vh)
    let focus = scene.focused_id()
    guard stops.search_by(t => t == focus) is Some(at) else { return false }
    let direction = if back { -1 } else { 1 }
    let within = at + direction
    if within >= 0 && within < stops.length() {
      return self.focus_id(stops[within])
    }
    let next = i + direction
    guard next >= 0 && next < total() else { return false }
    if row(next) is Some(r) {
      let targets = scene.row_stops(r, self.vw, self.vh)
      guard !targets.is_empty() else { return false }
    }
    pending = Some((focus, next, back))
    show(next)
    scene.mark_dirty(@engine.dirty_view)
    true
  }
  let tabs = self.focus_hook().tabs
  tabs.push(tab)
  let ctl = self.watch_ctl()
  let mut last = @engine.StableId::invalid()
  let mut rev = 0
  let typing = () => {
    let focus = scene.focused_id()
    if focus != last && current() < 0 {
      last = @engine.StableId::invalid()
      return false
    }
    if !focus.is_present() {
      return false
    }
    let version = self.focused_overlay_edit().map_or(0, c => c.revision)
    let changed = focus == last && rev != version
    last = focus
    rev = version
    if changed {
      let i = current()
      if i >= 0 {
        show(i)
      }
    }
    false
  }
  let after = () => {
    if self.publish is Some(h) &&
      row(current()) is Some(r) &&
      h.keys.get(pack_id(r)) is Some(read) &&
      (h.key)(r) is Some(k) &&
      read() != Some(k) {
      self.focus_id(fallback.unwrap_or(list).id()) |> ignore
    }
    let changed = place()
    if pending is Some((old, i, back)) {
      pending = None
      if scene.focused_id() == old && row(i) is Some(r) {
        let targets = scene.row_stops(r, self.vw, self.vh)
        if !targets.is_empty() {
          return self.focus_id(
            targets[if back { targets.length() - 1 } else { 0 }],
          )
        }
      }
    }
    changed
  }
  ctl.focuses.push(typing)
  ctl.layouts.push(after)
  owner.on_cleanup(() => {
    forget(ctl.layouts, after)
    forget(ctl.focuses, typing)
    forget(tabs, tab)
  })
}

///|
fn place_extra(
  scene : @engine.Scene,
  id : @engine.StableId,
  y : Double,
) -> Unit {
  if scene.layout_rect(id) is Some(r) {
    scene.set_layout_rect(id, { ..r, y: Float::from_double(y), })
  }
}

///|
pub fn VirtualListHandle::keep_focus(
  self : VirtualListHandle,
  driver : SceneDriver,
) -> Unit {
  let current = () => focus_row(self.scene, self.list, self.rows)
  if !driver.owns_node(self.list) || self.hold is Some(_) {
    return
  }
  self.hold = Some(current)
  self.owner.on_cleanup(() => self.hold = None)
  driver.follow_row(
    self.list,
    current,
    i => self.row_id(i),
    () => self.total_rows,
    i => self.reveal_row(i) |> ignore,
    () => {
      let (first, end) = self.window()
      if self.rows.length() <= end - first {
        return false
      }
      let extra = parked(current(), first, end, self.total_rows)
      if extra < 0 {
        return self.apply_bucket(self.rendered_bucket())
      }
      place_extra(
        self.scene,
        self.rows[extra].1,
        (extra - first).to_double() * self.row_h,
      )
      false
    },
  )
}

///|
pub fn VarListHandle::keep_focus(
  h : VarListHandle,
  driver : SceneDriver,
) -> Unit {
  if !driver.owns_node(h.list) || h.hold is Some(_) {
    return
  }
  let scene = h.scene
  let list = h.list
  let current = () => focus_row(scene, list, h.rows)
  h.hold = Some(current)
  h.owner.on_cleanup(() => h.hold = None)
  driver.follow_row(
    list,
    current,
    i => h.row_id(i),
    () => h.total,
    i => {
      let y = h.scroll_y()
      let dy = scroll_delta(
        h.row_top(i) - y,
        h.row_height(i),
        h.viewport_h,
        Nearest,
      )
      if dy != 0 {
        h.scroll_to(y + dy)
      }
    },
    () => {
      if h.rows.length() <= h.end - h.first {
        return false
      }
      let extra = parked(current(), h.first, h.end, h.total)
      if extra < 0 {
        return h.mount_window(h.first, h.end)
      }
      place_extra(scene, h.rows[extra].1, h.row_top(extra) - h.row_top(h.first))
      false
    },
  )
}
