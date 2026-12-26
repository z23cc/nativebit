///|
priv struct Rig {
  driver : @signal.SceneDriver
  root_nodes : Int32
  doc : @signal.Signal[Document]
  view : @widgets.ZoomPan
  graph : NodeGraph
  /// The content of the nodes that have it now.
  live : Map[UInt64, @signal.NodeHandle]
  /// The nodes whose button was pressed.
  pressed : Array[UInt64]
}

///|
/// A graph in a window of 1440 by 900 points, with a button in each node's corner, or with what nodes
/// show of themselves.
fn rig(doc : Document, fitted~ : Bool = false, own~ : Bool = true) -> Rig raise {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(
        @engine.MockPixelPort::new(),
        images=@engine.MockImagePort::new(),
        caps=@engine.host_cap_all | @engine.host_cap_turn,
      ),
    ),
  )
  let root = driver
    .mount_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(1440)).with_h(Pt(900)),
    )
    .unwrap()
  let root_nodes = driver.scene().live_node_count()
  let sc = root.scope()
  let ui = @widgets.Ui::new(driver, sc)
  let doc = sc.signal(doc)
  let view = @widgets.ZoomPan::new(sc, min=0.02, loose=true, fitted~)
  let live = Map([])
  let pressed = []
  let graph = node_graph(
    ui,
    sc,
    root,
    2UL,
    () => doc.get(),
    view,
    build=(sc, parent, node) => {
      let key = node().key
      live[key] = parent
      sc.on_cleanup(() => live.remove(key))
      if !own {
        face(ui, sc, parent, node)
        return
      }
      let button = ui.surface(
        sc,
        parent,
        layout=@engine.LayoutStyle::default().with_w(Pt(40)).with_h(Pt(20)),
      )
      driver.on_action(button, () => pressed.push(key)) |> ignore
    },
    layout=@engine.LayoutStyle::default().with_w(Pt(1440)).with_h(Pt(900)),
  )
  let r : Rig = { driver, root_nodes, doc, view, graph, live, pressed, }
  r.go()
  r
}

///|
fn Rig::go(self : Rig) -> Unit raise {
  let shaper = @engine.DeterministicMetricsShaper::new()
  for _ in 0..<4 {
    assert_true(
      self.driver.frame_ext(shaper, viewport_w=1440, viewport_h=900)
      is (Staged(Accepted) | Unchanged),
    )
  }
  assert_false(self.driver.ext_needs_frame())
}

///|
/// Where a point of the document is in the window.
fn Rig::window(self : Rig, x : Double, y : Double) -> (Float, Float) {
  let k = self.view.scale()
  let (dx, dy) = self.view.offset()
  (Float::from_double(x * k + dx), Float::from_double(y * k + dy))
}

///|
fn Rig::hit(self : Rig, x : Double, y : Double) -> Spotted? {
  let (x, y) = self.window(x, y)
  self.graph.hit_window(x, y)
}

///|
/// Brings a point of the document to the middle of the window at `scale`.
fn Rig::center(
  self : Rig,
  x : Double,
  y : Double,
  scale : Double,
) -> Unit raise {
  self.view.zoom_to(scale)
  let (at_x, at_y) = self.window(x, y)
  self.view.pan_by(720.0 - at_x.to_double(), 450.0 - at_y.to_double()) |> ignore
  self.go()
}

///|
fn small() -> Document raise Problem {
  Document::new(
    [
      box(1, -300, -200),
      box(2, 100, -160),
      group(3, -400, 100),
      box(4, -380, 140, parent=3),
    ],
    [
      Edge::new(10, (1, 3), (2, 1), label="data"),
      Edge::new(11, (1, 3), (4, 1), line=Step, dashed=true, arrows=AtBoth),
    ],
  )
}

///|
test "what is drawn, what is hit and where the label is agree at every scale" {
  let r = rig(small())
  for scale in [0.1, 0.25, 0.5, 1.0, 3.0] {
    for n in r.doc.peek().nodes() {
      r.center(n.x + n.w * 0.5, n.y + n.h * 0.9, scale)
      assert_eq(r.hit(n.x + n.w * 0.5, n.y + n.h * 0.9), Some(OnNode(n.key)))
      if scale >= 0.25 {
        // Its content lies where the document says, below zero too.
        let at = r.driver
          .scene()
          .accepted_node(r.live[n.key].id())
          .unwrap()
          .window_rect()
        let (x, y) = r.window(n.x, n.y)
        assert_true((at.x - x).abs() < 0.01 && (at.y - y).abs() < 0.01)
        assert_true((at.w.to_double() - n.w * scale).abs() < 0.01)
      }
    }
    for e in r.doc.peek().edges() {
      let (x, y) = r.doc.peek().route(e.key).unwrap().middle()
      r.center(x, y, scale)
      assert_eq(r.hit(x, y), Some(OnEdge(e.key)))
    }
  }
  assert_eq(r.graph.hit_window(-5, 10), None)
}

///|
test "a pointer finds the nodes of a turned graph, and nothing beside it" {
  let r = rig(small())
  r.driver
  .surface_ext()
  .bind_transform(r.graph.root, () => {
    ..@engine.TransformStyle::default(),
    rotate: 35.0,
    skew: 10.0,
  })
  for scale in [0.5, 2.0] {
    for n in r.doc.peek().nodes() {
      let (x, y) = (n.x + n.w * 0.3, n.y + n.h * 0.9)
      r.center(x, y, scale)
      let root = r.driver.scene().accepted_node(r.graph.root.id()).unwrap()
      let (wx, wy) = r.window(x, y)
      let (wx, wy) = root.window_point(wx, wy)
      assert_eq(r.graph.hit_window(wx, wy), Some(OnNode(n.key)))
    }
  }
  let root = r.driver.scene().accepted_node(r.graph.root.id()).unwrap()
  assert_true(r.graph.point(720.0, 450.0) is Some(_))
  // In the upright box around the graph, but not on it.
  let box = root.window_rect()
  let (x, y) = root.window_point(1450.0, 450.0)
  assert_true(x < box.x + box.w && y < box.y + box.h)
  assert_true(r.graph.point(x, y) is None)
}

///|
test "a press reaches the widget in a node, below zero and at any scale" {
  let r = rig(small())
  for scale in [0.5, 1.0, 2.0] {
    for key in [1UL, 2, 4] {
      let n = r.doc.peek().node(key).unwrap()
      r.center(n.x, n.y, scale)
      let (x, y) = r.window(n.x + 10, n.y + 10)
      r.driver.push_pointer(x, y, Down)
      r.driver.push_pointer(x, y, Up)
      r.go()
      assert_eq(r.pressed.pop(), Some(key))
    }
  }
}

///|
test "hits answer for the frame that is shown, not for what comes next" {
  let r = rig(small())
  r.center(-250, -160, 1)
  let d = r.doc.peek()
  let (x, y) = r.window(-250, -160)
  r.doc.set(d.apply(d.plan(Move([1], 600, 0))))
  assert_eq(r.graph.hit_window(x, y), Some(OnNode(1)))
  r.go()
  assert_eq(r.graph.hit_window(x, y), None)
}

///|
test "a changed document moves, adds and removes only the nodes it changed" {
  let r = rig(small())
  r.center(-100, 0, 1)
  let mounted = r.live.keys().to_array()
  assert_eq(mounted.length(), 4)
  let first = r.live[1]
  let d = r.doc.peek()
  r.doc.set(d.apply(d.plan(Move([1], 30, 0))))
  r.go()
  assert_true(r.live[1].id() == first.id())
  let at = r.driver.scene().accepted_node(first.id()).unwrap().window_rect()
  assert_eq((at.x, at.y), r.window(-270, -200))
  let d = r.doc.peek()
  r.doc.set(d.apply(d.plan(Remove([1], []))))
  r.go()
  assert_false(r.live.contains(1))
  assert_eq(r.live.length(), 3)
  r.doc.set(Document::new([], []))
  r.go()
  assert_true(r.live.is_empty())
}

///|
test "a pan of a point only moves what is there" {
  let d = large()
  let mut routes = 0
  let r = rig(
    Document::new(d.nodes(), d.edges(), route=(e, a, b) => {
      routes += 1
      run_edge(e, a, b)
    }),
  )
  r.center(9000, 5000, 1)
  let mounted = r.live.keys().to_array()
  let nodes = r.driver.scene().live_node_count()
  let mut still = 0
  for _ in 0..<20 {
    routes = 0
    r.view.pan_by(1, 0) |> ignore
    r.go()
    if routes == 0 {
      still += 1
      assert_eq(r.live.keys().to_array(), mounted)
      assert_eq(r.driver.scene().live_node_count(), nodes)
    }
  }
  // At most one of the twenty has come to the next hundred points.
  assert_true(still >= 19)
}

///|
test "5,000 nodes: few have widgets, whatever the scale" {
  let r = rig(large(), fitted=true)
  let out = []
  for scale in [0.05, 0.1, 0.26, 0.4, 1.0, 4.0] {
    r.center(9000, 5000, scale)
    out.push((r.live.length(), r.driver.scene().live_node_count()))
    assert_true(r.live.length() <= Mounts)
    assert_true(r.driver.scene().live_node_count() - r.root_nodes < 7999)
  }
  assert_eq(out[0].0, 0)
  assert_eq(out[1].0, 0)
  // All of them in one place.
  let r = rig(
    Document::new(Array::makei(5000, i => box(i.to_uint64(), 0, 0)), []),
  )
  r.center(0, 0, 1)
  assert_eq(r.live.length(), Mounts)
}

///|
test "how long a frame of a large graph takes" {
  let r = rig(large(), own=false)
  let frame = @engine.DeterministicMetricsShaper::new()
  let go = () => {
    r.driver.frame_ext(frame, viewport_w=1440, viewport_h=900) |> ignore
  }
  for scale in [1.0, 0.3, 0.1] {
    r.center(9000, 5000, scale)
    println(
      "GRAPH at \{scale}: \{r.live.length()} nodes with widgets, \{r.driver.scene().live_node_count()} scene nodes",
    )
    time("  pan by 1 pt", 60, () => {
      r.view.pan_by(1, 0) |> ignore
      go()
    })
    let mut dx = 0.0
    time("  pan by 200 pt, new nodes come in", 30, () => {
      dx = if dx > 0 { -200.0 } else { 200.0 }
      r.view.pan_by(dx, 0) |> ignore
      go()
    })
    let d = r.doc.peek()
    let next = d.apply(d.plan(Move([2500], 5, 5)))
    let mut one = false
    time("  one node moves", 30, () => {
      one = !one
      r.doc.set(if one { next } else { d })
      go()
    })
  }
  let all = r.doc.peek()
  let next = all.apply(all.plan(Move(all.nodes().map(n => n.key), 1, 0)))
  r.center(9000, 5000, 0.3)
  time("all 5,000 nodes move, first frame", 1, () => {
    r.doc.set(next)
    go()
  })
}

///|
test "far out, edges are plain lines without labels, and small nodes are bars" {
  let d = small()
  let palette = @widgets.Palette::light()
  let look = (k : Double) => Look::new(k, 720, 450, 1440, 900).unwrap()
  // A curve and its head; three lines, two corners and two heads, in dashes.
  let near = look(1).edges(d, palette)
  assert_eq(near.filter(s => s.end_width == 0).length(), 3)
  assert_true(near.any(s => s.dash > 0))
  let far = look(0.2).edges(d, palette)
  assert_false(far.any(s => s.dash > 0 || s.end_width == 0))
  let { flat_groups, groups, flat, cards, } = look(0.2).nodes(d)
  assert_eq((groups, cards), ([], []))
  assert_eq(flat_groups.map(n => n.key), [3])
  assert_eq(flat.map(n => n.key), [1, 2, 4])
  // The grid has as few lines as keep them apart.
  for k in [0.05, 0.3, 1.0, 8.0] {
    let look = Look::new(k, 720, 450, 1440, 900, grid=24).unwrap()
    let lines = look.lines(palette.border).length()
    assert_true(lines > 10 && lines < 260)
  }
  let r = rig(d)
  r.center(0, 0, 1)
  let labelled = r.driver.scene().live_node_count()
  let e = d.edge(10).unwrap()
  r.doc.set(
    d.apply(
      Edit::new(edges=[{ before: Some(e), after: Some({ ..e, label: "", }), }]),
    ),
  )
  r.go()
  // The label was a row, a chip and its text.
  assert_eq(labelled - r.driver.scene().live_node_count(), 3)
}

///|
test "a screen reader gets a list of nodes, each with its place among all" {
  let r = rig(small())
  r.center(-100, 0, 1)
  assert_eq(r.spoken(), [
    ("Group 3, inputs 0, outputs 0", 1, 4),
    ("Node 1, inputs 2, outputs 1", 2, 4),
    ("Node 2, inputs 2, outputs 1", 3, 4),
    ("Node 4, inputs 2, outputs 1", 4, 4),
  ])
  let d = r.doc.peek()
  r.doc.set(d.apply(d.plan(Remove([2], []))))
  r.go()
  assert_eq(r.spoken().map(s => (s.1, s.2)), [(1, 3), (2, 3), (3, 3)])
}

///|
/// The nodes as a screen reader goes through them, each with its place and how many there are.
fn Rig::spoken(self : Rig) -> Array[(String, Int32, Int32)] {
  let packet = self.driver.encode_ax_packet_v7(1).unwrap()
  let text = (at : Int32, long : Int32) => {
    let out = StringBuilder()
    for i in 0..<long {
      out.write_char(
        (packet[at + 2 * i].to_int() | (packet[at + 2 * i + 1].to_int() << 8)).unsafe_to_char(),
      )
    }
    out.to_string()
  }
  let int = (at : Int32) => {
    packet[at].to_int() |
    (packet[at + 1].to_int() << 8) |
    (packet[at + 2].to_int() << 16) |
    (packet[at + 3].to_int() << 24)
  }
  let names = []
  for i in 0..<int(16) {
    let at = 32 + i * 72
    let name = text(int(20) + int(at + 32), int(at + 36))
    if name.contains(", inputs ") {
      names.push((name, int(at + 60), int(at + 64)))
    }
  }
  names
}
