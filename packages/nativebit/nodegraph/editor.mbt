///|
/// The keys of the selected nodes and edges. Those that are not in the document are skipped.
#derive(Eq, Debug)
pub(all) struct Selection {
  nodes : Array[UInt64]
  edges : Array[UInt64]
}

///|
pub fn Selection::none() -> Selection {
  { nodes: [], edges: [], }
}

///|
/// The words of a `node_editor`. What the app's `connects` and `on_edit` say is shown as it is.
pub(all) struct EditWords {
  /// Why something is not possible.
  problem : (Problem) -> String
  /// How many nodes have been moved.
  moved : (Int32) -> String
  /// How many nodes and edges have been removed.
  removed : (Int32, Int32) -> String
  /// The names of a node and of its port, and whether that is an input.
  port : (String, String, Bool) -> String
  /// What an edge goes from and to, each as `port` says it.
  connected : (String, String) -> String
  /// The same for the edge at the cursor, and which of how many of its node it is.
  edge : (String, String, Int32, Int32) -> String
  /// The title of the list of ports with the name of what is connected: a node, or a port of it as
  /// `port` says it. The label of the field of the list, and what it says when it is empty.
  connect : (String) -> String
  find : String
  nothing : String
}

///|
pub fn EditWords::english() -> EditWords {
  {
    problem: p => {
      match p {
        Locked(_) => "The node is locked"
        Bounds(_) => "Too far out"
        Direction(_) => "Connect an output to an input"
        Kind(_) => "The ports are of different kinds"
        Full(_, _) => "The port has no room for another connection"
        Twice(_) => "The ports are connected already"
        Loop(_) => "A node cannot be connected to itself"
        Cycle(_) => "This would close a circle"
        Refused(reason) => reason
        _ => "The graph has changed"
      }
    },
    moved: n => if n == 1 { "1 node moved" } else { "\{n} nodes moved" },
    removed: (nodes, edges) => "Removed: nodes \{nodes}, connections \{edges}",
    port: (node, port, input) => {
      "\{node}, \{if input { "input" } else { "output" }} \{port}"
    },
    connected: (from, to) => "Connected \{from} to \{to}",
    edge: (from, to, i, n) => "\{from} to \{to}, \{i} of \{n}",
    connect: name => "Connect \{name}",
    find: "Find a port",
    nothing: "Nothing to connect to",
  }
}

///|
/// The selection as it is shown, with what is in it.
priv struct Chosen {
  all : Selection
  nodes : Map[UInt64, Unit]
  edges : Map[UInt64, Unit]
}

///|
impl Eq for Chosen with fn equal(self, other) {
  self.all == other.all
}

///|
/// What a press took, until it is released.
priv struct Press {
  hit : Spotted?
  x : Double
  y : Double
  adds : Bool
  on_control : Bool
  mut moved : Bool
}

///|
/// What a drag does. It holds keys, what it grabbed, and points of the document, so that a scroll or a
/// new document in between does no harm.
priv enum Gesture {
  Moving(Grab)
  Boxing(Frame)
  Drawing(Draft)
  Panning(Double, Double)
  /// A drag that is not possible. The reason is shown.
  Held
}

///|
priv struct Grab {
  keys : Array[UInt64]
  /// The nodes with what is in them, as they were.
  items : Array[Node]
  doc : Document
  shift : Shift
  lead : Box
  from : (Double, Double)
}

///|
#derive(Eq)
priv struct Frame {
  base : Selection
  from : (Double, Double)
  to : (Double, Double)
}

///|
priv struct Draft {
  /// The edge that gets another end, `None` for a new one.
  edge : Edge?
  fixed : End
  /// Whether the loose end is the one at an input.
  input : Bool
  to : (Double, Double)
  target : End?
  problem : Problem?
  /// Begun by a click: it follows the pointer until the next press.
  pending : Bool
}

///|
#derive(Eq)
priv struct Note {
  text : String
  bad : Bool
}

///|
priv struct Editor {
  ui : @widgets.Ui
  graph : NodeGraph
  doc : () -> Document
  submit : (Edit, Bool) -> String?
  new_edge : ((End, End) -> Edge)?
  hand : () -> Bool
  grid : Double
  words : EditWords
  chosen : @signal.Memo[Chosen]
  select : (Selection) -> Unit
  gesture : @signal.Signal[Gesture?]
  note : @signal.Signal[Note]
  mut press : Press?
  /// The pointer in points of the viewport, and whether Alt was held.
  mut at : (Double, Double)
  mut free : Bool
  /// The gesture on the screen, and the one the first frame after `since` shows.
  mut shown : Gesture?
  mut staged : Gesture?
  mut since : Int32
  /// Where the keyboard is: a node, and one of its edges.
  cursor : @signal.Signal[Cursor?]
  /// The same for the document as it is now, and where its node was last.
  here : @signal.Memo[Cursor?]
  mut place : (Double, Double)?
  /// The last press was one of the pointer. The cursor is not drawn then.
  pointed : @signal.Signal[Bool]
  /// Whether the key that runs next repeats.
  mut held : Bool
  inside : Map[UInt64, @signal.NodeHandle]
  ports : @signal.Signal[Ports]
  list : @signal.Signal[@widgets.CommandPaletteModel]
}

///|
/// The gesture on the screen. A release does what this one shows.
fn Editor::seen(self : Editor) -> Gesture? {
  if self.graph.frames() > self.since {
    self.shown = self.staged
  }
  self.shown
}

///|
fn Editor::set(self : Editor, g : Gesture?) -> Unit {
  self.seen() |> ignore
  if g is None {
    self.shown = None
  }
  self.staged = g
  self.since = self.graph.frames()
  self.gesture.set(g)
}

///|
fn Editor::say(self : Editor, text : String) -> Unit {
  self.note.set_if_changed({ text, bad: false, }) |> ignore
}

///|
fn Editor::refuse(self : Editor, p : Problem) -> Unit {
  let text = if p is Refused(reason) { reason } else { (self.words.problem)(p) }
  self.note.set_if_changed({ text, bad: true, }) |> ignore
}

///|
/// Gives an edit to the app. `done` is said when it takes it.
fn Editor::send(
  self : Editor,
  edit : Edit,
  done : String,
  repeats~ : Bool = false,
) -> Unit {
  if edit.is_empty() {
    return
  }
  match (self.submit)(edit, repeats) {
    None => self.say(done)
    Some(reason) => self.refuse(Refused(reason))
  }
}

///|
/// The point of the document under the pointer, as the view is now.
fn Editor::point(self : Editor) -> (Double, Double) {
  let view = (self.graph.view)()
  let k = view.scale()
  let (x, y) = view.offset()
  ((self.at.0 - x) / k, (self.at.1 - y) / k)
}

///|
/// What is on the screen at a point of the viewport.
fn Editor::hit(
  self : Editor,
  x : Double,
  y : Double,
  grips~ : Bool = true,
) -> Spotted? {
  let scene = self.ui.driver.scene()
  guard scene.accepted_node(self.graph.root.id()) is Some(root) else {
    return None
  }
  let at = (corner : Float, v : Double, k : Double) => {
    Float::from_double(corner.to_double() + v * k)
  }
  self.graph.spot(
    at(root.window_rect.x, x, root.map.sx),
    at(root.window_rect.y, y, root.map.sy),
    6,
    grips,
  )
}

///|
fn Editor::down(self : Editor, e : @signal.DragEvent) -> Unit {
  self.follow(e)
  self.say("")
  if self.gesture.peek() is Some(Drawing(d)) {
    // The press that ends an edge begun by a click.
    self.aim({ ..d, pending: false, })
    return
  }
  let add = @engine.mod_shift | self.ui.driver.primary_mod()
  // A widget beside a port keeps its press.
  let on_control = e.press.on_control
  let hit = self.hit(self.at.0, self.at.1, grips=!on_control)
  self.pointed.set(true)
  match hit {
    Some(OnNode(node)) | Some(OnPort({ node, .. })) =>
      self.put({ node, edge: None, })
    Some(OnEdge(k)) if (self.doc)().edge(k) is Some(e) =>
      self.put({ node: e.from.node, edge: Some(k), })
    _ => ()
  }
  self.press = Some({
    hit,
    x: self.at.0,
    y: self.at.1,
    adds: (e.mods & add) != 0U,
    on_control,
    moved: false,
  })
  if !on_control {
    self.ui.driver.focus_id(self.graph.root.id()) |> ignore
  }
}

///|
fn Editor::follow(self : Editor, e : @signal.DragEvent) -> Unit {
  self.at = ((e.x - e.rect.x).to_double(), (e.y - e.rect.y).to_double())
  self.free = (e.mods & @engine.mod_alt) != 0U
}

///|
/// Whether the press has become a drag. It does not turn back.
fn Editor::drags(self : Editor, p : Press) -> Bool {
  let far = (self.at.0 - p.x).abs() > 4 || (self.at.1 - p.y).abs() > 4
  if far && !p.moved {
    p.moved = true
    self.ui.driver.claim_drag() |> ignore
    return true
  }
  false
}

///|
fn Editor::drag(self : Editor, e : @signal.DragEvent) -> Unit {
  self.follow(e)
  if self.press is Some(p) && self.drags(p) {
    let at = self.at
    self.at = (p.x, p.y)
    self.begin(p)
    self.at = at
  }
  self.update()
}

///|
fn Editor::up(self : Editor, e : @signal.DragEvent) -> Unit {
  self.follow(e)
  let press = self.press
  self.press = None
  match press {
    // The way from the press may never have been reported. Then nothing of it was shown.
    Some(p) =>
      if self.drags(p) || p.moved {
        let shown = self.seen()
        self.finish(shown)
      } else if !p.on_control {
        self.click(p)
      }
    None => self.finish(self.gesture.peek())
  }
}

///|
fn Editor::click(self : Editor, p : Press) -> Unit {
  if p.hit is Some(OnPort(end)) {
    self.set(self.draft(end).map(d => Drawing({ ..d, pending: true, })))
    self.update()
  } else {
    self.pick(p.hit, p.adds)
  }
}

///|
/// Selects what is there, or with `adds` turns it on or off.
fn Editor::pick(self : Editor, hit : Spotted?, adds : Bool) -> Unit {
  let { nodes, edges, } = self.chosen.peek().all
  let toggled = (keys : Array[UInt64], k : UInt64) => {
    if keys.contains(k) {
      keys.filter(v => v != k)
    } else {
      [..keys, k]
    }
  }
  match hit {
    Some(OnNode(k)) =>
      (self.select)(
        if adds {
          { nodes: toggled(nodes, k), edges, }
        } else {
          { nodes: [k], edges: [], }
        },
      )
    Some(OnEdge(k)) =>
      (self.select)(
        if adds {
          { nodes, edges: toggled(edges, k), }
        } else {
          { nodes: [], edges: [k], }
        },
      )
    Some(OnHandle(_, _)) | Some(OnPort(_)) => ()
    None => if !adds { (self.select)(Selection::none()) }
  }
}

///|
/// Starts the drag of a press.
fn Editor::begin(self : Editor, p : Press) -> Unit {
  let doc = (self.doc)()
  self.set(
    match p.hit {
      Some(OnNode(key)) => {
        let chosen = self.chosen.peek()
        let keys = if chosen.nodes.contains(key) {
          chosen.all.nodes
        } else {
          (self.select)({ nodes: [key], edges: [], })
          [key]
        }
        try {
          let items = doc.with_inside(keys, [])
          guard doc.node(key) is Some(n) else { raise Missing(key) }
          Some(
            Moving({
              keys,
              items,
              doc,
              shift: Shift::new(doc, items),
              lead: n.spot().at,
              from: self.point(),
            }),
          )
        } catch {
          e => {
            self.refuse(e)
            Some(Held)
          }
        }
      }
      Some(OnPort(end)) => self.draft(end).map(d => Drawing(d))
      Some(OnHandle(key, input)) =>
        doc.edge(key).map(e => Drawing(self.redraw(e, input)))
      Some(OnEdge(_)) => None
      None =>
        if (self.hand)() {
          Some(Panning(p.x, p.y))
        } else {
          let from = self.point()
          let base = if p.adds {
            self.chosen.peek().all
          } else {
            Selection::none()
          }
          Some(Boxing({ base, from, to: from, }))
        }
    },
  )
}

///|
/// The edge `e` with one end loose.
fn Editor::redraw(self : Editor, e : Edge, input : Bool) -> Draft {
  {
    edge: Some(e),
    fixed: if input {
      e.from
    } else {
      e.to
    },
    input,
    to: self.point(),
    target: None,
    problem: None,
    pending: false,
  }
}

///|
/// An edge that starts at a port. An input that is full with one edge gives that one away.
fn Editor::draft(self : Editor, end : End) -> Draft? {
  let doc = (self.doc)()
  guard doc.node(end.node) is Some(n) && n.port(end.port) is Some(p) else {
    return None
  }
  if p.input &&
    p.max == 1 &&
    doc.edges_of(end.node).iter().find_first(e => e.to == end) is Some(e) {
    return Some(self.redraw(e, true))
  }
  guard self.new_edge is Some(_) else { return None }
  Some({
    edge: None,
    fixed: end,
    input: !p.input,
    to: self.point(),
    target: None,
    problem: None,
    pending: false,
  })
}

///|
/// Brings the gesture to where the pointer is.
fn Editor::update(self : Editor) -> Unit {
  match self.gesture.peek() {
    Some(Moving(g)) => {
      let (x, y) = self.point()
      let (dx, dy) = self.snapped(g, x - g.from.0, y - g.from.1)
      self.set(Some(Moving({ ..g, shift: { ..g.shift, dx, dy, }, })))
    }
    Some(Boxing(f)) => self.set(Some(Boxing({ ..f, to: self.point(), })))
    Some(Drawing(d)) => self.aim(d)
    Some(Panning(x, y)) => {
      let (to_x, to_y) = self.at
      (self.graph.view)().pan_by(to_x - x, to_y - y) |> ignore
      self.set(Some(Panning(to_x, to_y)))
    }
    Some(Held) | None => ()
  }
}

///|
/// The distance to move by so that an edge of the grabbed node, or of all that moves, lies on a line
/// of the grid, when one is near.
fn Editor::snapped(
  self : Editor,
  g : Grab,
  dx : Double,
  dy : Double,
) -> (Double, Double) {
  let step = self.grid
  if self.free || !(step > 0) || step.is_inf() {
    return (dx, dy)
  }
  let near = (6.0 / (self.graph.view)().scale()).min(step * 0.5)
  let one = (by : Double, edges : Array[Double]) => {
    // Straight along one side it stays on its line, wherever that is.
    if by == 0 {
      return by
    }
    let mut best = near
    let mut out = by
    for v in edges {
      let to = ((v + by) / step).round() * step - v
      if (to - by).abs() < best {
        best = (to - by).abs()
        out = to
      }
    }
    out
  }
  let all = g.shift.bounds.unwrap_or(g.lead)
  (
    one(dx, [g.lead.x0, g.lead.x1, all.x0, all.x1]),
    one(dy, [g.lead.y0, g.lead.y1, all.y0, all.y1]),
  )
}

///|
/// Brings the loose end to the pointer and finds the port there. The rules are asked once for each
/// port the pointer comes to.
fn Editor::aim(self : Editor, d : Draft) -> Unit {
  let target = match self.hit(self.at.0, self.at.1) {
    Some(OnPort(end)) if end != d.fixed => Some(end)
    _ => None
  }
  let next = { ..d, to: self.point(), target, }
  if target == d.target {
    self.set(Some(Drawing(next)))
    return
  }
  let problem = match target {
    Some(end) => self.problem(d, end)
    None => None
  }
  self.set(Some(Drawing({ ..next, problem, })))
  match (problem, target) {
    (Some(p), _) => self.refuse(p)
    (None, Some(end)) => self.say(self.name(end))
    (None, None) => self.say("")
  }
}

///|
/// The ends of the edge, from the output to the input.
fn Draft::ends(self : Draft, target : End) -> (End, End) {
  if self.input {
    (self.fixed, target)
  } else {
    (target, self.fixed)
  }
}

///|
/// Why the edge cannot end at `target`.
fn Editor::problem(self : Editor, d : Draft, target : End) -> Problem? {
  let doc = (self.doc)()
  let (from, to) = d.ends(target)
  try {
    let action : Action = match d.edge {
      Some(e) => Reconnect(e.key, from, to)
      None => {
        // Only the app has keys for new edges, and it gives one when the edge is made.
        let mut key = 0xFFFFFFFFFFFFFFFFUL
        while doc.edge(key) is Some(_) {
          key -= 1
        }
        Connect({ ..Edge::new(key, (0, 0), (0, 0)), from, to, })
      }
    }
    doc.plan(action) |> ignore
    None
  } catch {
    p => Some(p)
  }
}

///|
fn Editor::name(self : Editor, end : End) -> String {
  guard (self.doc)().node(end.node) is Some(n) else { return "" }
  let port = n.port(end.port)
  (self.words.port)(
    n.name,
    port.map(p => p.name).unwrap_or(""),
    port is Some({ input: true, .. }),
  )
}

///|
/// Ends the gesture with what `g` shows.
fn Editor::finish(self : Editor, g : Gesture?) -> Unit {
  // First, for the app changes the document in `on_edit`.
  self.set(None)
  let doc = (self.doc)()
  try {
    match g {
      Some(Moving(g)) => {
        guard g.holds(doc) else { raise Stale(g.keys[0]) }
        let { dx, dy, .. } = g.shift
        self.send(
          doc.plan(Move(g.keys, dx, dy)),
          (self.words.moved)(g.items.length()),
        )
      }
      Some(Boxing(f)) => (self.select)(f.picks(doc))
      Some(Drawing({ target: Some(target), .. } as d)) => {
        if self.problem(d, target) is Some(p) {
          raise p
        }
        let (from, to) = d.ends(target)
        let action : Action = match (d.edge, self.new_edge) {
          (Some(e), _) => Reconnect(e.key, from, to)
          (None, Some(make)) => Connect(make(from, to))
          (None, None) => return
        }
        let done = (self.words.connected)(self.name(from), self.name(to))
        self.send(doc.plan(action), done)
      }
      _ => ()
    }
  } catch {
    p => self.refuse(p)
  }
}

///|
/// Whether everything the drag moves is as it was at the press.
fn Grab::holds(self : Grab, doc : Document) -> Bool {
  physical_equal(self.doc, doc) ||
  (doc.with_inside(self.keys, []) catch { _ => return false }) == self.items
}

///|
fn Frame::area(self : Frame) -> Box {
  {
    x0: self.from.0.min(self.to.0),
    y0: self.from.1.min(self.to.1),
    x1: self.from.0.max(self.to.0),
    y1: self.from.1.max(self.to.1),
  }
}

///|
/// What was selected and the nodes the frame touches; a group only when all of it is in the frame, for
/// a frame often begins in one.
fn Frame::picks(self : Frame, doc : Document) -> Selection {
  let out = self.base.nodes.copy()
  let have = Map([])
  for k in out {
    have[k] = ()
  }
  let area = self.area()
  for n in doc.nodes_at(area) {
    if !have.contains(n.key) &&
      (
        !n.group ||
        (
          n.x >= area.x0 &&
          n.y >= area.y0 &&
          n.x + n.w <= area.x1 &&
          n.y + n.h <= area.y1
        )
      ) {
      out.push(n.key)
    }
  }
  { nodes: out, edges: self.base.edges, }
}

///|
/// Takes over a new document while something is dragged. When that is no longer as it was, the drag ends.
fn Editor::renew(self : Editor, doc : Document) -> Unit {
  let gone = match self.gesture.peek() {
    Some(Moving(g)) if !physical_equal(g.doc, doc) =>
      if g.holds(doc) {
        let { dx, dy, .. } = g.shift
        let shift = { ..Shift::new(doc, g.items), dx, dy, }
        self.set(Some(Moving({ ..g, doc, shift, })))
        false
      } else {
        true
      }
    Some(Drawing(d)) => {
      let at = doc.node(d.fixed.node)
      if (d.edge is Some(e) && doc.edge(e.key) != Some(e)) ||
        !(at is Some(n) && n.port(d.fixed.port) is Some(_)) {
        true
      } else {
        let problem = d.target.map(t => self.problem(d, t)).unwrap_or(None)
        if problem != d.problem {
          self.set(Some(Drawing({ ..d, problem, })))
        }
        false
      }
    }
    _ => false
  }
  if gone {
    self.set(None)
    self.refuse(Stale(0))
  }
}
