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
  OnNode(UInt64)
  OnEdge(UInt64)
}

///|
/// A `node_graph` that is mounted.
struct NodeGraph {
  root : @signal.NodeHandle
  content : @signal.NodeHandle
  driver : @signal.SceneDriver
  /// The document the last accepted frame shows, and the one the next frame will, for frames after
  /// the number `since`.
  mut shown : Document
  mut staged : Document
  mut since : Int32
}

///|
/// The document of the last accepted frame.
fn NodeGraph::accepted(self : NodeGraph) -> Document {
  if self.driver.accepted_frames() > self.since {
    self.shown = self.staged
  }
  self.shown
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
/// node, else the nearest edge at most `reach` points of the screen away, else a group.
pub fn NodeGraph::hit_window(
  self : NodeGraph,
  x : Float,
  y : Float,
  reach~ : Double = 6,
) -> Spotted? {
  guard self.point(x, y) is Some((x, y, k)) else { return None }
  let doc = self.accepted()
  let node = doc.node_at(x, y)
  if node is Some({ group: false, key, .. }) {
    return Some(OnNode(key))
  }
  match doc.edge_at(x, y, reach / k) {
    Some(e) => Some(OnEdge(e.key))
    None => node.map(n => OnNode(n.key))
  }
}

///|
/// Which part of the document is drawn, and for which scale. It changes when the view has moved by a
/// hundred points or so, and not on the way: until then a frame of a pan only moves what is there.
#derive(Eq)
priv struct Look {
  area : Box
  /// The scale, rounded down to a step of a fifth.
  k : Double
}

///|
fn Look::new(
  k : Double,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Look? {
  guard k > 0 && w > 0 && h > 0 else { return None }
  let step = @math.pow(2.0, (@math.log2(k) * 4).floor() / 4)
  let cell = 128.0 / step
  let down = (v : Double) => (v / k / cell).floor() * cell
  let up = (v : Double) => (v / k / cell).ceil() * cell
  Some({
    area: { x0: down(-x), y0: down(-y), x1: up(w - x), y1: up(h - y), },
    k: step,
  })
}

///|
/// Lower on the screen than this a node is one line as thick as it is high.
const CardHeight : Double = 24

///|
/// The most nodes that have widgets, and the most labels, at a time. Beyond it, where many lie over
/// each other, nodes are lines and labels are left out.
const Mounts : Int32 = 1000

///|
/// Below this scale edges have no labels, arrows and dashes, and ports are not drawn.
const Detail : Double = 0.4

///|
/// The nodes of `d` in view: the keys of those with widgets, groups and others, and the rest.
fn Look::nodes(
  self : Look,
  d : Document,
) -> (Array[UInt64], Array[UInt64], Array[Node]) {
  let groups = []
  let cards = []
  let rest = []
  for n in d.nodes_at(self.area) {
    if n.h * self.k < CardHeight || groups.length() + cards.length() >= Mounts {
      rest.push(n)
    } else if n.group {
      groups.push(n)
    } else {
      cards.push(n.key)
    }
  }
  // The outer group first, so that the inner one lies on it.
  groups.sort_by((a, b) => {
    let by = d.depth(a).compare(d.depth(b))
    if by == 0 {
      a.key.compare(b.key)
    } else {
      by
    }
  })
  (groups.map(n => n.key), cards, rest)
}

///|
/// The lines of the visible grid, at least 12 points of the screen apart.
fn Look::grid(
  self : Look,
  step : Double,
  color : @nb.Color,
) -> Array[@engine.Stroke] {
  let out = []
  let mut step = step
  guard step > 0 && !step.is_inf() else { return out }
  while step * self.k < 12 {
    step *= 2
  }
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
) -> Array[@engine.Stroke] {
  let out = []
  for e in d.edges_at(self.area) {
    let color = match e.color {
      Some(c) => c.resolve(p)
      None => p.text_muted
    }
    out.append(d.run(e).draw(e, color, plain=self.k < Detail))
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
    () => ports.get().filter(p => p.side is (Left | Right)).map(p => p.key),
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
                p.at - 8,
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
/// node. Only the nodes in view and near it have content, so keep what must last outside of it. On a
/// screen where a node is less than 24 points high it is a plain bar.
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
  let driver = ui.driver
  let doc = sc.memo(source)
  let mut content = parent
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
  let graph : NodeGraph = {
    root,
    content,
    driver,
    shown: doc.peek(),
    staged: doc.peek(),
    since: driver.accepted_frames(),
  }
  sc.effect(() => {
    let next = doc.get()
    graph.accepted() |> ignore
    graph.staged = next
    graph.since = driver.accepted_frames()
  })
  let room = driver.watch_layout(root)
  let look = sc.memo(() => {
    let r = room()
    let (x, y) = view.offset()
    Look::new(view.scale(), x, y, r.w.to_double(), r.h.to_double())
  })
  let drawn = sc.memo(() => {
    match look.get() {
      Some(look) => look.nodes(doc.get())
      None => ([], [], [])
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
  let nodes = (keys : () -> Array[UInt64]) => {
    @signal.for_each_in(sc, content, keys, (sc, key) => {
      card(
        ui,
        sc,
        key,
        doc,
        look,
        words,
        build.unwrap_or((sc, node, read) => face(ui, sc, node, read)),
      )
    })
  }
  if grid > 0 {
    lines((look, p) => look.grid(grid, p.border.with_opacity(0.45)))
  }
  nodes(() => drawn.get().0)
  lines((look, p) => look.edges(doc.get(), p))
  lines((_, p) => {
    drawn.get().2.map(n => {
      let y = n.y + n.h * 0.5
      let color = if n.group { p.bg_hover } else { p.text_disabled }
      @engine.Stroke::line(n.x, y, n.x + n.w, y, width=n.h, color~)
    })
  })
  nodes(() => drawn.get().1)
  labels(ui, sc, content, doc, look)
  graph
}

///|
fn card(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  key : UInt64,
  doc : @signal.Memo[Document],
  look : @signal.Memo[Look?],
  words : Words,
  build : (@signal.Scope, @signal.NodeHandle, () -> Node) -> Unit,
) -> @signal.NodeHandle {
  let driver = ui.driver
  let mut last = doc.peek().nodes[key]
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
  let near = sc.memo(() => look.get() is Some(l) && l.k >= Detail)
  let ports = sc.memo(() => node.get().ports)
  driver.bind_strokes(me, () => {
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
    let d = doc.get()
    guard d.position(key) is Some(i) &&
      @signal.AxPosition::new(i + 1, d.node_count()) is Some(at) else {
      return
    }
    driver.set_ax_role(me, Some(ListItem(at))) |> ignore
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
/// The labels of the edges in view, each in the middle of its edge.
fn labels(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  content : @signal.NodeHandle,
  doc : @signal.Memo[Document],
  look : @signal.Memo[Look?],
) -> Unit {
  let named = sc.memo(() => {
    match look.get() {
      Some(look) if look.k >= Detail =>
        doc
        .get()
        .edges_at(look.area)
        .iter()
        .filter(e => e.label != "")
        .take(Mounts)
        .map(e => e.key)
        .to_array()
      _ => []
    }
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
