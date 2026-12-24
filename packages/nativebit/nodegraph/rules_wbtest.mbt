///|
let ink : @nb.Color = @nb.Color::rgb(0, 0, 0)

///|
/// Two nodes with an edge along `y` = 30, from x = 100 to x = 400.
fn pair(arrows~ : Arrows = AtEnd) -> Document raise Problem {
  Document::new([box(1, 0, 0), box(2, 400, 0)], [
    Edge::new(10, (1, 3), (2, 1), line=Straight, arrows~),
  ])
}

///|
test "nothing outside of a document can write in it" {
  let ports = ports()
  let changes = [
    { before: None, after: Some(Node::new(1, "A", 0, 0, 100, 80, ports~)), },
  ]
  let edit = Edit::new(nodes=changes)
  let way = []
  let d = Document::new([box(2, 400, 0)], [], route=(_, a, b) => {
    way.clear()
    way.push(segment((a.x, a.y), (b.x, b.y)))
    way
  }).apply(edit)
  let d = d.apply(d.plan(Connect(Edge::new(10, (1, 3), (2, 1)))))
  let route = d.route(10).unwrap()
  ports.clear()
  changes.clear()
  way.clear()
  assert_eq(d.node(1).unwrap().ports.length(), 3)
  assert_eq(edit.nodes.length(), 1)
  assert_eq(route.middle(), (250, 30))
  assert_eq(d.edge_at(250, 30, 1).map(e => e.key), Some(10))
}

///|
test "the order: groups from the outer to the inner, then the nodes by key" {
  let d = Document::new(
    [
      box(1, 0, 0, parent=5),
      group(2, 0, 0, parent=9),
      box(3, 0, 0),
      group(5, 0, 0, parent=2),
      group(9, 0, 0),
    ],
    [],
  )
  let order = (d : Document) => d.nodes().map(n => n.key)
  assert_eq(order(d), [9, 2, 5, 1, 3])
  assert_eq(d.nodes_in(d.extent()).map(n => n.key), order(d))
  assert_eq(order(d).map(k => d.position(k).unwrap()), [0, 1, 2, 3, 4])
  // The inner ones follow a group to its new depth.
  let next = d.apply(d.plan(Reparent([2], None)))
  assert_eq(order(next), [2, 9, 5, 1, 3])
  assert_eq(
    problem(() => d.plan(Reparent([9], Some(5))) |> ignore),
    Some(Parent(9)),
  )
  // Each in the one before.
  let deep = Document::new(
    Array::makei(5000, i => {
      let key = (5000 - i).to_uint64()
      if key == 1 {
        group(1, 0, 0)
      } else {
        group(key, 0, 0, parent=key - 1)
      }
    }),
    [],
  )
  assert_eq(deep.node_at(10, 10).map(n => n.key), Some(5000))
  assert_eq(deep.position(5000), Some(4999))
  let less = deep.apply(deep.plan(Reparent([4999], None)))
  assert_eq(less.node_at(10, 10).map(n => n.key), Some(4998))
}

///|
test "over the limit the top nodes keep their widgets, and the top one is pressed" {
  let r = rig(
    Document::new(
      [
        group(9000, 0, 0),
        ..Array::makei(1500, i => box((i + 1).to_uint64(), 0, 0)),
      ],
      [],
    ),
  )
  assert_eq(r.live.length(), Mounts)
  assert_true(r.live.contains(1500) && r.live.contains(501))
  assert_false(r.live.contains(500) || r.live.contains(9000))
  assert_eq(r.hit(10, 10), Some(OnNode(1500)))
  r.press(10, 10)
  assert_eq(r.pressed, [1500])
}

///|
fn Rig::press(self : Rig, x : Double, y : Double) -> Unit raise {
  let (x, y) = self.window(x, y)
  self.driver.push_pointer(x, y, Down)
  self.driver.push_pointer(x, y, Up)
  self.go()
}

///|
/// The nodes of the scene that draw something at a point of the document, the lowest first.
fn Rig::strokes_at(self : Rig, x : Double, y : Double) -> Array[Int32] {
  let scene = self.driver.scene()
  let (x, y) = self.window(x, y)
  let out = []
  for i, id in scene.children_ids(self.graph.content.id()) {
    // The first is the grid.
    if i > 0 && scene.stroke_at(id, x, y, reach=0) is Some(_) {
      out.push(i)
    }
  }
  out
}

///|
test "far out a group lies under the edges, and the nodes over them" {
  let d = Document::new(
    [box(1, 0, 0), box(2, 400, 0), box(4, 200, 0), group(3, 0, 0)],
    [Edge::new(10, (1, 3), (2, 1), line=Straight)],
  )
  let r = rig(d)
  r.center(250, 30, 0.1)
  let on_edge = r.strokes_at(150, 30)
  assert_eq(on_edge.length(), 2)
  let on_node = r.strokes_at(250, 30)
  assert_eq(on_node.length(), 3)
  assert_eq(on_node.iter().take(2).to_array(), on_edge)
  assert_eq(r.hit(150, 30), Some(OnEdge(10)))
  assert_eq(r.hit(250, 30), Some(OnNode(4)))
  assert_eq(r.hit(350, 200), Some(OnNode(3)))
}

///|
test "an edge is found where it is drawn: on its head, and not under a port" {
  for scale in [1.0, 4.0] {
    let r = rig(pair())
    r.center(365, 30, scale)
    let hit = (x, y) => {
      let (x, y) = r.window(x, y)
      r.graph.hit_window(x, y, reach=0)
    }
    assert_eq(hit(386, 33), Some(OnEdge(10)))
    assert_eq(hit(300, 30), Some(OnEdge(10)))
    assert_eq(hit(300, 32), None)
    assert_eq(hit(398, 30), None)
    assert_eq(r.strokes_at(386, 33).length(), 1)
    assert_eq(r.strokes_at(398, 30).length(), 1)
  }
  // A line without a head is not found where the head would be, nor is one that nobody sees.
  let d = pair(arrows=NoArrow)
  assert_eq(d.edge_at(386, 33, 0), None)
  let e = {
    ..d.edge(10).unwrap(),
    color: Some(Custom(@nb.Color::transparent())),
  }
  let d = d.apply(Edit::new(edges=[{ before: d.edge(10), after: Some(e), }]))
  assert_eq(d.edge_at(250, 30, 6), None)
}

///|
test "a new document that looks the same is the one that is hit" {
  let r = rig(Document::new([box(1, 0, 0)], []))
  r.center(0, 0, 0.1)
  let drawn = r.driver.accepted_frames()
  r.doc.set(Document::new([box(2, 0, 0)], []))
  // The host is told of it, and nothing is drawn for it.
  assert_true(r.driver.needs_frame())
  r.go()
  assert_eq(r.hit(10, 10), Some(OnNode(2)))
  assert_eq(r.driver.accepted_frames(), drawn)
  assert_false(r.driver.needs_frame())
}

///|
test "a press on a node does not reach what lies under it" {
  let r = rig(Document::new([box(1, 40, 5), box(2, 0, 0)], []))
  r.press(50, 10)
  assert_eq(r.pressed, [])
  r.press(10, 10)
  assert_eq(r.pressed, [2])
  // It still pans.
  let before = r.view.offset()
  let (x, y) = r.window(50, 40)
  r.driver.push_pointer(x, y, Down)
  r.driver.push_pointer(x + 30, y, Move)
  r.driver.push_pointer(x + 30, y, Up)
  r.go()
  assert_eq(r.view.offset().0 - before.0, 30)
  let (x, y) = r.window(50, 40)
  assert_true(r.driver.push_scroll(x, y, 0, 25))
  r.go()
  assert_eq(r.view.offset().1 - before.1, -25)
}

///|
test "an app's way gives the points, and the edge its width" {
  let d = Document::new(
    [box(1, 0, 0), box(2, 400, 0)],
    [Edge::new(10, (1, 3), (2, 1))],
    route=(_, a, b) => {
      [@engine.Stroke::line(a.x, a.y, b.x, b.y, width=40, color=ink)]
    },
  )
  let drawn = d.route(10).unwrap().draw(d.edge(10).unwrap(), ink, plain=false)
  assert_eq(drawn.map(s => (s.width, s.end_width)), [(2, 2), (9, 0)])
  assert_eq(d.edge_at(250, 45, 6), None)
}

///|
test "an edge that comes back to where it began is drawn whole" {
  for at in [30.0, 35.0, 60.0] {
    for arrows in [NoArrow, AtEnd, AtBoth] {
      let node = Node::new(1, "A", 0, 0, 100, 80, ports=[
        Port::output(3, "Out", 30),
        Port::input(1, "In", at, side=Right),
      ])
      let e = Edge::new(7, (1, 3), (1, 1), arrows~)
      let d = Document::new([node], [e], loops=true)
      let route = d.route(7).unwrap()
      let long = (s : ArrayView[@engine.Stroke]) => {
        s.iter().fold(init=0.0, (n, c) => n + c.length())
      }
      let drawn = route.draw(e, ink, plain=false)
      assert_true(long(drawn) > long([..route.curves]) - 14)
      let (x, y) = route.middle()
      assert_true(route.shown_distance(e, x, y, 1) < 0.01)
    }
  }
}

///|
test "edges between the same two ports never lie on each other" {
  let sides : Array[Side] = [Left, Right, Top, Bottom]
  for from in sides {
    for to in sides {
      for line in [Curve, Step, Straight] {
        for
          place in [
            Some((400.0, 0.0)),
            Some((400, 10)),
            Some((-300, 0)),
            Some((0, 300)),
            Some((250, 200)),
            Some((110, -20)),
            None,
          ] {
          for count in [2, 3] {
            let a = Node::new(1, "A", 0, 0, 100, 80, ports=[
              Port::output(3, "Out", 30, side=from),
              Port::input(1, "In", 50, side=to, max=0),
            ])
            let (nodes, other) = match place {
              Some((x, y)) => ([a, { ..a, key: 2, x, y, }], 2UL)
              None => ([a], 1UL)
            }
            let d = Document::new(
              nodes,
              Array::makei(count, i => {
                Edge::new((i + 1).to_uint64(), (1, 3), (other, 1), line~)
              }),
              duplicates=true,
              loops=true,
            )
            let routes = d.edges().map(e => d.route(e.key).unwrap())
            for i in 0..<count {
              for j in 0..<i {
                // They share the first bit from each port and may cross, and one between two ports
                // that nearly touch is all first bit.
                let clear = routes[i]
                  .clear_of(routes[j])
                  .max(routes[j].clear_of(routes[i]))
                if clear < 0.4 {
                  fail(
                    "\{@debug.to_string((from, to, line, place, count))}: \{i} on \{j}, \{clear}",
                  )
                }
              }
            }
          }
        }
      }
    }
  }
}

///|
/// How much of a route is more than 4 points away from another, of 1.
fn Route::clear_of(self : Route, other : Route) -> Double {
  let mut all = 0
  let mut clear = 0
  for c in self.curves {
    let n = (c.length() / 4).to_int() + 1
    for i in 0..<n {
      let (x, y) = c.point_at(i.to_double() / n.to_double())
      all += 1
      if other.distance(x, y) > 4 {
        clear += 1
      }
    }
  }
  clear.to_double() / all.to_double()
}

///|
test "all of an edge can be brought into view" {
  let route = (_, a : RouteEnd, b : RouteEnd) => {
    [segment((a.x, a.y), (300, 5000)), segment((300, 5000), (b.x, b.y))]
  }
  let nodes = [box(1, 0, 0), box(2, 400, 0)]
  let d = Document::new(nodes, [Edge::new(10, (1, 3), (2, 1))], route~)
  let r = rig(d, fitted=true)
  r.view.fit()
  r.go()
  let (_, y) = r.window(300, 5000)
  assert_true(y > 0 && y < 900)
  let less = d.apply(d.plan(Remove([], [10])))
  assert_true(less.extent == Document::new(nodes, []).extent)
}

///|
test "all nodes become blocks at one scale, high or low" {
  let low = Node::new(2, "Low", 200, 0, 100, 20)
  let high = Node::new(3, "High", 400, 0, 100, 300)
  let r = rig(Document::new([low, high], []))
  r.center(250, 0, 0.26)
  assert_eq(r.live.length(), 2)
  r.center(250, 0, 0.24)
  assert_eq(r.live.length(), 0)
  for
    item in [
      (0.24, false, false),
      (0.25, true, false),
      (0.39, true, false),
      (0.41, true, true),
    ] {
    let look = Look::new(item.0, 0, 0, 100, 100).unwrap()
    assert_eq((look.cards, look.detail), (item.1, item.2))
  }
}

///|
test "the app's rule is asked again about the document an edit is applied to" {
  let mut asked = 0
  let d = Document::new(
    [box(1, 0, 0), box(2, 500, 0), box(4, 500, 200), group(3, 300, 200)],
    [Edge::new(9, (1, 3), (4, 1))],
    connects=(d, _, to) => {
      asked += 1
      if d.node(to.node).unwrap().parent is Some(_) {
        Some("outside only")
      } else {
        None
      }
    },
  )
  assert_eq(asked, 0)
  let from : End = { node: 1, port: 3, }
  let to : End = { node: 2, port: 1, }
  let edits = [
    d.plan(Connect(Edge::new(10, (1, 3), (2, 1)))),
    d.plan(Reconnect(9, from, to)),
  ]
  let next = d.apply(d.plan(Reparent([2], Some(3))))
  for edit in edits {
    assert_eq(
      problem(() => next.apply(edit) |> ignore),
      Some(Refused("outside only")),
    )
    let done = d.apply(edit)
    asked = 0
    let undone = done.apply(edit.inverse())
    done.apply(undone.plan(Remove([], []))) |> ignore
    undone.apply(edit.inverse().inverse()) |> ignore
    assert_eq(asked, 0)
  }
}

///|
test "the two sides of a change have one key" {
  let a = box(1, 0, 0)
  let d = Document::new([a, box(2, 500, 0)], [Edge::new(10, (1, 3), (2, 1))])
  let node = Edit::new(nodes=[
    { before: Some(a), after: Some({ ..a, key: 7, }), },
  ])
  assert_eq(problem(() => d.apply(node) |> ignore), Some(Renamed(7)))
  let e = d.edge(10).unwrap()
  let edge = Edit::new(edges=[
    { before: Some(e), after: Some({ ..e, key: 11, }), },
  ])
  assert_eq(problem(() => d.apply(edge) |> ignore), Some(Renamed(11)))
}

///|
test "two graphs with one ZoomPan each show what lies in their own view" {
  let r = rig(Document::new([box(1, 0, 0)], []))
  let sc = r.graph.root.scope()
  let ui = @widgets.Ui::new(r.driver, sc)
  let built = []
  let layout = @engine.LayoutStyle::default().with_w(Pt(600)).with_h(Pt(400))
  let second = node_graph(
    ui,
    sc,
    r.driver.root().unwrap(),
    3UL,
    () => Document::new([box(2, 5000, 0)], []) catch { _ => abort("one node") },
    r.view,
    build=(_, _, node) => built.push(node().key),
    layout~,
  )
  r.go()
  assert_eq(built, [2])
  assert_true(second.root.id() != r.graph.root.id())
}

///|
test "the name of a port is beside its dot in a node that got smaller" {
  let d = Document::new([box(1, 0, 0)], [])
  let r = rig(d.apply(d.plan(Resize(1, 0, 0, 100, 30))), own=false)
  let scene = r.driver.scene()
  // The title, then a row for each port: the second is that of the port at 60.
  let row = scene.accepted_node(scene.children_ids(r.live[1].id())[2]).unwrap()
  let row = row.window_rect()
  let middle = row.y + row.h * 0.5
  assert_true((middle - r.window(0, 30).1).abs() < 0.01)
}
