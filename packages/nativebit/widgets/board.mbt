///|
/// A card move the board asks the app to make. `to_index` is the card's
/// index in the target column after the move; `neighbor` is the card
/// that follows it there, or `None` when it becomes the last one.
pub(all) struct BoardMove {
  card : UInt64
  from_column : Int32
  from_index : Int32
  to_column : Int32
  to_index : Int32
  neighbor : UInt64?
}

///|
#derive(Eq)
priv struct BoardHeld {
  card : UInt64
  from_column : Int32
  from_index : Int32
  to_column : Int32
  to_index : Int32
}

///|
/// A destination counts only other cards. The display still includes the source.
fn BoardHeld::at(
  self : BoardHeld,
  col : Int32,
  row : Int32,
  length : Int32,
) -> BoardHeld {
  let end = length - (self.from_column == col).to_int()
  { ..self, to_column: col, to_index: row.min(end).max(0), }
}

///|
fn BoardHeld::gap(self : BoardHeld) -> Int32 {
  let same = self.from_column == self.to_column
  self.to_index + (same && self.to_index >= self.from_index).to_int()
}

///|
fn BoardHeld::event(self : BoardHeld, target : Array[UInt64]) -> BoardMove? {
  let { card, from_column, from_index, to_column, to_index, } = self
  if from_column == to_column && from_index == to_index {
    None
  } else {
    Some({
      card,
      from_column,
      from_index,
      to_column,
      to_index,
      neighbor: target.get(self.gap()),
    })
  }
}

///|
priv struct Board {
  ui : Ui
  port : @signal.NodeHandle
  columns : () -> Array[String]
  cards : (Int32) -> Array[UInt64]
  label : (UInt64) -> String
  draw : (@signal.Scope, @signal.NodeHandle, UInt64, Bool, Bool) -> Unit
  move_card : (BoardMove) -> Unit
  move_column : ((Int32, Int32) -> Unit)?
  held : @signal.Signal[BoardHeld?]
  said : @signal.Signal[String]
  mut outer : @signal.LazyListHandle?
  visible : Map[Int32, @signal.LazyListHandle]
  offsets : Map[String, Double]
  mut pending : (Int32, Int32, Bool)?
  width : Float
  pitch : Double
}

///|
fn Board::rows(self : Board, c : Int32) -> Array[UInt64] {
  guard (self.columns)().get(c) is Some(_) else { return [] }
  (self.cards)(c)
}

///|
fn Board::reveal(
  self : Board,
  c : Int32,
  i : Int32,
  restore~ : Bool = false,
) -> Unit {
  if self.outer is Some(list) {
    list.into_view(c)
  }
  self.pending = Some((c, i, restore))
  if !restore && self.visible.get(c) is Some(list) {
    list.into_view(i.min(self.rows(c).length() - 1))
  }
}

///|
fn Board::announce(self : Board, h : BoardHeld, dropped : Bool) -> Unit {
  let name = (self.label)(h.card)
  let col = (self.columns)()[h.to_column]
  let i = h.to_index + 1
  let n = self.rows(h.to_column).length() +
    (!dropped && h.from_column != h.to_column).to_int()
  let place = self.ui.word(
    BoardPlace(col, i, n),
    "\{col}, position \{i} of \{n}.",
  )
  self.said.set(
    if dropped {
      self.ui.word(BoardDropped(name, place), "Dropped \{name} in \{place}")
    } else {
      self.ui.word(BoardMoving(name, place), "\{name}, \{place}")
    },
  )
}

///|
fn Board::pick(self : Board, c : Int32, i : Int32) -> Unit {
  guard self.rows(c).get(i) is Some(card) else { return }
  let name = (self.label)(card)
  self.held.set(
    Some({ card, from_column: c, from_index: i, to_column: c, to_index: i, }),
  )
  // Capture survives the source column leaving the mounted window.
  self.ui.driver.focus_id(self.port.id()) |> ignore
  self.said.set(
    self.ui.word(
      BoardPick(name),
      "Picked up \{name}. Arrow keys move it, Space drops it, Escape puts it back.",
    ),
  )
}

///|
fn Board::aim(
  self : Board,
  h : BoardHeld,
  c : Int32,
  i : Int32,
  scroll~ : Bool = true,
) -> Unit {
  guard (self.columns)().get(c) is Some(_) else { return }
  let next = h.at(c, i, self.rows(c).length())
  self.held.set_if_changed(Some(next)) |> ignore
  self.announce(next, false)
  if scroll {
    self.reveal(c, next.gap())
  }
}

///|
fn Board::finish(self : Board, drop : Bool) -> Unit {
  guard self.held.peek() is Some(h) else { return }
  self.held.set(None)
  if drop &&
    self.rows(h.from_column).get(h.from_index) == Some(h.card) &&
    (self.columns)().get(h.to_column) is Some(_) {
    let rows = self.rows(h.to_column)
    let dest = h.at(h.to_column, h.to_index, rows.length())
    if dest.event(rows) is Some(m) {
      (self.move_card)(m)
    }
    if self.rows(dest.to_column).get(dest.to_index) == Some(h.card) {
      self.announce(dest, true)
      self.reveal(dest.to_column, dest.to_index)
      return
    }
  }
  if self.rows(h.from_column).get(h.from_index) == Some(h.card) {
    self.said.set(self.ui.word(BoardBack, "Put back."))
    self.reveal(h.from_column, h.from_index)
  } else {
    self.pending = None
    self.said.set(self.ui.word(BoardRemoved, "The card was removed."))
  }
}

///|
fn Board::shift(self : Board, c : Int32, to : Int32, row : Int32) -> Unit {
  let titles = (self.columns)()
  guard self.move_column is Some(send) && titles.get(c) is Some(name) else {
    return
  }
  guard c != to && titles.get(to) is Some(_) else { return }
  self.held.set(None)
  send(c, to)
  let now = (self.columns)()
  let at = now.search(name).unwrap_or(c)
  self.reveal(at, row, restore=true)
  self.said.set(
    self.ui.word(
      BoardColumn(name, at + 1, now.length()),
      "\{name}, column \{at+1} of \{now.length()}.",
    ),
  )
}

///|
fn Board::keys(
  self : Board,
  node : @signal.NodeHandle,
  c : Int32,
  i : Int32,
  action~ : Bool = false,
) -> Unit {
  let ui = self.ui
  let chord = k => @engine.chord_key(0U, k)
  let activate = () => {
    match self.held.peek() {
      Some(_) => self.finish(true)
      None => self.pick(c, i)
    }
  }
  let keys = () => {
    let left = ui.inline_arrow(node.scope(), false, false)
    let right = ui.inline_arrow(node.scope(), true, false)
    let navigate = (dx : Int32, dy : Int32) => {
      if self.held.peek() is Some(h) {
        self.aim(h, h.to_column + dx, h.to_index + dy)
      } else if (self.columns)().get(c + dx) is Some(_) {
        self.reveal(c + dx, (i + dy).min(self.rows(c + dx).length() - 1).max(0))
      }
    }
    let a : Array[(UInt32, () -> Unit)] = [
      (chord(left), () => navigate(-1, 0)),
      (chord(right), () => navigate(1, 0)),
      (chord(@engine.vk_up), () => navigate(0, -1)),
      (chord(@engine.vk_down), () => navigate(0, 1)),
      (chord(@engine.vk_home), () => navigate(0, -0x40000000)),
      (chord(@engine.vk_end), () => navigate(0, 0x40000000)),
      (chord(@engine.vk_space), activate),
      (chord(@engine.vk_return), activate),
    ]
    if self.held.get() is Some(_) {
      a.push((chord(@engine.vk_escape), () => self.finish(false)))
    }
    if self.move_column is Some(_) {
      for arrow in [(left, -1), (right, 1)] {
        let shift = () => {
          let col = if self.held.peek() is Some(h) &&
            node.id() == self.port.id() {
            h.to_column
          } else {
            c
          }
          self.shift(col, col + arrow.1, if action { i } else { -1 })
        }
        a.push((@engine.chord_key(@engine.mod_alt, arrow.0), shift))
      }
    }
    a
  }
  let repeat = k => {
    k != chord(@engine.vk_return) && k != chord(@engine.vk_space)
  }
  if action {
    ui.driver.on_action(node, activate, keys~, repeat~) |> ignore
  } else {
    ui.driver.on_keys(node, keys, repeat~) |> ignore
  }
}

///|
fn Board::card(
  self : Board,
  sc : @signal.Scope,
  row : @signal.NodeHandle,
  c : Int32,
  i : Int32,
) -> Unit {
  let ui = self.ui
  let face = sc.memo(() => {
    let cards = self.rows(c)
    let h = self.held.get()
    let held = h is Some(v) && v.card == cards.get(i).unwrap_or(0UL)
    let gap = if h is Some(v) && v.to_column == c { v.gap() } else { -1 }
    (cards.get(i), held, gap == i)
  })
  @signal.for_each_in(
    sc,
    row,
    () => if face.get().0 is Some(_) { [ui.next_key()] } else { [] },
    (s, k) => {
      let (card, held, before) = face.peek()
      let id = card.unwrap()
      let node = ui.new_box(s, k, layout={
        ..@engine.LayoutStyle::default().with_h(Pct(100)).with_w(Pt(self.width)),
        flex_shrink: 0,
      })
      node.bind_control_flags(() => {
        @engine.ctrl_focusable | @engine.ctrl_skip_tab
      })
      ui.bind_focus_ring(node)
      ui.bind_ax_label(s, node, () => (self.label)(id))
      self.keys(node, c, i, action=true)
      (self.draw)(s, node, id, held, before)
      self.card_actions(node, id, c, i)
      node
    },
  )
}

///|
fn Board::column(
  self : Board,
  sc : @signal.Scope,
  box : @signal.NodeHandle,
  c : Int32,
) -> Unit {
  let ui = self.ui
  let scene = ui.scene()
  let name = () => (self.columns)().get(c).unwrap_or("")
  let total = () => self.rows(c).length()
  let heading = () => "\{name()} · \{total()}"
  let layout = @engine.LayoutStyle::default()
  ignore(
    ui.text(sc, box, heading, size=13, color=p => p.text_primary, layout={
      ..layout.with_h(Pt(32)),
      pad_l: 8,
      pad_t: 6,
      flex_shrink: 0,
    }),
  )
  let body = ui.surface(sc, box, layout={
    ..@engine.LayoutStyle::default(),
    flex_grow: 1,
    overflow: Clip,
  })
  body.bind_control_flags(() => @engine.ctrl_focusable)
  ui.bind_focus_ring(body)
  ignore(ui.driver.set_ax_role(body, Some(List)))
  ui.bind_ax_label(sc, body, name)
  self.keys(body, c, 0)
  let list = @signal.mount_lazy_list(
    sc,
    body,
    ui.next_key(),
    ui.driver.watch_scroll(body),
    total,
    item_pt=self.pitch,
    (s, row, i) => self.card(s, row, c, i),
  )
  if self.pending is Some((col, row, false)) && col == c {
    list.into_view(row.min(total() - 1))
  }
  self.visible[c] = list
  sc.on_cleanup(() => self.visible.remove(c))
  let mut last = None
  ignore(
    ui.driver.on_layout(body, _ => {
      let title = name()
      let current = scene.scroll_offset_d(body.id()).unwrap().1
      if last != Some(title) {
        last = Some(title)
        let y = self.offsets.get(title).unwrap_or(0)
        let aiming = self.pending is Some((col, _, false)) && col == c
        if current != y && !aiming {
          scene.set_scroll_offset_d(body.id(), 0, y)
          return true
        }
      }
      self.offsets[title] = current
      guard self.pending is Some((col, row, _)) && c == col else {
        return false
      }
      let at = row.min(total() - 1)
      let target = if at < 0 {
        body.id()
      } else {
        guard list.row(at) is Some(r) &&
          scene.children_ids(r.id()).get(0) is Some(id) else {
          list.into_view(at)
          return true
        }
        id
      }
      self.pending = None
      if self.held.peek() is None {
        ignore(ui.driver.focus_id(target))
      }
      false
    }),
  )
  let mark = ui.add_box(sc, box, 0UL)
  mark.bind_layout(() => {
    let gap = match self.held.get() {
      Some(h) if h.to_column == c => h.gap()
      _ => -1
    }
    let top = Float::from_double(
      gap.to_double() * self.pitch - list.scroll.offset().1,
    )
    let height = if gap >= 0 && top >= 0 { 3.0F } else { 0.0F }
    layout
    .with_h(Pt(height))
    .with_absolute(top=Pt(30 + top), left=Pt(2), right=Pt(2), z=2)
  })
  mark.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: ui.palette.get().accent, })
  })
}

///|
fn Board::hit(
  self : Board,
  x : Float,
  y : Float,
  gap~ : Bool = false,
) -> (Int32, Int32)? {
  let scene = self.ui.scene()
  for c, list in self.visible {
    let id = list.scroll.node.id()
    if scene.abs_rect(id) is Some(r) && x >= r.x && x < r.x + r.w {
      let row = if y < r.y {
        -1
      } else {
        ((scene.scroll_offset_d(id).unwrap().1 + (y - r.y).to_double()) /
        self.pitch +
        (if gap { 0.5 } else { 0.0 })).to_int()
      }
      return Some((c, row))
    }
  }
  None
}

///|
fn Board::pointer(self : Board, sc : @signal.Scope) -> Unit {
  let driver = self.ui.driver
  let scene = driver.scene()
  let mut origin = None
  let mut point = None
  let tick = Ref(() => ())
  let timer = driver.timer(sc, () => (tick.val)())
  tick.val = () => {
    guard point is Some((x, y)) &&
      scene.abs_rect(self.port.id()) is Some(r) &&
      self.outer is Some(outer) else {
      return
    }
    let dx = drag_edge(x - r.x, r.w)
    let px = x.clamp(min=r.x, max=r.x + r.w - 1)
    if self.hit(px, y, gap=true) is Some((c, i)) && self.held.peek() is Some(h) {
      let row = i.max(0) - (c == h.from_column && i > h.from_index).to_int()
      self.aim(h, c, row, scroll=false)
      let list = self.visible[c]
      let b = scene.abs_rect(list.scroll.node.id()).unwrap()
      let dy = drag_edge(y - b.y, b.h)
      if dy != 0 {
        list.scroll.scroll_by(0, dy)
        timer.start(24)
      }
    }
    if dx != 0 {
      let step = if outer.scroll.direction() is Rtl { -dx } else { dx }
      outer.scroll.scroll_by(step, 0)
      timer.start(24)
    }
  }
  ignore(
    driver.on_drag(self.port, ev => {
      let x = ev.window_x
      let y = ev.window_y
      match ev.phase {
        Down => origin = self.hit(x, y)
        Move | Up => {
          if point is None && origin is Some((c, i)) && drag_started(ev) {
            guard (i < 0 && self.move_column is Some(_)) ||
              self.rows(c).get(i) is Some(_) else {
              return
            }
            ignore(driver.claim_drag())
            if i >= 0 {
              self.pick(c, i)
            }
            point = Some((x, y))
          }
          if point is Some(_) {
            point = Some((x, y))
            (tick.val)()
            if ev.phase is Up {
              timer.stop()
              point = None
              if origin is Some((from, -1)) {
                if drag_inside(ev) && self.hit(x, y) is Some((to, _)) {
                  self.shift(from, to, -1)
                }
              } else {
                self.finish(drag_inside(ev))
              }
            }
          }
        }
        Cancel => {
          timer.stop()
          point = None
          self.finish(false)
        }
      }
    }),
  )
  sc.on_cleanup(() => tick.val = () => ())
}

///|
/// A virtual board controlled by the app. Use unique stable column names and card IDs.
/// The last two arguments of `draw_card` mark the held card and its following neighbor.
/// Space or Enter picks up or drops, arrows and Home/End move, Escape cancels.
/// Alt with a horizontal arrow moves the focused column. See docs/lists.md.
pub fn Ui::board(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  columns : () -> Array[String],
  cards : (Int32) -> Array[UInt64],
  card_label : (UInt64) -> String,
  draw_card : (@signal.Scope, @signal.NodeHandle, UInt64, Bool, Bool) -> Unit,
  on_move : (BoardMove) -> Unit,
  label~ : String = "",
  viewport_h~ : Double = 480.0,
  column_w_pt~ : Float = 260.0,
  card_pt~ : Double = 76.0,
  on_column_move? : (Int32, Int32) -> Unit,
) -> @signal.NodeHandle {
  let driver = self.driver
  let finite = (n : Double, d : Double) => if n.is_finite() { n } else { d }
  let height = Float::from_double(finite(viewport_h, 0).max(0))
  let root = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(height)),
    flex_shrink: 0,
    overflow: Clip,
  })
  root.bind_control_flags(() => @engine.ctrl_focusable)
  self.bind_focus_ring(root)
  ignore(driver.set_ax_role(root, Some(Group)))
  ignore(driver.set_ax_label(root, label))
  let b : Board = {
    ui: self,
    port: root,
    columns,
    cards,
    label: card_label,
    draw: draw_card,
    move_card: on_move,
    move_column: on_column_move,
    held: sc.signal(None),
    said: sc.signal(""),
    outer: None,
    visible: Map([]),
    offsets: Map([]),
    pending: None,
    width: Float::from_double(finite(column_w_pt.to_double(), 260).max(1)),
    pitch: finite(card_pt, 76).max(1),
  }
  let status = self.add_box(sc, root, 0UL)
  ignore(driver.set_ax_role(status, Some(Status)))
  self.bind_ax_label(sc, status, () => b.said.get())
  let scroll = driver.watch_scroll(root)
  let outer = @signal.mount_lazy_list(
    sc,
    root,
    self.next_key(),
    scroll,
    () => columns().length(),
    item_pt=b.width.to_double(),
    vertical=false,
    row_items=false,
    (s, col, c) => b.column(s, col, c),
  )
  b.outer = Some(outer)
  b.keys(root, 0, 0)
  b.pointer(sc)
  sc.effect(() => {
    guard b.held.get() is Some(h) else { return }
    let count = columns().length()
    let rows = b.rows(h.from_column)
    guard rows.get(h.from_index) == Some(h.card) else {
      if rows.search(h.card) is Some(at) {
        b.held.set(Some({ ..h, from_index: at, }))
      } else {
        b.finish(false)
      }
      return
    }
    let c = h.to_column.min(count - 1)
    let next = h.at(c, h.to_index, b.rows(c).length())
    if next != h {
      b.aim(h, c, next.to_index)
    }
  })
  root
}

///|
/// Each secondary action names the resulting place, using the board's own words. The list ignores a
/// card in the hand, so that picking one up does not rebuild the buttons of every visible card.
fn Board::card_actions(
  self : Board,
  node : @signal.NodeHandle,
  id : UInt64,
  c : Int32,
  i : Int32,
) -> Unit {
  ignore(
    self.ui.driver.on_ax_actions(node, () => {
      guard self.rows(c).get(i) == Some(id) else { return [] }
      let out = []
      let add = (key, col, index) => {
        guard (self.columns)().get(col) is Some(name) else { return }
        let count = self.rows(col).length() + (col != c).to_int()
        guard index >= 0 && index < count else { return }
        let place = self.ui.word(
          BoardPlace(name, index + 1, count),
          "\{name}, position \{index+1} of \{count}.",
        )
        out.push(
          @signal.AxAction::new(key, place, () => {
            guard self.held.peek() is None else { return }
            self.pick(c, i)
            if self.held.peek() is Some(h) {
              self.aim(h, col, index, scroll=false)
              self.finish(true)
            }
          }),
        )
      }
      add(1UL, c, i - 1)
      add(2UL, c, i + 1)
      add(3UL, c + 1, i.min(self.rows(c + 1).length()))
      out
    }),
  )
}
