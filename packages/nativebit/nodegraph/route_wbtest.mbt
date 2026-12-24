///|
test "every way joins its two ports without a gap, and all of it is in its bounds" {
  let sides : Array[Side] = [Left, Right, Top, Bottom]
  for from in sides {
    for to in sides {
      for line in [Curve, Step, Straight] {
        for
          at in [
            (300.0, 40.0),
            (-300.0, 10.0),
            (20.0, 400.0),
            (0.0, 0.0),
            (110.0, 0.0),
          ] {
          let (x, y) = at
          let a = Node::new(1, "A", 0, 0, 100, 80, ports=[
            Port::output(1, "Out", 30, side=from),
          ])
          let b = Node::new(2, "B", x, y, 100, 80, ports=[
            Port::input(1, "In", 50, side=to),
          ])
          let d = Document::new([a, b], [Edge::new(9, (1, 1), (2, 1), line~)])
          let curves = d.route(9).unwrap().curves
          let mut now = a.port_point(a.ports[0])
          for c in curves {
            assert_true((c.x0 - now.0).abs() + (c.y0 - now.1).abs() < 1.0e-9)
            now = (c.x3, c.y3)
          }
          let end = b.port_point(b.ports[0])
          assert_true((end.0 - now.0).abs() + (end.1 - now.1).abs() < 1.0e-9)
          let box = d.edges[9].1.at
          for
            s in d
            .run(d.edges[9].0)
            .draw(
              { ..d.edges[9].0, arrows: AtBoth, },
              @nb.Color::rgb(0, 0, 0),
              plain=false,
            ) {
            let (x0, y0, x1, y1) = s.bounds()
            assert_true(
              x0 >= box.x0 - 0.01 &&
              y0 >= box.y0 - 0.01 &&
              x1 <= box.x1 + 0.01 &&
              y1 <= box.y1 + 0.01,
            )
          }
        }
      }
    }
  }
}

///|
test "edges beside each other and a loop can be told apart by the pointer" {
  let d = Document::new(
    [box(1, 0, 0), box(2, 400, 0)],
    [
      Edge::new(7, (1, 3), (2, 1)),
      Edge::new(8, (1, 3), (2, 1)),
      Edge::new(9, (1, 3), (2, 1)),
      Edge::new(10, (1, 3), (1, 1)),
    ],
    duplicates=true,
    loops=true,
    cycles=true,
  )
  for key in [7UL, 8, 9, 10] {
    let (x, y) = d.route(key).unwrap().middle()
    assert_eq(d.edge_at(x, y, 6).map(e => e.key), Some(key))
  }
  // One less, and the others close up.
  let next = d.apply(d.plan(Remove([], [8])))
  let (_, a) = next.route(7).unwrap().middle()
  let (_, b) = next.route(9).unwrap().middle()
  assert_true((a - b).abs() - LaneGap < 0.01)
}

///|
test "an app's own way is what is drawn, found and labelled" {
  let d = Document::new(
    [box(1, 0, 0), box(2, 400, 0)],
    [Edge::new(9, (1, 3), (2, 1))],
    route=(_, a, b) => {
      [
        @engine.Stroke::line(
          a.x,
          a.y,
          250,
          300,
          width=2,
          color=@nb.Color::rgb(0, 0, 0),
        ),
        @engine.Stroke::line(
          250,
          300,
          b.x,
          b.y,
          width=2,
          color=@nb.Color::rgb(0, 0, 0),
        ),
      ]
    },
  )
  assert_eq(d.edge_at(250, 298, 6).map(e => e.key), Some(9))
  assert_eq(d.edge_at(250, 30, 6), None)
  let (x, y) = d.route(9).unwrap().middle()
  assert_true((x - 250).abs() < 0.01 && (y - 300).abs() < 0.01)
}
