///|
priv struct Dice {
  mut at : UInt32
}

///|
fn Dice::roll(self : Dice, n : Int32) -> Int32 {
  self.at = self.at * 1664525 + 1013904223
  ((self.at >> 8) % n.reinterpret_as_uint()).reinterpret_as_int()
}

///|
fn ports() -> Array[Port] {
  [
    Port::input(1, "In", 30, max=0),
    Port::input(2, "One", 60),
    Port::output(3, "Out", 30),
  ]
}

///|
fn box(key : UInt64, x : Double, y : Double, parent? : UInt64) -> Node {
  Node::new(key, "Node \{key}", x, y, 100, 80, ports=ports(), parent?)
}

///|
fn group(key : UInt64, x : Double, y : Double, parent? : UInt64) -> Node {
  Node::new(key, "Group \{key}", x, y, 400, 300, group=true, parent?)
}

///|
/// What `f` raises.
fn problem(f : () -> Unit raise Problem) -> Problem? {
  try {
    f()
    None
  } catch {
    e => Some(e)
  }
}

///|
/// Everything a document knows, also through its indexes.
fn Document::all(
  self : Document,
) -> (
  Array[Node],
  Array[(UInt64, Array[UInt64], Array[UInt64], Int32?)],
  Array[(UInt64, Box)],
  Box?,
) {
  let far : Box = { x0: -4000000, y0: -4000000, x1: 4000000, y1: 4000000, }
  assert_true(self.edges_at(far) == self.edges()) catch {
    _ => abort("the edge index")
  }
  assert_true(self.nodes_at(far) == self.nodes()) catch {
    _ => abort("the node index")
  }
  (
    self.nodes(),
    self
    .nodes()
    .map(n => {
      (
        n.key,
        self.edges_of(n.key).map(e => e.key),
        self.children(n.key),
        self.position(n.key),
      )
    }),
    self.edges().map(e => (e.key, self.run(e).bounds().unwrap())),
    self.extent,
  )
}

///|
/// One random edit. `None` when the rules refuse it.
fn Dice::edit(self : Dice, d : Document, key : UInt64) -> Edit? {
  let nodes = d.nodes()
  let pick = () => nodes[self.roll(nodes.length())].key
  let edges = d.edges()
  try {
    match self.roll(9) {
      0 | 1 => {
        let x = self.roll(6000).to_double() - 3000
        let n = if self.roll(4) == 0 {
          group(key, x, 0)
        } else {
          box(key, x, 40)
        }
        Some(Edit::new(nodes=[{ before: None, after: Some(n), }]))
      }
      2 | 3 =>
        Some(
          d.plan(
            Move(
              [pick(), pick()],
              self.roll(900).to_double() - 450,
              self.roll(900).to_double() - 450,
            ),
          ),
        )
      4 | 5 => Some(d.plan(Connect(Edge::new(key, (pick(), 3), (pick(), 1)))))
      6 =>
        if edges.is_empty() {
          None
        } else {
          Some(
            d.plan(
              Reconnect(
                edges[self.roll(edges.length())].key,
                { node: pick(), port: 3, },
                { node: pick(), port: 2, },
              ),
            ),
          )
        }
      7 =>
        Some(
          d.plan(
            Reparent(
              [pick()],
              if self.roll(3) == 0 {
                None
              } else {
                Some(pick())
              },
            ),
          ),
        )
      _ =>
        if nodes.length() > 6 {
          Some(d.plan(Remove([pick()], [])))
        } else {
          None
        }
    }
  } catch {
    _ => None
  }
}

///|
test "after any edits a document is as if made new, and their inverses lead back" {
  for seed in 0..<12 {
    let dice : Dice = { at: seed.reinterpret_as_uint() * 977, }
    let free = seed % 2 == 0
    let make = (nodes, edges) => {
      Document::new(nodes, edges, duplicates=free, loops=free, cycles=free)
    }
    let mut d = make([box(1, 0, 0), box(2, 200, 0), group(3, 0, 200)], [])
    let start = d.all()
    let done = []
    for i in 0..<160 {
      if dice.edit(d, (i + 10).to_uint64()) is Some(e) &&
        !e.is_empty() &&
        (Some(d.apply(e)) catch { _ => None }) is Some(next) {
        assert_true(next.all() == make(next.nodes(), next.edges()).all())
        done.push(e)
        d = next
      }
    }
    assert_true(done.length() > 40)
    while done.pop() is Some(e) {
      d = d.apply(e.inverse())
    }
    assert_true(d.all() == start)
  }
}

///|
test "each rule refuses with its own problem, and the document stays as it was" {
  let connect = (key, a, b) => Connect(Edge::new(key, a, b))
  let d = Document::new(
    [
      box(1, 0, 0),
      box(2, 200, 0),
      box(3, 400, 0),
      { ..box(4, 600, 0), locked: true, },
      Node::new(5, "Text", 800, 0, 100, 80, ports=[
        Port::input(1, "Text", 30, kind=7),
      ]),
      group(6, 0, 200),
      group(7, 20, 220, parent=6),
    ],
    [Edge::new(10, (1, 3), (2, 2)), Edge::new(11, (2, 3), (3, 1))],
    connects=(_, _, to) => {
      if to.node == 4 {
        Some("Not that one")
      } else {
        None
      }
    },
  )
  let before = d.all()
  for
    item in [
      (connect(12, (1, 1), (2, 1)), Direction(12)),
      (connect(12, (1, 3), (5, 1)), Kind(12)),
      (connect(12, (3, 3), (2, 2)), Full(2, 2)),
      (connect(12, (2, 3), (3, 1)), Twice(12)),
      (connect(12, (1, 3), (1, 1)), Loop(12)),
      (connect(12, (3, 3), (1, 1)), Cycle(12)),
      (connect(12, (1, 3), (9, 1)), Missing(9)),
      (connect(12, (1, 3), (2, 9)), Missing(9)),
      (connect(10, (1, 3), (3, 1)), Duplicate(10)),
      (connect(12, (1, 3), (4, 1)), Refused("Not that one")),
      (Move([1, 4], 5, 5), Locked(4)),
      (Remove([4], []), Locked(4)),
      (Move([1], 2000000, 0), Bounds(1)),
      (Move([1], 0.0 / 0.0, 0), Bounds(1)),
      (Resize(1, 0, 0, 0, 10), Bounds(1)),
      (Reparent([6], Some(7)), Parent(6)),
      (Reparent([1], Some(2)), Parent(1)),
      (Reparent([1], Some(99)), Missing(99)),
      (Reconnect(10, { node: 3, port: 3, }, { node: 2, port: 2, }), Cycle(10)),
    ] {
    let (action, wanted) = item
    let got = problem(() => d.plan(action) |> ignore)
    // A circle has several edges; any may be named.
    if wanted is Cycle(_) {
      assert_true(got is Some(Cycle(_)))
    } else {
      assert_eq(got, Some(wanted))
    }
  }
  assert_true(d.all() == before)
}

///|
test "an edit made for another document is stale, all of it" {
  let d = Document::new(
    [box(1, 0, 0), box(2, 200, 0), group(3, 0, 200), box(4, 10, 210, parent=3)],
    [Edge::new(10, (1, 3), (2, 1))],
  )
  let moved = d.apply(d.plan(Move([1], 5, 0)))
  let linked = d.apply(d.plan(Connect(Edge::new(11, (4, 3), (1, 1)))))
  let filled = d.apply(d.plan(Connect(Edge::new(12, (4, 3), (2, 2)))))
  let joined = d.apply(d.plan(Reparent([2], Some(3))))
  let stale = (d : Document, e : Edit) => problem(() => d.apply(e) |> ignore)
  assert_eq(stale(moved, d.plan(Move([1, 2], 0, 9))), Some(Stale(1)))
  assert_eq(stale(moved, d.plan(Remove([1], []))), Some(Stale(1)))
  // Removing a node does not leave an edge that came since without an end.
  assert_eq(stale(linked, d.plan(Remove([1], []))), Some(Stale(1)))
  // A port that takes one edge has got one.
  assert_eq(
    stale(filled, d.plan(Connect(Edge::new(13, (1, 3), (2, 2))))),
    Some(Full(2, 2)),
  )
  // A group with another node in it.
  assert_eq(stale(joined, d.plan(Move([3], 9, 0))), Some(Stale(3)))
  assert_eq(stale(joined, d.plan(Remove([3], []))), Some(Stale(3)))
  // Nothing an edit says is out of date there: it can still be done.
  assert_eq(stale(linked, d.plan(Move([2], 9, 0))), None)
}

///|
test "a group moves, and is removed, with what is in it" {
  let d = Document::new(
    [
      box(1, 0, 0),
      group(3, 0, 200),
      group(4, 10, 210, parent=3),
      box(5, 20, 220, parent=4),
    ],
    [Edge::new(10, (1, 3), (5, 1))],
  )
  let moved = d.apply(d.plan(Move([3, 5], 7, 9)))
  assert_eq(moved.node(5).unwrap().x, 27)
  assert_eq(moved.node(4).unwrap().y, 219)
  let gone = d.apply(d.plan(Remove([3], [])))
  assert_eq(gone.nodes().map(n => n.key), [1])
  assert_eq(gone.edge_count(), 0)
}

///|
test "what is at a point: the top node, a group only below others, the nearest edge" {
  let d = Document::new(
    [
      group(1, 0, 0),
      box(2, 0, 0, parent=1),
      box(3, 50, 40),
      group(9, 0, 0, parent=1),
      box(4, 500, 0),
    ],
    [
      Edge::new(10, (2, 3), (4, 1), line=Straight),
      Edge::new(11, (3, 3), (4, 2), line=Straight),
    ],
  )
  let at = (x, y) => d.node_at(x, y).map(n => n.key)
  assert_eq(at(10, 10), Some(2))
  assert_eq(at(60, 50), Some(3))
  assert_eq(at(300, 200), Some(9))
  assert_eq(at(450, 10), None)
  assert_eq(d.edge_at(300, 32, 6).map(e => e.key), Some(10))
  assert_eq(d.edge_at(300, 45, 6), None)
  // Both are in reach.
  assert_eq(d.edge_at(300, 60, 100).map(e => e.key), Some(11))
}

///|
/// 5,000 nodes and 10,000 edges, with 200 edges at node 1.
fn large(count~ : Int32 = 5000) -> Document raise Problem {
  let wide = 71
  let nodes = Array::makei(count, i => {
    Node::new(
      (i + 1).to_uint64(),
      "Node \{i + 1}",
      (i % wide * 260).to_double(),
      (i / wide * 150).to_double(),
      180,
      96,
      ports=ports(),
    )
  })
  let edges = []
  let mut key = 100000UL
  let add = (a : Int32, b : Int32) => {
    if b < count && a < b && edges.length() < count * 2 {
      edges.push(
        Edge::new(
          key,
          ((a + 1).to_uint64(), 3),
          ((b + 1).to_uint64(), 1),
          label=if key % 4 == 0 { "data" } else { "" },
        ),
      )
      key += 1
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
  Document::new(nodes, edges)
}

///|
test "a question about a place or a node never goes through the whole document" {
  let d = large()
  let cost = (grid : Grid, area : Box) => {
    let mut looked = 0
    grid.squares(area, (_, _, _, spots) => looked += 1 + spots.length())
    looked
  }
  let point = around(9000, 5000, 6)
  assert_true(cost(d.node_grid, point) < 60)
  assert_true(cost(d.edge_grid, point) < 400)
  let area : Box = { x0: 9000, y0: 5000, x1: 10440, y1: 5900, }
  assert_true(cost(d.node_grid, area) < 400)
  assert_true(cost(d.edge_grid, area) < 3000)
}

///|
/// Prints how long `f` takes on average.
fn time(name : String, runs : Int32, f : () -> Unit) -> Unit {
  let from = @env.now()
  for _ in 0..<runs {
    f()
  }
  let each = (@env.now() - from).to_double() * 1000 / runs.to_double()
  println("GRAPH \{name}: \{each} us")
}

///|
test "how long a large document takes" {
  time("build 5,000 nodes and 10,000 edges", 5, () => {
    (large() |> ignore) catch {
      _ => abort("the large document")
    }
  })
  let d = large()
  time("node at a point", 20000, () => d.node_at(9000, 5000) |> ignore)
  time("edge at a point", 5000, () => d.edge_at(9000, 5000, 6) |> ignore)
  time("edges in a view of 1440 by 900", 500, () => {
    d.edges_in(@nb.Rect::new(9000, 5000, 1440, 900)) |> ignore
  })
  let step = (name, runs, action) => {
    time(name, runs, () => {
      (d.apply(d.plan(action)) |> ignore) catch {
        _ => abort("a step")
      }
    })
  }
  step("move one node", 200, Move([2500], 5, 5))
  step("move the node with 200 edges", 100, Move([1], 5, 5))
  step("move all nodes", 5, Move(d.nodes().map(n => n.key), 5, 5))
}
