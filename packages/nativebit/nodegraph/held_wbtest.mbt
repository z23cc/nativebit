///|
/// The app changes the document by itself.
fn Desk::does(self : Desk, a : Action) -> Unit raise {
  let doc = self.doc.peek()
  self.doc.set(doc.apply(doc.plan(a)))
}

///|
fn Desk::replaces(
  self : Desk,
  key : UInt64,
  with_ : (Node) -> Node,
) -> Unit raise {
  let doc = self.doc.peek()
  let n = doc.node(key).unwrap()
  let edit = Edit::new(nodes=[{ before: Some(n), after: Some(with_(n)), }])
  self.doc.set(doc.apply(edit))
}

///|
/// What is on the screen at a point of the document.
fn Desk::sees(self : Desk, at : (Double, Double)) -> Spotted? {
  let k = self.view.scale()
  let (dx, dy) = self.view.offset()
  self.graph.hit_window(
    Float::from_double(at.0 * k + dx),
    Float::from_double(at.1 * k + dy),
  )
}

///|
/// Turns the wheel at a point of the document, and gives the point of the window.
fn Desk::wheel(
  self : Desk,
  at : (Double, Double),
  dy : Float,
  mods~ : UInt32 = 0,
) -> (Float, Float) raise {
  let k = self.view.scale()
  let x = Float::from_double(at.0 * k + self.view.offset().0)
  let y = Float::from_double(at.1 * k + self.view.offset().1)
  assert_true(self.driver.push_scroll(x, y, 0, dy, mods~))
  self.go()
  (x, y)
}

///|
fn Desk::lift(self : Desk, at : (Float, Float)) -> Unit raise {
  self.driver.push_pointer(at.0, at.1, Up)
  self.go()
}

///|
/// Where the keyboard is.
fn Desk::at(self : Desk) -> UInt64? {
  (self.graph.marks.unwrap().cursor)()
}

///|
fn chain() -> Document raise {
  Document::new([box(1, 100, 100), box(2, 400, 100), box(3, 700, 100)], [
    Edge::new(10, (1, 3), (3, 2)),
  ])
}

///|
test "an edge or a node that goes away under a drag" {
  for shows in [true, false] {
    let r = plain_desk()
    r.ptr(150, 160, Down)
    r.ptr(198, 160, Move)
    r.does(Remove([], [10]))
    if shows {
      r.go()
    }
    r.ptr(198, 160, Up)
    assert_eq(r.spot(1), (144, 100))
    r.ptr(194, 160, Down)
    r.ptr(290, 160, Move)
    r.does(Remove([1], []))
    if shows {
      r.go()
      assert_eq(r.line(), "The graph has changed")
    }
    r.ptr(290, 160, Up)
    assert_eq(r.line(), "The graph has changed")
    assert_eq(r.sent.length(), 1)
  }
}

///|
test "the wheel under a resting pointer moves what is dragged" {
  let r = plain_desk()
  r.ptr(150, 160, Down)
  r.ptr(250, 160, Move, mods=@engine.mod_alt)
  let place = () => {
    let (dx, dy) = r.view.offset()
    let n = r.graph.doc.get().node(1).unwrap()
    (n.x + dx, n.y + dy)
  }
  let was = place()
  r.wheel((250, 160), 100) |> ignore
  assert_eq(place(), was)
  // Onto a port, and off it again, with the wheel alone.
  let r = plain_desk()
  let (x, y) = r.port(2, 3)
  let (a, b) = r.port(3, 1)
  r.ptr(x, y, Down)
  r.ptr(a, b + 100, Move)
  assert_eq(r.line(), "")
  let at = r.wheel((a, b + 100), -100)
  assert_eq(r.line(), "Node 3, input In")
  r.lift(at)
  assert_eq(r.sent.length(), 1)
  for mods in [0U, @engine.mod_ctrl] {
    r.ptr(x, y, Down)
    let (a, b) = r.port(3, 2)
    r.ptr(a, b, Move)
    assert_eq(r.line(), "Node 3, input One")
    // The wheel zooms about the pointer, so that it stays over the port, but not over one it draws.
    let at = r.wheel((a, b), if mods == 0 { 100 } else { 1000 }, mods~)
    assert_eq(r.line(), "")
    r.lift(at)
    assert_eq(r.sent.length(), 1)
    r.view.actual_size()
    r.go()
  }
}

///|
test "a handle can be taken when it is on the screen, and never during a drag" {
  let r = desk(
    Document::new(
      [box(1, 100, 100), box(2, 400, 100), box(3, 384, 100), box(4, 100, 300)],
      [Edge::new(10, (1, 3), (2, 1), line=Straight)],
    ),
  )
  let handle = r.doc.peek().route(10).unwrap().handle(false, HandleRoom)
  r.picked.set({ nodes: [], edges: [10], })
  assert_eq(r.sees(handle), Some(OnEdge(10)))
  r.go()
  assert_eq(r.sees(handle), Some(OnHandle(10, false)))
  r.picked.set(Selection::none())
  assert_eq(r.sees(handle), Some(OnHandle(10, false)))
  r.picked.set({ nodes: [], edges: [10], })
  // The other handle lies over the port of node 3.
  r.drag(r.port(4, 3), r.port(3, 1))
  assert_eq(r.sent.length(), 1)
  assert_true(r.doc.peek().edge(900).unwrap().to == { node: 3, port: 1, })
}

///|
test "a release does what the last frame showed, or nothing" {
  // The second press of two clicks: to the port that was shown.
  let r = plain_desk()
  r.tap(r.port(2, 3).0, r.port(2, 3).1)
  r.ptr(r.port(3, 1).0, r.port(3, 1).1, Down)
  assert_eq(r.line(), "Node 3, input In")
  r.ptr(r.port(3, 2).0, r.port(3, 2).1, Move, shows=false)
  r.ptr(r.port(3, 2).0, r.port(3, 2).1, Up)
  assert_true(r.doc.peek().edge(900).unwrap().to == { node: 3, port: 1, })
  // The frame: the nodes that were in it.
  r.ptr(50, 50, Down)
  r.ptr(290, 160, Move)
  r.does(Move([2], -180, 0))
  r.ptr(290, 160, Up)
  assert_eq(r.picked.peek().nodes, [1])
  // A refusal, also when nothing is against it any more.
  let r = desk(chain())
  let (a, b) = r.port(3, 2)
  let full = "The port has no room for another connection"
  r.ptr(r.port(2, 3).0, r.port(2, 3).1, Down)
  r.ptr(a, b, Move)
  assert_eq(r.line(), full)
  r.does(Remove([], [10]))
  r.ptr(a, b, Up)
  assert_eq((r.line(), r.sent.length()), (full, 0))
  // With a frame in between the line and the release both say the new thing.
  let r = desk(chain())
  r.ptr(r.port(2, 3).0, r.port(2, 3).1, Down)
  r.ptr(a, b, Move)
  r.does(Remove([], [10]))
  r.go()
  assert_eq(r.line(), "Node 3, input One")
  r.ptr(a, b, Up)
  assert_eq(r.sent.length(), 1)
}

///|
test "an edge or a port that is another one now is left alone, by each way to connect" {
  let changes : Array[(Desk) -> Unit raise] = [
    r => r.does(Reconnect(10, { node: 3, port: 3, }, { node: 2, port: 1, })),
    r => {
      r.replaces(1, n => {
        ..n,
        ports: [
          Port::input(1, "In", 30, max=0),
          Port::input(2, "One", 50),
          Port::output(3, "Other", 65),
        ],
      })
    },
  ]
  let one_edge = (r : Desk) => {
    r.picked.set({ nodes: [], edges: [10], })
    r.go()
    let (x, y) = r.doc.peek().route(10).unwrap().handle(true, HandleRoom)
    r.ptr(x, y, Down)
    r.ptr(r.port(6, 1).0, r.port(6, 1).1, Move)
  }
  let new_edge = (r : Desk) => {
    r.ptr(r.port(1, 3).0, r.port(1, 3).1, Down)
    r.ptr(r.port(6, 1).0, r.port(6, 1).1, Move)
  }
  let click = (r : Desk) => {
    r.tap(r.port(1, 3).0, r.port(1, 3).1)
    r.ptr(r.port(6, 1).0, r.port(6, 1).1, Down)
  }
  let list = (r : Desk) => {
    r.tap(150, 160)
    r.type_("]c")
    r.driver.push_paste("Node 6, input In") |> ignore
    r.go()
  }
  let up = (r : Desk) => r.ptr(r.port(6, 1).0, r.port(6, 1).1, Up)
  let enter = (r : Desk) => r.keys([@engine.vk_return])
  for i, change in changes {
    for shows in [true, false] {
      for
        way in [
          (one_edge, up, true),
          (new_edge, up, false),
          (click, up, false),
          (list, enter, true),
        ] {
        let (take, end, has_edge) = way
        // A new edge has nothing to do with the old one.
        if i == 0 && !has_edge {
          continue
        }
        let r = plain_desk()
        take(r)
        change(r)
        if shows {
          r.go()
        }
        end(r)
        assert_eq(r.sent.length(), 0)
        assert_eq(r.line(), "The graph has changed")
      }
    }
  }
  // The same for the port it would end at.
  for list_ in [true, false] {
    let r = plain_desk()
    if list_ {
      list(r)
    } else {
      one_edge(r)
    }
    r.replaces(6, n => {
      ..n,
      ports: [Port::input(1, "Other", 30, max=0), Port::output(3, "Out", 65)],
    })
    if list_ {
      enter(r)
    } else {
      up(r)
    }
    assert_eq((r.sent.length(), r.line()), (0, "The graph has changed"))
  }
  // What does not matter to it may change: the colour, and where the nodes are.
  let r = plain_desk()
  one_edge(r)
  r.does(Move([1], 0, 40))
  let e = r.doc.peek().edge(10).unwrap()
  let after = { ..e, label: "New", }
  let edit = Edit::new(edges=[{ before: Some(e), after: Some(after), }])
  r.doc.set(r.doc.peek().apply(edit))
  r.go()
  up(r)
  assert_true(
    r.doc.peek().edge(10) == Some({ ..after, to: { node: 6, port: 1, }, }),
  )
}

///|
test "the steps of a held key are one to undo, and nothing before them is" {
  let r = keyed_desk()
  let right = @signal.KeyInput::key(@engine.vk_right)
  let alt = { ..right, mods: @engine.mod_alt, }
  let flags = () => r.sent.map(s => s.1)
  r.drag((150, 160), (246, 160), mods=@engine.mod_alt)
  // Alt comes to an arrow that is held already.
  r.press(right)
  r.picked.set({ nodes: [1], edges: [], })
  r.press(alt, held=true)
  r.press(alt, held=true)
  assert_eq(flags(), [false, false, true])
  // Another key, another selection and an undo of the app each begin a new run.
  let up = { ..@signal.KeyInput::key(@engine.vk_up), mods: @engine.mod_alt, }
  r.press(up, held=true)
  r.press(alt, held=true)
  assert_eq(flags(), [false, false, true, false, false])
  r.picked.set({ nodes: [1, 2], edges: [], })
  r.press(alt, held=true)
  r.picked.set({ nodes: [2, 1], edges: [], })
  r.press(alt, held=true)
  assert_eq(flags(), [false, false, true, false, false, false, true])
  let all = r.sent.map(s => s.0)
  // By key, for the app may give the selection in any order.
  assert_true(all[5].merge(all[6]) is Some(_))
  assert_true(all[4].merge(all[5]) is None)
  r.doc.set(r.doc.peek().apply(all[6].inverse()))
  r.press(alt, held=true)
  assert_false(r.sent[7].1)
}

///|
test "N and P go through all nodes, where the arrows cannot" {
  let nodes = [
    box(1, 460, 60),
    box(2, 100, 180),
    box(3, 340, 300),
    box(4, 100, 540),
    box(5, 220, 420),
  ]
  let r = desk(Document::new(nodes, []))
  r.keys([@engine.vk_tab])
  let seen = []
  for c in "nnnnnnppp" {
    r.type_(c.to_string())
    seen.push(r.at().unwrap())
  }
  assert_eq(seen, [1, 2, 3, 4, 5, 1, 5, 4, 3])
}

///|
test "both ends of a loop can be put elsewhere with the keys" {
  for item in [("output Out", "input"), ("input In", "output")] {
    let (keeps, goes) = item
    let doc = Document::new(
      [box(1, 100, 100), box(2, 400, 100)],
      [Edge::new(10, (1, 3), (1, 1))],
      loops=true,
    )
    let r = desk(doc, can_make=false)
    r.tap(150, 160)
    r.type_("]c")
    r.driver.push_paste("Node 1, \{keeps}") |> ignore
    r.go()
    r.keys([@engine.vk_return])
    r.driver.push_paste("Node 2, \{goes}") |> ignore
    r.go()
    r.keys([@engine.vk_return])
    let e = r.doc.peek().edge(10).unwrap()
    assert_eq(
      (e.from.node, e.to.node),
      if goes == "input" {
        (1, 2)
      } else {
        (2, 1)
      },
    )
  }
}

///|
test "a node with the focus in it stays, also far out, and Escape leads to it" {
  let doc = Document::new([box(1, 100, 100), box(2, 400, 100)], [])
  let r = desk(doc, fields=true)
  r.tap(150, 160)
  // The field takes the press, so that the editor hears nothing.
  r.tap(420, 110)
  assert_true(r.driver.ime_model() is Some(_))
  r.view.zoom_to(0.2)
  r.go()
  r.type_("a")
  assert_eq(r.driver.ime_model().unwrap().text, "a")
  r.view.pan_by(-3000, 0) |> ignore
  r.go()
  r.type_("b")
  assert_eq(r.driver.ime_model().unwrap().text, "ab")
  r.keys([@engine.vk_escape])
  assert_true(r.focus() == r.graph.root.id())
  assert_eq(r.at(), Some(2))
  // Once it is gone, so is the hold on it.
  r.keys([@engine.vk_return])
  r.does(Remove([2], []))
  r.go()
  assert_eq(r.at(), None)
}

///|
test "the same words said again are a new announcement" {
  let r = keyed_desk()
  let news = () => {
    r.driver.ax_published()
    let said = r
      .spoken()
      .filter(s => s.0.contains("moved") || s.0.contains("is locked"))
    r.driver.ax_published()
    said.filter(s => s.3 > 0).map(s => s.3)
  }
  let mut last = 0
  r.tap(150, 160)
  r.keys([@engine.vk_right], mods=@engine.mod_alt)
  for
    keys in [
      (@engine.vk_right, @engine.mod_alt),
      (@engine.vk_right, @engine.mod_alt),
    ] {
    r.keys([keys.0], mods=keys.1)
    guard news() is [n] else { fail("one announcement") }
    assert_true(n != last)
    last = n
  }
  r.tap(150, 340)
  for _ in 0..<3 {
    r.keys([@engine.vk_forward_delete])
    guard news() is [n] else { fail("one announcement") }
    assert_true(n != last)
    last = n
  }
  assert_eq(r.line(), "The node is locked")
  // Also when a screen reader hears of several at once, and when a click comes in between.
  for n in 1..<5 {
    for i in 0..<n {
      if i == 1 {
        r.tap(900, 550)
        r.tap(150, 340)
      }
      r.keys([@engine.vk_forward_delete])
    }
    guard news() is [n] else { fail("one announcement") }
    assert_true(n != last)
    last = n
  }
}

///|
test "the second press of two clicks scrolls at the edge while it is held, the hover does not" {
  let r = plain_desk()
  let mut now = 0UL
  let ticks = () => {
    let was = r.view.offset().0
    for _ in 0..<5 {
      now += 20_000_000UL
      r.driver.set_frame_time_ns(now)
      r.go()
    }
    was - r.view.offset().0
  }
  r.tap(r.port(2, 3).0, r.port(2, 3).1)
  r.driver.push_pointer(990, 300, Move)
  assert_eq(ticks(), 0)
  r.driver.push_pointer(990, 300, Down)
  assert_true(ticks() > 20)
  r.driver.push_pointer(990, 300, Up)
  ticks() |> ignore
  assert_eq(ticks(), 0)
}

///|
test "a node that has gone since the last frame is not selected" {
  let r = plain_desk()
  r.ptr(50, 50, Down)
  r.ptr(450, 160, Move)
  r.does(Remove([2], []))
  r.ptr(450, 160, Up)
  assert_eq(r.picked.peek().nodes, [1])
}

///|
test "a route of the app is asked again for where the nodes are, and gets an edge it can use" {
  let odd = []
  let bus = (e : Edge, a : RouteEnd, b : RouteEnd) => {
    if e.from.node != a.node || e.to.node != b.node {
      odd.push(e)
    }
    let line = (x0, y0, x1, y1) => segment((x0, y0), (x1, y1))
    [line(a.x, a.y, 0, a.y), line(0, a.y, 0, b.y), line(0, b.y, b.x, b.y)]
  }
  let nodes = [box(1, 100, 100), box(2, 400, 200)]
  let doc = Document::new(nodes, [Edge::new(10, (1, 3), (2, 1))], route=bus)
  let r = desk(doc)
  r.picked.set({ nodes: [1, 2], edges: [], })
  r.view.pan_by(100, 0) |> ignore
  r.go()
  let mid = (0.0, (r.port(1, 3).1 + r.port(2, 1).1) * 0.5)
  assert_eq(r.sees(mid), Some(OnEdge(10)))
  r.ptr(150, 160, Down)
  r.ptr(550, 160, Move, mods=@engine.mod_alt)
  assert_eq(r.sees(mid), Some(OnEdge(10)))
  r.ptr(550, 160, Up)
  assert_eq(r.sees(mid), Some(OnEdge(10)))
  let (x, y) = r.port(2, 3)
  r.ptr(x, y, Down)
  r.ptr(x - 30, y + 90, Move)
  r.ptr(x, y, Cancel)
  assert_true(odd.is_empty())
}

///|
test "a mounted editor opens and dismisses its connection list" {
  let r = keyed_desk()
  let scene = r.driver.scene()
  let main = r.driver.root().unwrap()
  let count = () => scene.children_ids(scene.root_id()).length()
  let before = count()
  r.tap(750, 160)
  r.type_("c")
  assert_true(scene.active_focus_trap().is_present())
  assert_eq(count(), before + 1)
  r.keys([@engine.vk_escape])
  assert_false(scene.active_focus_trap().is_present())
  assert_eq(count(), before)
  assert_true(r.driver.root().unwrap().id() == main.id())
  assert_true(r.focus() == r.graph.root.id())
}

///|
/// What has been changed by the app: the places of nodes, nodes in any other way, and ends of edges.
priv struct Touched {
  moved : Map[UInt64, Unit]
  other : Map[UInt64, Unit]
  edges : Map[UInt64, Unit]
}

///|
fn Touched::none() -> Touched {
  { moved: Map([]), other: Map([]), edges: Map([]), }
}

///|
fn Touched::add(self : Touched, was : Document, now : Document) -> Unit {
  for n in was.nodes() {
    // Where a drag shows it.
    let n = was.at(n.key)
    match now.node(n.key) {
      Some(m) if m == n => ()
      Some(m) if { ..m, x: n.x, y: n.y, } == n => self.moved[n.key] = ()
      _ => self.other[n.key] = ()
    }
  }
  for e in was.edges() {
    if !(now.edge(e.key) is Some(f) && f.from == e.from && f.to == e.to) {
      self.edges[e.key] = ()
    }
  }
}

///|
/// What the last frame showed, as a user sees it.
priv struct Screen {
  doc : Document
  line : String
  picks : Array[UInt64]
}

///|
fn Desk::screen(self : Desk) -> Screen raise {
  self.go()
  let doc = self.graph.doc.get()
  let is_picked = self.graph.marks.unwrap().node
  let picks = doc.nodes().map(n => n.key).filter(is_picked)
  { doc, line: self.line(), picks, }
}

///|
fn Document::says(self : Document, end : End) -> String {
  guard self.node(end.node) is Some(n) && n.port(end.port) is Some(p) else {
    return ""
  }
  "\{n.name}, \{if p.input { "input" } else { "output" }} \{p.name}"
}

///|
/// A change the app makes by itself.
fn Dice::change(self : Dice, d : Document) -> Document? {
  let nodes = d.nodes()
  let edges = d.edges()
  let node = nodes[self.roll(nodes.length())]
  let far = () => self.roll(200).to_double() - 100
  try {
    match self.roll(6) {
      0 => Some(d.apply(d.plan(Move([node.key], far(), far()))))
      1 if nodes.length() > 4 => Some(d.apply(d.plan(Remove([node.key], []))))
      2 => {
        let ports = node.ports
          .iter()
          .map(p => { ..p, at: p.at + 1, })
          .to_array()
        let after = { ..node, ports: ReadOnlyArray::from_array(ports), }
        Some(
          d.apply(
            Edit::new(nodes=[{ before: Some(node), after: Some(after), }]),
          ),
        )
      }
      _ if edges.is_empty() => None
      3 => Some(d.apply(d.plan(Remove([], [edges[0].key]))))
      4 => {
        let e = edges[self.roll(edges.length())]
        let to : End = { node: node.key, port: 1, }
        Some(d.apply(d.plan(Reconnect(e.key, e.from, to))))
      }
      _ => {
        let e = edges[self.roll(edges.length())]
        let after = { ..e, label: "\{e.label}.", }
        Some(
          d.apply(Edit::new(edges=[{ before: Some(e), after: Some(after), }])),
        )
      }
    }
  } catch {
    _ => None
  }
}

///|
/// A place where something may be: a node, a port, a handle, or anywhere. For an edge often a port.
fn Dice::place(self : Dice, r : Desk, draws : Bool) -> (Double, Double) {
  let doc = r.doc.peek()
  let nodes = doc.nodes()
  let n = nodes[self.roll(nodes.length())]
  match (if draws { 2 + self.roll(4) } else { self.roll(8) }) {
    0 | 1 => (n.x + 60, n.y + 50)
    2 | 3 | 4 if n.ports.length() > 0 =>
      n.port_point(n.ports[self.roll(n.ports.length())])
    5 if r.picked.peek().edges is [k, ..] && doc.route(k) is Some(route) =>
      route.handle(self.roll(2) == 0, HandleRoom / r.view.scale())
    _ => (self.roll(900).to_double(), self.roll(500).to_double())
  }
}

///|
/// Sends random input to an editor while the app changes its document. Gives how many edits there were.
fn wild(seed : Int32, steps : Int32) -> (Int32, Int32, Int32) raise {
  let dice : Dice = { at: seed.reinterpret_as_uint() * 7919 + 17, }
  let r = plain_desk()
  let mut screen = r.screen()
  // What the app has changed since the last frame, and since the frame of the press.
  let mut fresh = Touched::none()
  let mut held = Touched::none()
  let mut down = false
  let mut clicked = false
  let mut plain = false
  let mut draws = false
  let mut boxes = 0
  let mut at = (500.0, 300.0)
  let send = (phase : @engine.PointerPhase) => {
    r.driver.push_pointer(
      Float::from_double(at.0),
      Float::from_double(at.1),
      phase,
      mods=if dice.roll(3) == 0 { 0 } else { @engine.mod_alt },
    )
  }
  for _ in 0..<steps {
    let sent = r.sent.length()
    let picked = r.picked.peek()
    let mut shows = dice.roll(2) == 0
    let go = () => {
      let (x, y) = dice.place(r, draws)
      let k = r.view.scale()
      let (dx, dy) = r.view.offset()
      at = (
        (x * k + dx).clamp(min=1, max=999),
        (y * k + dy).clamp(min=1, max=599),
      )
    }
    match dice.roll(12) {
      0 | 1 | 2 | 3 | 4 if !down => {
        go()
        if !clicked {
          held = Touched::none()
          held.add(screen.doc, r.doc.peek())
        }
        let what = r.graph.hit_window(
          Float::from_double(at.0),
          Float::from_double(at.1),
        )
        send(Down)
        down = true
        plain = what is Some(OnPort(_)) && !clicked
        draws = clicked || what is Some(OnPort(_) | OnHandle(_, _))
      }
      0 | 1 | 2 => {
        go()
        send(Move)
        plain = false
      }
      3 | 4 => {
        if dice.roll(3) == 0 {
          go()
          plain = false
        }
        send(Up)
        down = false
        clicked = plain
        draws = plain
        // A press on a button near a port was none on the port.
        shows = shows || plain
      }
      5 | 6 =>
        if r.driver.push_scroll(
            Float::from_double(at.0),
            Float::from_double(at.1),
            0,
            Float::from_int(dice.roll(3) * 40 - 40),
            mods=if dice.roll(3) == 0 { @engine.mod_ctrl } else { 0 },
          ) {

        }
      7 | 8 =>
        if dice.change(r.doc.peek()) is Some(next) {
          fresh.add(r.doc.peek(), next)
          held.add(r.doc.peek(), next)
          r.doc.set(next)
          // Whether the edge that a click began is still there.
          shows = clicked
        }
      9 if dice.roll(4) == 0 => {
        r.driver.push_key(@signal.KeyInput::key(@engine.vk_escape)) |> ignore
        clicked = false
      }
      _ => ()
    }
    for i in sent..<r.sent.length() {
      let edit = r.sent[i].0
      for c in edit.nodes {
        let { key, x, y, .. } = c.after.unwrap()
        let n = screen.doc.node(key).unwrap()
        assert_true((n.x - x).abs() < 0.001 && (n.y - y).abs() < 0.001)
        assert_false(held.moved.contains(key) || held.other.contains(key))
      }
      for c in edit.edges {
        let e = c.after.unwrap()
        // The line named the end that was put there.
        let (to, stays) = if screen.line == screen.doc.says(e.to) {
          (e.to, e.from)
        } else {
          (e.from, e.to)
        }
        assert_eq(screen.line, screen.doc.says(to))
        assert_false(fresh.other.contains(to.node))
        assert_false(held.other.contains(stays.node))
        assert_false(held.edges.contains(e.key))
      }
    }
    if r.picked.peek() != picked && r.picked.peek().nodes.length() > 1 {
      boxes += 1
      assert_eq(
        r.picked.peek().nodes.copy()..sort(),
        screen.picks.filter(k => r.doc.peek().nodes.contains(k))..sort(),
      )
    }
    if shows {
      screen = r.screen()
      fresh = Touched::none()
      clicked = clicked && r.graph.accepted().gesture is Some(_)
      // A port that is named is at the pointer, wherever the view has gone.
      if (down || clicked) &&
        (screen.line.contains(", input ") || screen.line.contains(", output ")) &&
        !screen.line.contains("Connected") {
        let (x, y) = at_view(r.view, at.0, at.1)
        let near = GripReach / r.view.scale() + 0.001
        assert_true(
          screen.doc
          .nodes()
          .iter()
          .any(n => {
            let n = screen.doc.at(n.key)
            n.ports
            .iter()
            .any(p => {
              let (a, b) = n.port_point(p)
              @math.hypot(a - x, b - y) < near &&
              screen.doc.says({ node: n.key, port: p.key, }) == screen.line
            })
          }),
        )
      }
    }
  }
  let edges = r.sent.filter(s => !s.0.edges.is_empty()).length()
  (r.sent.length() - edges, edges, boxes)
}

///|
test "every edit is what the screen showed, whatever the app and the view do meanwhile" {
  let mut moves = 0
  let mut edges = 0
  let mut boxes = 0
  let from = @env.now()
  let mut seed = 0
  // More where they are fast.
  while seed < 30 || (seed < 1000 && @env.now() - from < 500) {
    errdefer println("seed \{seed}")
    let (a, b, c) = wild(seed, 300)
    moves += a
    edges += b
    boxes += c
    seed += 1
  }
  println("GRAPH \{seed} runs: \{moves} moves, \{edges} edges, \{boxes} frames")
  assert_true(moves > 50 && edges > 8 && boxes > 20)
}

///|
test "an editor can come later, with the state of the app" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  let sc = root.scope()
  let ui = @widgets.Ui::new(driver, sc)
  let keys : @signal.Signal[Array[UInt64]] = sc.signal([])
  let mut made = 0
  @signal.for_each_in(sc, root, () => keys.get(), (sc, key) => {
    let place = ui.new_box(sc, 0)
    node_editor(
      ui,
      sc,
      place,
      key,
      () => Document::new([], []) catch { _ => abort("empty") },
      @widgets.ZoomPan::new(sc),
      on_edit=(_, _) => None,
    )
    |> ignore
    made += 1
    place
  })
  let shaper = @engine.DeterministicMetricsShaper::new()
  for now in [[], [7UL], [7, 8], [8], [7]] {
    keys.set(now)
    driver.frame_ext(shaper, viewport_w=1000, viewport_h=600) |> ignore
  }
  assert_eq(made, 3)
}
