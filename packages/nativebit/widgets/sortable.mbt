///|
priv struct DropZone[T] {
  driver : @signal.SceneDriver
  node : @signal.NodeHandle
  accept : (T) -> Bool
  over : @signal.Signal[Bool]
  drop : (T) -> Unit
}

///|
struct DragGroup[T] {
  zones : Array[DropZone[T]]
}

///|
pub fn[T] DragGroup::new() -> DragGroup[T] {
  { zones: [], }
}

///|
pub fn[T] Ui::drop_target(
  self : Ui,
  node : @signal.NodeHandle,
  group : DragGroup[T],
  accept : (T) -> Bool,
  drop : (T) -> Unit,
) -> () -> Bool {
  let over = node.scope().signal(false)
  let zone : DropZone[T] = { driver: self.driver, node, accept, over, drop, }
  if physical_equal(self.scene(), node.scene()) {
    group.zones.push(zone)
  }
  node
  .scope()
  .on_cleanup(() => {
    if group.zones.search_by(z => physical_equal(z, zone)) is Some(i) {
      group.zones.remove(i) |> ignore
    }
  })
  () => over.get()
}

///|
fn[T] DragGroup::target(
  self : DragGroup[T],
  owner : @signal.SceneDriver,
  value : T?,
  path : Array[@engine.StableId],
) -> DropZone[T]? {
  let mut hit : DropZone[T]? = None
  if value is Some(v) {
    let serial = owner.window_serial()
    for id in path {
      for z in self.zones {
        if physical_equal(z.driver, owner) && z.node.id() == id && (z.accept)(v) {
          // The predicate itself may close this window or unmount the target.
          if z.node.is_alive() && owner.window_serial() == serial {
            hit = Some(z)
          }
          break
        }
      }
      if hit is Some(_) || owner.window_serial() != serial {
        break
      }
    }
  }
  for z in self.zones {
    z.over.set_if_changed(hit is Some(h) && physical_equal(h, z)) |> ignore
  }
  hit
}

///|
fn[T] DragGroup::peer(
  self : DragGroup[T],
  source : @signal.SceneDriver,
  item : T,
  id : UInt32,
  x : Float,
  y : Float,
) -> DropZone[T]? {
  guard id != 0U &&
    self.zones.search_by(z => z.driver.window_id() == id) is Some(i) else {
    return self.target(source, None, [])
  }
  let owner = self.zones[i].driver
  self.target(owner, Some(item), owner.drop_path(x, y))
}

///|
/// The hand of a grip: open over it, closed while it is held.
fn grab_cursor(at : @signal.CursorPoint) -> @signal.CursorKind? {
  Some(if at.dragging { ClosedHand } else { OpenHand })
}

///|
fn drag_started(e : @signal.DragEvent) -> Bool {
  let dx = e.x - e.start_x
  let dy = e.y - e.start_y
  dx * dx + dy * dy >= 16.0
}

///|
/// On leaving the window, offer the payload to other apps once per press.
/// An unsupported handoff still lets the pointer return to a local target.
/// External drags offer copy only. To give away a file, delete it after Copied.
pub fn[T] Ui::draggable(
  self : Ui,
  node : @signal.NodeHandle,
  group : DragGroup[T],
  payload : () -> T,
  enabled~ : () -> Bool = always,
  external? : (T) -> @signal.DragPayload,
  on_end~ : (@signal.DragResult) -> Unit = _ => (),
) -> Bool {
  let attempted = Ref(false)
  let value : Ref[T?] = Ref(None)
  let tracking = Ref(false)
  let clear = () => {
    if value.val is Some(_) {
      value.val = None
      tracking.val = false
      group.target(self.driver, None, []) |> ignore
    }
  }
  node.scope().on_cleanup(clear)
  node
  .scope()
  .effect(() => {
    if !enabled() || (!self.driver.window_active() && !tracking.val) {
      clear()
    }
  })
  self.driver.on_drag(node, e => {
    if tracking.val {
      return
    }
    if e.phase is Down {
      attempted.val = false
    }
    if attempted.val && value.val is None {
      return
    }
    if e.phase is Down ||
      e.phase is Cancel ||
      !enabled() ||
      !self.driver.window_active() {
      clear()
      return
    }
    if value.val is None && drag_started(e) {
      self.driver.claim_drag() |> ignore
      value.val = Some(payload())
    }
    if value.val is Some(item) {
      let (w, h) = self.driver.viewport()
      let outside = e.window_x < 0 ||
        e.window_y < 0 ||
        e.window_x >= w ||
        e.window_y >= h
      let peers = group.zones.any(z => !physical_equal(z.driver, self.driver))
      let zone = if outside && peers {
        match self.driver.drag_destination(e.window_x, e.window_y) {
          Some((id, x, y)) => group.peer(self.driver, item, id, x, y)
          None => group.target(self.driver, None, [])
        }
      } else {
        group.target(
          self.driver,
          value.val,
          self.driver.drop_path(e.window_x, e.window_y),
        )
      }
      if e.phase is Up {
        clear()
        if zone is Some(z) {
          (z.drop)(item)
        }
      } else if outside && zone is None && !attempted.val {
        attempted.val = true
        if external is Some(make) {
          if self.driver.drag_out(make(item), on_end) {
            clear()
          }
        } else if peers {
          tracking.val = self.driver.track_peer_drag((status, id, x, y) => {
            guard tracking.val else { return }
            if status < 0 {
              clear()
              return
            }
            let hit = group.peer(self.driver, item, id, x, y)
            if status == 1 {
              clear()
              if hit is Some(z) {
                (z.drop)(item)
              }
            }
          })
        }
      }
    }
  })
}

///|
#derive(Eq, Debug)
pub(all) struct SortPosition {
  list : UInt64
  index : Int32
}

///|
priv struct SortSlot {
  pos : () -> SortPosition
  enabled : () -> Bool
  node : @signal.NodeHandle
  scroll : @signal.Scroll?
}

///|
struct SortGroup {
  mut stop : () -> Unit
  slots : Array[SortSlot]
  from : @signal.Signal[@engine.StableId?]
  target : @signal.Signal[@engine.StableId?]
  drop : (Array[SortPosition], SortPosition) -> Unit
  selected : (SortPosition) -> Bool
  mut sources : Array[(SortSlot, SortPosition)]
}

///|
pub fn SortGroup::new(
  sc : @signal.Scope,
  drop : (SortPosition, SortPosition) -> Unit,
) -> SortGroup {
  SortGroup::multi(sc, _ => false, (sources, to) => drop(sources[0], to))
}

///|
/// Snapshot selected slots of the initiating list. Targets use pre-removal indices.
pub fn SortGroup::multi(
  sc : @signal.Scope,
  selected : (SortPosition) -> Bool,
  drop : (Array[SortPosition], SortPosition) -> Unit,
) -> SortGroup {
  {
    selected,
    sources: [],
    stop: () => (),
    slots: [],
    from: sc.signal(None),
    target: sc.signal(None),
    drop,
  }
}

///|
fn SortGroup::find(self : SortGroup, id : @engine.StableId?) -> SortSlot? {
  if id is Some(key) && self.slots.search_by(z => z.node.id() == key) is Some(i) {
    Some(self.slots[i])
  } else {
    None
  }
}

///|
fn SortGroup::finish(self : SortGroup, commit : Bool) -> Unit {
  let sources = self.sources
  self.sources = []
  let end = self.find(self.target.peek())
  (self.stop)()
  self.stop = () => ()
  self.from.set(None)
  self.target.set(None)
  if commit && end is Some(b) && (b.enabled)() && !sources.is_empty() {
    let to = (b.pos)()
    for (slot, pos) in sources {
      if !(slot.enabled)() || (slot.pos)() != pos || pos == to {
        return
      }
    }
    (self.drop)(sources.map(x => x.1), to)
  }
}

///|
fn SortGroup::register(self : SortGroup, slot : SortSlot) -> Unit {
  self.slots.push(slot)
  slot.node
  .scope()
  .on_cleanup(() => {
    let id = Some(slot.node.id())
    if self.sources.any(x => physical_equal(x.0, slot)) ||
      self.target.peek() == id {
      self.finish(false)
    }
    if self.slots.search_by(z => physical_equal(z, slot)) is Some(i) {
      self.slots.remove(i) |> ignore
    }
  })
}

///|
pub fn Ui::sortable_empty(
  self : Ui,
  node : @signal.NodeHandle,
  group : SortGroup,
  list : UInt64,
) -> Unit {
  if physical_equal(node.scene(), self.scene()) {
    group.register({
      node,
      pos: () => { list, index: 0, },
      enabled: always,
      scroll: None,
    })
  }
}

///|
fn drag_edge(n : Float, len : Float) -> Double {
  if n < 18 {
    -9
  } else if n > len - 18 {
    9
  } else {
    0
  }
}

///|
/// Bind a slot in a vertical list (columns=1), row (columns=item count)
/// or grid. Share the group across lists. Positions are final display indices.
/// Alt+Left/Right moves a picked item between lists.
/// NBAX uses a Group handle and a live Status for moves.
pub fn Ui::sortable(
  self : Ui,
  slot : @signal.NodeHandle,
  group : SortGroup,
  pos : () -> SortPosition,
  label : () -> String,
  columns~ : Int32 = 1,
  handle? : @signal.NodeHandle,
  scroll? : @signal.Scroll,
  enabled~ : () -> Bool = always,
) -> Unit {
  let sc = slot.scope()
  let grip = handle.unwrap_or(slot)
  let zone : SortSlot = { pos, enabled, node: slot, scroll, }
  group.register(zone)
  let key = slot.id()
  let here = () => group.from.peek() == Some(key)
  let pointer : @signal.Signal[(Float, Float)?] = sc.signal(None)
  let tick : Ref[() -> Unit] = Ref(() => ())
  let timer = self.driver.timer(sc, () => (tick.val)())
  let stop = () => {
    timer.stop()
    pointer.set(None)
  }
  sc.on_cleanup(() => tick.val = () => ())
  let begin = () => {
    if group.from.peek() is Some(_) {
      group.finish(false)
    }
    let origin = pos()
    group.sources = [(zone, origin)]
    if (group.selected)(origin) {
      for z in group.slots {
        let p = (z.pos)()
        if p.list == origin.list &&
          p != origin &&
          (z.enabled)() &&
          (group.selected)(p) {
          group.sources.push((z, p))
        }
      }
      group.sources.sort_by((a, b) => a.1.index.compare(b.1.index))
    }
    group.stop = stop
    group.from.set(Some(key))
    group.target.set(Some(key))
  }
  let aim = (x : Float, y : Float) => {
    group.target.set(None)
    for id in self.driver.drop_path(x, y) {
      if group.find(Some(id)) is Some(z) && (z.enabled)() {
        group.target.set(Some(id))
        if z.scroll is Some(s) &&
          self.scene().accepted_node(s.node.id()) is Some(at) {
          let (x, y) = at.map.group().unmap_point(x, y)
          let v = at.rect_in(at.map)
          let dx = drag_edge(x - v.x, v.w)
          let dy = drag_edge(y - v.y, v.h)
          if dx != 0.0 || dy != 0.0 {
            s.scroll_by(if s.direction() is Rtl { -dx } else { dx }, dy)
            timer.start(32)
          }
        }
        break
      }
    }
  }
  tick.val = () => if pointer.peek() is Some((x, y)) { aim(x, y) }
  grip.bind_control_flags(() => control_flags(enabled(), 0U))
  self.driver.set_ax_role(grip, Some(Group)) |> ignore
  self.bind_ax_label(sc, grip, label)
  sc.effect(() => {
    if (!enabled() || !self.driver.window_active()) && here() {
      group.finish(false)
    }
  })
  let status = self.add_box(
    sc,
    slot,
    0UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(0.0)).with_h(Pt(0.0)),
  )
  self.driver.set_ax_role(status, Some(Status)) |> ignore
  sc.effect(() => {
    let msg = if group.from.get() == Some(key) &&
      group.find(group.target.get()) is Some(dest) {
      let to = (dest.pos)()
      label() +
      (if group.sources.length() > 1 {
        " × " + group.sources.length().to_string()
      } else {
        ""
      }) +
      " · " +
      (to.index + 1).to_string() +
      " / " +
      to.list.to_string()
    } else {
      ""
    }
    self.driver.set_ax_label(status, msg) |> ignore
    self.driver.set_ax_value(grip, msg) |> ignore
  })
  slot.bind_paint(() => {
    let p = self.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: if group.target.get() == Some(key) {
        p.accent
      } else if group.from.get() is Some(_) &&
        group.sources.any(x => physical_equal(x.0, zone)) {
        p.bg_active
      } else {
        p.bg_elevated
      },
    })
  })
  if self.driver.layer_scope(sc) is Some(owner) {
    self.driver.show_layer(
      owner,
      () => pointer.get() is Some(_),
      @signal.LayerSpec::new(
        self.next_key(),
        placement=ViewportOffset(0.0, 0.0),
        passive=true,
        topmost=true,
      ),
      (ls, mount) => {
        let card = self.surface(
          ls,
          mount,
          layout={
            ..@engine.LayoutStyle::default(),
            pad_t: 6.0,
            pad_b: 6.0,
            pad_l: 10.0,
            pad_r: 10.0,
          },
          paint=p => {
            ..@engine.PaintStyle::default(),
            bg: p.bg_selected,
            opacity: 0.85,
          },
        )
        self.text(ls, card, label, size=13.0, color=p => p.text_selected())
        |> ignore
        self.driver.set_ax_hidden(card, true) |> ignore
      },
      offset=() => {
        let (x, y) = pointer.get().unwrap_or((0.0, 0.0))
        (x + 10.0, y + 8.0)
      },
    )
    |> ignore
  }
  self.driver.bind_cursor(grip, grab_cursor) |> ignore
  let mut armed = false
  self.driver.on_drag(grip, e => {
    if e.phase is Down {
      armed = enabled()
      if group.from.peek() is Some(_) {
        group.finish(false)
      }
      return
    }
    if e.phase is Cancel || !enabled() || !self.driver.window_active() {
      if here() {
        group.finish(false)
      }
      return
    }
    if armed && !here() && drag_started(e) {
      armed = false
      self.driver.claim_drag() |> ignore
      begin()
    }
    if here() {
      pointer.set(Some((e.window_x, e.window_y)))
      aim(e.window_x, e.window_y)
      if e.phase is Up {
        group.finish(true)
      }
    }
  })
  |> ignore
  let shift = (delta : Int32) => {
    if here() && group.find(group.target.peek()) is Some(dest) {
      let cur = (dest.pos)()
      for z in group.slots {
        if (z.pos)().list == cur.list &&
          (z.pos)().index == cur.index + delta &&
          (z.enabled)() {
          group.target.set(Some(z.node.id()))
          if z.scroll is Some(s) {
            s.into_view(z.node)
          }
          break
        }
      }
    }
  }
  let switch_list = (direction : Int32) => {
    guard here() && group.find(group.target.peek()) is Some(dest) else {
      return
    }
    let cur = (dest.pos)()
    let lists : Array[UInt64] = []
    for item in group.slots {
      if (item.enabled)() && !lists.contains((item.pos)().list) {
        lists.push((item.pos)().list)
      }
    }
    guard lists.search(cur.list) is Some(i) && lists.length() > 1 else {
      return
    }
    let list = lists[(i + direction + lists.length()) % lists.length()]
    let mut best : SortSlot? = None
    for item in group.slots {
      if (item.pos)().list == list && (item.enabled)() {
        if best is Some(other) &&
          (cur.index - (other.pos)().index).abs() <=
          (cur.index - (item.pos)().index).abs() {
          continue
        }
        best = Some(item)
      }
    }
    if best is Some(target) {
      group.target.set(Some(target.node.id()))
      if target.scroll is Some(s) {
        s.into_view(target.node)
      }
    }
  }
  let toggle = () => {
    if pointer.peek() is None && enabled() {
      if here() {
        group.finish(true)
      } else {
        begin()
      }
    }
  }
  self.driver.on_keys(grip, () => {
    if !enabled() {
      return []
    }
    let keys = [(@engine.chord_key(0U, @engine.vk_space), toggle)]
    if group.from.get() == Some(key) {
      keys.push(
        (@engine.chord_key(0U, @engine.vk_escape), () => group.finish(false)),
      )
      keys.push(
        (
          @engine.chord_key(@engine.mod_alt, @engine.vk_left),
          () => switch_list(-1),
        ),
      )
      keys.push(
        (
          @engine.chord_key(@engine.mod_alt, @engine.vk_right),
          () => switch_list(1),
        ),
      )
      keys.push((@engine.chord_key(0U, @engine.vk_up), () => shift(-columns)))
      keys.push((@engine.chord_key(0U, @engine.vk_down), () => shift(columns)))
      keys.push((@engine.chord_key(0U, @engine.vk_left), () => shift(-1)))
      keys.push((@engine.chord_key(0U, @engine.vk_right), () => shift(1)))
    }
    keys
  })
  |> ignore
}
