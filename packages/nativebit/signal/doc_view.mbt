///|
/// The places of a field that shows its text in many nodes (`TextTarget`): what the pointer and the
/// keys that go by lines select in it, how its selection is drawn, and what scrolls for its caret.
/// It has the geometry of `TextRegion`, but no selection: that is the owner's, which is asked for it
/// and is told of another one.
///
/// An item whose node has no text, as a picture, is one character and is selected as a whole.
struct DocView {
  driver : SceneDriver
  group : NodeHandle
  field : NodeHandle
  list : VarListHandle
  items : () -> TextItems
  /// The anchor and the focus.
  selection : () -> (TextPoint, TextPoint)
  select : (TextPoint, TextPoint) -> Unit
  hold : (TextPoint, TextPoint) -> Unit
  held : () -> (TextPoint, TextPoint)
  click_on : (TextPoint, UInt32) -> (() -> Unit)?
  beside : (Int32) -> (Int32, Int32)
  share : (Int32) -> TextShare
  timer : Timer
  mut press : DocPress?
  pressed : Signal[Bool]
  /// The last press, to count clicks.
  mut clicks : Int32
  mut click : DragEvent?
  /// What `put` knows of the focus for as long as that stays: the side of a soft wrap that it is on,
  /// and the x that Up and Down keep to, from the left edge of `group`.
  mut kept : (TextPoint, @engine.CaretAffinity, Float?)?
  /// How many more frames may scroll for the caret. A row that comes into sight is measured only
  /// then, so one may not be enough.
  mut reveal : Int32
  /// See `keep_selection`.
  mut lit : Bool
  /// Whether `take_focus` has to wait.
  mut awaited : Bool
}

///|
/// What of an item is selected. Only for `Glyphs` the ends of the selection say it: a rectangle of
/// cells has some that are not between them.
pub(all) enum TextShare {
  /// Its text between the ends, which the view draws.
  Glyphs
  /// All of it, which the owner draws on a node around it.
  Whole(@engine.StableId)
  /// Nothing.
  Apart
}

///|
priv struct DocPress {
  /// 0 selects by character, 1 by word, 2 by paragraph.
  unit : Int32
  x : Float
  y : Float
  mut dragging : Bool
  reach : DragReach
  /// What the release does, unless it was a drag.
  act : (() -> Unit)?
}

///|
/// A place: the item and the offset in its text.
type Place = (Int32, Int32)

///|
/// Makes the pointer select in the texts under `group` for `field`, a node with a `TextTarget` in it.
/// `group` takes the press of whatever in it has no action, and `field` gets the focus. `list` has
/// the texts in its rows.
///
/// `hold` is given the two places that a press selected, for `held` to say where they are now. As
/// the ends of the selection, the owner takes them along with every edit.
///
/// `click_on` is asked about the character that a press is on, with its modifiers, and gives what
/// the release does there.
///
/// `beside` says which items are in one row with an item, from the first to before the last. Up and
/// Down go from one row to the nearest item of the next. `share` says what of an item is selected.
pub fn SceneDriver::doc_view(
  self : SceneDriver,
  group : NodeHandle,
  field : NodeHandle,
  list : VarListHandle,
  items~ : () -> TextItems,
  selection~ : () -> (TextPoint, TextPoint),
  select~ : (TextPoint, TextPoint) -> Unit,
  hold~ : (TextPoint, TextPoint) -> Unit,
  held~ : () -> (TextPoint, TextPoint),
  click_on~ : (TextPoint, UInt32) -> (() -> Unit)?,
  beside~ : (Int32) -> (Int32, Int32) = i => (i, i + 1),
  share~ : (Int32) -> TextShare = _ => Glyphs,
) -> DocView {
  let live = self.owns_node(group) &&
    self.owns_node(field) &&
    self.owns_node(list.node())
  let group = if live { group } else { self.inactive_node() }
  let field = if live { field } else { group }
  let sc = group.scope()
  let tick : Ref[() -> Unit] = Ref(() => ())
  let view : DocView = {
    driver: self,
    group,
    field,
    list,
    items,
    selection,
    select,
    hold,
    held,
    click_on,
    beside,
    share,
    timer: self.timer(sc, () => (tick.val)()),
    press: None,
    pressed: sc.signal(false),
    clicks: 0,
    click: None,
    kept: None,
    reveal: 0,
    lit: false,
    awaited: false,
  }
  guard live else { return view }
  tick.val = () => view.autoscroll()
  sc.on_cleanup(() => tick.val = () => ())
  if self.on_drag(group, ev => view.pointer(ev)) && self.drag_hook is Some(hook) {
    let key = pack_id(group.id())
    hook.fields[key] = field.id()
    sc.on_cleanup(() => hook.fields.remove(key))
  }
  self.add_painter(sc, shaper => view.paint(shaper))
  self
  .surface_ext()
  .attach(
    ExtPart::new(
      before_layout=_ => {
        if view.awaited && !self.scene.focused_id().is_present() {
          self.focus_node(field.id(), pointer=true) |> ignore
        }
        view.awaited = false
      },
      after_layout=shaper => view.show_caret(shaper),
      needs_frame=() => view.reveal > 0 || view.awaited,
    ),
    owner=sc,
  )
  view
}

///|
fn DocView::texts(self : DocView) -> TextItems {
  self.driver.graph.untrack(self.items)
}

///|
/// The anchor and the focus, `None` while one of them has no item.
fn DocView::ends(self : DocView, items : TextItems) -> (Place, Place)? {
  guard self.field.is_alive() else { return None }
  let (anchor, focus) = (self.selection)()
  guard (items.index)(anchor.key) is Some(i) &&
    (items.index)(focus.key) is Some(j) else {
    return None
  }
  Some(((i, anchor.offset), (j, focus.offset)))
}

///|
fn DocView::affinity(self : DocView) -> @engine.CaretAffinity {
  self.kept.map_or(Downstream, kept => kept.1)
}

///|
/// Tells the view that the texts or the selection changed.
pub fn DocView::changed(self : DocView) -> Unit {
  if self.kept is Some((at, _, _)) && at != (self.selection)().1 {
    self.kept = None
  }
}

///|
fn TextItems::point(self : TextItems, at : Place) -> TextPoint {
  { key: (self.key)(at.0), offset: at.1, }
}

///|
fn TextItems::node(self : TextItems, i : Int32) -> @engine.StableId? {
  (self.shown)().iter().find_first(item => item.0 == i).map(item => item.1)
}

///|
fn DocView::put(
  self : DocView,
  anchor : TextPoint,
  focus : TextPoint,
  side~ : @engine.CaretAffinity = Downstream,
  goal? : Float,
) -> Unit {
  (self.select)(anchor, focus)
  // The owner may have settled on a place beside it.
  let now = (self.selection)().1
  self.kept = Some((now, if now == focus { side } else { Downstream }, goal))
  self.driver.scene.mark_dirty(@engine.dirty_paint)
}

///|
/// What is under a point of the window: a place, or the ends of a word, a paragraph or a picture.
fn DocView::under(
  self : DocView,
  items : TextItems,
  x : Float,
  y : Float,
  unit : Int32,
) -> (Place, Place, @engine.CaretAffinity)? {
  let driver = self.driver
  guard driver.nearest_text(items, x, y) is Some((i, id)) else { return None }
  if driver.scene.text_of(id) is None {
    return Some(((i, 0), (i, 1), Downstream))
  }
  if unit > 0 &&
    driver.text_unit_at(items, x, y, unit) is Some((i, a, b)) &&
    a < b {
    return Some(((i, a), (i, b), Downstream))
  }
  driver
  .text_point_at(items, x, y)
  .map(at => {
    let (i, offset, side) = at
    ((i, offset), (i, offset), side)
  })
}

///|
/// The character that is drawn at a point of the window. `None` beside the text, where a press still
/// puts the caret at the nearest place.
fn DocView::character_at(self : DocView, x : Float, y : Float) -> TextPoint? {
  let { driver, .. } = self
  let { scene, .. } = driver
  let items = self.texts()
  guard driver.text_shaper is Some(shaper) &&
    driver.nearest_text(items, x, y) is Some((i, id)) &&
    scene.accepted_node(id) is Some({ map, .. }) else {
    return None
  }
  let (x, y) = map.unmap_point(x, y)
  guard scene.text_glyph_at(shaper, id, x, y) is Some(at) &&
    scene
    .text_range_rects(shaper, id, at, at + 1)
    .any(r => x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h) else {
    return None
  }
  Some(items.point((i, character_start((items.text)(i), at))))
}

///|
/// The character under the pointer.
pub fn DocView::hovered(self : DocView) -> TextPoint? {
  self.driver.pointer_at.bind(at => self.character_at(at.0, at.1))
}

///|
/// Where what is selected between two places is drawn, whichever is the first, from the top left of
/// `group`. A reactive read that follows the text and its scrolling. `None` while nothing of it is in
/// sight. It lasts as long as `node`.
pub fn DocView::watch_range(
  self : DocView,
  node : NodeHandle,
  range : () -> (TextPoint, TextPoint)?,
) -> () -> @nb.Rect? {
  let mut was : @nb.Rect? = None
  self.driver.watch_node(
    node,
    ctl => ctl.window_rects,
    _ => {
      let now = self.driver.graph
        .untrack(range)
        .bind(range => self.range_rect(range))
      // A layer is measured before it is placed as well, which rounds in another way. Taken for a
      // move that would lay it out in every frame.
      let same = was is Some(a) &&
        now is Some(b) &&
        [a.x - b.x, a.y - b.y, a.w - b.w, a.h - b.h]
        .iter()
        .all(d => d.abs() < 0.01)
      if !same {
        was = now
      }
      Some(was)
    },
    None,
  )
}

///|
fn DocView::range_rect(
  self : DocView,
  range : (TextPoint, TextPoint),
) -> @nb.Rect? {
  let { scene, text_shaper, .. } = self.driver
  let items = self.texts()
  guard text_shaper is Some(shaper) &&
    (items.index)(range.0.key) is Some(a) &&
    (items.index)(range.1.key) is Some(b) &&
    self.driver.settled_node(self.group.id()) is Some(home) else {
    return None
  }
  let ends = [(a, range.0.offset), (b, range.1.offset)]
  ends.sort()
  let (i, first) = ends[0]
  let (j, last) = ends[1]
  let level = home.map.group()
  let mut out : @nb.Rect? = None
  for item in (items.shown)() {
    let (k, id) = item
    let (id, is_whole) = match (self.share)(k) {
      Glyphs if k >= i && k <= j => (id, scene.text_of(id) is None)
      Whole(box) => (box, true)
      _ => continue
    }
    guard self.driver.settled_node(id) is Some(shown) else { continue }
    let rects = if is_whole {
      [shown.rect_in(level)]
    } else {
      let from = if k == i { first } else { 0 }
      let to = if k == j { last } else { (items.text)(k).length() }
      scene
      .text_range_rects(shaper, id, from, to)
      .map(rect => shown.map.within(level).map_rect(rect))
    }
    for rect in rects {
      guard rect.intersect(shown.clip_in(level)) is Some(r) else { continue }
      out = Some(
        match out {
          Some(o) => {
            let (x, y) = (o.x.min(r.x), o.y.min(r.y))
            let w = (o.x + o.w).max(r.x + r.w) - x
            { x, y, w, h: (o.y + o.h).max(r.y + r.h) - y, }
          }
          None => r
        },
      )
    }
  }
  out.map(r => home.local_rect(r))
}

///|
fn DocView::pointer(self : DocView, ev : DragEvent) -> Unit {
  let (x, y) = (ev.window_x, ev.window_y)
  match ev.phase {
    Down => {
      self.end_press()
      if !ev.press.on_control {
        self.press_down(ev)
      }
    }
    Move | Up => {
      guard self.press is Some(p) else { return }
      p.reach.x = x
      p.reach.y = y
      if (x - p.x).abs().max((y - p.y).abs()) >= select_slop_pt {
        p.dragging = true
      }
      if p.dragging {
        self.drag_to(p)
      }
      if ev.phase is Up {
        self.end_press()
        if !p.dragging && p.act is Some(act) {
          act()
        }
      }
    }
    Cancel => self.end_press()
  }
}

///|
fn DocView::end_press(self : DocView) -> Unit {
  self.press = None
  self.pressed.set_if_changed(false) |> ignore
  self.timer.stop()
}

///|
/// Whether the pointer is selecting. Reactive.
pub fn DocView::is_pressed(self : DocView) -> Bool {
  self.pressed.get()
}

///|
fn DocView::press_down(self : DocView, ev : DragEvent) -> Unit {
  let driver = self.driver
  let items = self.texts()
  let (x, y) = (ev.window_x, ev.window_y)
  let again = self.click is Some(last) &&
    self.clicks < 3 &&
    ev.press.number == last.press.number + 1U &&
    last.press.time_ns > 0UL &&
    ev.press.time_ns >= last.press.time_ns &&
    ev.press.time_ns - last.press.time_ns <= driver.double_click_ns &&
    (x - last.window_x).abs() <= 4.0 &&
    (y - last.window_y).abs() <= 4.0
  let extends = (ev.mods & @engine.mod_shift) != 0U
  self.clicks = if again && !extends { self.clicks + 1 } else { 1 }
  self.click = Some(ev)
  let unit = self.clicks - 1
  guard self.under(items, x, y, unit) is Some((a, b, side)) else {
    self.click = None
    return
  }
  let anchor = (self.selection)().0
  let (from, to) = if extends {
    (anchor, anchor)
  } else {
    (items.point(a), items.point(b))
  }
  (self.hold)(from, to)
  let p : DocPress = {
    unit,
    x,
    y,
    dragging: false,
    reach: driver.drag_reach(driver.hit_accepted(x, y, false), x, y),
    act: if unit == 0 && !extends {
      self.character_at(x, y).bind(at => (self.click_on)(at, ev.mods))
    } else {
      None
    },
  }
  self.press = Some(p)
  self.pressed.set(true)
  if extends {
    self.stretch(items, a, b, side)
  } else {
    self.put(from, to, side~)
  }
}

///|
/// Selects from what the press selected to what is from `a` to `b`, both of them included.
fn DocView::stretch(
  self : DocView,
  items : TextItems,
  a : Place,
  b : Place,
  side : @engine.CaretAffinity,
) -> Unit {
  let (from, to) = (self.held)()
  guard (items.index)(from.key) is Some(i) && (items.index)(to.key) is Some(j) else {
    self.end_press()
    return
  }
  if a < (i, from.offset) {
    self.put(to, items.point(a), side~)
  } else {
    let end = (j, to.offset)
    self.put(from, items.point(if b > end { b } else { end }), side~)
  }
}

///|
fn DocView::drag_to(self : DocView, p : DocPress) -> Unit {
  let { driver, .. } = self
  let (x, y, _) = driver.clamp_to_scrollers(p.reach)
  let items = self.texts()
  if self.under(items, x, y, p.unit) is Some((a, b, side)) {
    self.stretch(items, a, b, side)
    // Each row of cells has a side of its own, and the one that counts is where the pointer is.
    if p.reach.across.is_present() &&
      (
        (self.share)(a.0) is Whole(_) ||
        items.point(a).key == (self.held)().0.key
      ) &&
      items.node(a.0) is Some(id) {
      p.reach.across = driver.scroller_around(id, across=true)
    }
  }
  if driver.clamp_to_scrollers(p.reach).2 != (0.0, 0.0) &&
    !self.timer.is_pending() {
    self.timer.start(16)
  }
}

///|
/// Once a frame while the pointer of a drag is past the edge of what scrolls around the press.
fn DocView::autoscroll(self : DocView) -> Unit {
  guard self.press is Some(p) && p.dragging && self.driver.dragging() else {
    return
  }
  self.driver.scroll_towards(p.reach)
  self.drag_to(p)
}

///|
/// The node of an item, with its text laid out as it is now. What was edited since the last frame is
/// laid out here, and an item without a node is scrolled to: whoever asks for a line shows it then.
/// `None` when that does not come to it.
fn DocView::node(self : DocView, key : UInt64) -> @engine.StableId? {
  let { driver, list, .. } = self
  let { scene, graph, .. } = driver
  guard driver.text_shaper is Some(shaper) else { return None }
  for _ in 0..<8 {
    if graph.pending_effects() > 0 {
      graph.flush() |> ignore
    }
    let items = self.texts()
    guard (items.index)(key) is Some(i) else { return None }
    let node = items.node(i)
    if !scene.needs_layout() && node is Some(id) {
      let text = (items.text)(i)
      if scene.text_of(id) is None ||
        scene.laid_out_text_shape(id, text, shaper.font_epoch()) is Some(_) {
        return node
      }
    }
    graph.untrack(() => list.before_layout())
    if node is None {
      (items.reveal)(i)
    }
    scene.mark_dirty(@engine.dirty_layout | @engine.dirty_paint)
    guard driver.layout_for_input(shaper) else { return None }
    graph.untrack(() => list.after_layout()) |> ignore
  }
  None
}

///|
/// A line as it is drawn, for a place in it.
priv struct DocLine {
  node : @engine.StableId
  start : Int32
  end : Int32
  side : @engine.CaretAffinity
  /// Where layout has the caret. Of an atom it is the corner.
  caret : @nb.Rect
}

///|
/// The one answer to which line a place is in, wherever its row is and whatever changed since the
/// last frame. `None` when it cannot be known.
fn DocView::line_at(
  self : DocView,
  at : TextPoint,
  side : @engine.CaretAffinity,
) -> DocLine? {
  let scene = self.driver.scene
  guard self.node(at.key) is Some(node) &&
    self.driver.text_shaper is Some(shaper) else {
    return None
  }
  guard scene.text_of(node) is Some(_) else {
    return scene
      .layout_rect(node)
      .map(box => {
        let caret : @nb.Rect = { x: box.x, y: box.y, w: 0.0, h: 0.0, }
        { node, start: 0, end: 1, side: Downstream, caret, }
      })
  }
  guard scene.text_line_at(node, at.offset, side) is Some((start, end, side)) &&
    scene.text_caret_rect(shaper, node, at.offset, affinity=side) is Some(caret) else {
    return None
  }
  Some({ node, start, end, side, caret, })
}

///|
/// Moves the focus one line on or back, and the anchor with it unless it `extends` the selection.
/// It keeps to the x that the first of several steps started from.
pub fn DocView::line(self : DocView, forward : Bool, extends~ : Bool) -> Unit {
  self.lines(forward, extends, 1)
}

///|
/// Moves the focus as `line` does, by as many lines as `group` is high.
pub fn DocView::page(self : DocView, forward : Bool, extends~ : Bool) -> Unit {
  let line = self
    .line_at((self.selection)().1, self.affinity())
    .map_or((20.0 : Float), line => line.caret.h.max(20.0))
  let height = self.driver.scene
    .layout_rect(self.group.id())
    .map_or((0.0 : Float), r => r.h)
  self.lines(forward, extends, ((height / line).to_int() - 1).max(1))
}

///|
fn DocView::lines(
  self : DocView,
  forward : Bool,
  extends : Bool,
  count : Int32,
) -> Unit {
  guard self.ends(self.texts()) is Some((from, to)) else { return }
  let (anchor, focus) = (self.selection)()
  let mut at = if extends || (to > from) == forward { focus } else { anchor }
  let mut side = if at == focus {
    self.affinity()
  } else {
    @engine.CaretAffinity::Downstream
  }
  let mut goal = self.kept.bind(kept => kept.2)
  let mut moved = false
  for _ in 0..<count {
    guard self.step(at, side, goal, forward) is Some((next, on, x)) &&
      next != at else {
      break
    }
    at = next
    side = on
    goal = Some(x)
    moved = true
  }
  if moved || anchor != focus {
    self.put(if extends { anchor } else { at }, at, side~, goal?)
  }
}

///|
/// The place one line on or back from another one, and the x that was kept to. `None` when one of the
/// two lines is not known.
fn DocView::step(
  self : DocView,
  at : TextPoint,
  side : @engine.CaretAffinity,
  goal : Float?,
  forward : Bool,
) -> (TextPoint, @engine.CaretAffinity, Float)? {
  let driver = self.driver
  let scene = driver.scene
  guard self.line_at(at, side) is Some({ node, caret, .. }) &&
    driver.text_shaper is Some(shaper) &&
    driver.settled_node(node) is Some({ map, .. }) &&
    driver.settled_node(self.group.id()) is Some(group) else {
    return None
  }
  let level = group.map.group()
  let left = group.rect_in(level).x
  let goal = goal.unwrap_or(map.within(level).map_rect(caret).x - left)
  if scene.text_of(node) is Some((text, _)) {
    let (x, _) = map.within(level).unmap_point(left + goal, 0.0)
    if driver.next_line(shaper, node, caret, x, forward) is Some((pos, on)) {
      return Some(({ ..at, offset: character_start(text, pos), }, on, goal))
    }
  }
  let items = self.texts()
  guard (items.index)(at.key) is Some(i) else { return None }
  let (first, end) = (self.beside)(i)
  let j = if forward { end } else { first - 1 }
  if j < 0 || j >= (items.count)() {
    let end = if forward { (items.text)(i).length() } else { 0 }
    return Some(({ ..at, offset: end, }, Downstream, goal))
  }
  let (first, end) = (self.beside)(j)
  let key = if end - first > 1 && self.node((items.key)(j)) is Some(_) {
    let mut best : (Float, Int32)? = None
    for item in (items.shown)() {
      if item.0 >= first &&
        item.0 < end &&
        driver.settled_node(item.1) is Some(shown) {
        let r = shown.rect_in(level)
        let x = left + goal
        let far = (r.x - x).max(x - r.x - r.w).max(0.0)
        if !(best is Some((least, _)) && least <= far) {
          best = Some((far, item.0))
        }
      }
    }
    (items.key)(best.map_or(j, best => best.1))
  } else {
    (items.key)(j)
  }
  guard self.node(key) is Some(node) &&
    driver.settled_node(node) is Some({ map, layout_rect: box, }) else {
    return None
  }
  guard scene.text_of(node) is Some((text, _)) else {
    // All of a picture.
    let offset = if forward { 1 } else { 0 }
    return Some(({ key, offset, }, Downstream, goal))
  }
  let (x, _) = map.within(level).unmap_point(left + goal, 0.0)
  let y = if forward { box.y + 1.0 } else { box.y + box.h - 1.0 }
  scene
  .text_caret_at(shaper, node, x, y)
  .map(to => ({ key, offset: character_start(text, to.0), }, to.1, goal))
}

///|
/// The start or the end of the line that the focus is in. `None` when that line is not known.
pub fn DocView::line_edge(self : DocView, forward : Bool) -> TextPoint? {
  let focus = (self.selection)().1
  self
  .line_at(focus, self.affinity())
  .map(line => {
    let offset = if forward { line.end } else { line.start }
    { ..focus, offset, }
  })
}

///|
/// Moves the focus to the start or the end of its line.
pub fn DocView::line_end(
  self : DocView,
  forward : Bool,
  extends~ : Bool,
) -> Unit {
  if self.visual_step(forward, extends~, edge=true) {
    return
  }
  guard self.line_edge(forward) is Some(focus) else { return }
  // At a soft wrap the end of the line is not the start of the next one.
  let side : @engine.CaretAffinity = if forward { Upstream } else { Downstream }
  guard self.line_at(focus, side) is Some({ side, .. }) else { return }
  let anchor = if extends { (self.selection)().0 } else { focus }
  self.put(anchor, focus, side~)
}

///|
/// Scrolls to the focus of the selection, once the rows are laid out as they are to be shown.
pub fn DocView::reveal(self : DocView) -> Unit {
  self.reveal = 8
  self.driver.scene.mark_dirty(@engine.dirty_paint)
}

///|
/// Whether it scrolled.
fn DocView::show_caret(
  self : DocView,
  shaper : &@engine.TextLayoutPort,
) -> Bool {
  guard self.reveal > 0 else { return false }
  self.reveal -= 1
  let items = self.texts()
  guard self.driver.graph.untrack(() => self.ends(items))
    is Some((_, (i, offset))) else {
    self.reveal = 0
    return false
  }
  guard items.node(i) is Some(id) else {
    (items.reveal)(i)
    return true
  }
  // A row that came just now has no size, so nothing in it is known to scroll sideways.
  if self.driver.scene.needs_layout() {
    return true
  }
  guard self.driver.settled_node(id) is Some(shown) else { return false }
  let scrolled = self.focus_rect(shaper, id, offset, shown) is Some(at) &&
    self.driver.scroll_to_rect(id, at, None)
  if !scrolled {
    self.reveal = 0
  }
  scrolled
}

///|
/// Where the focus at an offset of a node is.
fn DocView::focus_rect(
  self : DocView,
  shaper : &@engine.TextLayoutPort,
  id : @engine.StableId,
  offset : Int32,
  shown : @engine.ShownNode,
) -> GroupRect? {
  let scene = self.driver.scene
  let all = GroupRect::of(shown)
  guard scene.text_of(id) is Some(_) else { return Some(all) }
  let side = self.driver.graph.untrack(() => self.affinity())
  scene
  .text_caret_rect(shaper, id, offset, affinity=side)
  .map(caret => { ..all, rect: shown.map.within(all.level).map_rect(caret), })
}

///|
/// Scrolls for the focus of the selection as `reveal` does, if it is in sight now. Call it before
/// what can be seen of the texts changes.
pub fn DocView::keep_in_sight(self : DocView) -> Unit {
  let items = self.texts()
  if self.driver.text_shaper is Some(shaper) &&
    self.driver.graph.untrack(() => self.ends(items)) is Some((_, (i, offset))) &&
    items.node(i) is Some(id) &&
    self.driver.settled_node(id) is Some(shown) &&
    self.focus_rect(shaper, id, offset, shown) is Some({ level, rect, }) &&
    shown.clip_in(level) is clip &&
    rect.y < clip.y + clip.h &&
    rect.y + rect.h > clip.y {
    self.reveal()
  }
}

///|
/// The caret for `TextTarget::overlay`: the text node with the focus and what is selected in it.
/// `marked` is what is composed there. `None` while that has no text node.
pub fn DocView::caret(
  self : DocView,
  marked : (Int32, Int32)?,
) -> (@engine.StableId, @engine.TextEditState)? {
  let items = self.texts()
  guard self.ends(items) is Some(((i, anchor), (j, focus))) &&
    items.node(j) is Some(id) &&
    self.driver.scene.text_of(id) is Some(_) else {
    return None
  }
  let text = (items.text)(j)
  let state : @engine.TextEditState = {
    ..@engine.TextEditState::new(text~),
    anchor: if i == j {
      anchor
    } else if i < j {
      0
    } else {
      text.length()
    },
    focus,
    affinity: self.affinity(),
  }
  let state = match marked {
    Some((a, b)) => { ..state, marked_start: a, marked_len: b - a, }
    None => state
  }
  Some((id, state))
}

///|
/// Draws the selection without the focus too, until `take_focus`, for what asks something about it in
/// a layer of its own. It shows with the next paint.
pub fn DocView::keep_selection(self : DocView) -> Unit {
  self.lit = true
}

///|
/// Gives the field the focus without scrolling, as a press in it does. While a layer keeps the focus
/// in itself this waits for the next frame, and then only for a focus that nothing has.
pub fn DocView::take_focus(self : DocView) -> Unit {
  self.lit = false
  self.awaited = !self.driver.focus_node(self.field.id(), pointer=true)
}

///|
/// Draws the selection in the texts other than the one with the focus, whose overlay has it.
fn DocView::paint(self : DocView, shaper : &@engine.TextLayoutPort) -> Unit {
  let driver = self.driver
  let focused = driver.window_text_focus() == self.field.id()
  guard focused || self.lit else { return }
  let items = self.texts()
  guard driver.graph.untrack(() => self.ends(items)) is Some((anchor, focus)) &&
    (!focused || anchor.0 != focus.0) else {
    return
  }
  let (from, to) = if anchor < focus {
    (anchor, focus)
  } else {
    (focus, anchor)
  }
  for item in (items.shown)() {
    let (i, id) = item
    guard i >= from.0 &&
      i <= to.0 &&
      !(focused && i == focus.0) &&
      (self.share)(i) is Glyphs else {
      continue
    }
    driver.scene.paint_text_selection(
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
      @engine.TextOverlayStyle::default().selection_bg,
      driver.vw,
      driver.vh,
    )
  }
}

///|
pub fn DocView::visual_step(
  self : DocView,
  forward : Bool,
  extends~ : Bool,
  edge~ : Bool = false,
  word~ : Bool = false,
) -> Bool {
  guard self.driver.writing is Some(w) &&
    self.driver.text_shaper is Some(shaper) &&
    self.caret(None) is Some((id, state)) else {
    return false
  }
  let sel = if edge {
    if forward {
      @engine.sel_move_to_end_of_line
    } else {
      @engine.sel_move_to_beginning_of_line
    }
  } else if word {
    if forward {
      @engine.sel_move_word_right
    } else {
      @engine.sel_move_word_left
    }
  } else if forward {
    @engine.sel_move_right
  } else {
    @engine.sel_move_left
  }
  let (anchor, focus) = (self.selection)()
  guard (extends || edge || anchor.key == focus.key) &&
    (w.navigate)(shaper, id, state, sel, extends) is Some(to) else {
    return false
  }
  // Leaving a mixed line can mean leaving the block while the logical
  // offset is still inside it. Enter the adjacent block at its visual edge.
  if !edge && to == state {
    let items = self.texts()
    guard (items.index)(focus.key) is Some(i) else { return false }
    let next = forward != (self.driver.direction(self.field.scope()) is Rtl)
    let j = i + (if next { 1 } else { -1 })
    guard j >= 0 && j < (items.count)() else { return true }
    let key = (items.key)(j)
    guard self.node(key) is Some(node) &&
      self.driver.scene.text_of(node) is Some((text, _)) else {
      return false
    }
    let at = if next { 0 } else { text.length() }
    let start = { ..@engine.TextEditState::new(text~), anchor: at, focus: at, }
    let line = if next {
      @engine.sel_move_to_beginning_of_line
    } else {
      @engine.sel_move_to_end_of_line
    }
    let landing = (w.navigate)(shaper, node, start, line, false).unwrap_or(
      start,
    )
    let point : TextPoint = { key, offset: landing.focus, }
    self.put(if extends { anchor } else { point }, point, side=landing.affinity)
    return true
  }
  let point = { ..focus, offset: to.focus, }
  self.put(if extends { anchor } else { point }, point, side=to.affinity)
  true
}
