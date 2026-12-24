///|
/// Where the keyboard is in a graph: at a node, or at one of its edges.
#derive(Eq)
priv struct Cursor {
  node : UInt64
  edge : UInt64?
}

///|
/// The same in `doc`: at the node when the edge has gone, and nowhere without the node.
fn Cursor::on(self : Cursor, doc : Document) -> Cursor? {
  guard doc.nodes.contains(self.node) else { return None }
  match self.edge {
    Some(k) if doc.edge(k) is Some(e) &&
      (e.from.node == self.node || e.to.node == self.node) => Some(self)
    _ => Some({ ..self, edge: None, })
  }
}

///|
/// What the list for `C` offers: places for the loose end of `draft`, or, without one, edges to begin.
priv struct Ports {
  title : String
  starts : Array[Draft]
  draft : Draft?
  ends : Array[End]
  items : Array[@widgets.CommandItem]
}

///|
/// Moves the cursor and remembers where its node is, to go on from there when it is removed.
fn Editor::put(self : Editor, to : Cursor) -> Unit {
  self.cursor.set_if_changed(Some(to)) |> ignore
  self.place = (self.doc)().node(to.node).map(n => (n.x, n.y))
}

///|
/// Moves the cursor by a key: brings it into view and says the edge it is at.
fn Editor::go(self : Editor, to : Cursor) -> Unit {
  self.put(to)
  self.reveal()
  let doc = (self.doc)()
  guard to.edge is Some(k) && doc.edge(k) is Some(e) else {
    self.say("")
    return
  }
  let all = doc.edges_of(to.node)
  let i = all.search_by(e => e.key == k).unwrap_or(0) + 1
  self.say(
    (self.words.edge)(self.name(e.from), self.name(e.to), i, all.length()),
  )
}

///|
/// Pans until the cursor is in view, or as much of its node as there is room for.
fn Editor::reveal(self : Editor) -> Unit {
  let doc = (self.doc)()
  guard self.here.peek() is Some(at) && doc.node(at.node) is Some(n) else {
    return
  }
  let view = (self.graph.view)()
  let seen = view.visible_rect()
  let r = match at.edge {
    Some(k) if doc.route(k) is Some(route) => {
      let (x, y) = route.middle()
      @nb.Rect::new(Float::from_double(x), Float::from_double(y), 0, 0)
    }
    _ => n.rect()
  }
  // With room for the ring.
  let rim = Float::from_double(8 / view.scale())
  view.show(
    @nb.Rect::new(
      r.x - rim,
      r.y - rim,
      (r.w + 2 * rim).min(seen.w),
      (r.h + 2 * rim).min(seen.h),
    ),
  )
}

///|
/// The nearest node to `(x, y)` in a direction, or in any when it is not that of the node `here`. It
/// goes by the corners where nodes have their names, for a group often has its middle where a node in
/// it has it too.
fn Document::next(
  doc : Document,
  here : UInt64?,
  x : Double,
  y : Double,
  dx : Double,
  dy : Double,
) -> UInt64? {
  let forward = dx + dy > 0
  // Farther than any two nodes are.
  let mut best = Limit * 10
  let mut found = None
  let mut after = false
  for at in doc.order {
    let n = doc.nodes[at.1]
    if here == Some(n.key) {
      after = true
      continue
    }
    let along = (n.x - x) * dx + (n.y - y) * dy
    let across = ((n.x - x) * dy).abs() + ((n.y - y) * dx).abs()
    let far = if here is None {
      along.abs() + across
    } else if along > 0 {
      along + 2 * across
    } else if along == 0 && across == 0 && after == forward {
      // At the very same place: by the order of the document, forth or back.
      0
    } else {
      continue
    }
    if far < best || (far == best && !forward) {
      best = far
      found = Some(n.key)
    }
  }
  found
}

///|
fn Editor::arrow(self : Editor, dx : Double, dy : Double, adds : Bool) -> Unit {
  let doc = (self.doc)()
  let here = self.here.peek().map(c => c.node)
  let (x, y) = match (here, self.place) {
    (Some(k), _) => (doc.nodes[k].x, doc.nodes[k].y)
    (None, Some(at)) => at
    (None, None) => {
      let r = (self.graph.view)().visible_rect()
      ((r.x + r.w * 0.5).to_double(), (r.y + r.h * 0.5).to_double())
    }
  }
  guard doc.next(here, x, y, dx, dy) is Some(node) else { return }
  self.go({ node, edge: None, })
  if adds && !self.chosen.peek().nodes.contains(node) {
    self.pick(Some(OnNode(node)), true)
  }
}

///|
/// To the next node in the order of the document, or with -1 the one before.
fn Editor::step(self : Editor, by : Int32) -> Unit {
  let order = (self.doc)().order
  let n = order.length()
  guard n > 0 else { return }
  let here = self.here.peek().map(c => c.node)
  let at = match order.search_by(o => Some(o.1) == here) {
    Some(i) => i + by
    None => if by > 0 { 0 } else { -1 }
  }
  self.go({ node: order[(at + n) % n].1, edge: None, })
}

///|
/// Moves what is selected by a step of the grid. It repeats the last step when the same key made that,
/// and has been held since, and the nodes are where it left them.
fn Editor::nudge(
  self : Editor,
  chord : UInt32,
  dx : Double,
  dy : Double,
  held : Bool,
) -> Unit {
  let step = if self.grid > 0 && !self.grid.is_inf() { self.grid } else { 10 }
  try {
    let keys = self.chosen.peek().all.nodes
    let edit = (self.doc)().plan(Move(keys, dx * step, dy * step))
    let repeats = held &&
      self.run is Some((key, last)) &&
      key == chord &&
      last.merge(edit) is Some(_)
    let done = (self.words.moved)(edit.nodes.length())
    self.run = if self.send(edit, done, repeats~) {
      Some((chord, edit))
    } else {
      None
    }
    self.reveal()
  } catch {
    p => self.refuse(p)
  }
}

///|
fn Editor::remove(self : Editor) -> Unit {
  let { nodes, edges, } = self.chosen.peek().all
  try {
    let edit = (self.doc)().plan(Remove(nodes, edges))
    let done = (self.words.removed)(edit.nodes.length(), edit.edges.length())
    self.send(edit, done) |> ignore
  } catch {
    p => self.refuse(p)
  }
}

///|
/// To the next edge of the node, or with -1 the one before. Between the last and the first lies the
/// node itself.
fn Editor::turn(self : Editor, by : Int32) -> Unit {
  guard self.here.peek() is Some({ node, edge, }) else { return }
  let all = (self.doc)().edges_of(node)
  let at = match edge {
    Some(k) => all.search_by(e => e.key == k).unwrap_or(-1)
    None => -1
  }
  let n = all.length() + 1
  let to = (at + 1 + by + n) % n
  self.go({ node, edge: if to == 0 { None } else { Some(all[to - 1].key) }, })
}

///|
/// Into the first widget of the node, or along the edge.
fn Editor::enter(self : Editor) -> Unit {
  guard self.here.peek() is Some({ node, edge, }) else { return }
  if edge is Some(k) && (self.doc)().edge(k) is Some(e) {
    let node = if e.from.node == node { e.to.node } else { e.from.node }
    self.go({ node, edge: None, })
  } else if self.inside.get(node) is Some(inside) {
    // Set again, it takes the focus after the next layout.
    let scene = self.ui.driver.scene()
    scene.set_focus_scope(inside.id(), 0) |> ignore
    scene.set_focus_scope(inside.id(), @engine.scope_autofocus) |> ignore
    scene.mark_dirty(@engine.dirty_hit | @engine.dirty_paint)
  }
}

///|
/// Lists what the keyboard can connect: the ports of the node, or for an edge the places for the end
/// that is not at the node. When both are, the end to keep comes first.
fn Editor::connect(self : Editor) -> Unit {
  let doc = (self.doc)()
  guard self.here.peek() is Some({ node, edge, }) && doc.node(node) is Some(n) else {
    return
  }
  let starts = []
  if edge is Some(k) && doc.edge(k) is Some(e) {
    if e.from.node == node {
      starts.push(Draft::of(doc, e, true))
    }
    if e.to.node == node {
      starts.push(Draft::of(doc, e, false))
    }
  } else {
    for p in n.ports {
      match self.draft(doc, { node, port: p.key, }) {
        // A full input stays, and its edge gets another beginning.
        Some({ edge: Some(e), .. }) => starts.push(Draft::of(doc, e, false))
        Some(d) => starts.push(d)
        None => ()
      }
    }
  }
  if starts is [d] {
    self.offer(d)
  } else {
    self.ask(n.name, starts, None, starts.map(d => d.fixed))
  }
}

///|
/// Lists where the loose end can go. The document must be as it was when `d` was listed.
fn Editor::offer(self : Editor, d : Draft) -> Unit {
  let doc = (self.doc)()
  guard d.holds(doc) else {
    self.refuse(Stale(d.fixed.node))
    return
  }
  let ends = doc.targets(d.edge, d.fixed, d.input)
  self.ask(self.name(d.fixed), [], Some({ ..d, doc, }), ends)
}

///|
fn Editor::ask(
  self : Editor,
  name : String,
  starts : Array[Draft],
  draft : Draft?,
  ends : Array[End],
) -> Unit {
  self.say("")
  let items = ends.mapi((i, end) => {
    @widgets.CommandItem::new(i.reinterpret_as_uint(), self.name(end))
  })
  let title = (self.words.connect)(name)
  self.ports.set({ title, starts, draft, ends, items, })
  let (open, _) = @widgets.command_palette_update(
    self.list.peek(),
    Open,
    items,
    "",
  )
  self.list.set(open)
}

///|
fn Editor::choose(self : Editor, i : Int32) -> Unit {
  let { starts, draft, ends, .. } = self.ports.peek()
  match (draft, ends.get(i), starts.get(i)) {
    (Some(d), Some(end), _) =>
      self.join(d, end, d.doc) catch {
        p => self.refuse(p)
      }
    (None, _, Some(d)) => self.offer(d)
    _ => ()
  }
}

///|
/// Where an edge from the port `fixed` can end, the nearest first: at an input when `input` is true.
/// `edge` is the one that is put elsewhere. The rules are those of `plan`, but the graph is walked
/// once for all ports.
fn Document::targets(
  self : Document,
  edge : Edge?,
  fixed : End,
  input : Bool,
) -> Array[End] {
  guard self.node(fixed.node) is Some(home) &&
    home.port(fixed.port) is Some(from) &&
    from.input != input else {
    return []
  }
  let links = (node : UInt64) => {
    self.edges_of(node).iter().filter(e => edge.map(e => e.key) != Some(e.key))
  }
  let has_room = (end : End, p : Port) => {
    p.max <= 0 ||
    links(end.node).filter(e => e.from == end || e.to == end).count() < p.max
  }
  guard has_room(fixed, from) else { return [] }
  // The nodes an edge would close a circle with.
  let behind : Map[UInt64, Unit] = Map([])
  if !self.rules.cycles {
    let left = [fixed.node]
    while left.pop() is Some(k) {
      for e in links(k) {
        let (near, far) = if input { (e.to, e.from) } else { (e.from, e.to) }
        if near.node == k && !behind.contains(far.node) {
          behind[far.node] = ()
          left.push(far.node)
        }
      }
    }
  }
  let ends = (e : Edge) => if input { (e.from, e.to) } else { (e.to, e.from) }
  // Where it is now, and where another is already.
  let taken : Map[End, Unit] = Map([])
  if edge is Some(e) {
    taken[ends(e).1] = ()
  }
  if !self.rules.duplicates {
    for e in links(fixed.node) {
      if ends(e) is (near, far) && near == fixed {
        taken[far] = ()
      }
    }
  }
  let (x, y) = home.port_point(from)
  let found = []
  for at in self.order {
    let n = self.nodes[at.1]
    let is_open = if n.key == fixed.node {
      self.rules.loops
    } else {
      !behind.contains(n.key)
    }
    guard is_open else { continue }
    for p in n.ports {
      let end : End = { node: n.key, port: p.key, }
      if p.input == input &&
        p.kind == from.kind &&
        !taken.contains(end) &&
        has_room(end, p) {
        let (a, b) = if input { (fixed, end) } else { (end, fixed) }
        if (self.rules.connects)(self, a, b) is None {
          let (to_x, to_y) = n.port_point(p)
          found.push((@math.hypot(to_x - x, to_y - y), found.length(), end))
        }
      }
    }
  }
  found.sort_by_key(f => (f.0, f.1))
  found.map(f => f.2)
}

///|
/// What shows where the keyboard is.
fn Editor::ring(self : Editor) -> Array[@engine.Stroke] {
  let doc = self.graph.doc.get()
  guard self.here.get() is Some(at) && doc.node(at.node) is Some(n) else {
    return []
  }
  let k = (self.graph.view)().scale()
  let color = self.ui.palette.get().focus_ring
  let { x0, y0, x1, y1, } = n.spot().at
  let rim = 5.0 / k
  let out = framed(
    { x0: x0 - rim, y0: y0 - rim, x1: x1 + rim, y1: y1 + rim, },
    2 / k,
    color,
  )
  if at.edge is Some(key) && doc.route(key) is Some(route) {
    out.append(route.traced(8 / k, color.with_opacity(0.4)))
  }
  out
}

///|
/// In place of the keys of `zoom_pan`. They reach the canvas also from a widget in a node, where only
/// Escape and the zoom are its own, and those not from a text field.
fn Editor::keys(self : Editor) -> Unit {
  let driver = self.ui.driver
  let root = self.graph.root.id()
  driver.on_keys(
    self.graph.root,
    () => {
      let view = (self.graph.view)()
      let out : Array[(UInt32, () -> Unit)] = []
      // `run` hears whether it is a repeat.
      let steps = (chord : UInt32, run : (Bool) -> Unit) => {
        out.push(
          (
            chord,
            () => {
              let held = self.again
              self.again = false
              if self.run is Some((key, _)) && key != chord {
                self.run = None
              }
              self.pointed.set_if_changed(false) |> ignore
              run(held)
            },
          ),
        )
      }
      let once = (chord, run : () -> Unit) => {
        steps(chord, held => if !held { run() })
      }
      let key = @engine.chord_key
      let char = @engine.chord_char
      let escape = key(0, @engine.vk_escape)
      if self.hold.get().gesture is Some(_) {
        once(escape, () => self.drop())
      } else if driver.scene().focused_id() != root {
        once(escape, () => {
          if self.here.peek() is Some(at) {
            self.put(at)
          }
          driver.focus_id(root) |> ignore
        })
      } else {
        if self.here.get() is Some({ node, edge: Some(_), }) {
          once(escape, () => self.go({ node, edge: None, }))
        }
        for
          way in [
            (@engine.vk_left, -1.0, 0.0),
            (@engine.vk_right, 1.0, 0.0),
            (@engine.vk_up, 0.0, -1.0),
            (@engine.vk_down, 0.0, 1.0),
          ] {
          let (vk, dx, dy) = way
          steps(key(0, vk), _ => self.arrow(dx, dy, false))
          steps(key(@engine.mod_shift, vk), _ => self.arrow(dx, dy, true))
          let chord = key(@engine.mod_alt, vk)
          steps(chord, held => self.nudge(chord, dx, dy, held))
        }
        steps(char(0, 'n'), _ => self.step(1))
        steps(char(0, 'p'), _ => self.step(-1))
        steps(char(0, '['), _ => self.turn(-1))
        steps(char(0, ']'), _ => self.turn(1))
        once(key(0, @engine.vk_space), () => {
          match self.here.peek() {
            Some({ edge: Some(k), .. }) => self.pick(Some(OnEdge(k)), true)
            Some({ node, .. }) => self.pick(Some(OnNode(node)), true)
            None => ()
          }
        })
        for vk in [@engine.vk_backspace, @engine.vk_forward_delete] {
          once(key(0, vk), () => self.remove())
        }
        for vk in [@engine.vk_return, @engine.vk_keypad_enter] {
          once(key(0, vk), () => self.enter())
        }
        once(char(0, 'c'), () => self.connect())
      }
      if driver.ime_model() is None {
        for mods in [0U, @engine.mod_shift] {
          steps(char(mods, '+'), _ => view.zoom_by(1.25))
          steps(char(mods, '='), _ => view.zoom_by(1.25))
          steps(char(mods, '-'), _ => view.zoom_by(0.8))
        }
        once(char(0, '0'), () => view.fit())
        once(char(0, '1'), () => view.actual_size())
      }
      out
    },
    repeat=_ => {
      // Asked just before a repeat runs.
      self.again = true
      true
    },
  )
  |> ignore
}
