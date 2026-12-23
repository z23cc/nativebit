///|
/// Selection of read-only text across many texts. `TextRegion` says what holds for it.
///
/// Everything here is reached through `SceneDriver::selecting`, which the first region makes, so an
/// app without one links none of it. All pointer input is in `TextRegion::pointer`.

///|
/// A place in the texts of a region: the key of an item and a UTF-16 offset in its text.
#derive(Eq, Debug)
pub(all) struct TextPoint {
  key : UInt64
  offset : Int32
}

///|
/// The texts of a region in reading order, read when a gesture, a key, a copy or a frame needs
/// them.
pub(all) struct TextItems {
  count : () -> Int32
  /// The key of item `i`. No other item of the region has it, and the item keeps it when its place
  /// or its text changes.
  key : (Int32) -> UInt64
  /// Where the item with this key is now, `None` when it is gone.
  index : (UInt64) -> Int32?
  /// The whole text of item `i`: what its node shows, and what is copied.
  text : (Int32) -> String
  /// The items with a text node now, in order.
  shown : () -> Array[(Int32, @engine.StableId)]
  /// What a copy puts between item `i - 1` and item `i`.
  joint : (Int32) -> String
  /// Scrolls to item `i`, which has no node now.
  reveal : (Int32) -> Unit
}

///|
/// An end of the selection, with the text its item had when the end was last known to be right.
priv struct SelectEnd {
  key : UInt64
  offset : Int32
  mut text : String
}

///|
priv struct Selected {
  region : TextRegion
  anchor : SelectEnd
  focus : SelectEnd
  /// The line of a focus at a soft wrap.
  affinity : @engine.CaretAffinity
  /// The x that Up and Down keep to, set by the first of them.
  goal : Float?
}

///|
/// A press in a region, from Down to Up.
priv struct SelectPress {
  region : TextRegion
  /// What the press itself selected: a place, a word or a line.
  from : SelectEnd
  to : SelectEnd
  /// 0 selects by character, 1 by word, 2 by line.
  unit : Int32
  x : Float
  y : Float
  mut last_x : Float
  mut last_y : Float
  mut dragging : Bool
  /// The nearest boxes around the press that scroll sideways and up and down.
  across : @engine.StableId
  down : @engine.StableId
}

///|
priv struct SelectHook {
  regions : Map[UInt64, TextRegion]
  /// Nodes whose text is not selectable, by packed id.
  skipped : Map[UInt64, Unit]
  mut current : Selected?
  /// Moves with every change of `current`.
  changed : Signal[Int32]
  mut press : SelectPress?
  /// The last press on text, to count clicks.
  mut clicks : Int32
  mut click_no : UInt32
  mut click_ns : UInt64
  mut click_x : Float
  mut click_y : Float
}

///|
/// A node whose texts select together. It reads them as an ordered list of items (`TextItems`), one
/// per leaf text. The items may be more than what is built: a virtualized list names all of its
/// items and builds a node for a few.
///
/// What holds for the selection:
///
/// - The driver owns it, and there is at most one in a window. Starting one ends the other. A
///   focused text field has a selection of its own, so while one has input focus there is none.
/// - Each end is a `TextPoint`: the key of an item and a UTF-16 offset in its text, never inside a
///   surrogate pair. It is never a node, so an end stays where it is when its row scrolls out and
///   its node goes. The anchor is where it began and the focus is the end that moves. Which of them
///   comes first is asked of the items each time.
/// - It survives a change of the texts when both ends still mean the same place: the item is there
///   and its text up to the offset is what it was. Text that grows at its end keeps the selection,
///   and what is between the ends may change freely. Otherwise it ends. It never moves to a place
///   that the user did not pick.
/// - It also ends with Escape, with a press on other text, with a press outside the region that no
///   control takes, and with its region. Losing focus does not end it, or its own menu would.
/// - Both ends in the same place select nothing: that is where a click was, and where Shift+arrows
///   begin.
pub struct TextRegion {
  node : NodeHandle
  priv driver : SceneDriver
  priv hook : SelectHook
  priv items : () -> TextItems
  priv color : () -> @nb.Color
  /// The node that has keyboard focus for the region.
  priv focus : NodeHandle
  priv timer : Timer
  priv copied : ((ClipboardResult) -> Unit)?
}

///|
/// How far the pointer moves before a press is a drag.
let select_slop_pt : Float = 3.0

///|
fn SceneDriver::select_hook(self : SceneDriver) -> SelectHook {
  match self.selecting {
    Some(h) => h
    None => {
      let h : SelectHook = {
        regions: Map([]),
        skipped: Map([]),
        current: None,
        changed: self.root_scope.signal(0),
        press: None,
        clicks: 0,
        click_no: 0U,
        click_ns: 0UL,
        click_x: 0.0,
        click_y: 0.0,
      }
      self.selecting = Some(h)
      self.add_painter(self.root_scope, shaper => {
        self.paint_selection(h, shaper)
      })
      self.root_scope.on_cleanup(() => self.selecting = None)
      h
    }
  }
}

///|
/// Makes the texts under `node` select together, with the pointer and the keyboard, and copies
/// what is selected. `TextRegion` says how long a selection lasts.
///
/// `items` lists the texts. Without it they are the text nodes under `node` in tree order, one
/// item each and one line each in a copy. Left out are text fields, controls (whatever has an
/// action and is not an inline link), hidden nodes, regions inside this one, which select on their
/// own, and what `skip_selection` names. A text node that is built again is another item.
///
/// `color` paints the selection behind the glyphs. Keyboard focus is on `focus`, or on `node`
/// itself, which then becomes a stop in the Tab order. `on_copy` hears how every copy went.
///
/// The region goes with the scope of `node`. It takes no input when it is made while a frame is in
/// flight, or for a node that is not alive, is of another window or is bound to the host.
pub fn SceneDriver::text_region(
  self : SceneDriver,
  node : NodeHandle,
  color~ : () -> @nb.Color,
  items? : () -> TextItems,
  focus? : NodeHandle,
  on_copy? : (ClipboardResult) -> Unit,
) -> TextRegion {
  let hook = self.select_hook()
  let k = pack_id(node.id())
  let sc = node.scope()
  let tick : Ref[() -> Unit] = Ref(() => ())
  let region : TextRegion = {
    node,
    driver: self,
    hook,
    items: match items {
      Some(f) => f
      None => () => self.plain_items(hook, node)
    },
    color,
    focus: focus.unwrap_or(node),
    timer: self.timer(sc, () => (tick.val)()),
    copied: on_copy,
  }
  guard !self.graph.is_write_gate_closed() &&
    self.on_keys(node, () => region.keys(), repeat=select_repeats) else {
    return region
  }
  tick.val = () => region.autoscroll()
  if focus is None {
    self.scene.set_control_flags(node.id(), @engine.ctrl_focusable) |> ignore
  }
  self.on_drag(node, ev => region.pointer(ev)) |> ignore
  self.on_press_outside(node, () => {
    region.pressed_outside()
    false
  })
  |> ignore
  self.bind_cursor(node, _ => {
    let selects = hook.press is Some(p) &&
      physical_equal(p.region, region) &&
      p.dragging
    if selects || region.is_under_pointer() {
      Some(IBeam)
    } else {
      None
    }
  })
  |> ignore
  hook.regions[k] = region
  // Its color follows the theme.
  sc.effect(() => {
    color() |> ignore
    self.scene.mark_dirty(@engine.dirty_paint)
  })
  sc.on_cleanup(() => {
    hook.regions.remove(k)
    tick.val = () => ()
    if hook.press is Some(p) && physical_equal(p.region, region) {
      hook.press = None
    }
    if hook.current is Some(s) && physical_equal(s.region, region) {
      self.put_selection(hook, None)
    }
  })
  region
}

///|
/// Leaves the text in `node` out of the region around it: markers, line numbers, labels of
/// controls. It is not selected and not copied, and a press on it changes no selection.
pub fn SceneDriver::skip_selection(
  self : SceneDriver,
  node : NodeHandle,
) -> Bool {
  guard physical_equal(node.scene(), self.scene) && node.is_alive() else {
    return false
  }
  let hook = self.select_hook()
  let k = pack_id(node.id())
  hook.skipped[k] = ()
  node.scope().on_cleanup(() => hook.skipped.remove(k))
  true
}

///|
/// Whether the pointer is over text of this region.
fn TextRegion::is_under_pointer(self : TextRegion) -> Bool {
  let driver = self.driver
  // Not the hovered node: only what takes a press is ever hovered, and plain text does not.
  guard driver.pointer_at is Some((x, y)) else { return false }
  let top = driver.hit_accepted(x, y, false)
  driver.scene.text_of(top) is Some(_) &&
  driver.layer_ok(top) &&
  driver.region_of(self.hook, top) is Some(at) &&
  physical_equal(at, self)
}

///|
/// The region a press on `top` is for, `None` on a control or on text that is left out.
fn SceneDriver::region_of(
  self : SceneDriver,
  hook : SelectHook,
  top : @engine.StableId,
) -> TextRegion? {
  let found : Ref[TextRegion?] = Ref(None)
  self.scene.ax_live_is_hidden(top, p => {
    let id = engine_unpack(p)
    match hook.regions.get(pack_id(id)) {
      Some(r) => {
        found.val = Some(r)
        true
      }
      None => !self.is_selectable_part(hook, id)
    }
  })
  |> ignore
  found.val
}

///|
/// Whether text in `id` belongs to the region around it.
fn SceneDriver::is_selectable_part(
  self : SceneDriver,
  hook : SelectHook,
  id : @engine.StableId,
) -> Bool {
  let k = pack_id(id)
  !hook.skipped.contains(k) &&
  !self.fields.contains(k) &&
  (
    self.scene.control_flags_of(id) &
    (@engine.ctrl_text_input | @engine.ctrl_text_line_numbers)
  ) ==
  0U &&
  (
    self.scene.action_ref(id) is None ||
    (self.cursor_hook is Some(c) && c.links.contains(k))
  )
}

///|
/// The text nodes under `node`, one item each.
fn SceneDriver::plain_items(
  self : SceneDriver,
  hook : SelectHook,
  node : NodeHandle,
) -> TextItems {
  let ids : Array[@engine.StableId] = []
  letrec walk = (id : @engine.StableId) => {
    for child in self.scene.children_ids(id) {
      if !hook.regions.contains(pack_id(child)) &&
        self.hidden.get(engine_pack(child)) != Some(true) &&
        self.is_selectable_part(hook, child) {
        if self.scene.text_of(child) is Some(_) {
          ids.push(child)
        }
        walk(child)
      }
    }
  }
  walk(node.id())
  {
    count: () => ids.length(),
    key: i => pack_id(ids[i]),
    index: k => ids.search_by(id => pack_id(id) == k),
    text: i => self.scene.text_of(ids[i]).map_or("", t => t.0),
    shown: () => ids.mapi((i, id) => (i, id)),
    joint: _ => "\n",
    reveal: _ => (),
  }
}

///|
/// Where the end is now, `None` when it lost its place.
fn SelectEnd::place(self : SelectEnd, items : TextItems) -> (Int32, Int32)? {
  guard (items.index)(self.key) is Some(i) else { return None }
  let text = (items.text)(i)
  if text != self.text {
    guard text.length() >= self.offset &&
      text[:self.offset] == self.text[:self.offset] else {
      return None
    }
    self.text = text
  }
  Some((i, self.offset))
}

///|
fn TextItems::end_at(self : TextItems, i : Int32, offset : Int32) -> SelectEnd {
  { key: (self.key)(i), offset, text: (self.text)(i), }
}

///|
/// The text of `[from, to)`, places of `SelectEnd::place`.
fn TextItems::slice(
  self : TextItems,
  from : (Int32, Int32),
  to : (Int32, Int32),
) -> String {
  let out = StringBuilder()
  for i in from.0..<=to.0 {
    if i > from.0 {
      out.write_string((self.joint)(i))
    }
    let text = (self.text)(i)
    let start = if i == from.0 { from.1 } else { 0 }
    let end = if i == to.0 { to.1 } else { text.length() }
    out.write_view(text[start:end])
  }
  out.to_string()
}

///|
/// The selection with its ends placed, first and last, while the rules of `TextRegion` keep it.
fn SceneDriver::live_selection(
  self : SceneDriver,
  hook : SelectHook,
) -> (Selected, TextItems, (Int32, Int32), (Int32, Int32))? {
  guard hook.current is Some(s) && self.focused_field() is None else {
    return None
  }
  let items = self.graph.untrack(s.region.items)
  self.graph.untrack(() => {
    guard s.anchor.place(items) is Some(a) && s.focus.place(items) is Some(f) else {
      return None
    }
    if a <= f {
      Some((s, items, a, f))
    } else {
      Some((s, items, f, a))
    }
  })
}

///|
fn SceneDriver::put_selection(
  self : SceneDriver,
  hook : SelectHook,
  next : Selected?,
) -> Unit {
  if hook.current is None && next is None {
    return
  }
  hook.current = next
  hook.changed.update(n => n + 1)
  self.scene.mark_dirty(@engine.dirty_paint)
}

///|
/// Draws the selection over the texts that are built, in a frame whose overlays were just cleared.
fn SceneDriver::paint_selection(
  self : SceneDriver,
  hook : SelectHook,
  shaper : &@engine.TextLayoutPort,
) -> Unit {
  guard hook.current is Some(_) else { return }
  guard self.live_selection(hook) is Some((s, items, from, to)) else {
    self.put_selection(hook, None)
    return
  }
  guard from != to else { return }
  let color = self.graph.untrack(s.region.color)
  for item in (items.shown)() {
    let (i, id) = item
    guard i >= from.0 && i <= to.0 else { continue }
    self.scene.paint_text_selection(
      shaper,
      id,
      if i == from.0 {
        from.1
      } else {
        0
      },
      if i == to.0 {
        to.1
      } else {
        (items.text)(i).length()
      },
      color,
      self.vw,
      self.vh,
    )
  }
}

///|
fn TextRegion::is_live(self : TextRegion) -> Bool {
  self.hook.regions.contains(pack_id(self.node.id()))
}

///|
/// The selection of this region now, when it has the window's.
fn TextRegion::live(
  self : TextRegion,
) -> (Selected, TextItems, (Int32, Int32), (Int32, Int32))? {
  match self.driver.live_selection(self.hook) {
    Some(live) if physical_equal(live.0.region, self) => Some(live)
    _ => None
  }
}

///|
/// The anchor and the focus of the selection in this region, `None` when the window's selection is
/// elsewhere or there is none. Follows the selection in an effect.
pub fn TextRegion::selection(self : TextRegion) -> (TextPoint, TextPoint)? {
  self.hook.changed.get() |> ignore
  self
  .live()
  .map(live => {
    let point = (e : SelectEnd) => TextPoint::{ key: e.key, offset: e.offset, }
    (point(live.0.anchor), point(live.0.focus))
  })
}

///|
/// Whether some text of this region is selected. Follows the selection in an effect.
pub fn TextRegion::has_selection(self : TextRegion) -> Bool {
  self.hook.changed.get() |> ignore
  self.live() is Some((_, _, from, to)) && from != to
}

///|
/// The selected text: the parts of the items with their joints in between. It is the text the
/// items have, so it includes what an ellipsis or `max_lines` hides between the two ends, and it
/// never has the `…` that stands for it.
pub fn TextRegion::selected_text(self : TextRegion) -> String {
  match self.live() {
    Some((_, items, from, to)) =>
      self.driver.graph.untrack(() => items.slice(from, to))
    None => ""
  }
}

///|
/// Selects from `anchor` to `focus`. `false` when one of the items is not there.
pub fn TextRegion::select(
  self : TextRegion,
  anchor : TextPoint,
  focus : TextPoint,
) -> Bool {
  guard self.is_live() else { return false }
  self.driver.graph.untrack(() => {
    let items = (self.items)()
    let end = (p : TextPoint) => {
      (items.index)(p.key).map(i => {
        items.end_at(i, @engine.align_utf16_down((items.text)(i), p.offset))
      })
    }
    guard end(anchor) is Some(anchor) && end(focus) is Some(focus) else {
      return false
    }
    self.put(anchor, focus)
    true
  })
}

///|
fn TextRegion::put(
  self : TextRegion,
  anchor : SelectEnd,
  focus : SelectEnd,
  affinity~ : @engine.CaretAffinity = Downstream,
  goal~ : Float? = None,
) -> Unit {
  self.driver.put_selection(
    self.hook,
    Some({ region: self, anchor, focus, affinity, goal, }),
  )
}

///|
/// Selects every text of the region, and gives the region keyboard focus.
pub fn TextRegion::select_all(self : TextRegion) -> Unit {
  guard self.is_live() else { return }
  self.take_focus()
  self.driver.graph.untrack(() => {
    let items = (self.items)()
    let n = (items.count)()
    if n > 0 {
      self.put(
        items.end_at(0, 0),
        items.end_at(n - 1, (items.text)(n - 1).length()),
      )
    }
  })
}

///|
/// Ends the selection when it is in this region.
pub fn TextRegion::clear(self : TextRegion) -> Unit {
  if self.hook.current is Some(s) && physical_equal(s.region, self) {
    self.driver.put_selection(self.hook, None)
  }
}

///|
/// Asks the host to copy the selected text. `on_copy` hears the result. Nothing selected copies
/// nothing.
pub fn TextRegion::copy(self : TextRegion) -> Unit {
  let text = self.selected_text()
  guard !text.is_empty() else { return }
  let done : Ref[((ClipboardResult) -> Unit)?] = Ref(self.copied)
  // A slow host may answer after the region has gone; it then holds this cell only.
  let link = self.node.scope().child()
  link.on_cleanup(() => done.val = None)
  self.driver.request_copy(text, r => {
    let told = done.val
    link.dispose()
    if told is Some(f) {
      f(r)
    }
  })
}

///|
/// Gives the region keyboard focus without scrolling to it, so that its keys work.
pub fn TextRegion::take_focus(self : TextRegion) -> Unit {
  self.driver.focus_node(self.focus.id(), pointer=true) |> ignore
}

///|
fn TextRegion::pressed_outside(self : TextRegion) -> Unit {
  guard self.hook.current is Some(s) && physical_equal(s.region, self) else {
    return
  }
  // What a control outside does may be about the selected text.
  if self.driver.pointer_at is Some((x, y)) &&
    self.driver.hit_accepted(x, y, true).is_present() {
    return
  }
  self.clear()
}

///|
/// All pointer input of a region: the drag of its node.
fn TextRegion::pointer(self : TextRegion, ev : DragEvent) -> Unit {
  let hook = self.hook
  match ev.phase {
    Down => {
      hook.press = None
      self.driver.graph.untrack(() => self.press_down(ev.x, ev.y))
    }
    Move | Up => {
      guard hook.press is Some(p) && physical_equal(p.region, self) else {
        return
      }
      p.last_x = ev.x
      p.last_y = ev.y
      if !p.dragging &&
        (ev.x - p.x).abs().max((ev.y - p.y).abs()) >= select_slop_pt {
        p.dragging = true
        // The press has become a selection, so its release follows no link.
        self.driver.claim_drag() |> ignore
        self.take_focus()
      }
      if p.dragging {
        self.driver.graph.untrack(() => self.drag_to(p))
      }
      if ev.phase is Up {
        self.end_press()
      }
    }
    Cancel => self.end_press()
  }
}

///|
fn TextRegion::end_press(self : TextRegion) -> Unit {
  self.hook.press = None
  self.timer.stop()
}

///|
fn TextRegion::press_down(self : TextRegion, x : Float, y : Float) -> Unit {
  let hook = self.hook
  let driver = self.driver
  let (ns, mods, click) = match driver.pointer {
    Some({ drag: Some(ds), click, .. }) => (ds.down_ns, ds.down_mods, click)
    _ => (0UL, 0U, @engine.StableId::invalid())
  }
  let adjacent = driver.presses == hook.click_no + 1U
  let clicks = hook.clicks
  hook.clicks = 0
  let top = driver.hit_accepted(x, y, false)
  guard driver.region_of(hook, top) is Some(at) && physical_equal(at, self) else {
    return
  }
  let items = (self.items)()
  guard self.point_at(items, x, y) is Some((i, offset, affinity)) else {
    return
  }
  let start = (from : SelectEnd, to : SelectEnd, unit : Int32) => {
    hook.press = Some({
      region: self,
      from,
      to,
      unit,
      x,
      y,
      last_x: x,
      last_y: y,
      dragging: false,
      across: self.scroller(top, across=true),
      down: self.scroller(top, across=false),
    })
  }
  let here = items.end_at(i, offset)
  // A press on a link may be about to follow it: the selection changes only once it is a drag.
  if click.is_present() {
    start(here, here, 0)
    return
  }
  if (mods & @engine.mod_shift) != 0U && self.live() is Some((s, _, _, _)) {
    start(s.anchor, s.anchor, 0)
    self.put(s.anchor, here, affinity~)
    return
  }
  let again = clicks > 0 &&
    clicks < 3 &&
    adjacent &&
    ns > 0UL &&
    hook.click_ns > 0UL &&
    ns >= hook.click_ns &&
    ns - hook.click_ns <= driver.double_click_ns &&
    (x - hook.click_x).abs() <= 4.0 &&
    (y - hook.click_y).abs() <= 4.0
  hook.clicks = if again { clicks + 1 } else { 1 }
  hook.click_no = driver.presses
  hook.click_ns = ns
  hook.click_x = x
  hook.click_y = y
  if hook.clicks == 1 {
    start(here, here, 0)
    self.put(here, here, affinity~)
    return
  }
  let unit = hook.clicks - 1
  guard self.unit_at(items, x, y, unit) is Some((i, a, b)) else { return }
  let (from, to) = (items.end_at(i, a), items.end_at(i, b))
  start(from, to, unit)
  self.put(from, to)
}

///|
/// The word or the line under the point, and the item it is in.
fn TextRegion::unit_at(
  self : TextRegion,
  items : TextItems,
  x : Float,
  y : Float,
  unit : Int32,
) -> (Int32, Int32, Int32)? {
  guard self.driver.text_shaper is Some(shaper) &&
    self.nearest(items, x, y) is Some((i, id)) &&
    self.driver.scene.text_glyph_at(shaper, id, x, y) is Some(at) else {
    return None
  }
  let (a, b) = code_unit_range((items.text)(i), unit, at)
  Some((i, a, b))
}

///|
/// Moves the focus of the selection to where the pointer of `p` is.
fn TextRegion::drag_to(self : TextRegion, p : SelectPress) -> Unit {
  let (x, y, beyond) = self.clamp_to_scrollers(p)
  if beyond != (0.0, 0.0) && !self.timer.is_pending() {
    self.timer.start(16)
  }
  let items = (self.items)()
  guard p.from.place(items) is Some(from) && p.to.place(items) is Some(to) else {
    self.clear()
    self.end_press()
    return
  }
  if p.unit == 0 {
    if self.point_at(items, x, y) is Some((i, offset, affinity)) {
      self.put(p.from, items.end_at(i, offset), affinity~)
    }
    return
  }
  guard self.unit_at(items, x, y, p.unit) is Some((i, a, b)) else { return }
  if (i, a) < from {
    self.put(p.to, items.end_at(i, a))
  } else {
    self.put(p.from, if (i, b) > to { items.end_at(i, b) } else { p.to })
  }
}

///|
/// Once a frame while the pointer of a drag is past the edge of what scrolls around the press.
fn TextRegion::autoscroll(self : TextRegion) -> Unit {
  guard self.hook.press is Some(p) &&
    physical_equal(p.region, self) &&
    p.dragging &&
    self.driver.dragging() else {
    return
  }
  let (_, _, (dx, dy)) = self.clamp_to_scrollers(p)
  let scene = self.driver.scene
  let step = (d : Float) => {
    let speed = (d.abs() * (0.3 : Float)).clamp(min=2.0, max=40.0).to_double()
    if d < 0.0 {
      -speed
    } else if d > 0.0 {
      speed
    } else {
      0.0
    }
  }
  if scene.scroll_offset_d(p.across) is Some((sx, sy)) && dx != 0.0 {
    scene.apply_scroll_request(p.across, sx + step(dx), sy) |> ignore
  }
  if scene.scroll_offset_d(p.down) is Some((sx, sy)) && dy != 0.0 {
    scene.apply_scroll_request(p.down, sx, sy + step(dy)) |> ignore
  }
  self.driver.graph.untrack(() => self.drag_to(p))
}

///|
/// The pointer of `p` brought back to the edge of what still scrolls towards it, and how far past
/// that edge it is.
fn TextRegion::clamp_to_scrollers(
  self : TextRegion,
  p : SelectPress,
) -> (Float, Float, (Float, Float)) {
  let driver = self.driver
  let scene = driver.scene
  let none : Float = 0.0
  let edges = (id : @engine.StableId, across : Bool, at : Float, other : Float) => {
    guard scene.scroll_offset_d(id) is Some(offset) &&
      scene.visible_rect(id, driver.vw, driver.vh) is Some(r) else {
      return (at, none)
    }
    let limits = scene.scroll_limits(id)
    let (lo, hi, side_lo, side_hi, now, max) = if across {
      (r.x, r.x + r.w, r.y, r.y + r.h, offset.0, limits.0)
    } else {
      (r.y, r.y + r.h, r.x, r.x + r.w, offset.1, limits.1)
    }
    if across && (other < side_lo || other > side_hi) {
      (at, none)
    } else if at < lo && now > 0.0 {
      (lo, at - lo)
    } else if at > hi && now < max {
      (hi, at - hi)
    } else {
      (at, none)
    }
  }
  let (x, dx) = edges(p.across, true, p.last_x, p.last_y)
  let (y, dy) = edges(p.down, false, p.last_y, p.last_x)
  (x, y, (dx, dy))
}

///|
/// The nearest box around `id` that has somewhere to scroll.
fn TextRegion::scroller(
  self : TextRegion,
  id : @engine.StableId,
  across~ : Bool,
) -> @engine.StableId {
  let scene = self.driver.scene
  let found = Ref(@engine.StableId::invalid())
  scene.ax_live_is_hidden(id, p => {
    let id = engine_unpack(p)
    let limits = scene.scroll_limits(id)
    let scrolls = (if across { limits.0 } else { limits.1 }) > 0.0
    if scrolls {
      found.val = id
    }
    scrolls
  })
  |> ignore
  found.val
}

///|
/// The item whose text a point is for. A point in no text takes the nearest text on its row. When
/// a text that ends above the point in another column is nearer, the point stays in that column.
/// On no row it takes the vertically nearest text.
fn TextRegion::nearest(
  self : TextRegion,
  items : TextItems,
  x : Float,
  y : Float,
) -> (Int32, @engine.StableId)? {
  let driver = self.driver
  let mut row : (Float, (Int32, @engine.StableId), @nb.Rect)? = None
  let mut above : (Float, (Int32, @engine.StableId), @nb.Rect)? = None
  let mut any : (Float, Float, (Int32, @engine.StableId))? = None
  for item in (items.shown)() {
    guard driver.scene.visible_rect(item.1, driver.vw, driver.vh) is Some(r) &&
      r.h > 0.0 else {
      continue
    }
    let dx = (r.x - x).max(x - r.x - r.w).max(0.0)
    let dy = (r.y - y).max(y - r.y - r.h).max(0.0)
    if dx == 0.0 && dy == 0.0 {
      return Some(item)
    }
    if dy == 0.0 && !(row is Some((d, _, _)) && d <= dx) {
      row = Some((dx, item, r))
    }
    if dx == 0.0 && y > r.y && !(above is Some((d, _, _)) && d <= dy) {
      above = Some((dy, item, r))
    }
    if !(any is Some((dx0, dy0, _)) && (dy0, dx0) <= (dy, dx)) {
      any = Some((dx, dy, item))
    }
  }
  match (row, above) {
    (Some((dx, _, r)), Some((dy, item, c))) if dy < dx &&
      (c.x + c.w <= r.x || r.x + r.w <= c.x) => Some(item)
    (Some((_, item, _)), _) => Some(item)
    _ => any.map(a => a.2)
  }
}

///|
/// The place a point is for. Above the first text it is the start, and below the last one the end.
fn TextRegion::point_at(
  self : TextRegion,
  items : TextItems,
  x : Float,
  y : Float,
) -> (Int32, Int32, @engine.CaretAffinity)? {
  guard self.nearest(items, x, y) is Some((i, id)) &&
    self.driver.scene.abs_rect(id) is Some(r) else {
    return None
  }
  let length = (items.text)(i).length()
  if i == 0 && y < r.y {
    return Some((i, 0, Downstream))
  }
  if i == (items.count)() - 1 && y > r.y + r.h {
    return Some((i, length, Downstream))
  }
  guard self.driver.text_shaper is Some(shaper) &&
    self.driver.scene.text_caret_at(shaper, id, x, y)
    is Some((offset, affinity)) else {
    return None
  }
  Some((i, offset.min(length), affinity))
}

///|
/// The chords of a region. Those that need a selection are only there with one, so that without it
/// the boxes around the region keep theirs.
fn TextRegion::keys(self : TextRegion) -> Array[(UInt32, () -> Unit)] {
  let pm = self.driver.primary_mod
  let shift = @engine.mod_shift
  let alt = @engine.mod_alt
  let keys : Array[(UInt32, () -> Unit)] = [
    (@engine.chord_char(pm, 'a'), () => self.select_all()),
  ]
  let live = self.live()
  if live is Some((_, _, from, to)) && from != to {
    keys.push((@engine.chord_char(pm, 'c'), () => self.copy()))
    keys.push((@engine.chord_key(0U, @engine.vk_escape), () => self.clear()))
  }
  if live is Some(_) || self.driver.input_focus() == self.focus.id() {
    let add = (mods : UInt32, vk : UInt32, step : SelectStep) => {
      keys.push(
        (@engine.chord_key(mods | shift, vk), () => self.move_focus(step)),
      )
    }
    add(0U, @engine.vk_left, Character(false))
    add(0U, @engine.vk_right, Character(true))
    add(0U, @engine.vk_up, Line(false))
    add(0U, @engine.vk_down, Line(true))
    add(alt, @engine.vk_left, Word(false))
    add(alt, @engine.vk_right, Word(true))
    if pm == @engine.mod_ctrl {
      add(pm, @engine.vk_left, Word(false))
      add(pm, @engine.vk_right, Word(true))
    }
  }
  keys
}

///|
fn select_repeats(chord : UInt32) -> Bool {
  (chord & @engine.mod_shift) != 0U
}

///|
/// What a key moves the focus by, forward or back.
priv enum SelectStep {
  Character(Bool)
  Word(Bool)
  Line(Bool)
}

///|
/// Moves the focus of the selection by `step` and scrolls to it. Without a selection it begins at
/// the first text in sight.
fn TextRegion::move_focus(self : TextRegion, step : SelectStep) -> Unit {
  let driver = self.driver
  driver.graph.untrack(() => {
    let items = (self.items)()
    let (anchor, focus, affinity, goal) = match self.live() {
      Some((s, _, _, _)) => (s.anchor, s.focus, s.affinity, s.goal)
      None => {
        let first = (items.shown)()
          .iter()
          .find_first(item => {
            driver.scene.visible_rect(item.1, driver.vw, driver.vh) is Some(_)
          })
        guard first is Some((i, _)) else { return }
        let at = items.end_at(i, 0)
        (at, at, @engine.CaretAffinity::Downstream, None)
      }
    }
    guard focus.place(items) is Some((i, o)) else { return }
    let text = (items.text)(i)
    let last = (items.count)() - 1
    let mut next = (i, o, @engine.CaretAffinity::Downstream)
    let mut keep : Float? = None
    match step {
      Character(true) | Word(true) =>
        if o < text.length() {
          next = (
            i,
            if step is Word(_) {
              @engine.next_word_boundary(text, o)
            } else {
              @engine.next_code_point(text, o)
            },
            Downstream,
          )
        } else if i < last {
          next = (
            i + 1,
            if step is Word(_) {
              @engine.next_word_boundary((items.text)(i + 1), 0)
            } else {
              0
            },
            Downstream,
          )
        }
      Character(false) | Word(false) =>
        if o > 0 {
          next = (
            i,
            if step is Word(_) {
              @engine.prev_word_boundary(text, o)
            } else {
              @engine.prev_code_point(text, o)
            },
            Downstream,
          )
        } else if i > 0 {
          let text = (items.text)(i - 1)
          next = (
            i - 1,
            if step is Word(_) {
              @engine.prev_word_boundary(text, text.length())
            } else {
              text.length()
            },
            Downstream,
          )
        }
      Line(forward) => {
        let (to, x) = self.line_step(items, i, o, affinity, goal, forward)
        next = to
        keep = x
      }
    }
    self.put(anchor, items.end_at(next.0, next.1), affinity=next.2, goal=keep)
    self.reveal(items, next.0, next.1, next.2)
  })
}

///|
/// One visual line up or down from offset `o` of item `i`, at the x it started from.
fn TextRegion::line_step(
  self : TextRegion,
  items : TextItems,
  i : Int32,
  o : Int32,
  affinity : @engine.CaretAffinity,
  goal : Float?,
  forward : Bool,
) -> ((Int32, Int32, @engine.CaretAffinity), Float?) {
  let scene = self.driver.scene
  let shown = (items.shown)()
  let node = (i : Int32) => {
    shown.iter().find_first(item => item.0 == i).map(item => item.1)
  }
  let mut x = goal
  if self.driver.text_shaper is Some(shaper) && node(i) is Some(id) {
    let caret = (pos : Int32, affinity : @engine.CaretAffinity) => {
      scene.text_caret_rect(shaper, id, pos, affinity~)
    }
    if caret(o, affinity) is Some(at) {
      let gx = goal.unwrap_or(at.x)
      x = Some(gx)
      let y = if forward { at.y + at.h + 0.5 } else { at.y - 0.5 }
      if scene.text_caret_at(shaper, id, gx, y) is Some((pos, side)) &&
        caret(pos, side) is Some(to) &&
        (to.y - at.y).abs() > 0.5 {
        return ((i, pos, side), x)
      }
      let j = if forward { i + 1 } else { i - 1 }
      if node(j) is Some(id) &&
        scene.abs_rect(id) is Some(r) &&
        scene.text_caret_at(
          shaper,
          id,
          gx,
          if forward {
            r.y - 1.0
          } else {
            r.y + r.h + 1.0
          },
        )
        is Some((pos, side)) {
        return ((j, pos, side), x)
      }
    }
  }
  let j = if forward { i + 1 } else { i - 1 }
  let to = if j < 0 {
    (0, 0)
  } else if j >= (items.count)() {
    (i, (items.text)(i).length())
  } else if forward {
    (j, 0)
  } else {
    (j, (items.text)(j).length())
  }
  ((to.0, to.1, Downstream), x)
}

///|
/// Scrolls the boxes around the caret at offset `o` of item `i` until it is in sight.
fn TextRegion::reveal(
  self : TextRegion,
  items : TextItems,
  i : Int32,
  o : Int32,
  affinity : @engine.CaretAffinity,
) -> Unit {
  let scene = self.driver.scene
  guard (items.shown)().iter().find_first(item => item.0 == i) is Some((_, id)) else {
    (items.reveal)(i)
    return
  }
  guard self.driver.text_shaper is Some(shaper) else { return }
  scene.ax_live_is_hidden(id, p => {
    let box = engine_unpack(p)
    if scene.scroll_limits(box) != (0.0, 0.0) &&
      scene.scroll_offset_d(box) is Some((sx, sy)) &&
      scene.abs_rect(box) is Some(r) &&
      scene.text_caret_rect(shaper, id, o, affinity~) is Some(caret) {
      scene.apply_scroll_request(
        box,
        sx +
        scroll_delta(
          (caret.x - r.x).to_double(),
          caret.w.to_double(),
          r.w.to_double(),
          Nearest,
        ),
        sy +
        scroll_delta(
          (caret.y - r.y).to_double(),
          caret.h.to_double(),
          r.h.to_double(),
          Nearest,
        ),
      )
      |> ignore
    }
    false
  })
  |> ignore
}
