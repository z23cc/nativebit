///|
fn border(b : Box, p : (Double, Double)) -> Bool {
  let (x, y) = p
  let dx = (x - b.x).min(b.x + b.w - x)
  let dy = (y - b.y).min(b.y + b.h - y)
  dx.min(dy).abs() < 0.00001
}

///|
/// Rectangular nodes with different sizes so misplaced borders are visible.
fn checked_layout(g : Graph, pointed~ : Bool = false) -> Layout raise {
  let items : Array[Item] = g.nodes.mapi((i, n) => {
    parent: n.parent,
    group: n.group,
    width: 42 + i.to_double(),
    height: 26,
    flow: n.flow,
    pointed: (pointed, pointed),
    waist: 1,
    bar: false,
  })
  let links = g.edges.map(e => {
    let { from, to, .. } = e
    Link::{ from, to, side: 0, width: 0, height: 0, }
  })
  let l = lay_out(items, links, flow=g.flow)
  assert_eq(l.routes.length(), g.edges.length())
  for i, edge in g.edges {
    let path = l.routes[i].curves
    assert_true(border(l.boxes[edge.from], path[0].a))
    assert_true(border(l.boxes[edge.to], path.last().unwrap().d))
  }
  l
}

///|
test "all directions keep nodes in their own group and join across its border" {
  for dir in ["TD", "BT", "LR", "RL"] {
    let g = chart("graph " + dir + "\nsubgraph S\nA --> B\nend\nB --> C")
    let l = checked_layout(g)
    guard l.boxes is [outer, a, b, c] else { fail("expected four boxes") }
    for inner in [a, b] {
      let x = inner.x - outer.x
      let y = inner.y - outer.y
      assert_true(
        x > 0 && y > 0 && x + inner.w < outer.w && y + inner.h < outer.h,
      )
    }
    assert_true(l.routes[1].curves.any(curve => border(outer, curve.d)))
    for (u, v) in [(a, b), (outer, c)] {
      let ordered = match dir {
        "TD" => u.y + u.h < v.y
        "BT" => v.y + v.h < u.y
        "LR" => u.x + u.w < v.x
        _ => v.x + v.w < u.x
      }
      assert_true(ordered, msg=dir)
    }
  }
}

///|
test "long links, loops and parallel links stay clear of nodes and take stable paths" {
  let source = "graph; A --> B --> C --> D --> E; E --> A; B --> B; A --> D; A --> D; B --> E"
  let l = checked_layout(chart(source))
  let again = checked_layout(chart(source))
  let points = (r : Route) => r.curves.map(c => (c.a, c.b, c.c, c.d))
  let boxes = (l : Layout) => l.boxes.map(b => (b.x, b.y, b.w, b.h))
  assert_eq(boxes(l), boxes(again))
  assert_eq(l.routes.map(points), again.routes.map(points))
  assert_not_eq(points(l.routes[6]), points(l.routes[7]))
  for route in l.routes {
    for c in route.curves {
      // A cubic lies within the convex hull of its four points.
      let ps = [c.a, c.b, c.c, c.d]
      for b in l.boxes {
        assert_true(
          ps.all(p => p.0 <= b.x) ||
          ps.all(p => p.0 >= b.x + b.w) ||
          ps.all(p => p.1 <= b.y) ||
          ps.all(p => p.1 >= b.y + b.h),
        )
      }
    }
  }
}

///|
test "links between the same two nodes have lanes of their own, whichever way they lead" {
  for
    body in [
      "A --> B; B -.-> A", "A --> B; B --> A; A --> B", "B --> C --> A; A --> B; B --> A",
    ] {
    let g = chart("graph;" + body)
    let l = checked_layout(g, pointed=true)
    for i, a in g.edges {
      for k in (i + 1)..<g.edges.length() {
        let b = g.edges[k]
        let turned = a.from == b.to && a.to == b.from
        guard turned || (a.from == b.from && a.to == b.to) else { continue }
        // The middles of two routes are apart, so that one does not hide the other.
        let middle = (r : Route) => r.curves[r.curves.length() / 2].d.0
        assert_true((middle(l.routes[i]) - middle(l.routes[k])).abs() > 5)
      }
    }
  }
}

///|
test "a chain of five hundred nodes can lead back to its first" {
  let names = Array::makei(500, i => "a\{i}")
  let l = checked_layout(chart("graph;" + names.join("-->") + "-->a0"))
  assert_eq(l.boxes.length(), 500)
  assert_eq(l.routes.length(), 500)
  assert_true(l.boxes[499].y > l.boxes[0].y)
}
