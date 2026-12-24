///|
fn Desk::press(
  self : Desk,
  chord : @signal.KeyInput,
  held~ : Bool = false,
) -> Unit raise {
  self.driver.push_key({ ..chord, repeat: held, }) |> ignore
  self.go()
}

///|
fn Desk::keys(
  self : Desk,
  keys : Array[UInt32],
  mods~ : UInt32 = 0,
) -> Unit raise {
  for k in keys {
    self.press({ ..@signal.KeyInput::key(k), mods, })
  }
}

///|
fn Desk::type_(self : Desk, text : String) -> Unit raise {
  for c in text {
    self.press(@signal.KeyInput::chord(0, c))
  }
}

///|
/// A desk with the focus on its canvas.
fn keyed_desk() -> Desk raise {
  let r = plain_desk()
  r.keys([@engine.vk_tab])
  assert_true(r.focus() == r.graph.root.id())
  r
}

///|
fn Desk::focus(self : Desk) -> @engine.StableId {
  self.driver.scene().focused_id()
}

///|
/// What a screen reader gets: each name with its flags, its place and how many there are.
fn Desk::spoken(self : Desk) -> Array[(String, Int32, Int32, Int32)] {
  let packet = self.driver.encode_ax_packet_v7(1).unwrap()
  let int = (at : Int32) => {
    packet[at].to_int() |
    (packet[at + 1].to_int() << 8) |
    (packet[at + 2].to_int() << 16) |
    (packet[at + 3].to_int() << 24)
  }
  let out = []
  for i in 0..<int(16) {
    let at = 32 + i * 72
    let text = StringBuilder()
    for j in 0..<int(at + 36) {
      let c = int(20) + int(at + 32) + 2 * j
      text.write_char(
        (packet[c].to_int() | (packet[c + 1].to_int() << 8)).unsafe_to_char(),
      )
    }
    out.push((text.to_string(), int(at + 56), int(at + 60), int(at + 64)))
  }
  out
}

///|
/// The names of the nodes, with `*` for a selected one and `>` for the active one.
fn Desk::options(self : Desk) -> Array[String] {
  self
  .spoken()
  .filter(s => s.0.contains(", inputs "))
  .map(s => {
    let (name, flags, at, all) = s
    let name = name.split(",").next().unwrap().to_owned()
    let marks = (if (flags & 0x80) != 0 { "*" } else { "" }) +
      (if (flags & 0x400) != 0 { ">" } else { "" })
    "\{marks}\{name} \{at}/\{all}"
  })
}

///|
test "the canvas is one Tab stop, Enter goes into a node, Escape back" {
  let r = keyed_desk()
  let root = r.focus()
  r.keys([@engine.vk_tab])
  assert_true(r.focus() == root)
  r.keys([@engine.vk_right])
  let at = r.graph.marks.unwrap().cursor
  assert_true(at() is Some(_))
  r.keys([@engine.vk_return])
  let inside = r.focus()
  assert_true(inside != root)
  // Tab stays in the node, and the keys of the canvas do nothing there.
  r.keys([@engine.vk_tab])
  assert_true(r.focus() == inside)
  let was = at()
  r.keys([@engine.vk_right, @engine.vk_forward_delete])
  assert_eq(at(), was)
  assert_true(r.sent.is_empty())
  r.keys([@engine.vk_escape])
  assert_true(r.focus() == root)
  assert_eq(at(), was)
}

///|
test "the arrows go to the next node, Shift adds it, Space turns one on and off" {
  let r = keyed_desk()
  let at = () => (r.graph.marks.unwrap().cursor)()
  r.tap(150, 160)
  r.keys([@engine.vk_right])
  assert_eq((at(), r.picked.peek().nodes), (Some(2), [1]))
  r.keys([@engine.vk_right], mods=@engine.mod_shift)
  assert_eq((at(), r.picked.peek().nodes), (Some(3), [1, 3]))
  r.keys([@engine.vk_right])
  assert_eq(at(), Some(3))
  // A group is found by its corner, and what is in it after that.
  r.tap(450, 160)
  r.keys([@engine.vk_down])
  assert_eq(at(), Some(6))
  r.keys([@engine.vk_left])
  assert_eq(at(), Some(5))
  r.keys([@engine.vk_space])
  assert_eq(r.picked.peek().nodes, [2, 5])
  r.keys([@engine.vk_space])
  assert_eq(r.picked.peek().nodes, [2])
  assert_eq(r.options(), [
    ">Group 5 1/6", "Node 1 2/6", "*Node 2 3/6", "Node 3 4/6", "Node 4 5/6", "Node 6 6/6",
  ])
}

///|
test "the arrows reach every node, also those at one place" {
  let nodes = []
  for i in 0..<30 {
    let i = i.to_uint64()
    nodes.push(box(i + 1, (i % 6).to_double() * 130, (i / 6).to_double() * 90))
  }
  nodes.push(box(40, 130, 90))
  nodes.push(box(41, 130, 90))
  let d = Document::new(nodes, [])
  let seen : Map[UInt64, Unit] = Map([])
  let left = [1UL]
  while left.pop() is Some(k) {
    if !seen.contains(k) {
      seen[k] = ()
      let { x, y, .. } = d.node(k).unwrap()
      for way in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] {
        if d.next(Some(k), x, y, way.0, way.1) is Some(to) {
          left.push(to)
        }
      }
    }
  }
  assert_eq(seen.length(), nodes.length())
}

///|
test "Alt and the arrows move by a step, and a held key is one edit" {
  let r = keyed_desk()
  r.tap(150, 160)
  let before = r.doc.peek()
  let right = {
    ..@signal.KeyInput::key(@engine.vk_right),
    mods: @engine.mod_alt,
  }
  r.press(right)
  r.press(right, held=true)
  // A key that repeats in between is not taken for one.
  r.press(@signal.KeyInput::key(@engine.vk_right), held=true)
  r.press(right)
  assert_eq(r.sent.map(s => s.1), [false, true, false])
  assert_eq(r.spot(1), (172, 100))
  assert_eq(r.line(), "1 node moved")
  let one = r.sent[0].0.merge(r.sent[1].0).unwrap()
  assert_eq(before.apply(one).node(1).unwrap().x, 148)
  assert_eq(before.apply(one).apply(one.inverse()).node(1), before.node(1))
  // Not what does not follow, and not two that are about other nodes.
  assert_true(r.sent[0].0.merge(r.sent[2].0) is None)
  assert_true(r.sent[0].0.merge(before.plan(Move([2], 1, 0))) is None)
}

///|
test "Delete removes the selection, and the cursor goes on from there" {
  let r = keyed_desk()
  let at = () => (r.graph.marks.unwrap().cursor)()
  r.tap(150, 340)
  r.keys([@engine.vk_backspace])
  assert_eq(r.line(), "The node is locked")
  r.tap(450, 160)
  r.keys([@engine.vk_backspace])
  assert_eq(r.line(), "Removed: nodes 1, connections 1")
  assert_eq(r.doc.peek().node(2), None)
  assert_eq(at(), None)
  r.keys([@engine.vk_right])
  assert_eq(at(), Some(5))
}

///|
test "the brackets go through the edges of a node, and Enter along one" {
  let r = keyed_desk()
  let at = () => (r.graph.marks.unwrap().cursor)()
  r.tap(150, 160)
  r.type_("]")
  assert_eq(r.line(), "Node 1, output Out to Node 2, input In, 1 of 1")
  r.keys([@engine.vk_space])
  assert_eq(r.picked.peek().edges, [10])
  r.keys([@engine.vk_return])
  assert_eq((at(), r.line()), (Some(2), ""))
  r.type_("[")
  assert_eq(r.line(), "Node 1, output Out to Node 2, input In, 1 of 1")
  r.type_("[")
  assert_eq(r.line(), "")
  r.type_("[")
  r.keys([@engine.vk_escape])
  assert_eq(r.line(), "")
}

///|
test "C lists the ports that can be connected, and Return connects" {
  let r = keyed_desk()
  r.tap(750, 160)
  r.type_("c")
  let list = () => r.driver.scene().active_focus_trap().is_present()
  assert_true(list())
  // The dialog and the list in it say what is connected.
  let titled = (title : String) => r.spoken().filter(s => s.0 == title).length()
  assert_eq(titled("Connect Node 3"), 2)
  // Its own ports first, for it has three. What finds one is gone from the field after that.
  r.driver.push_paste("output") |> ignore
  r.go()
  r.keys([@engine.vk_return])
  assert_true(list())
  assert_eq(titled("Connect Node 3, output Out"), 2)
  assert_eq(titled("Node 6, input In"), 1)
  r.keys([@engine.vk_return])
  assert_false(list())
  assert_true(r.focus() == r.graph.root.id())
  assert_eq(r.made, [900])
  assert_eq(r.doc.peek().edge(900).unwrap().from, { node: 3, port: 3, })
  // Another end for the edge at the cursor.
  r.type_("]c")
  r.keys([@engine.vk_return])
  assert_eq(r.made, [900])
  assert_true(
    r.sent.last()
    is Some(({ edges: [{ before: Some(_), after: Some(_), }], .. }, false)),
  )
}

///|
test "C at a full input gives its edge another beginning" {
  let one = { ..box(2, 400, 100), ports: [Port::input(2, "One", 60)], }
  let r = desk(
    Document::new([box(1, 100, 100), one, box(3, 100, 300)], [
      Edge::new(10, (1, 3), (2, 2)),
    ]),
  )
  r.tap(450, 170)
  r.type_("c")
  r.keys([@engine.vk_return])
  let e = r.doc.peek().edge(10).unwrap()
  assert_eq((e.from, e.to), ({ node: 3, port: 3, }, { node: 2, port: 2, }))
}

///|
test "the node at the cursor has its widgets in every view" {
  let r = keyed_desk()
  r.tap(150, 160)
  let inside = r.graph.marks.unwrap().inside
  r.view.zoom_to(0.1)
  r.go()
  assert_eq(inside.keys().to_array(), [1])
  r.view.zoom_to(1)
  r.view.pan_by(-5000, 0) |> ignore
  r.go()
  assert_true(inside.contains(1))
  r.keys([@engine.vk_return])
  assert_true(r.focus() != r.graph.root.id())
}

///|
test "the ports that are offered are those plan allows" {
  let dice : Dice = { at: 11, }
  let any = (n : Int32) => dice.roll(n)
  for round in 0..<24 {
    let nodes = []
    for i in 0..<7 {
      let ports = []
      for p in 0..<4 {
        let key = p.to_uint64()
        let at = p.to_double() * 10
        let kind = if any(4) == 0 { 1 } else { 0 }
        ports.push(
          if p < 2 {
            Port::input(key, "i", at, kind~, max=any(3))
          } else {
            Port::output(key, "o", at, kind~, max=any(3))
          },
        )
      }
      nodes.push(
        Node::new(
          i.to_uint64(),
          "n",
          any(500).to_double(),
          any(500).to_double(),
          50,
          50,
          ports~,
        ),
      )
    }
    let mut d = Document::new(
      nodes,
      [],
      duplicates=round % 2 == 0,
      loops=round % 3 == 0,
      cycles=round % 4 == 0,
      connects=(_, a, b) => if a.node + b.node == 5 { Some("no") } else { None },
    )
    let end = (p : Int32) => {
      ({ node: any(7).to_uint64(), port: p.to_uint64(), } : End)
    }
    for i in 0..<14 {
      let e = {
        ..Edge::new(i.to_uint64(), (0, 0), (0, 0)),
        from: end(2 + any(2)),
        to: end(any(2)),
      }
      d = d.apply(d.plan(Connect(e))) catch { _ => d }
    }
    let check = (edge : Edge?, fixed : End, input : Bool) => {
      let want = []
      for n in nodes {
        for p in n.ports {
          let loose : End = { node: n.key, port: p.key, }
          let (from, to) = if input { (fixed, loose) } else { (loose, fixed) }
          let action : Action = match edge {
            Some(e) => Reconnect(e.key, from, to)
            None => Connect({ ..Edge::new(99, (0, 0), (0, 0)), from, to, })
          }
          let edit = d.plan(action) catch { _ => Edit::new() }
          if !edit.is_empty() {
            want.push(loose)
          }
        }
      }
      let got = d.targets(edge, fixed, input)
      assert_eq(got.length(), want.length())
      for e in want {
        assert_true(got.contains(e))
      }
    }
    for n in nodes {
      for p in n.ports {
        check(None, { node: n.key, port: p.key, }, !p.input)
      }
    }
    for i in 0..<14 {
      if d.edge(i.to_uint64()) is Some(e) {
        check(Some(e), e.from, true)
        check(Some(e), e.to, false)
      }
    }
  }
}

///|
test "the list for C walks a graph of 5,000 nodes once" {
  let doc = large()
  let mut found = []
  time("5,000 nodes: where an edge can end", 1, () => {
    found = doc.targets(None, { node: 2500, port: 3, }, true)
  })
  assert_true(found.length() > 4000)
  assert_eq(found.filter(e => e.node == 2500), [])
  let r = desk(doc)
  r.go()
  r.driver.focus_id(r.graph.root.id()) |> ignore
  let shaper = @engine.DeterministicMetricsShaper::new()
  let press = (k : @signal.KeyInput) => {
    r.driver.push_key(k) |> ignore
    r.driver.frame_ext(shaper, viewport_w=1000, viewport_h=600) |> ignore
  }
  time("5,000 nodes: an arrow", 1, () => {
    press(@signal.KeyInput::key(@engine.vk_right))
  })
  // The node has three ports, and the third is its output.
  r.type_("c")
  r.keys([@engine.vk_down, @engine.vk_down])
  time("5,000 nodes: the list shows", 1, () => {
    press(@signal.KeyInput::key(@engine.vk_return))
    r.driver.frame_ext(shaper, viewport_w=1000, viewport_h=600) |> ignore
  })
  r.keys([@engine.vk_return])
  assert_eq(r.sent.length(), 1)
}
