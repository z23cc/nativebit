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
/// them. While something is selected an effect reads them too: a signal that they read is what
/// tells the region in the same turn that an end of the selection has lost its place.
pub(all) struct TextItems {
  count : () -> Int32
  /// The key of item `i`. No other item of the region has it, and the item keeps it when its place
  /// or its text changes.
  key : (Int32) -> UInt64
  /// Where the item with this key is now, `None` when it is gone.
  index : (UInt64) -> Int32?
  /// The whole text of item `i`: what its node shows.
  text : (Int32) -> String
  /// What a copy takes for item `i` from one offset to another, when it is not that part of its
  /// text. A character that stands for a formula or a picture then copies as something to read, and an
  /// end of the selection holds its place by what a copy takes up to it, however that shows.
  copied : ((Int32, Int32, Int32) -> String)?
  /// The items with a text node now, in order.
  shown : () -> Array[(Int32, @engine.StableId)]
  /// What a copy puts between item `i - 1` and item `i`.
  joint : (Int32) -> String
  /// Scrolls to item `i`, which has no node now.
  reveal : (Int32) -> Unit
}

///|
/// An end of the selection, with what a copy took of its item up to it.
priv struct SelectEnd {
  key : UInt64
  mut offset : Int32
  before : String
}

///|
priv struct Selected {
  region : TextRegion
  anchor : SelectEnd
  focus : SelectEnd
  /// The line of a focus at a soft wrap.
  affinity : @engine.CaretAffinity
  /// The x that Up and Down keep to, set by the first of them, from the left edge of the text the
  /// focus is in: a scroll or a zoom in between does not move it.
  goal : Float?
}

///|
/// A press in a region, from Down to Up.
priv struct SelectPress {
  region : TextRegion
  /// What the press itself selected: a place, a word or a paragraph.
  from : SelectEnd
  to : SelectEnd
  /// 0 selects by character, 1 by word, 2 by paragraph.
  unit : Int32
  /// Points of the window.
  x : Float
  y : Float
  mut dragging : Bool
  reach : DragReach
}

///|
/// Where the pointer of a selecting drag is, and what scrolls when it is past an edge.
priv struct DragReach {
  /// Points of the window.
  mut x : Float
  mut y : Float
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
  /// Moves with every change of `current`, and when a press begins that leaves it.
  changed : Signal[Int32]
  /// Moves when a text node changed or went, while a region that reads its texts from the nodes has
  /// the selection or a press.
  texts : Signal[Int32]
  mut press : SelectPress?
  /// The last press on text, to count clicks.
  mut clicks : Int32
  mut click_no : UInt32
  mut click_ns : UInt64
  mut click_x : Float
  mut click_y : Float
  /// Ends the selection, wherever it is. Behind the hook, so that the focus code that asks links
  /// nothing of this file.
  end : () -> Unit
}

///|
/// A node whose texts select together. It reads them as an ordered list of items (`TextItems`), one
/// per leaf text. The items may be more than what is built: a virtualized list names all of its
/// items and builds a node for a few.
///
/// What holds for the selection:
///
/// - The driver owns it, and there is at most one in a window. Starting one ends the other. A
///   focused text field has a selection of its own, so none is left once one has input focus, and
///   none begins while it has.
/// - Each end is a `TextPoint`: the key of an item and a UTF-16 offset in its text. The user never
///   puts one inside what a reader takes for one character. It is never a node, so an end stays
///   where it is when its row scrolls out and its node goes. The anchor is where it began and the
///   focus is the end that moves. Which of them comes first is asked of the items each time.
/// - It survives a change of the texts when both ends still mean the same place: the item is there
///   and what a copy takes up to the offset is what it was. Text that grows at its end keeps the selection,
///   and what is between the ends may change freely. Otherwise it ends, in the turn that changed
///   the texts and for good: putting the text back does not bring it back. It never moves to a place
///   that the user did not pick.
/// - It also ends with Escape, with a press on other text, with a press outside the region that no
///   control takes, and with its region. Losing focus does not end it, or its own menu would.
/// - Both ends in the same place select nothing: that is where a click was, and where Shift+arrows
///   begin.
///
/// A region that `text_region` refused, and one that another region on its node replaced, does
/// nothing and has no selection.
pub struct TextRegion {
  node : NodeHandle
  priv driver : SceneDriver
  priv hook : SelectHook
  priv items : () -> TextItems
  /// Whether `items` reads the nodes, which are no signals.
  priv plain : Bool
  priv color : () -> @nb.Color
  /// The node that has keyboard focus for the region.
  priv focus : NodeHandle
  priv timer : Timer
  priv mut hits : ((Float, Float, Bool) -> (Int32, Int32)?)?
  priv copied : ((ClipboardResult) -> Unit)?
}

///|
fn SceneDriver::settled_node(
  self : SceneDriver,
  id : @engine.StableId,
) -> @engine.ShownNode? {
  self.scene.settled_node(id, self.vw, self.vh)
}

///|
/// The part of `id` that can be seen, for a point of the pointer: where layout has it now, by the
/// transforms of the frame the user sees. It is upright in the group the node is in, which comes
/// with it and has the edges, rows and columns that count for the node.
fn SceneDriver::seen_rect(
  self : SceneDriver,
  id : @engine.StableId,
) -> (@engine.NodeMap, @nb.Rect)? {
  guard self.scene.accepted_node(id) is Some(shown) &&
    self.scene.abs_rect(id) is Some(box) else {
    return None
  }
  let level = shown.map.group()
  shown.map
  .within(level)
  .map_rect(box)
  .intersect(shown.clip_in(level))
  .map(r => (level, r))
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
        texts: self.root_scope.signal(0),
        press: None,
        clicks: 0,
        click_no: 0U,
        click_ns: 0UL,
        click_x: 0.0,
        click_y: 0.0,
        end: () => if self.selecting is Some(h) { self.put_selection(h, None) },
      }
      self.selecting = Some(h)
      self.graph.texts_changed = Some(() => {
        if self.selecting is Some(h) &&
          (
            h.current is Some({ region: { plain: true, .. }, .. }) ||
            h.press is Some({ region: { plain: true, .. }, .. })
          ) {
          h.texts.update(n => n + 1)
        }
      })
      self.add_painter(self.root_scope, shaper => {
        self.paint_selection(h, shaper)
      })
      // Each of them holds the driver.
      self.root_scope.on_cleanup(() => {
        self.selecting = None
        self.graph.texts_changed = None
      })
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
/// The region takes the one key handler (`on_keys`), the one drag handler (`on_drag`) and the one
/// cursor (`bind_cursor`) that `node` has. When `node` already has them or needs them later, put the texts in a box of their own.
/// Everything else on the node stays: its flags, its action, its role.
///
/// A node has one region: another one on it takes its place. The region goes with the scope of
/// `node`. It is refused, and does nothing, when it is made while a frame is in flight, or when
/// `node` or `focus` is not alive or is of another window, or `node` is bound to the host.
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
    plain: items is None,
    color,
    focus: focus.unwrap_or(node),
    timer: self.timer(sc, () => (tick.val)()),
    copied: on_copy,
    hits: None,
  }
  guard !self.graph.is_write_gate_closed() &&
    physical_equal(region.focus.scene(), self.scene) &&
    region.focus.is_alive() &&
    self.on_keys(node, () => region.keys(), repeat=select_repeats) else {
    return region
  }
  tick.val = () => region.autoscroll()
  if focus is None {
    let id = node.id()
    self.scene.set_control_flags(
      id,
      self.scene.declared_control_flags(id) | @engine.ctrl_focusable,
    )
    |> ignore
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
  if hook.regions.get(k) is Some(before) {
    before.end_all()
  }
  hook.regions[k] = region
  // The region around this one does without its texts from now on.
  self.graph.tell_texts()
  // Its color follows the theme.
  sc.effect(() => {
    color() |> ignore
    self.scene.mark_dirty(@engine.dirty_paint)
  })
  sc.effect(() => region.follow_texts())
  sc.on_cleanup(() => {
    if region.is_live() {
      hook.regions.remove(k)
    }
    tick.val = () => ()
    region.end_all()
  })
  region
}

///|
/// Ends the selection and the press when they are in this region.
fn TextRegion::end_all(self : TextRegion) -> Unit {
  self.clear()
  if self.hook.press is Some(p) && physical_equal(p.region, self) {
    self.end_press()
  }
}

///|
/// An effect: ends what has lost its place in the texts, in the turn that changed them. It follows
/// the texts only while the selection or a press is in this region.
fn TextRegion::follow_texts(self : TextRegion) -> Unit {
  let hook = self.hook
  hook.changed.get() |> ignore
  let selected = match hook.current {
    Some(s) if physical_equal(s.region, self) => Some(s)
    _ => None
  }
  let press = match hook.press {
    Some(p) if physical_equal(p.region, self) => Some(p)
    _ => None
  }
  guard selected is Some(_) || press is Some(_) else { return }
  let items = (self.items)()
  if selected is Some(s) &&
    (s.anchor.place(items) is None || s.focus.place(items) is None) {
    self.clear()
  }
  if press is Some(p) &&
    (p.from.place(items) is None || p.to.place(items) is None) {
    self.end_press()
    // Without one the press may still be a click on what is under it.
    if p.dragging {
      self.driver.graph.untrack(() => self.driver.cancel_drag() |> ignore)
    }
  }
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
  self.graph.tell_texts()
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
  driver.region_of(self.hook, top, skips=true) is Some(at) &&
  physical_equal(at, self)
}

///|
/// The region a press on `top` is for, `None` on what has its own use for it. With `skips` that
/// goes for text that is left out as well.
fn SceneDriver::region_of(
  self : SceneDriver,
  hook : SelectHook,
  top : @engine.StableId,
  skips~ : Bool,
) -> TextRegion? {
  let found : Ref[TextRegion?] = Ref(None)
  self.scene.ax_live_is_hidden(top, p => {
    let id = engine_unpack(p)
    let k = pack_id(id)
    match hook.regions.get(k) {
      Some(r) => {
        found.val = Some(r)
        true
      }
      None =>
        self.is_control(id) ||
        (self.drag_hook is Some(d) && d.handlers.contains(k)) ||
        (skips && hook.skipped.contains(k))
    }
  })
  |> ignore
  found.val
}

///|
/// Whether `id` is a text field or has an action, that of an inline link aside.
fn SceneDriver::is_control(self : SceneDriver, id : @engine.StableId) -> Bool {
  let k = pack_id(id)
  self.fields.contains(k) ||
  (
    self.scene.control_flags_of(id) &
    (@engine.ctrl_text_input | @engine.ctrl_text_line_numbers)
  ) !=
  0U ||
  (
    self.scene.action_ref(id) is Some(_) &&
    !(self.cursor_hook is Some(c) && c.links.contains(k))
  )
}

///|
/// The text nodes under `node`, one item each.
fn SceneDriver::plain_items(
  self : SceneDriver,
  hook : SelectHook,
  node : NodeHandle,
) -> TextItems {
  hook.texts.get() |> ignore
  let ids : Array[@engine.StableId] = []
  letrec walk = (id : @engine.StableId) => {
    for child in self.scene.children_ids(id) {
      let k = pack_id(child)
      if !hook.regions.contains(k) &&
        !hook.skipped.contains(k) &&
        self.hidden.get(engine_pack(child)) != Some(true) &&
        !self.is_control(child) {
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
    copied: None,
    shown: () => ids.mapi((i, id) => (i, id)),
    joint: _ => "\n",
    reveal: _ => (),
  }
}

///|
/// The start of the character at `offset`, as a reader counts characters: `offset` itself when it is
/// between two.
fn character_start(text : String, offset : Int32) -> Int32 {
  if offset >= text.length() {
    text.length()
  } else {
    @graphemes.prev_boundary(text, offset + 1)
  }
}

///|
fn character_end(text : String, offset : Int32) -> Int32 {
  if character_start(text, offset) == offset {
    offset
  } else {
    @graphemes.next_boundary(text, offset)
  }
}

///|
/// Where the end is now, `None` when it lost its place.
fn SelectEnd::place(self : SelectEnd, items : TextItems) -> (Int32, Int32)? {
  guard (items.index)(self.key) is Some(i) else { return None }
  let length = (items.text)(i).length()
  if self.offset > length || items.part(i, 0, self.offset) != self.before {
    // A formula that shows its source now, or no longer, moves what is behind it.
    let mut low = 0
    let mut high = length
    while low < high {
      let mid = (low + high) / 2
      if items.part(i, 0, mid).length() < self.before.length() {
        low = mid + 1
      } else {
        high = mid
      }
    }
    // In the source of a formula that shows again, this is behind it.
    guard items.part(i, 0, low).has_prefix(self.before) else { return None }
    self.offset = low
  }
  Some((i, self.offset))
}

///|
fn TextItems::end_at(self : TextItems, i : Int32, offset : Int32) -> SelectEnd {
  { key: (self.key)(i), offset, before: self.part(i, 0, offset), }
}

///|
/// What a copy takes of item `i`.
fn TextItems::part(
  self : TextItems,
  i : Int32,
  start : Int32,
  end : Int32,
) -> String {
  match self.copied {
    Some(copied) => copied(i, start, end)
    None => (self.text)(i)[start:end].to_owned()
  }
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
    let start = if i == from.0 { from.1 } else { 0 }
    let end = if i == to.0 { to.1 } else { (self.text)(i).length() }
    out.write_string(self.part(i, start, end))
  }
  out.to_string()
}

///|
/// The selection with its ends placed, first and last, while the rules of `TextRegion` keep it.
fn SceneDriver::live_selection(
  self : SceneDriver,
  hook : SelectHook,
) -> (Selected, TextItems, (Int32, Int32), (Int32, Int32))? {
  guard hook.current is Some(s) && s.region.can_select() else { return None }
  let items = self.graph.untrack(s.region.items)
  self.graph.untrack(() => {
    guard s.anchor.place(items) is Some(a) && s.focus.place(items) is Some(f) else {
      return None
    }
    let a = (a, s.anchor.before.length())
    let f = (f, s.focus.before.length())
    let ((from, written), (to, _)) = if a <= f { (a, f) } else { (f, a) }
    // One that began in the source of a formula has all of it while that is one character.
    let within = items.part(from.0, 0, from.1).length() > written
    Some((s, items, if within { (from.0, from.1 - 1) } else { from }, to))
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
/// Whether this region is the one its node has. An id says less: another window numbers its nodes the
/// same way.
fn TextRegion::is_live(self : TextRegion) -> Bool {
  self.hook.regions.get(pack_id(self.node.id())) is Some(now) &&
  physical_equal(now, self)
}

///|
/// Whether a press at the point of the window is for this region: on its text or on the room
/// around it, and not on a text field, a control or a region inside.
pub fn TextRegion::takes_press(
  self : TextRegion,
  x_pt : Float,
  y_pt : Float,
) -> Bool {
  self.driver.region_of(
    self.hook,
    self.driver.hit_accepted(x_pt, y_pt, false),
    skips=false,
  )
  is Some(at) &&
  physical_equal(at, self)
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
fn TextRegion::can_select(self : TextRegion) -> Bool {
  self.driver.focused_field() is None ||
  self.driver.input_focus() == self.node.id()
}

///|
/// Selects from `anchor` to `focus`. An offset inside a character goes back to its start. `false`
/// when one of the items is not there, or while another text field has focus.
pub fn TextRegion::select(
  self : TextRegion,
  anchor : TextPoint,
  focus : TextPoint,
) -> Bool {
  guard self.is_live() && self.can_select() else { return false }
  self.driver.graph.untrack(() => {
    let items = (self.items)()
    let end = (p : TextPoint) => {
      (items.index)(p.key).map(i => {
        items.end_at(i, character_start((items.text)(i), p.offset))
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
/// Selects every text of the region, and gives the region keyboard focus. It does nothing when a
/// text field keeps focus because the region cannot take it.
pub fn TextRegion::select_all(self : TextRegion) -> Unit {
  guard self.is_live() else { return }
  self.take_focus()
  guard self.can_select() else { return }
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
  if self.is_live() {
    self.driver.focus_node(self.focus.id(), pointer=true) |> ignore
  }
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
/// All pointer input of a region: the drag of its node, by points of the window, since each text may
/// have a zoom of its own around it.
pub fn TextRegion::pointer(self : TextRegion, ev : DragEvent) -> Unit {
  let hook = self.hook
  let (x, y) = (ev.window_x, ev.window_y)
  match ev.phase {
    Down => {
      hook.press = None
      self.driver.graph.untrack(() => self.press_down(x, y))
    }
    Move | Up => {
      guard hook.press is Some(p) && physical_equal(p.region, self) else {
        return
      }
      p.reach.x = x
      p.reach.y = y
      if !p.dragging && (x - p.x).abs().max((y - p.y).abs()) >= select_slop_pt {
        p.dragging = true
        self.hook.changed.update(n => n + 1)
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
  let notify = self.hook.press is Some(p) && p.dragging
  self.hook.press = None
  if notify {
    self.hook.changed.update(n => n + 1)
  }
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
  guard driver.region_of(hook, top, skips=true) is Some(at) &&
    physical_equal(at, self) else {
    return
  }
  let items = (self.items)()
  guard self.text_point_at(items, x, y) is Some((i, offset, affinity)) else {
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
      dragging: false,
      reach: driver.drag_reach(top, x, y),
    })
  }
  let here = items.end_at(i, offset)
  // A press on a link may be about to follow it: the selection changes only once it is a drag.
  if click.is_present() {
    start(here, here, 0)
    hook.changed.update(n => n + 1)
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
  guard self.text_unit_at(items, x, y, unit) is Some((i, a, b)) else { return }
  let (from, to) = (items.end_at(i, a), items.end_at(i, b))
  start(from, to, unit)
  self.put(from, to)
}

///|
/// The word or the paragraph under the point, and the item it is in.
fn SceneDriver::text_unit_at(
  self : SceneDriver,
  items : TextItems,
  x : Float,
  y : Float,
  unit : Int32,
) -> (Int32, Int32, Int32)? {
  let scene = self.scene
  guard self.text_shaper is Some(shaper) &&
    self.nearest_text(items, x, y) is Some((i, id)) &&
    scene.accepted_node(id) is Some({ map, .. }) else {
    return None
  }
  let (x, y) = map.unmap_point(x, y)
  guard scene.text_glyph_at(shaper, id, x, y) is Some(at) else { return None }
  let text = (items.text)(i)
  let (a, b) = code_unit_range(text, unit, at)
  Some((i, character_start(text, a), character_end(text, b)))
}

///|
/// Moves the focus of the selection to where the pointer of `p` is.
fn TextRegion::drag_to(self : TextRegion, p : SelectPress) -> Unit {
  let (x, y, beyond) = self.driver.clamp_to_scrollers(p.reach)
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
    if self.text_point_at(items, x, y) is Some((i, offset, affinity)) {
      self.put(p.from, items.end_at(i, offset), affinity~)
    }
    return
  }
  guard self.text_unit_at(items, x, y, p.unit) is Some((i, a, b)) else {
    return
  }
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
  self.driver.scroll_towards(p.reach)
  self.driver.graph.untrack(() => self.drag_to(p))
}

///|
/// The reach of a press at a point of the window with `top` under it.
fn SceneDriver::drag_reach(
  self : SceneDriver,
  top : @engine.StableId,
  x : Float,
  y : Float,
) -> DragReach {
  {
    x,
    y,
    across: self.scroller_around(top, across=true),
    down: self.scroller_around(top, across=false),
  }
}

///|
/// Scrolls what is around the press one step towards the pointer, the faster the further it is out.
fn SceneDriver::scroll_towards(self : SceneDriver, p : DragReach) -> Unit {
  let (_, _, (dx, dy)) = self.clamp_to_scrollers(p)
  let scene = self.scene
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
}

///|
/// The pointer of `p` brought back to the edge of what still scrolls towards it, and how far past
/// that edge it is along the side of each scroller.
fn SceneDriver::clamp_to_scrollers(
  self : SceneDriver,
  p : DragReach,
) -> (Float, Float, (Float, Float)) {
  let scene = self.scene
  let none : Float = 0.0
  let clamp = (id : @engine.StableId, across : Bool, x : Float, y : Float) => {
    guard scene.scroll_offset_d(id) is Some(offset) &&
      self.seen_rect(id) is Some((level, r)) else {
      return (x, y, none)
    }
    let (px, py) = level.unmap_point(x, y)
    let (at, other) = if across { (px, py) } else { (py, px) }
    let limits = scene.scroll_limits(id)
    let (lo, hi, side_lo, side_hi, now, max) = if across {
      (r.x, r.x + r.w, r.y, r.y + r.h, offset.0, limits.0)
    } else {
      (r.y, r.y + r.h, r.x, r.x + r.w, offset.1, limits.1)
    }
    let edge = if across && (other < side_lo || other > side_hi) {
      at
    } else if at < lo && now > 0.0 {
      lo
    } else if at > hi && now < max {
      hi
    } else {
      at
    }
    guard edge != at else { return (x, y, none) }
    let (x, y) = if across {
      level.map_point(edge, py)
    } else {
      level.map_point(px, edge)
    }
    (x, y, at - edge)
  }
  let (x, y, dx) = clamp(p.across, true, p.x, p.y)
  let (x, y, dy) = clamp(p.down, false, x, y)
  (x, y, (dx, dy))
}

///|
/// The nearest box around `id` that has somewhere to scroll.
fn SceneDriver::scroller_around(
  self : SceneDriver,
  id : @engine.StableId,
  across~ : Bool,
) -> @engine.StableId {
  let scene = self.scene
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
/// On no row it takes the vertically nearest text. Of a turned text the rows and columns are turned.
fn SceneDriver::nearest_text(
  self : SceneDriver,
  items : TextItems,
  x : Float,
  y : Float,
) -> (Int32, @engine.StableId)? {
  let mut row : (Float, (Int32, @engine.StableId), (@engine.NodeMap, @nb.Rect))? = None
  let mut above : (
    Float,
    (Int32, @engine.StableId),
    (@engine.NodeMap, @nb.Rect),
  )? = None
  let mut any : (Float, Float, (Int32, @engine.StableId))? = None
  let shown = (items.shown)()
  let top = self.hit_accepted(x, y, false)
  if shown.iter().find_first(item => item.1 == top) is Some(item) {
    return Some(item)
  }
  for item in shown {
    guard self.seen_rect(item.1) is Some((level, r) as seen) && r.h > 0.0 else {
      continue
    }
    let (x, y) = level.unmap_point(x, y)
    let dx = (r.x - x).max(x - r.x - r.w).max(0.0)
    let dy = (r.y - y).max(y - r.y - r.h).max(0.0)
    if dx == 0.0 && dy == 0.0 {
      return Some(item)
    }
    if dy == 0.0 && !(row is Some((d, _, _)) && d <= dx) {
      row = Some((dx, item, seen))
    }
    if dx == 0.0 && y > r.y && !(above is Some((d, _, _)) && d <= dy) {
      above = Some((dy, item, seen))
    }
    if !(any is Some((dx0, dy0, _)) && (dy0, dx0) <= (dy, dx)) {
      any = Some((dx, dy, item))
    }
  }
  match (row, above) {
    (Some((dx, _, (level, r))), Some((dy, item, (other, c)))) if dy < dx &&
      level.same_group(other) &&
      (c.x + c.w <= r.x || r.x + r.w <= c.x) => Some(item)
    (Some((_, item, _)), _) => Some(item)
    _ => any.map(a => a.2)
  }
}

///|
/// The place a point is for. Above the first text it is the start, and below the last one the end.
fn SceneDriver::text_point_at(
  self : SceneDriver,
  items : TextItems,
  x : Float,
  y : Float,
) -> (Int32, Int32, @engine.CaretAffinity)? {
  let scene = self.scene
  guard self.nearest_text(items, x, y) is Some((i, id)) &&
    scene.accepted_node(id) is Some({ map, .. }) &&
    scene.abs_rect(id) is Some(r) else {
    return None
  }
  let (x, y) = map.unmap_point(x, y)
  let text = (items.text)(i)
  if i == 0 && y < r.y {
    return Some((i, 0, Downstream))
  }
  if i == (items.count)() - 1 && y > r.y + r.h {
    return Some((i, text.length(), Downstream))
  }
  guard self.text_shaper is Some(shaper) &&
    scene.text_caret_at(shaper, id, x, y) is Some((offset, affinity)) else {
    return None
  }
  Some((i, character_start(text, offset), affinity))
}

///|
/// The chords of a region. Those that need a selection are only there with one, so that without it
/// the boxes around the region keep theirs. A text field inside has the keys to itself.
fn TextRegion::keys(self : TextRegion) -> Array[(UInt32, () -> Unit)] {
  guard self.driver.focused_field() is None else { return [] }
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
            driver.settled_node(item.1) is Some(n) &&
            n.visible_rect() is Some(_)
          })
        let i = if first is Some((i, _)) {
          i
        } else if self.hits is Some(_) && (items.count)() > 0 {
          0
        } else {
          return
        }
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
      Character(true) =>
        if o < text.length() {
          next = (i, @graphemes.next_boundary(text, o), Downstream)
        } else if i < last {
          next = (i + 1, 0, Downstream)
        }
      Character(false) =>
        if o > 0 {
          next = (i, @graphemes.prev_boundary(text, o), Downstream)
        } else if i > 0 {
          next = (i - 1, (items.text)(i - 1).length(), Downstream)
        }
      Word(true) => {
        let (i, text, o) = if o >= text.length() && i < last {
          (i + 1, (items.text)(i + 1), 0)
        } else {
          (i, text, o)
        }
        let to = character_end(text, @engine.next_word_boundary(text, o))
        next = (i, to, Downstream)
      }
      Word(false) => {
        let (i, text, o) = if o <= 0 && i > 0 {
          let text = (items.text)(i - 1)
          (i - 1, text, text.length())
        } else {
          (i, text, o)
        }
        let to = character_start(text, @engine.prev_word_boundary(text, o))
        next = (i, to, Downstream)
      }
      Line(forward) => {
        let (to, x) = driver.line_step(items, i, o, affinity, goal, forward)
        next = to
        keep = x
      }
    }
    self.put(anchor, items.end_at(next.0, next.1), affinity=next.2, goal=keep)
    driver.reveal_text(items, next.0, next.1, next.2)
  })
}

///|
/// One line up or down on screen from offset `o` of item `i`, at the x it started from. Below the
/// last line that is built it is the next item, and at the very end the end of the text.
fn SceneDriver::line_step(
  self : SceneDriver,
  items : TextItems,
  i : Int32,
  o : Int32,
  affinity : @engine.CaretAffinity,
  goal : Float?,
  forward : Bool,
) -> ((Int32, Int32, @engine.CaretAffinity), Float?) {
  let scene = self.scene
  let shown = (items.shown)()
  let here = shown.iter().find_first(item => item.0 == i)
  if self.text_shaper is Some(shaper) &&
    here is Some((_, id)) &&
    self.settled_node(id) is Some({ map, layout_rect: box, }) &&
    scene.text_caret_rect(shaper, id, o, affinity~) is Some(at) {
    let x = goal.unwrap_or(at.x - box.x)
    if self.next_line(shaper, id, at, box.x + x, forward) is Some((pos, side)) {
      let pos = character_start((items.text)(i), pos)
      return ((i, pos, side), Some(x))
    }
    // From here on in the group, which is what the texts in it have in common.
    let level = map.group()
    let line = map
      .within(level)
      .map_rect(@nb.Rect::new(box.x + x, at.y, 0.0, at.h))
    if self.next_text(shown, (i, id), level, line, forward) is Some((j, id)) &&
      self.settled_node(id) is Some({ map, layout_rect: box, } as n) {
      let same = map.same_group(level)
      let r = if same { n.rect_in(level) } else { box }
      let y = if forward { r.y - 1.0 } else { r.y + r.h + 1.0 }
      let (x, y) = if same {
        map.within(level).unmap_point(line.x, y)
      } else {
        (box.x + x, y)
      }
      if scene.text_caret_at(shaper, id, x, y) is Some((pos, side)) {
        let pos = character_start((items.text)(j), pos)
        return ((j, pos, side), Some(x - box.x))
      }
    }
  }
  let edge = if here is None {
    i
  } else if forward {
    shown[shown.length() - 1].0
  } else {
    shown[0].0
  }
  let (j, offset) = if forward {
    if edge + 1 < (items.count)() {
      (edge + 1, 0)
    } else {
      (i, (items.text)(i).length())
    }
  } else if edge > 0 {
    (edge - 1, (items.text)(edge - 1).length())
  } else {
    (i, 0)
  }
  ((j, offset, Downstream), None)
}

///|
/// The place at `x` in the line after or before the caret `at` of a text, `None` past its last one.
fn SceneDriver::next_line(
  self : SceneDriver,
  shaper : &@engine.TextLayoutPort,
  id : @engine.StableId,
  at : @nb.Rect,
  x : Float,
  forward : Bool,
) -> (Int32, @engine.CaretAffinity)? {
  let y = if forward { at.y + at.h + 0.5 } else { at.y - 0.5 }
  guard self.scene.text_caret_at(shaper, id, x, y) is Some((pos, side)) &&
    self.scene.text_caret_rect(shaper, id, pos, affinity=side) is Some(to) &&
    (to.y - at.y).abs() > 0.5 else {
    return None
  }
  Some((pos, side))
}

///|
/// The text that the line after (or before) `line` of the text `id` is in: in the nearest row past
/// it the one closest to the x of `line`. What stands beside the text, as the next cell or the next
/// column does, is never it.
///
/// Rows are those of `level`, the group of the text and of `line`. Between groups that are not turned
/// together the order of the texts decides, by which a group is entered at its first text and left
/// after its last one.
fn SceneDriver::next_text(
  self : SceneDriver,
  shown : Array[(Int32, @engine.StableId)],
  from : (Int32, @engine.StableId),
  level : @engine.NodeMap,
  line : @nb.Rect,
  forward : Bool,
) -> (Int32, @engine.StableId)? {
  let centre = line.y + line.h * 0.5
  let past : Array[((Int32, @engine.StableId), @nb.Rect)] = []
  let mut nearest : @nb.Rect? = None
  let mut other : (Int32, @engine.StableId)? = None
  for item in shown {
    guard self.settled_node(item.1) is Some(n) &&
      n.rect_in(level) is r &&
      r.h > 0.0 &&
      !self.is_beside(from.1, item.1) else {
      continue
    }
    if !n.map.same_group(level) {
      if (if forward {
          item.0 > from.0 && other is None
        } else {
          item.0 < from.0
        }) {
        other = Some(item)
      }
      continue
    }
    guard (if forward { r.y > centre } else { r.y + r.h < centre }) else {
      continue
    }
    past.push((item, r))
    if !(nearest is Some(n) &&
      (if forward { n.y <= r.y } else { n.y + n.h >= r.y + r.h })) {
      nearest = Some(r)
    }
  }
  guard nearest is Some(row) else { return other }
  let mut best : (Float, (Int32, @engine.StableId))? = None
  for it in past {
    let (item, r) = it
    let dx = (r.x - line.x).max(line.x - r.x - r.w).max(0.0)
    if share_height(r, row) && !(best is Some((d, _)) && d <= dx) {
      best = Some((dx, item))
    }
  }
  guard best is Some((_, item)) &&
    !(other is Some(o) && (if forward { o.0 < item.0 } else { o.0 > item.0 })) else {
    return other
  }
  Some(item)
}

///|
/// Whether two texts are in boxes that stand side by side, looked at where their ancestors part. When
/// one of those boxes is turned and the other not, where they were laid out counts.
fn SceneDriver::is_beside(
  self : SceneDriver,
  a : @engine.StableId,
  b : @engine.StableId,
) -> Bool {
  let scene = self.scene
  let around : Map[UInt64, @engine.StableId] = Map([])
  let mut below = a
  scene.ax_live_is_hidden(a, p => {
    around[p] = below
    below = engine_unpack(p)
    false
  })
  |> ignore
  below = b
  let mut beside = false
  scene.ax_live_is_hidden(b, p => {
    guard around.get(p) is Some(other) else {
      below = engine_unpack(p)
      return false
    }
    guard self.settled_node(other) is Some(m) &&
      self.settled_node(below) is Some(n) else {
      return true
    }
    let (r, s) = if m.map.same_group(n.map) {
      (m.rect_in(m.map), n.rect_in(n.map))
    } else {
      (m.layout_rect, n.layout_rect)
    }
    beside = share_height(r, s) &&
      (r.x + r.w <= s.x + 0.5 || s.x + s.w <= r.x + 0.5)
    true
  })
  |> ignore
  beside
}

///|
fn share_height(a : @nb.Rect, b : @nb.Rect) -> Bool {
  a.y + 0.5 < b.y + b.h && b.y + 0.5 < a.y + a.h
}

///|
/// Moves what is around the caret at offset `o` of item `i` until it is in sight, from the inside
/// out: a scroll area by its offset, and whoever listens to `SceneDriver::on_reveal` by its handler.
fn SceneDriver::reveal_text(
  self : SceneDriver,
  items : TextItems,
  i : Int32,
  o : Int32,
  affinity : @engine.CaretAffinity,
) -> Unit {
  let scene = self.scene
  guard (items.shown)().iter().find_first(item => item.0 == i) is Some((_, id)) else {
    (items.reveal)(i)
    return
  }
  guard self.text_shaper is Some(shaper) &&
    self.settled_node(id) is Some({ map, .. }) &&
    scene.text_caret_rect(shaper, id, o, affinity~) is Some(caret) else {
    return
  }
  let hook = match self.watch_ctl {
    Some({ reveal: Some(hook), .. }) => {
      hook.selection_shown = true
      Some(hook)
    }
    _ => None
  }
  let level = map.group()
  let rect = map.within(level).map_rect(caret)
  self.scroll_to_rect(id, { level, rect, }, hook) |> ignore
}

///|
/// Scrolls the boxes around `id` until `from`, which is in it, is in sight. Whether one moved.
fn SceneDriver::scroll_to_rect(
  self : SceneDriver,
  id : @engine.StableId,
  from : GroupRect,
  hook : RevealHook?,
) -> Bool {
  let scene = self.scene
  let mut at = from
  let mut scrolled = false
  scene.ax_live_is_hidden(id, p => {
    let around = engine_unpack(p)
    if scene.scroll_limits(around) != (0.0, 0.0) &&
      scene.scroll_offset_d(around) is Some((sx, sy)) &&
      self.settled_node(around) is Some(view) {
      let { level, rect: box, } = GroupRect::of(view)
      let { rect: seen, .. } = at.seen_from(view)
      let (kx, ky) = view.map.scale()
      let by = (start : Float, length : Float, view : Float) => {
        scroll_delta(
          start.to_double(),
          length.to_double(),
          view.to_double(),
          Nearest,
        )
      }
      scene.apply_scroll_request(
        around,
        sx + by(seen.x - box.x, seen.w, box.w) / kx,
        sy + by(seen.y - box.y, seen.h, box.h) / ky,
      )
      |> ignore
      if scene.scroll_offset_d(around) is Some((nx, ny)) {
        scrolled = scrolled || nx != sx || ny != sy
        let rect = @nb.Rect::new(
          seen.x - Float::from_double((nx - sx) * kx),
          seen.y - Float::from_double((ny - sy) * ky),
          seen.w,
          seen.h,
        )
        at = { level, rect, }
      }
    }
    if hook is Some(h) && self.reveal_at(h, around, at) is Some((_, to)) {
      at = to
    }
    false
  })
  |> ignore
  scrolled
}

///|
/// The logical items used for selection and reveal, including unmounted ones.
pub fn TextRegion::text_items(self : TextRegion) -> TextItems {
  (self.items)()
}

///|
/// True only while the pointer is extending this region's selection.
pub fn TextRegion::dragging(self : TextRegion) -> Bool {
  self.hook.changed.get() |> ignore
  self.hook.press is Some(p) && physical_equal(p.region, self) && p.dragging
}

///|
/// Visible selection in window points. Read after layout to follow scrolling.
pub fn TextRegion::bounds(self : TextRegion) -> @nb.Rect? {
  self.hook.changed.get() |> ignore
  let d = self.driver
  guard self.live() is Some((_, items, a, b)) &&
    a != b &&
    d.text_shaper is Some(shaper) else {
    return None
  }
  let mut result : @nb.Rect? = None
  for (i, id) in (items.shown)() {
    guard i >= a.0 &&
      i <= b.0 &&
      d.settled_node(id) is Some(n) &&
      n.visible_rect() is Some(clip) else {
      continue
    }
    let lo = if i == a.0 { a.1 } else { 0 }
    let hi = if i == b.0 { b.1 } else { (items.text)(i).length() }
    for r in d.scene.text_range_rects(shaper, id, lo, hi) {
      guard n.map.map_rect(r).intersect(clip) is Some(rect) else { continue }
      result = Some(
        match result {
          None => rect
          Some(prev) => {
            let x = prev.x.min(rect.x)
            let y = prev.y.min(rect.y)
            @nb.Rect::new(
              x,
              y,
              (prev.x + prev.w).max(rect.x + rect.w) - x,
              (prev.y + prev.h).max(rect.y + rect.h) - y,
            )
          }
        },
      )
    }
  }
  result
}

///|
/// Paint UTF-16 ranges behind mounted text without changing its runs or its selection.
pub fn SceneDriver::bind_text_marks(
  self : SceneDriver,
  sc : Scope,
  marks : () -> Array[(@engine.StableId, Int32, Int32, @nb.Color)],
) -> Unit {
  self.add_painter(sc, shaper => {
    for (id, a, b, c) in marks() {
      self.scene.paint_text_selection(shaper, id, a, b, c, self.vw, self.vh)
    }
  })
}

///|
/// Reveal the first visual line of a range through all its enclosing scroll areas.
pub fn SceneDriver::reveal_text_range(
  self : SceneDriver,
  id : @engine.StableId,
  start : Int32,
  end : Int32,
) -> Unit {
  guard self.text_shaper is Some(shaper) &&
    self.settled_node(id) is Some({ map, .. }) &&
    self.scene.text_range_rects(shaper, id, start, end).get(0) is Some(r) else {
    return
  }
  let level = map.group()
  self.scroll_to_rect(id, { level, rect: map.within(level).map_rect(r), }, None)
  |> ignore
}

///|
/// For items without shaped nodes. Map local points to item index and UTF-16
/// offset. The last argument asks for the glyph under the point rather than
/// the closest caret (double/triple click).
pub fn TextRegion::bind_hits(
  self : TextRegion,
  hit : (Float, Float, Bool) -> (Int32, Int32)?,
) -> Unit {
  self.hits = Some((x, y, glyph) => {
    guard self.driver.scene.accepted_node(self.node.id()) is Some(n) else {
      return None
    }
    let (u, v) = n.local_point(x, y)
    hit(u, v, glyph)
  })
}

///|
fn TextRegion::text_point_at(
  self : TextRegion,
  items : TextItems,
  x : Float,
  y : Float,
) -> (Int32, Int32, @engine.CaretAffinity)? {
  guard self.hits is Some(hit) else {
    return self.driver.text_point_at(items, x, y)
  }
  guard hit(x, y, false) is Some((i, p)) &&
    p >= 0 &&
    i >= 0 &&
    i < (items.count)() else {
    return None
  }
  Some((i, character_start((items.text)(i), p), Downstream))
}

///|
fn TextRegion::text_unit_at(
  self : TextRegion,
  items : TextItems,
  x : Float,
  y : Float,
  unit : Int32,
) -> (Int32, Int32, Int32)? {
  guard self.hits is Some(hit) else {
    return self.driver.text_unit_at(items, x, y, unit)
  }
  guard hit(x, y, true) is Some((i, p)) &&
    p >= 0 &&
    i >= 0 &&
    i < (items.count)() else {
    return None
  }
  let text = (items.text)(i)
  let (a, b) = code_unit_range(text, unit, character_start(text, p))
  Some((i, a, b))
}
