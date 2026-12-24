///|
/// Eight steps that make a picture, two of them in a group.
fn picture_graph() -> @nodegraph.Document {
  let end = @nodegraph.Port::output(1UL, "Image", 48)
  @nodegraph.Document::new(
    [
      @nodegraph.Node::new(1UL, "Photo", 0, 40, 170, 96, ports=[
        end,
        @nodegraph.Port::output(2UL, "Depth", 72, kind=1),
      ]),
      @nodegraph.Node::new(2UL, "Title", 0, 290, 170, 80, ports=[end]),
      @nodegraph.Node::new(3UL, "Tone", 230, -60, 460, 200, group=true),
      @nodegraph.Node::new(4UL, "Blur", 260, -10, 180, 120, parent=3UL, ports=[
        end,
        @nodegraph.Port::input(2UL, "Image", 48),
      ]),
      @nodegraph.Node::new(5UL, "Color", 490, -10, 170, 120, parent=3UL, ports=[
        end,
        @nodegraph.Port::input(2UL, "Image", 48),
        @nodegraph.Port::input(3UL, "Amount", 72, kind=2),
      ]),
      @nodegraph.Node::new(6UL, "Fog", 250, 154, 170, 104, ports=[
        end,
        @nodegraph.Port::input(2UL, "Image", 48),
        @nodegraph.Port::input(3UL, "Depth", 72, kind=1),
      ]),
      @nodegraph.Node::new(7UL, "Blend", 750, 130, 180, 120, locked=true, ports=[
        end,
        @nodegraph.Port::input(2UL, "Top", 48),
        @nodegraph.Port::input(3UL, "Middle", 72),
        @nodegraph.Port::input(4UL, "Bottom", 96),
      ]),
      @nodegraph.Node::new(8UL, "Export", 1000, 130, 160, 96, ports=[
        @nodegraph.Port::input(2UL, "Image", 48),
      ]),
    ],
    [
      @nodegraph.Edge::new(1UL, (1UL, 1UL), (4UL, 2UL)),
      @nodegraph.Edge::new(2UL, (4UL, 1UL), (5UL, 2UL)),
      @nodegraph.Edge::new(3UL, (1UL, 1UL), (6UL, 2UL)),
      @nodegraph.Edge::new(
        4UL,
        (1UL, 2UL),
        (6UL, 3UL),
        dashed=true,
        label="depth",
      ),
      @nodegraph.Edge::new(5UL, (5UL, 1UL), (7UL, 2UL), color=Semantic(Accent)),
      @nodegraph.Edge::new(6UL, (6UL, 1UL), (7UL, 3UL), line=Step),
      @nodegraph.Edge::new(
        7UL,
        (2UL, 1UL),
        (7UL, 4UL),
        line=Step,
        label="on top",
      ),
      @nodegraph.Edge::new(8UL, (7UL, 1UL), (8UL, 2UL), color=Semantic(Success)),
    ],
  ) catch {
    _ => abort("the picture graph")
  }
}

///|
/// 5,000 nodes and 10,000 edges, 200 of them at the first node.
fn large_graph() -> @nodegraph.Document {
  let count = 5000
  let wide = 71
  let edges = []
  let add = (a : Int32, b : Int32) => {
    if a < b && b < count && edges.length() < 2 * count {
      let color : @nodegraph.EdgeColor? = if a == 0 {
        Some(Semantic(Accent))
      } else {
        None
      }
      edges.push(
        @nodegraph.Edge::new(
          edges.length().to_uint64(),
          (a.to_uint64(), 3UL),
          (b.to_uint64(), 1UL),
          color?,
        ),
      )
    }
  }
  for i in 1..<=200 {
    add(0, i * 7)
  }
  for step in [1, wide, wide + 1] {
    for i in 1..<count {
      add(i, i + step)
    }
  }
  @nodegraph.Document::new(
    Array::makei(count, i => {
      @nodegraph.Node::new(
        i.to_uint64(),
        "Node \{i + 1}",
        (i % wide * 260).to_double(),
        (i / wide * 150).to_double(),
        180,
        96,
        ports=[
          @nodegraph.Port::input(1UL, "In", 48, max=0),
          @nodegraph.Port::output(3UL, "Out", 48),
        ],
      )
    }),
    edges,
  ) catch {
    _ => abort("the large graph")
  }
}

///|
fn nodes_page(
  demo : Demo,
  sc : @signal.Scope,
  page : @signal.NodeHandle,
) -> Unit {
  let ui = demo.ui
  let doc = if demo.open == "large" { large_graph() } else { picture_graph() }
  let view = @widgets.ZoomPan::new(sc, min=0.05, loose=true)
  demo.section(
    sc,
    page,
    "Node graph",
    "Drag or scroll to move, Ctrl with the wheel to zoom. Move over a node or a connection to read its name.",
    body => {
      ui.zoom_controls(sc, body, 308002UL, view) |> ignore
      let graph = @nodegraph.node_graph(
        ui,
        sc,
        body,
        308001UL,
        () => doc,
        view,
        layout={
          ..@engine.LayoutStyle::default().with_h(Pt(460)),
          align_self: Stretch,
        },
      )
      let pointer = ui.driver.watch_pointer(graph.node())
      let rect = ui.driver.watch_window_rect(graph.node())
      // A zoom or a scroll moves other things under a pointer that rests: ask again once it shows.
      let asked = sc.signal(0)
      let again = ui.driver.timer(sc, () => asked.update(n => n + 1))
      sc.effect(() => {
        view.scale() |> ignore
        view.offset() |> ignore
        again.start(0)
      })
      demo.note(sc, body, () => {
        asked.get() |> ignore
        let r = rect()
        let hit = match pointer() {
          Some((x, y)) => graph.hit_window(r.x + x, r.y + y)
          None => None
        }
        let name = key => doc.node(key).map(n => n.name).unwrap_or("")
        match hit {
          Some(OnNode(key)) => name(key)
          Some(OnEdge(key)) =>
            match doc.edge(key) {
              Some(e) => "\{name(e.from.node)} to \{name(e.to.node)}"
              None => ""
            }
          None => "\{doc.node_count()} nodes, \{doc.edge_count()} connections"
        }
      })
    },
  )
}
