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
  items : () -> TextItems
  /// The anchor and the focus.
  selection : () -> (TextPoint, TextPoint)
  select : (TextPoint, TextPoint) -> Unit
  timer : Timer
  mut press : DocPress?
  /// The last press, to count clicks.
  mut clicks : Int32
  mut click : DragEvent?
  /// The line of the focus when that is at a soft wrap.
  mut side : (TextPoint, @engine.CaretAffinity)?
  /// The x that Up and Down keep to, from the left edge of `group`, for as long as the focus stays.
  mut goal : (TextPoint, Float)?
  /// How many more frames may scroll for the caret. A row that comes into sight is measured only
  /// then, so one may not be enough.
  mut reveal : Int32
}

///|
priv struct DocPress {
  /// What the press itself selected, from its first place to its last.
  from : TextPoint
  to : TextPoint
  /// 0 selects by character, 1 by word, 2 by paragraph.
  unit : Int32
  x : Float
  y : Float
  mut dragging : Bool
  reach : DragReach
}

///|
/// A place: the item and the offset in its text.
type Place = (Int32, Int32)

///|
/// Makes the pointer select in the texts under `group` for `field`, a node with a `TextTarget` in it.
/// `group` takes the press of whatever in it has no action, and `field` gets the focus. Create the
/// list that the texts are in first: the view scrolls after it was laid out.
pub fn SceneDriver::doc_view(
  self : SceneDriver,
  group : NodeHandle,
  field : NodeHandle,
  items~ : () -> TextItems,
  selection~ : () -> (TextPoint, TextPoint),
  select~ : (TextPoint, TextPoint) -> Unit,
) -> DocView {
  let sc = group.scope()
  let tick : Ref[() -> Unit] = Ref(() => ())
  let view : DocView = {
    driver: self,
    group,
    field,
    items,
    selection,
    select,
    timer: self.timer(sc, () => (tick.val)()),
    press: None,
    clicks: 0,
    click: None,
    side: None,
    goal: None,
    reveal: 0,
  }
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
    ExtPart::new(after_layout=shaper => view.show_caret(shaper), needs_frame=() => {
      view.reveal > 0
    }),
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
  let (anchor, focus) = (self.selection)()
  guard (items.index)(anchor.key) is Some(i) &&
    (items.index)(focus.key) is Some(j) else {
    return None
  }
  Some(((i, anchor.offset), (j, focus.offset)))
}

///|
fn DocView::affinity(self : DocView) -> @engine.CaretAffinity {
  if self.side is Some((at, side)) && at == (self.selection)().1 {
    side
  } else {
    Downstream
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
  self.side = if side is Upstream && now == focus {
    Some((now, side))
  } else {
    None
  }
  self.goal = goal.map(x => (now, x))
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
fn DocView::pointer(self : DocView, ev : DragEvent) -> Unit {
  let (x, y) = (ev.window_x, ev.window_y)
  match ev.phase {
    Down => {
      self.press = None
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
      }
    }
    Cancel => self.end_press()
  }
}

///|
fn DocView::end_press(self : DocView) -> Unit {
  self.press = None
  self.timer.stop()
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
  let p : DocPress = {
    from,
    to,
    unit,
    x,
    y,
    dragging: false,
    reach: driver.drag_reach(driver.hit_accepted(x, y, false), x, y),
  }
  self.press = Some(p)
  if extends {
    self.stretch(items, p, a, b, side)
  } else {
    self.put(from, to, side~)
  }
}

///|
/// Selects from what the press selected to what is from `a` to `b`, both of them included.
fn DocView::stretch(
  self : DocView,
  items : TextItems,
  p : DocPress,
  a : Place,
  b : Place,
  side : @engine.CaretAffinity,
) -> Unit {
  // A caret moves with the edits of others.
  let (from, to) = if p.from == p.to {
    let anchor = (self.selection)().0
    (anchor, anchor)
  } else {
    (p.from, p.to)
  }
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
  let (x, y, beyond) = self.driver.clamp_to_scrollers(p.reach)
  if beyond != (0.0, 0.0) && !self.timer.is_pending() {
    self.timer.start(16)
  }
  let items = self.texts()
  if self.under(items, x, y, p.unit) is Some((a, b, side)) {
    self.stretch(items, p, a, b, side)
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
/// Moves the focus one line on or back, and the anchor with it unless it `extends` the selection.
/// It keeps to the x that the first of several steps started from. In a row without a node the lines
/// are those that the text itself has.
pub fn DocView::line(self : DocView, forward : Bool, extends~ : Bool) -> Unit {
  self.lines(forward, extends, 1)
}

///|
/// Moves the focus as `line` does, by as many lines as `group` is high.
pub fn DocView::page(self : DocView, forward : Bool, extends~ : Bool) -> Unit {
  let items = self.texts()
  let driver = self.driver
  let mut line : Float = 20.0
  if driver.text_shaper is Some(shaper) &&
    self.ends(items) is Some((_, (i, offset))) &&
    items.node(i) is Some(id) &&
    driver.scene.text_caret_rect(shaper, id, offset) is Some(caret) {
    line = line.max(caret.h)
  }
  let height = driver.scene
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
  let items = self.texts()
  guard self.ends(items) is Some((anchor, focus)) else { return }
  let start = if extends || (focus > anchor) == forward {
    focus
  } else {
    anchor
  }
  let mut at = start
  let mut side = if start == focus {
    self.affinity()
  } else {
    @engine.CaretAffinity::Downstream
  }
  let mut goal = match self.goal {
    Some((at, x)) if at == (self.selection)().1 => Some(x)
    _ => None
  }
  for _ in 0..<count {
    let (next, on, x) = self.step(items, at, side, goal, forward)
    if next == at {
      break
    }
    at = next
    side = on
    goal = x
  }
  let focus = items.point(at)
  self.put(
    if extends {
      (self.selection)().0
    } else {
      focus
    },
    focus,
    side~,
    goal?,
  )
}

///|
fn DocView::step(
  self : DocView,
  items : TextItems,
  at : Place,
  side : @engine.CaretAffinity,
  goal : Float?,
  forward : Bool,
) -> (Place, @engine.CaretAffinity, Float?) {
  let driver = self.driver
  let scene = driver.scene
  let (i, offset) = at
  let text = (items.text)(i)
  let left = driver
    .settled_node(self.group.id())
    .map_or((0.0 : Float), node => node.window_rect.x)
  let mut goal = goal
  match (items.node(i), driver.text_shaper) {
    (Some(id), Some(shaper)) =>
      if driver.settled_node(id) is Some({ map, window_rect, .. }) {
        let caret = if scene.text_of(id) is Some(_) {
          scene.text_caret_rect(shaper, id, offset, affinity=side)
        } else {
          None
        }
        let x = goal.unwrap_or(
          caret.map_or(window_rect.x, caret => map.map_rect(caret).x) - left,
        )
        goal = Some(x)
        if caret is Some(caret) {
          let (x, _) = map.unmap_point(left + x, 0.0)
          if driver.next_line(shaper, id, caret, x, forward) is Some((pos, on)) {
            return ((i, character_start(text, pos)), on, goal)
          }
        }
      }
    _ => {
      let rest = if forward { text[offset:] } else { text[:offset] }
      if rest.contains_char('\n') {
        let state = {
          ..@engine.TextEditState::new(text~),
          anchor: offset,
          focus: offset,
        }
        let selector = if forward {
          @engine.sel_move_down
        } else {
          @engine.sel_move_up
        }
        return (
          (i, state.apply_unshaped_selector(selector).0.focus),
          Downstream,
          goal,
        )
      }
    }
  }
  let j = if forward { i + 1 } else { i - 1 }
  if j < 0 || j >= (items.count)() {
    return ((i, if forward { text.length() } else { 0 }), Downstream, goal)
  }
  let text = (items.text)(j)
  if items.node(j) is Some(id) &&
    driver.settled_node(id) is Some({ map, layout_rect: box, .. }) &&
    scene.text_of(id) is Some(_) &&
    driver.text_shaper is Some(shaper) &&
    goal is Some(x) {
    let (x, _) = map.unmap_point(left + x, 0.0)
    let y = if forward { box.y + 1.0 } else { box.y + box.h - 1.0 }
    if scene.text_caret_at(shaper, id, x, y) is Some((pos, on)) {
      return ((j, character_start(text, pos)), on, goal)
    }
  }
  // From here the near end, but all of a picture.
  let is_whole = items.node(j) is Some(id) && scene.text_of(id) is None
  let offset = if forward == is_whole { text.length() } else { 0 }
  ((j, offset), Downstream, goal)
}

///|
/// The start or the end of the line that the focus is in.
pub fn DocView::line_edge(self : DocView, forward : Bool) -> TextPoint? {
  let items = self.texts()
  guard self.ends(items) is Some((_, (i, offset))) else { return None }
  let text = (items.text)(i)
  let side = self.affinity()
  let line = match items.node(i) {
    Some(id) => {
      let on = if side is Upstream { (offset - 1).max(0) } else { offset }
      self.driver.scene.text_range_at(id, on, line=true)
    }
    None => None
  }
  let (start, end) = match line {
    Some(line) => line
    None => {
      let start = text[:offset].rev_find("\n").map_or(0, at => at + 1)
      let end = text[offset:]
        .find("\n")
        .map_or(text.length(), at => offset + at)
      (start, end)
    }
  }
  Some(items.point((i, if forward { end } else { start })))
}

///|
/// Moves the focus to the start or the end of its line.
pub fn DocView::line_end(
  self : DocView,
  forward : Bool,
  extends~ : Bool,
) -> Unit {
  guard self.line_edge(forward) is Some(focus) else { return }
  self.put(
    if extends {
      (self.selection)().0
    } else {
      focus
    },
    focus,
    // At a soft wrap this is the end of the line and not the start of the next one.
    side=if forward { Upstream } else { Downstream },
  )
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
  let scene = self.driver.scene
  guard self.driver.settled_node(id) is Some({ map, window_rect, .. }) else {
    return false
  }
  let rect = if scene.text_of(id) is Some(_) {
    let side = self.driver.graph.untrack(() => self.affinity())
    scene
    .text_caret_rect(shaper, id, offset, affinity=side)
    .map(caret => map.map_rect(caret))
  } else {
    Some(window_rect)
  }
  let scrolled = rect is Some(rect) &&
    self.driver.scroll_to_rect(id, rect, None)
  if !scrolled {
    self.reveal = 0
  }
  scrolled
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
/// Draws the selection in the texts other than the one with the focus, whose overlay has it.
fn DocView::paint(self : DocView, shaper : &@engine.TextLayoutPort) -> Unit {
  let driver = self.driver
  guard driver.window_text_focus() == self.field.id() else { return }
  let items = self.texts()
  guard driver.graph.untrack(() => self.ends(items)) is Some((anchor, focus)) &&
    anchor.0 != focus.0 else {
    return
  }
  let (from, to) = if anchor < focus {
    (anchor, focus)
  } else {
    (focus, anchor)
  }
  for item in (items.shown)() {
    let (i, id) = item
    guard i >= from.0 && i <= to.0 && i != focus.0 else { continue }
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
