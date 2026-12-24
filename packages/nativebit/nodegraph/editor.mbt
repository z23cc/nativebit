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
/// Where the pointer is, in points of the viewport.
#derive(Eq)
priv struct Pointer {
  x : Double
  y : Double
  /// Whether Alt is held, and whether the graph is seen there.
  free : Bool
  over : Bool
  /// Whether a button is held.
  down : Bool
}

///|
/// What a press took, until it is released: what the screen showed there, and of which document.
priv struct Press {
  hit : Spotted?
  doc : Document
  x : Double
  y : Double
  from : (Double, Double)
  adds : Bool
  on_control : Bool
  mut moved : Bool
}

///|
/// What a drag has grabbed. It never changes: where the drag is comes from the view and the pointer.
priv enum Gesture {
  Moving(Grab)
  Boxing(Selection, (Double, Double))
  Drawing(Draft)
  Panning
  /// A drag that is not possible. The reason has been said.
  Held
}

///|
priv struct Grab {
  keys : Array[UInt64]
  /// The nodes with what is in them, as they were.
  items : Array[Node]
  lead : Box
  from : (Double, Double)
}

///|
priv struct Draft {
  /// The document it began on.
  doc : Document
  /// The edge that gets another end, `None` for a new one.
  edge : Edge?
  fixed : End
  /// Whether the loose end is the one at an input.
  input : Bool
}

///|
/// A gesture on the document as it is now, which is `shifted` for it. When what it holds is not the
/// same any more, there is none, and `ended` says why.
priv struct Hold {
  gesture : Gesture?
  doc : Document
  ended : Problem?
}

///|
impl Eq for Hold with fn equal(self, other) {
  physical_equal(self, other)
}

///|
fn Hold::new(gesture : Gesture?, doc : Document) -> Hold {
  let gone = match gesture {
    Some(Moving(g)) => !g.holds(doc)
    Some(Drawing(d)) => !d.holds(doc)
    _ => false
  }
  if gone {
    return { gesture: None, doc, ended: Some(Stale(0)), }
  }
  let doc = match gesture {
    Some(Moving(g)) => doc.shifted(g.items)
    Some(Drawing({ edge: Some(e), .. })) => doc.shifted([], hides=e.key)
    _ => doc
  }
  { gesture, doc, ended: None, }
}

///|
/// Whether everything the drag moves is as it was at the press.
fn Grab::holds(self : Grab, doc : Document) -> Bool {
  (doc.with_inside(self.keys, []) catch { _ => return false }) == self.items
}

///|
/// Whether the port and the name of its node are the same in both. The node may have moved.
fn Document::same(self : Document, was : Document, end : End) -> Bool {
  match (self.node(end.node), was.node(end.node)) {
    (Some(a), Some(b)) =>
      a.name == b.name &&
      a.port(end.port) is Some(p) &&
      b.port(end.port) == Some(p)
    _ => false
  }
}

///|
/// Whether the port that stays, and the edge with both its ends, are as they were.
fn Draft::holds(self : Draft, doc : Document) -> Bool {
  doc.same(self.doc, self.fixed) &&
  (match self.edge {
    Some(e) =>
      doc.edge(e.key) is Some(now) &&
      now.joins(e) &&
      doc.same(self.doc, e.from) &&
      doc.same(self.doc, e.to)
    None => true
  })
}

///|
#derive(Eq)
priv struct Note {
  text : String
  bad : Bool
  /// Differs from that of the note before, which may have the same text.
  turn : Int32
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
  pointer : @signal.Signal[Pointer]
  /// These two follow from the ones above, the document and the view.
  hold : @signal.Memo[Hold]
  shown : @signal.Memo[Shown]
  note : @signal.Signal[Note]
  mut press : Press?
  /// Where the keyboard was put last: at a node, or one of its edges.
  cursor : @signal.Signal[Cursor?]
  /// Where it is: in the node with the focus in it, else there, if that is in the document. And where
  /// its node was last.
  here : @signal.Memo[Cursor?]
  mut place : (Double, Double)?
  /// The last press was one of the pointer. The cursor is not drawn then.
  pointed : @signal.Signal[Bool]
  /// Whether the key that runs next repeats.
  mut again : Bool
  /// The key that moved nodes last, and its edit, until something else is done.
  mut run : (UInt32, Edit)?
  inside : Map[UInt64, @signal.NodeHandle]
  ports : @signal.Signal[Ports]
  list : @signal.Signal[@widgets.CommandPaletteModel]
}

///|
/// So many times the same may be said between two looks of a screen reader.
const Turns : Int32 = 8

///|
fn Editor::say(self : Editor, text : String, bad~ : Bool = false) -> Unit {
  let { turn, .. } = self.note.peek()
  let turn = if text == "" { turn } else { (turn + 1) % Turns }
  self.note.set({ text, bad, turn, })
}

///|
fn Editor::because(self : Editor, p : Problem) -> String {
  if p is Refused(reason) {
    reason
  } else {
    (self.words.problem)(p)
  }
}

///|
fn Editor::refuse(self : Editor, p : Problem) -> Unit {
  self.say(self.because(p), bad=true)
}

///|
/// What the line says: where the edge would go, or what was done last. The number of no-break spaces
/// after it makes the same words a new announcement.
fn Editor::line(self : Editor) -> Note {
  match self.shown.get() {
    { target: Some(_), problem: Some(p), .. } =>
      { text: self.because(p), bad: true, turn: Turns, }
    { target: Some(end), .. } =>
      { text: self.name(end), bad: false, turn: Turns, }
    _ => self.note.get()
  }
}

///|
/// Gives an edit to the app, and whether it took it. `done` is said then.
fn Editor::send(
  self : Editor,
  edit : Edit,
  done : String,
  repeats~ : Bool = false,
) -> Bool {
  if edit.is_empty() {
    return false
  }
  match (self.submit)(edit, repeats) {
    None => {
      self.say(done)
      true
    }
    Some(reason) => {
      self.refuse(Refused(reason))
      false
    }
  }
}

///|
/// The point of the document at one of the viewport, as the view is now.
fn at_view(view : @widgets.ZoomPan, x : Double, y : Double) -> (Double, Double) {
  let k = view.scale()
  let (dx, dy) = view.offset()
  ((x - dx) / k, (y - dy) / k)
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
  self.run = None
  if self.gesture.peek() is Some(Drawing(_)) {
    // The press that ends an edge begun by a click.
    return
  }
  self.say("")
  let { x, y, .. } = self.pointer.peek()
  let add = @engine.mod_shift | self.ui.driver.primary_mod()
  // A widget beside a port keeps its press.
  let on_control = e.press.on_control
  let hit = self.hit(x, y, grips=!on_control)
  let doc = self.graph.accepted().doc
  self.pointed.set(true)
  match hit {
    Some(OnNode(node)) | Some(OnPort({ node, .. })) =>
      self.put({ node, edge: None, })
    Some(OnEdge(k)) if doc.edge(k) is Some(e) =>
      self.put({ node: e.from.node, edge: Some(k), })
    _ => ()
  }
  self.press = Some({
    hit,
    doc,
    x,
    y,
    from: at_view((self.graph.view)(), x, y),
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
  self.pointer.set_if_changed({
    x: (e.x - e.rect.x).to_double(),
    y: (e.y - e.rect.y).to_double(),
    free: (e.mods & @engine.mod_alt) != 0U,
    over: self.graph.point(e.window_x, e.window_y) is Some(_),
    down: e.phase is (Down | Move),
  })
  |> ignore
}

///|
/// Whether the press has become a drag. It does not turn back.
fn Editor::drags(self : Editor, p : Press) -> Bool {
  let { x, y, .. } = self.pointer.peek()
  if !p.moved && ((x - p.x).abs() > 4 || (y - p.y).abs() > 4) {
    p.moved = true
    self.ui.driver.claim_drag() |> ignore
    return true
  }
  false
}

///|
fn Editor::drag(self : Editor, e : @signal.DragEvent) -> Unit {
  let mut from = self.pointer.peek()
  self.follow(e)
  if self.press is Some(p) && self.drags(p) {
    from = { ..from, x: p.x, y: p.y, }
    self.begin(p)
  }
  if self.gesture.peek() is Some(Panning) {
    let { x, y, .. } = self.pointer.peek()
    (self.graph.view)().pan_by(x - from.x, y - from.y) |> ignore
  }
}

///|
fn Editor::up(self : Editor, e : @signal.DragEvent) -> Unit {
  self.follow(e)
  let press = self.press
  self.press = None
  match press {
    Some(p) if !(self.drags(p) || p.moved) => if !p.on_control { self.click(p) }
    _ => self.finish()
  }
}

///|
fn Editor::click(self : Editor, p : Press) -> Unit {
  if p.hit is Some(OnPort(end)) {
    self.gesture.set(self.draft(p.doc, end).map(d => Drawing(d)))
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
/// Starts the drag of a press, with what the screen showed there.
fn Editor::begin(self : Editor, p : Press) -> Unit {
  let doc = p.doc
  self.gesture.set(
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
          guard doc.nodes.get(key) is Some(n) else { raise Missing(key) }
          Some(Moving({ keys, items, lead: n.spot().at, from: p.from, }))
        } catch {
          e => {
            self.refuse(e)
            Some(Held)
          }
        }
      }
      Some(OnPort(end)) => self.draft(doc, end).map(d => Drawing(d))
      Some(OnHandle(key, input)) =>
        doc.edge(key).map(e => Drawing(Draft::of(doc, e, input)))
      Some(OnEdge(_)) => None
      None =>
        if (self.hand)() {
          Some(Panning)
        } else {
          let base = if p.adds {
            self.chosen.peek().all
          } else {
            Selection::none()
          }
          Some(Boxing(base, p.from))
        }
    },
  )
}

///|
/// The edge `e` with one end loose.
fn Draft::of(doc : Document, e : Edge, input : Bool) -> Draft {
  let fixed = if input { e.from } else { e.to }
  { doc, edge: Some(e), fixed, input, }
}

///|
/// An edge that starts at a port. An input that is full with one edge gives that one away.
fn Editor::draft(self : Editor, doc : Document, end : End) -> Draft? {
  guard doc.node(end.node) is Some(n) && n.port(end.port) is Some(p) else {
    return None
  }
  if p.input &&
    p.max == 1 &&
    doc.edges_of(end.node).iter().find_first(e => e.to == end) is Some(e) {
    return Some(Draft::of(doc, e, true))
  }
  guard self.new_edge is Some(_) else { return None }
  Some({ doc, edge: None, fixed: end, input: !p.input, })
}

///|
/// The distance to move by to `(x, y)`, so that an edge of the grabbed node, or of all that moves,
/// lies on a line of the grid, when one is at most `near`.
fn Grab::snapped(
  self : Grab,
  x : Double,
  y : Double,
  all : Box,
  step : Double,
  near : Double,
) -> (Double, Double) {
  let { lead, from, .. } = self
  let one = (by : Double, edges : Array[Double]) => {
    // Straight along one side it stays on its line, wherever that is.
    if by == 0 {
      return by
    }
    let mut best = near.min(step * 0.5)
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
  (
    one(x - from.0, [lead.x0, lead.x1, all.x0, all.x1]),
    one(y - from.1, [lead.y0, lead.y1, all.y0, all.y1]),
  )
}

///|
/// The document with what is held at the pointer, which is at the point `to` of it.
fn Hold::moved(
  self : Hold,
  to : (Double, Double),
  grid : Double,
  near : Double,
) -> Document {
  guard self.gesture is Some(Moving(g)) &&
    self.doc.shift is Some({ bounds: Some(all), .. }) else {
    return self.doc
  }
  let (dx, dy) = if near > 0 && grid > 0 && !grid.is_inf() {
    g.snapped(to.0, to.1, all, grid, near)
  } else {
    (to.0 - g.from.0, to.1 - g.from.1)
  }
  self.doc.by(dx, dy)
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
/// The edge with its loose end at `target`. A new one has a key that is not in use: only the app has
/// keys, and it gives one when the edge is made.
fn Draft::to(self : Draft, doc : Document, target : End) -> Edge {
  let (from, to) = self.ends(target)
  let e = self.edge.unwrap_or_else(() => {
    Edge::new(unused(k => doc.edges.contains(k)), (0, 0), (0, 0))
  })
  { ..e, from, to, }
}

///|
fn unused(is_used : (UInt64) -> Bool) -> UInt64 {
  let mut key = 0xFFFFFFFFFFFFFFFFUL
  while is_used(key) {
    key -= 1
  }
  key
}

///|
/// Why the edge cannot end at `target`.
fn Draft::problem(self : Draft, doc : Document, target : End) -> Problem? {
  let e = self.to(doc, target)
  try {
    doc.plan(
      if self.edge is Some(_) {
        Reconnect(e.key, e.from, e.to)
      } else {
        Connect(e)
      },
    )
    |> ignore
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
/// Ends the gesture with what the screen shows of it, if that is still possible.
fn Editor::finish(self : Editor) -> Unit {
  let shown = self.graph.accepted()
  let hold = self.hold.peek()
  // First, for the app changes the document in `on_edit`.
  self.gesture.set(None)
  if hold.ended is Some(p) {
    self.refuse(p)
    return
  }
  guard hold.gesture is Some(g) &&
    shown.gesture is Some(seen) &&
    physical_equal(g, seen) else {
    return
  }
  try {
    match g {
      Moving(g) => {
        guard shown.doc.shift is Some({ dx, dy, .. }) else { return }
        let said = (self.words.moved)(g.items.length())
        self.send((self.doc)().plan(Move(g.keys, dx, dy)), said) |> ignore
      }
      Boxing(_) => {
        let doc = (self.doc)()
        let { nodes, edges, } = shown.picks
        (self.select)({
          nodes: nodes.filter(k => doc.nodes.contains(k)),
          edges: edges.filter(k => doc.edges.contains(k)),
        })
      }
      Drawing(d) => {
        guard shown.target is Some(end) else { return }
        if shown.problem is Some(p) {
          raise p
        }
        self.join(d, end, shown.doc)
      }
      Panning | Held => ()
    }
  } catch {
    p => self.refuse(p)
  }
}

///|
/// Ends the edge at `target`, a port the user has seen in the document `seen`.
fn Editor::join(
  self : Editor,
  d : Draft,
  target : End,
  seen : Document,
) -> Unit raise Problem {
  let doc = (self.doc)()
  guard d.holds(doc) && doc.same(seen, target) else { raise Stale(target.node) }
  if d.problem(doc, target) is Some(p) {
    raise p
  }
  let (from, to) = d.ends(target)
  let action : Action = match (d.edge, self.new_edge) {
    (Some(e), _) => Reconnect(e.key, from, to)
    (None, Some(make)) => Connect(make(from, to))
    (None, None) => return
  }
  let done = (self.words.connected)(self.name(from), self.name(to))
  self.send(doc.plan(action), done) |> ignore
}

///|
fn frame_area(a : (Double, Double), b : (Double, Double)) -> Box {
  { x0: a.0.min(b.0), y0: a.1.min(b.1), x1: a.0.max(b.0), y1: a.1.max(b.1), }
}

///|
/// The selection `base` and the nodes the frame touches; a group only when all of it is in the frame,
/// for a frame often begins in one.
fn Document::framed(self : Document, base : Selection, area : Box) -> Selection {
  let out = base.nodes.copy()
  let have = Map([])
  for k in out {
    have[k] = ()
  }
  for n in self.nodes_at(area) {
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
  { nodes: out, edges: base.edges, }
}
