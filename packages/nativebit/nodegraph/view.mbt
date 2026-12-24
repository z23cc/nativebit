///|
/// The words of a `node_graph`, said to assistive technology.
pub(all) struct Words {
  label : String
  inputs : String
  outputs : String
  locked : String
}

///|
pub fn Words::english() -> Words {
  {
    label: "Node graph",
    inputs: "inputs",
    outputs: "outputs",
    locked: "locked",
  }
}

///|
/// What is at a point of a graph.
#derive(Eq, Debug)
pub(all) enum Spotted {
  /// A port, and the end of a selected edge that can be taken: the one at its input when `true`. Only
  /// a `node_editor` has them.
  OnPort(End)
  OnHandle(UInt64, Bool)
  OnNode(UInt64)
  OnEdge(UInt64)
}

///|
/// What a frame shows, computed from the document, the drag, the view and the pointer as they are
/// then. All of it is drawn from one, and what the pointer does goes by the one on the screen.
priv struct Shown {
  /// The document as the drag shows it.
  doc : Document
  gesture : Gesture?
  /// The point of the document under the pointer of a drag that needs one.
  to : (Double, Double)
  /// The port the edge would end at, and why it cannot.
  target : End?
  problem : Problem?
  /// What is selected, and the edges that have handles.
  picks : Selection
  grips : Map[UInt64, Unit]
}

///|
impl Eq for Shown with fn equal(self, other) {
  physical_equal(self, other)
}

///|
fn Shown::plain(doc : Document) -> Shown {
  {
    doc,
    gesture: None,
    to: (0, 0),
    target: None,
    problem: None,
    picks: Selection::none(),
    grips: Map([]),
  }
}

///|
/// A `node_graph` that is mounted.
struct NodeGraph {
  root : @signal.NodeHandle
  content : @signal.NodeHandle
  driver : @signal.SceneDriver
  /// What is on the screen, and what will be with the first frame after the number `since`.
  mut shown : Shown
  mut staged : Shown
  mut since : Int32
  /// What moves the viewport of this graph.
  view : () -> @widgets.ZoomPan
  look : () -> Look?
  /// What is drawn next, a tracked read.
  doc : @signal.Memo[Document]
  marks : Marks?
}

///|
/// What an editor shows on a graph: tracked reads of whether a node and an edge are selected, and of
/// the node where the keyboard is, which always has its widgets. The graph tells what the nodes hold
/// in `inside`, and which of them has the focus in it.
priv struct Marks {
  node : (UInt64) -> Bool
  edge : (UInt64) -> Bool
  cursor : () -> UInt64?
  inside : Map[UInt64, @signal.NodeHandle]
  focus : @signal.Signal[UInt64?]
}

///|
/// What is on the screen.
fn NodeGraph::accepted(self : NodeGraph) -> Shown {
  if self.frames() > self.since {
    self.shown = self.staged
  }
  self.shown
}

///|
/// The frames that are on the screen, and those that had nothing new to draw.
fn NodeGraph::frames(self : NodeGraph) -> Int32 {
  self.driver.accepted_frames() + self.driver.unchanged_frames()
}

///|
pub fn NodeGraph::node(self : NodeGraph) -> @signal.NodeHandle {
  self.root
}

///|
/// The point of the document that the last accepted frame shows at a point of the window, and how many
/// points of the window one of its points is.
fn NodeGraph::point(
  self : NodeGraph,
  x : Float,
  y : Float,
) -> (Double, Double, Double)? {
  let scene = self.driver.scene()
  guard scene.accepted_node(self.root.id()) is Some(root) &&
    root.visible_rect() is Some(seen) &&
    x >= seen.x &&
    y >= seen.y &&
    x < seen.x + seen.w &&
    y < seen.y + seen.h &&
    scene.accepted_node(self.content.id()) is Some(at) else {
    return None
  }
  let k = at.map.sx
  Some(
    (
      (x - at.window_rect.x).to_double() / k,
      (y - at.window_rect.y).to_double() / k,
      k,
    ),
  )
}

///|
/// What the user sees at a point of the window, such as `window_x` and `window_y` of a `DragEvent`: a
/// node, else the nearest edge at most `reach` points of the screen away, else a group. An edge is what
/// is drawn of it, so it ends at the rim of its ports.
pub fn NodeGraph::hit_window(
  self : NodeGraph,
  x : Float,
  y : Float,
  reach~ : Double = 6,
) -> Spotted? {
  self.spot(x, y, reach, true)
}

///|
/// `grips` false leaves out ports and handles.
fn NodeGraph::spot(
  self : NodeGraph,
  x : Float,
  y : Float,
  reach : Double,
  grips : Bool,
) -> Spotted? {
  guard self.point(x, y) is Some((x, y, k)) else { return None }
  let shown = self.accepted()
  let doc = shown.doc
  let node = doc.node_at(x, y)
  if grips &&
    self.marks is Some(_) &&
    doc.grip_at(x, y, k, node, shown.grips) is Some(grip) {
    return Some(grip)
  }
  if node is Some({ group: false, key, .. }) {
    return Some(OnNode(key))
  }
  match doc.edge_at(x, y, reach / k, scale=k) {
    Some(e) => Some(OnEdge(e.key))
    None => node.map(n => OnNode(n.key))
  }
}

///|
/// How near to a port or handle a press takes it, and how far from the end of an edge its handle is, in
/// points of the screen.
const GripReach : Double = 12

///|
const HandleRoom : Double = 16

///|
/// The nearest handle, else the nearest port at a point. A port under a higher node, `top` at the point
/// or another one over its dot, is not there, and below 40 % there are none.
fn Document::grip_at(
  self : Document,
  x : Double,
  y : Double,
  k : Double,
  top : Node?,
  grips : Map[UInt64, Unit],
) -> Spotted? {
  guard k >= Detail else { return None }
  let near = around(x, y, GripReach / k)
  let mut best = GripReach / k
  let mut found = None
  let see = (p : (Double, Double), what : Spotted) => {
    let d = @math.hypot(p.0 - x, p.1 - y)
    if d <= best {
      best = d
      found = Some(what)
    }
  }
  for e in self.edges_at(near) {
    if grips.contains(e.key) {
      let route = self.run(e)
      for input in [false, true] {
        see(route.handle(input, HandleRoom / k), OnHandle(e.key, input))
      }
    }
  }
  if found is Some(_) {
    return found
  }
  for n in self.nodes_at(near) {
    let under = (top : Node?) => top is Some(t) && self.rank(t) > self.rank(n)
    if under(top) {
      continue
    }
    for p in n.ports {
      let (px, py) = n.port_point(p)
      if !under(self.node_at(px, py)) {
        see((px, py), OnPort({ node: n.key, port: p.key, }))
      }
    }
  }
  found
}

///|
/// The order of the nodes of a document, the same one as long as none comes, goes or changes places.
priv struct Order(Document)

///|
impl Eq for Order with fn equal(self, other) {
  physical_equal(self.0.order, other.0.order)
}

///|
/// Which part of the document is drawn, and how. It changes when the view has moved by a hundred points
/// or so, and not on the way: until then a frame of a pan only moves what is there.
#derive(Eq)
priv struct Look {
  area : Box
  /// Whether nodes have widgets, and edges what `Detail` says.
  cards : Bool
  detail : Bool
  /// Points of the document between two lines of the grid.
  grid : Double
}

///|
fn Look::new(
  k : Double,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  grid~ : Double = 0,
) -> Look? {
  guard k > 0 && w > 0 && h > 0 else { return None }
  // The area goes by steps of the scale, so that a slow zoom does not ask for a new one each time.
  let cell = 128.0 / @math.pow(2.0, (@math.log2(k) * 4).floor() / 4)
  let down = (v : Double) => (v / k / cell).floor() * cell
  let up = (v : Double) => (v / k / cell).ceil() * cell
  let mut grid = if grid > 0 && !grid.is_inf() { grid } else { 0 }
  while grid > 0 && grid * k < 12 {
    grid *= 2
  }
  Some({
    area: { x0: down(-x), y0: down(-y), x1: up(w - x), y1: up(h - y), },
    cards: k >= Cards,
    detail: k >= Detail,
    grid,
  })
}

///|
/// Below this scale no node has widgets: each is one line as thick as it is high.
const Cards : Double = 0.25

///|
/// The most nodes that have widgets, and the most labels, at a time. Beyond it, where many lie over
/// each other, the ones below are lines and have no labels.
const Mounts : Int32 = 1000

///|
/// Below this scale edges have no labels, arrows and dashes, and ports are not drawn.
const Detail : Double = 0.4

///|
/// The nodes in view from the bottom to the top: groups and others, each with those that are lines
/// first and then the keys of those with widgets.
#derive(Eq)
priv struct Drawn {
  flat_groups : Array[Node]
  groups : Array[UInt64]
  flat : Array[Node]
  cards : Array[UInt64]
}

///|
/// `pin` has widgets also when it is out of view or small.
fn Look::nodes(self : Look, d : Document, pin~ : UInt64? = None) -> Drawn {
  let out : Drawn = { flat_groups: [], groups: [], flat: [], cards: [], }
  let all = d.nodes_at(self.area)
  let lines = if self.cards { all.length() - Mounts } else { all.length() }
  for i, n in all {
    match (i < lines, n.group) {
      (true, true) => out.flat_groups.push(n)
      (true, false) => out.flat.push(n)
      (false, true) => out.groups.push(n.key)
      (false, false) => out.cards.push(n.key)
    }
  }
  if pin is Some(k) && d.node(k) is Some(n) {
    let (flat, live) = if n.group {
      (out.flat_groups, out.groups)
    } else {
      (out.flat, out.cards)
    }
    if !live.contains(k) {
      flat.retain(n => n.key != k)
      live.push(k)
    }
  }
  out
}

///|
/// The lines of the visible grid, at least 12 points of the screen apart.
fn Look::lines(self : Look, color : @nb.Color) -> Array[@engine.Stroke] {
  let out = []
  let step = self.grid
  guard step > 0 else { return out }
  let { x0, y0, x1, y1, } = self.area
  // Thinner than a pixel is one pixel.
  let line = (a, b, c, d) => {
    out.push(@engine.Stroke::line(a, b, c, d, width=0.01, color~))
  }
  for i = (x0 / step).ceil(); i * step <= x1; i = i + 1 {
    line(i * step, y0, i * step, y1)
  }
  for i = (y0 / step).ceil(); i * step <= y1; i = i + 1 {
    line(x0, i * step, x1, i * step)
  }
  out
}

///|
fn EdgeColor::resolve(self : EdgeColor, p : @widgets.Palette) -> @nb.Color {
  match self {
    Semantic(t) => p.tone(t)
    Custom(c) => c
  }
}

///|
fn Look::edges(
  self : Look,
  d : Document,
  p : @widgets.Palette,
  marks~ : Marks? = None,
) -> Array[@engine.Stroke] {
  let out = []
  for e in d.edges_at(self.area) {
    let color = match e.color {
      _ if marks is Some(m) && (m.edge)(e.key) => p.accent
      Some(c) => c.resolve(p)
      None => p.text_muted
    }
    out.append(d.run(e).draw(e, color, plain=!self.detail))
  }
  out
}

///|
/// A box of `w` by `h` points that takes no room beside its siblings: all begin at the same corner,
/// and `at` moves each to its place without a layout.
fn placed(
  ui : @widgets.Ui,
  node : @signal.NodeHandle,
  at : () -> (Double, Double, Double, Double),
  layout~ : () -> @engine.LayoutStyle = () => @engine.LayoutStyle::default(),
) -> Unit {
  let at = node.scope().memo(at)
  node.bind_layout(() => {
    let (_, _, w, h) = at.get()
    let h = Float::from_double(h)
    {
      ..layout().with_w(Pt(Float::from_double(w))).with_h(Pt(h)),
      flex_shrink: 0,
      margin_b: -h,
    }
  })
  ui.driver
  .surface_ext()
  .bind_transform(node, () => {
    let (x, y, _, _) = at.get()
    {
      ..@engine.TransformStyle::default(),
      translate_x_pt: Float::from_double(x),
      translate_y_pt: Float::from_double(y),
    }
  })
}

///|
/// The name of a node and of its ports, for an app that gives nothing of its own.
fn face(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  node : () -> Node,
) -> Unit {
  let one = @engine.TextFormat::new(max_lines=1, ellipsis=true)
  let title = ui.text(
    sc,
    parent,
    () => node().name,
    size=13,
    color=p => p.text_primary,
    format=one,
  )
  placed(ui, title, () => (12, 8, (node().w - 24).max(0), 18))
  let ports = sc.memo(() => node().ports)
  @signal.for_each_in(
    sc,
    parent,
    () => {
      ports
      .get()
      .iter()
      .filter(p => p.side is (Left | Right))
      .map(p => p.key)
      .to_array()
    },
    (sc, key) => {
      let port = sc.memo(() => ports.get().iter().find_first(p => p.key == key))
      let row = ui.new_box(sc, 0)
      let half = () => (node().w * 0.5 - 14).max(0)
      placed(
        ui,
        row,
        () => {
          match port.get() {
            Some(p) =>
              (
                if p.side is Right {
                  node().w * 0.5 + 2
                } else {
                  12
                },
                p.at.clamp(min=0, max=node().h) - 8,
                half(),
                16,
              )
            None => (0, 0, 0, 0)
          }
        },
        layout=() => {
          ..@engine.LayoutStyle::default(),
          direction: Row,
          justify_content: if port.get() is Some({ side: Right, .. }) {
            End
          } else {
            Start
          },
        },
      )
      ui.text(
        sc,
        row,
        () => port.get().map(p => p.name).unwrap_or(""),
        size=11,
        color=p => p.text_muted,
        format=one,
      )
      |> ignore
      row
    },
  )
}

///|
/// The dots of the ports, half outside the node.
fn Node::dots(
  self : Node,
  fill : @nb.Color,
  rim : @nb.Color,
) -> Array[@engine.Stroke] {
  let out = []
  for p in self.ports {
    let (x, y) = self.port_point(p)
    let x = x - self.x
    let y = y - self.y
    for ring in [(PortDot, rim), (7.0, fill)] {
      let (width, color) = ring
      out.push(@engine.Stroke::line(x, y, x, y, width~, color~).round_ends())
    }
  }
  out
}

///|
/// Nodes and the edges between them, to look at: a drag or the wheel pans, Ctrl or the primary
/// modifier with the wheel zooms, as in `Ui::zoom_pan`. `source` is a tracked read of the document.
///
/// `view` holds the scale and the place. Make it `loose`, so that a node at the edge can be moved to
/// the middle. `view.show(node.rect())` brings a node into view.
///
/// `build` makes what is in a node, laid out in its `w` by `h` points from its corner and cut off
/// there; without it a node shows its name and those of its ports. It gets a tracked read of the
/// node. Only the nodes in view and near it have content, so keep what must last outside of it. Below a
/// scale of 25 % all nodes are plain blocks. A press on a node does not reach what lies under it.
///
/// Lines of a grid of `grid` points lie under everything, every second or fourth of them when zoomed
/// out; 0 for none. An app that uses no graph links none of this.
pub fn node_graph(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  source : () -> Document,
  view : @widgets.ZoomPan,
  build? : (@signal.Scope, @signal.NodeHandle, () -> Node) -> Unit,
  grid~ : Double = 24,
  label? : () -> String,
  words~ : Words = Words::english(),
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> NodeGraph {
  let shown = () => Shown::plain(source())
  mount(ui, sc, parent, key, shown, view, build, grid, label, words, layout)
}

///|
fn mount(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  source : () -> Shown,
  view : @widgets.ZoomPan,
  build : ((@signal.Scope, @signal.NodeHandle, () -> Node) -> Unit)?,
  grid : Double,
  label : (() -> String)?,
  words : Words,
  layout : @engine.LayoutStyle,
  marks? : Marks,
) -> NodeGraph {
  let driver = ui.driver
  let shown = sc.memo(source)
  let doc = sc.memo(() => shown.get().doc)
  let mut content = parent
  let mut mover = () => view
  let mut inner = sc
  let root = ui.zoom_pan(
    sc,
    parent,
    key,
    label.unwrap_or(() => words.label),
    view,
    (sc, node) => {
      inner = sc
      content = node
    },
    moved_by=by => mover = by,
    size=() => (0, 0),
    extent=() => {
      match doc.get().extent {
        Some({ x0, y0, x1, y1, }) =>
          ({ x0: x0 - 40, y0: y0 - 40, x1: x1 + 40, y1: y1 + 40, } : Box).rect()
        None => @nb.Rect::zero()
      }
    },
    layout~,
  )
  let sc = inner
  driver.set_ax_role(root, Some(List)) |> ignore
  root.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: ui.palette.get().bg_surface, })
  })
  let room = driver.watch_layout(root)
  let look = sc.memo(() => {
    let r = room()
    let view = mover()
    let (x, y) = view.offset()
    Look::new(view.scale(), x, y, r.w.to_double(), r.h.to_double(), grid~)
  })
  let graph : NodeGraph = {
    view: mover,
    look: () => look.get(),
    doc,
    marks,
    root,
    content,
    driver,
    shown: shown.peek(),
    staged: shown.peek(),
    since: driver.accepted_frames() + driver.unchanged_frames(),
  }
  // A frame also for what looks the same. It draws nothing then.
  let wake = driver.timer(sc, () => ())
  sc.effect(() => {
    let next = shown.get()
    graph.accepted() |> ignore
    graph.staged = next
    graph.since = graph.frames()
    wake.start(0)
  })
  let drawn = sc.memo(() => {
    match look.get() {
      Some(look) =>
        look.nodes(doc.get(), pin=marks.map(m => (m.cursor)()).unwrap_or(None))
      None => { flat_groups: [], groups: [], flat: [], cards: [], }
    }
  })
  let lines = (strokes : (Look, @widgets.Palette) -> Array[@engine.Stroke]) => {
    ui.strokes(sc, content, () => {
      match look.get() {
        Some(look) => strokes(look, ui.palette.get())
        None => []
      }
    })
    |> ignore
  }
  let order = sc.memo(() => Order(doc.get()))
  let nodes = (keys : () -> Array[UInt64]) => {
    @signal.for_each_in(sc, content, keys, (sc, key) => {
      card(
        ui,
        sc,
        key,
        doc,
        order,
        look,
        words,
        marks,
        build.unwrap_or((sc, node, read) => face(ui, sc, node, read)),
      )
    })
  }
  let blocks = (
    of : (Drawn) -> Array[Node],
    color : (@widgets.Palette) -> @nb.Color,
  ) => {
    lines((_, p) => {
      of(drawn.get()).map(n => {
        let y = n.y + n.h * 0.5
        let color = if marks is Some(m) && (m.node)(n.key) {
          p.accent
        } else {
          color(p)
        }
        @engine.Stroke::line(n.x, y, n.x + n.w, y, width=n.h, color~)
      })
    })
  }
  if grid > 0 {
    lines((look, p) => look.lines(p.border.with_opacity(0.45)))
  }
  blocks(d => d.flat_groups, p => p.bg_hover)
  nodes(() => drawn.get().groups)
  lines((look, p) => look.edges(doc.get(), p, marks~))
  labels(ui, sc, content, doc, look)
  blocks(d => d.flat, p => p.text_disabled)
  nodes(() => drawn.get().cards)
  graph
}

///|
fn card(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  key : UInt64,
  doc : @signal.Memo[Document],
  order : @signal.Memo[Order],
  look : @signal.Memo[Look?],
  words : Words,
  marks : Marks?,
  build : (@signal.Scope, @signal.NodeHandle, () -> Node) -> Unit,
) -> @signal.NodeHandle {
  let driver = ui.driver
  let mut last = doc.peek().at(key)
  // The document may lose the node before this scope ends.
  let node = sc.memo(() => {
    if doc.get().node(key) is Some(n) {
      last = n
    }
    last
  })
  let me = ui.new_box(sc, 0)
  placed(
    ui,
    me,
    () => {
      let n = node.get()
      (n.x, n.y, n.w, n.h)
    },
    layout=() => { ..@engine.LayoutStyle::default(), border_width: 1, },
  )
  driver.scene().set_control_flags(me.id(), @engine.ctrl_pointer_barrier)
  |> ignore
  me.bind_paint(() => {
    let p = ui.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: if node.get().group {
        p.bg_hover
      } else {
        p.bg_elevated
      },
      border_color: p.border,
      radius: @nb.Corners::all(8),
    })
  })
  let mut face = me
  let mut option : () -> (Bool, Bool)? = () => None
  if marks is Some(m) {
    let chosen = sc.memo(() => (m.node)(key))
    let active = sc.memo(() => (m.cursor)() == Some(key))
    option = () => Some((chosen.get(), active.get()))
    driver.scene().set_focus_scope(me.id(), @engine.scope_apart) |> ignore
    // Under what the app draws, so that it takes no press, and with the ports on it.
    let ring = ui.surface(sc, me, paint=p => {
      ..@engine.PaintStyle::default(),
      border_color: if chosen.get() {
        p.accent
      } else {
        @nb.Color::transparent()
      },
      radius: @nb.Corners::all(8),
    })
    placed(
      ui,
      ring,
      () => {
        let n = node.get()
        (-1, -1, n.w, n.h)
      },
      layout=() => { ..@engine.LayoutStyle::default(), border_width: 2, },
    )
    face = ring
  }
  let near = sc.memo(() => look.get() is Some({ detail: true, .. }))
  let ports = sc.memo(() => node.get().ports)
  driver.bind_strokes(face, () => {
    let p = ui.palette.get()
    ports.get() |> ignore
    if near.get() {
      node.get().dots(p.text_muted, p.bg_surface)
    } else {
      []
    }
  })
  |> ignore
  driver.set_ax_role(me, Some(List)) |> ignore
  sc.effect(() => {
    let d = order.get().0
    guard d.position(key) is Some(i) &&
      @signal.AxPosition::new(i + 1, d.node_count()) is Some(at) else {
      return
    }
    let role : @signal.AxRole = match option() {
      Some((chosen, active)) => OptionItem(chosen, active, at)
      None => ListItem(at)
    }
    driver.set_ax_role(me, Some(role)) |> ignore
  })
  sc.effect(() => driver.set_ax_label(me, node.get().describe(words)) |> ignore)
  let inside = ui.new_box(sc, 0)
  me.append(inside) |> ignore
  inside.bind_layout(() => {
    let n = node.get()
    {
      ..@engine.LayoutStyle::default()
      .with_w(Pt(Float::from_double(n.w)))
      .with_h(Pt(Float::from_double(n.h))),
      direction: Column,
      align_items: Start,
      overflow: Clip,
      // Over the border, so that its corner is the node's.
      margin_l: -1,
      margin_t: -1,
    }
  })
  if marks is Some(m) {
    let focused = driver.watch_focus(inside)
    let leave = () => if m.focus.peek() == Some(key) { m.focus.set(None) }
    sc.effect(() => if focused() { m.focus.set(Some(key)) } else { leave() })
    sc.on_cleanup(leave)
    m.inside[key] = inside
    sc.on_cleanup(() => m.inside.remove(key))
  }
  build(sc, inside, () => node.get())
  me
}

///|
fn Node::describe(self : Node, words : Words) -> String {
  let mut inputs = 0
  for p in self.ports {
    if p.input {
      inputs += 1
    }
  }
  "\{self.name}, \{words.inputs} \{inputs}, \{words.outputs} \{self.ports.length() - inputs}" +
  (if self.locked { ", " + words.locked } else { "" })
}

///|
/// The labels of the edges in view, each in the middle of its edge and under the nodes.
fn labels(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  content : @signal.NodeHandle,
  doc : @signal.Memo[Document],
  look : @signal.Memo[Look?],
) -> Unit {
  let named = sc.memo(() => {
    guard look.get() is Some({ detail: true, area, .. }) else { return [] }
    let all = doc.get().edges_at(area).filter(e => e.label != "")
    all.iter().drop((all.length() - Mounts).max(0)).map(e => e.key).to_array()
  })
  @signal.for_each_in(sc, content, () => named.get(), (sc, key) => {
    let first = doc.peek()
    let mut last = (
      first.edges[key].0.label,
      first.run(first.edges[key].0).middle(),
    )
    let label = sc.memo(() => {
      let d = doc.get()
      if d.edge(key) is Some(e) {
        last = (e.label, d.run(e).middle())
      }
      last
    })
    let wide = 160.0
    let row = ui.new_box(sc, 0)
    placed(
      ui,
      row,
      () => {
        let (_, (x, y)) = label.get()
        (x - wide * 0.5, y - 9, wide, 18)
      },
      layout=() => {
        ..@engine.LayoutStyle::default(),
        direction: Row,
        justify_content: Center,
      },
    )
    let chip = ui.surface(
      sc,
      row,
      layout={
        ..@engine.LayoutStyle::default().with_max_w(
          Pt(Float::from_double(wide)),
        ),
        direction: Row,
        align_items: Center,
        pad_l: 6,
        pad_r: 6,
      },
      paint=p => {
        ..@engine.PaintStyle::default(),
        bg: p.bg_surface,
        radius: @nb.Corners::all(4),
      },
    )
    ui.text(
      sc,
      chip,
      () => label.get().0,
      size=11,
      color=p => p.text_muted,
      format=@engine.TextFormat::new(max_lines=1, ellipsis=true),
    )
    |> ignore
    row
  })
}
