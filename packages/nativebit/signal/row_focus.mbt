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
priv struct RowHook {
  crossing : () -> Bool
  remember : (Bool) -> Unit
  displaced : () -> @engine.StableId?
  tab : (Bool) -> Bool
  reveal : () -> Unit
  after : () -> Bool
}

///|
priv struct RowRoute {
  crossing : () -> Bool
  hooks : Map[UInt64, RowHook]
  tab : (Bool) -> Bool
  sync : (Bool) -> Unit
  displaced : () -> @engine.StableId?
}

///|
fn SceneDriver::remember_row(
  self : SceneDriver,
  pointer~ : Bool = false,
) -> Unit {
  if self.focus_hook is Some({ rows: Some(rows), .. }) {
    (rows.sync)(pointer)
  }
}

///|
/// A field may outlive its record. Do not commit the old composition into its replacement.
/// Tab still starts from that field and gets the chance to choose a new one.
fn SceneDriver::check_row_focus(
  self : SceneDriver,
  tab~ : Bool = false,
) -> Bool {
  guard self.focus_hook is Some({ rows: Some(rows), .. }) else { return false }
  let id = self.scene.focused_id()
  guard (rows.displaced)() is Some(target) && self.scene.focused_id() == id else {
    return false
  }
  if self.ime_owner != 0UL && self.ime_owner == pack_id(id) {
    self.release_owner()
  }
  guard !tab && self.scene.focused_id() == id else { return false }
  if !self.focus_id(target) {
    self.scene.blur_if_focused(id)
    self.remember_row()
    if self.focus_hook is Some(h) {
      h.sync_focus()
    }
  }
  true
}

///|
/// Follow the focus path inside out, independent of mount order. A list off
/// the path has no frame callback, except once to release its retained row.
fn SceneDriver::row_route(self : SceneDriver) -> RowRoute {
  let focus = self.focus_hook()
  if focus.rows is Some(r) {
    return r
  }
  let hooks : Map[UInt64, RowHook] = Map([])
  let active : Array[UInt64] = []
  let leaving : Array[UInt64] = []
  let mut last = @engine.StableId::invalid()
  let sync = (pointer : Bool) => {
    let id = self.scene.focused_id()
    if id != last {
      last = id
      for key in active {
        if !leaving.contains(key) {
          leaving.push(key)
        }
      }
      active.clear()
      self.scene.ax_live_is_hidden(id, key => {
        if key != engine_pack(id) && hooks.contains(key) {
          active.push(key)
        }
        false
      })
      |> ignore
      for key in active {
        if hooks.get(key) is Some(h) {
          (h.remember)(pointer)
        }
      }
    }
  }
  let displaced = () => {
    sync(false)
    let mut target : @engine.StableId? = None
    // Moving focus inside the loop would replace the outer lists' records.
    if !active.is_empty() {
      for key in active.copy() {
        if hooks.get(key) is Some(h) && (h.displaced)() is Some(id) {
          target = Some(id)
        }
      }
    }
    target
  }
  let ctl = self.watch_ctl()
  let mut editor = @engine.StableId::invalid()
  let mut rev = 0
  ctl.focuses.push(() => {
    sync(false)
    if !active.is_empty() {
      let version = self.focused_overlay_edit().map_or(0, c => c.revision)
      if last == editor && rev != version {
        for key in active {
          if hooks.get(key) is Some(h) {
            (h.reveal)()
          }
        }
      }
      rev = version
    }
    editor = last
    false
  })
  ctl.layouts.push(() => {
    sync(false)
    let mut changed = false
    let departed = leaving.copy()
    leaving.clear()
    for key in departed {
      if !active.contains(key) && hooks.get(key) is Some(h) {
        changed = (h.after)() || changed
      }
    }
    // A cross-row Tab can move focus here and replace the active path.
    for key in active.copy() {
      if hooks.get(key) is Some(h) {
        changed = (h.after)() || changed
      }
    }
    self.check_row_focus() || changed
  })
  let crossing = () => {
    active.iter().any(key => hooks.get(key) is Some(h) && (h.crossing)())
  }
  let tab = back => {
    sync(false)
    // Ordinary visible buttons use the scene's immediate, viewport-only Tab order.
    if active.is_empty() ||
      (
        (self.scene.declared_control_flags(last) & @engine.ctrl_text_input) ==
        0U &&
        self.scene.visible_fraction(
          last,
          @nb.Rect::new(0, 0, self.vw, self.vh),
          None,
          0,
        ) >
        0
      ) {
      return false
    }
    for key in active {
      if hooks.get(key) is Some(h) && (h.tab)(back) {
        return true
      }
    }
    false
  }
  let route : RowRoute = { hooks, tab, sync, displaced, crossing, }
  focus.rows = Some(route)
  route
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
  let reveal = () => {
    let i = current()
    if i >= 0 {
      show(i)
    }
  }
  // A pointer chooses the record on screen. An explicit focus or Tab can already
  // be moving to an editor for the new record, before its first frame.
  let record = (pointer : Bool) => {
    guard self.publish is Some(h) &&
      row(current()) is Some(r) &&
      h.keys.get(pack_id(r)) is Some(read) else {
      return None
    }
    let key = if pointer { (h.key)(r) } else { self.graph.untrack(read) }
    key.map(k => (r, k))
  }
  let mut held : (@engine.StableId, UInt64)? = None
  let remember = pointer => held = record(pointer)
  let displaced = () => {
    let live = record(false)
    if held is None {
      held = live
    }
    if live is Some(_) && held != live {
      Some(fallback.unwrap_or(list).id())
    } else {
      None
    }
  }
  let after = () => {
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
  let hooks = self.row_route().hooks
  let id = engine_pack(list.id())
  let crossing = () => pending is Some((old, _, _)) && scene.focused_id() == old
  hooks[id] = { tab, reveal, after, remember, displaced, crossing, }
  owner.on_cleanup(() => hooks.remove(id))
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
