///|
priv struct Desk {
  driver : @signal.SceneDriver
  doc : @signal.Signal[Document]
  view : @widgets.ZoomPan
  graph : NodeGraph
  picked : @signal.Signal[Selection]
  sent : Array[(Edit, Bool)]
  /// What the app says to an edit.
  mut no : String?
  /// The keys the app has given to new edges.
  made : Array[UInt64]
  mut hand : Bool
  pressed : Array[UInt64]
}

///|
/// With `fields` a node holds a text field in place of a button.
fn desk(
  doc : Document,
  can_make~ : Bool = true,
  fields~ : Bool = false,
) -> Desk raise {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(
        @engine.MockPixelPort::new(),
        images=@engine.MockImagePort::new(),
      ),
    ),
  )
  let layout = @engine.LayoutStyle::default().with_w(Pt(1000)).with_h(Pt(600))
  let root = driver.mount_layered_root(1UL, layout~).unwrap()
  let sc = root.scope()
  let ui = @widgets.Ui::new(driver, sc)
  let doc = sc.signal(doc)
  let view = @widgets.ZoomPan::new(sc, min=0.02, loose=true, fitted=false)
  let picked = sc.signal(Selection::none())
  let sent = []
  let made = []
  let pressed = []
  let self_ : Ref[Desk?] = Ref(None)
  let make = (from : End, to : End) => {
    let key = 900UL + made.length().to_uint64()
    made.push(key)
    { ..Edge::new(key, (0, 0), (0, 0)), from, to, }
  }
  let graph = node_editor(
    ui,
    sc,
    root,
    2UL,
    () => doc.get(),
    view,
    on_edit=(e, repeats) => {
      sent.push((e, repeats))
      if self_.val is Some({ no: Some(reason), .. }) {
        return Some(reason)
      }
      doc.set(doc.peek().apply(e)) catch {
        _ => return Some("stale")
      }
      None
    },
    new_edge?=if can_make { Some(make) } else { None },
    selection=() => picked.get(),
    on_selection=s => picked.set(s),
    hand=() => self_.val is Some({ hand: true, .. }),
    build=(sc, parent, node) => {
      if fields {
        driver.mount_text_field(
          sc,
          parent,
          1000 + node().key,
          @signal.TextBuffer::new(sc),
          layout=@engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(24)),
        )
        |> ignore
        return
      }
      let button = ui.surface(
        sc,
        parent,
        layout=@engine.LayoutStyle::default().with_w(Pt(40)).with_h(Pt(20)),
      )
      driver.on_action(button, () => pressed.push(node().key)) |> ignore
      driver.scene().set_control_flags(button.id(), @engine.ctrl_focusable)
      |> ignore
    },
    layout~,
  )
  let r : Desk = {
    driver,
    doc,
    view,
    graph,
    picked,
    sent,
    no: None,
    made,
    hand: false,
    pressed,
  }
  self_.val = Some(r)
  r.go()
  r
}

///|
fn Desk::go(self : Desk) -> Unit raise {
  let shaper = @engine.DeterministicMetricsShaper::new()
  for _ in 0..<4 {
    assert_true(
      self.driver.frame_ext(shaper, viewport_w=1000, viewport_h=600)
      is (Staged(Accepted) | Unchanged),
    )
  }
}

///|
/// Sends the pointer to a point of the document, and shows a frame.
fn Desk::ptr(
  self : Desk,
  x : Double,
  y : Double,
  phase : @engine.PointerPhase,
  mods~ : UInt32 = 0,
  shows~ : Bool = true,
) -> Unit raise {
  let k = self.view.scale()
  let (dx, dy) = self.view.offset()
  self.driver.push_pointer(
    Float::from_double(x * k + dx),
    Float::from_double(y * k + dy),
    phase,
    mods~,
  )
  if shows {
    self.go()
  }
}

///|
fn Desk::drag(
  self : Desk,
  from : (Double, Double),
  to : (Double, Double),
  mods~ : UInt32 = 0,
) -> Unit raise {
  self.ptr(from.0, from.1, Down, mods~)
  self.ptr(to.0, to.1, Move, mods~)
  self.ptr(to.0, to.1, Up, mods~)
}

///|
fn Desk::tap(
  self : Desk,
  x : Double,
  y : Double,
  mods~ : UInt32 = 0,
) -> Unit raise {
  self.ptr(x, y, Down, mods~)
  self.ptr(x, y, Up, mods~)
}

///|
/// The line at the bottom.
fn Desk::line(self : Desk) -> String {
  let scene = self.driver.scene()
  let mut out = ""
  let stack = [self.graph.root.id()]
  while stack.pop() is Some(id) {
    if scene.text_of(id) is Some((t, _)) {
      out = t
      break
    }
    stack.append(scene.children_ids(id))
  }
  out
}

///|
fn Desk::spot(self : Desk, key : UInt64) -> (Double, Double) {
  let n = self.doc.peek().node(key).unwrap()
  (n.x, n.y)
}

///|
/// Two rows of nodes, a locked one, and a group with one in it. `box` nodes are 100 by 80 with an
/// output 3 and inputs 1 and 2.
fn plain_desk() -> Desk raise {
  desk(
    Document::new(
      [
        box(1, 100, 100),
        box(2, 400, 100),
        box(3, 700, 100),
        { ..box(4, 100, 300), locked: true, },
        group(5, 380, 280),
        box(6, 400, 300, parent=5),
      ],
      [Edge::new(10, (1, 3), (2, 1), line=Straight)],
    ),
  )
}

///|
test "a click selects, the modifiers toggle, and the empty canvas clears" {
  let r = plain_desk()
  r.tap(150, 160)
  assert_eq(r.picked.peek(), { nodes: [1], edges: [], })
  r.tap(450, 160, mods=@engine.mod_shift)
  assert_eq(r.picked.peek().nodes, [1, 2])
  r.tap(150, 160, mods=@engine.mod_shift)
  assert_eq(r.picked.peek().nodes, [2])
  let (x, y) = r.doc.peek().route(10).unwrap().middle()
  r.tap(x, y)
  assert_eq(r.picked.peek(), { nodes: [], edges: [10], })
  r.tap(900, 500)
  assert_eq(r.picked.peek(), Selection::none())
  // A widget has its click to itself.
  r.tap(110, 110)
  assert_eq(r.pressed, [1])
  assert_eq(r.picked.peek(), Selection::none())
  assert_true(r.sent.is_empty())
}

///|
/// How many nodes have the line of the selection around them.
fn Desk::ringed(self : Desk) -> Int32 {
  let scene = self.driver.scene()
  let accent = @widgets.Palette::light().accent
  let mut n = 0
  let ids = [self.graph.root.id()]
  while ids.pop() is Some(id) {
    ids.append(scene.children_ids(id))
    if scene.resolved_paint(id) is Some(p) && p.border_color == accent {
      n += 1
    }
  }
  n
}

///|
test "what is selected is drawn so, also while a frame goes over it" {
  let r = plain_desk()
  assert_eq(r.ringed(), 0)
  r.tap(150, 160)
  assert_eq(r.ringed(), 1)
  r.ptr(50, 50, Down)
  r.ptr(450, 150, Move)
  assert_eq(r.ringed(), 2)
  r.ptr(450, 150, Cancel)
  assert_eq(r.ringed(), 1)
}

///|
test "the drag of the editor is the only one of the canvas" {
  let r = plain_desk()
  let at = r.view.offset()
  r.ptr(900, 500, Down)
  r.ptr(860, 470, Move)
  r.ptr(860, 470, Up)
  assert_eq(r.view.offset(), at)
}

///|
test "a drag moves a node or the selection in one edit, and by what was shown" {
  let r = plain_desk()
  // Also from a widget, which is not clicked then.
  r.drag((110, 110), (158, 110))
  assert_true(r.pressed.is_empty())
  assert_eq(r.sent.length(), 1)
  // The node's edge stops at a line of the grid of 24.
  assert_eq(r.spot(1), (144, 100))
  r.picked.set({ nodes: [2, 5], edges: [], })
  r.drag((450, 160), (450, 260), mods=@engine.mod_alt)
  assert_eq(r.sent.length(), 2)
  assert_eq(r.spot(2), (400, 200))
  assert_eq(r.spot(6), (400, 400))
  assert_eq(r.line(), "3 nodes moved")
  // A release with other modifiers and at another place does what the last frame showed.
  r.ptr(750, 160, Down)
  r.ptr(761, 160, Move, mods=@engine.mod_alt)
  r.ptr(790, 170, Move, shows=false)
  r.ptr(800, 180, Up)
  assert_eq(r.spot(3), (711, 100))
  // Of a drag that was never shown nothing is done, and it is no click.
  r.picked.set(Selection::none())
  r.ptr(450, 260, Down)
  r.ptr(490, 260, Move, shows=false)
  r.ptr(490, 260, Up)
  assert_eq(r.sent.length(), 3)
  assert_eq(r.spot(2), (400, 200))
}

///|
test "a locked node in what is dragged holds all of it, and says why" {
  let r = plain_desk()
  r.picked.set({ nodes: [1, 4], edges: [], })
  r.ptr(150, 160, Down)
  r.ptr(250, 160, Move)
  assert_eq(r.line(), "The node is locked")
  assert_eq(r.graph.doc.get().node(1).unwrap().x, 100)
  r.ptr(250, 160, Up)
  assert_true(r.sent.is_empty())
  assert_eq(r.line(), "The node is locked")
  // The next press takes the words away.
  r.tap(900, 500)
  assert_eq(r.line(), "")
}

///|
test "Escape and a lost pointer leave everything as it was" {
  let r = plain_desk()
  for cancel in [true, false] {
    r.ptr(150, 160, Down)
    r.ptr(250, 200, Move)
    assert_true(r.graph.doc.get().node(1).unwrap().x > 180)
    if cancel {
      r.driver.push_key(@signal.KeyInput::key(@engine.vk_escape)) |> ignore
    } else {
      r.ptr(250, 200, Cancel)
    }
    r.go()
    assert_eq(r.graph.doc.get().node(1).unwrap().x, 100)
    r.ptr(250, 200, Up)
    assert_true(r.sent.is_empty())
  }
  // With nothing to give up Escape is left to what is around.
  assert_true(
    r.driver.push_key(@signal.KeyInput::key(@engine.vk_escape)) is Unhandled,
  )
}

///|
test "a frame on the canvas selects what it touches, and groups that lie in it" {
  let r = plain_desk()
  r.ptr(50, 50, Down)
  r.ptr(450, 150, Move)
  // Shown on the way, and given to the app at the end.
  assert_true(r.picked.peek().nodes.is_empty())
  r.ptr(450, 150, Up)
  assert_eq(r.picked.peek().nodes, [1, 2])
  r.drag((370, 270), (450, 320), mods=@engine.mod_shift)
  assert_eq(r.picked.peek().nodes, [1, 2, 6])
  r.drag((370, 270), (900, 590))
  assert_eq(r.picked.peek().nodes, [5, 6])
  r.hand = true
  let (x, _) = r.view.offset()
  r.driver.push_pointer(900, 550, Down)
  r.driver.push_pointer(860, 550, Move)
  r.driver.push_pointer(860, 550, Up)
  r.go()
  assert_eq(r.view.offset().0 - x, -40)
  assert_eq(r.picked.peek().nodes, [5, 6])
}

///|
/// Where a port is.
fn Desk::port(self : Desk, node : UInt64, port : UInt64) -> (Double, Double) {
  let n = self.doc.peek().node(node).unwrap()
  n.port_point(n.port(port).unwrap())
}

///|
test "a drag from port to port connects, either way round, with one key of the app" {
  let r = plain_desk()
  r.ptr(r.port(2, 3).0, r.port(2, 3).1, Down)
  // By way of ports that refuse, which the app is not asked for a key for.
  r.ptr(r.port(1, 3).0, r.port(1, 3).1, Move)
  assert_eq(r.line(), "Connect an output to an input")
  r.ptr(r.port(1, 1).0, r.port(1, 1).1, Move)
  assert_eq(r.line(), "This would close a circle")
  r.ptr(r.port(3, 1).0, r.port(3, 1).1, Move)
  assert_true(r.made.is_empty())
  r.ptr(r.port(3, 1).0, r.port(3, 1).1, Up)
  assert_eq(r.made, [900])
  assert_true(r.doc.peek().edge(900) == Some(Edge::new(900, (2, 3), (3, 1))))
  r.drag(r.port(3, 2), r.port(1, 3))
  assert_true(r.doc.peek().edge(901) == Some(Edge::new(901, (1, 3), (3, 2))))
  // On a port that refuses nothing is sent, and the reason stays. On nothing it just ends.
  let sent = r.sent.length()
  r.drag(r.port(3, 3), r.port(1, 1))
  assert_eq(r.line(), "This would close a circle")
  r.drag(r.port(3, 3), (900, 500))
  assert_eq(r.line(), "")
  assert_eq(r.sent.length(), sent)
  assert_eq(r.made.length(), 2)
}

///|
test "a full input gives its edge away, and so do the handles of a selected edge" {
  let r = plain_desk()
  // An input for one edge.
  r.drag(r.port(1, 3), r.port(2, 2))
  assert_eq(r.made.length(), 1)
  r.made.clear()
  r.sent.clear()
  r.drag(r.port(2, 2), r.port(3, 1))
  let e = r.doc.peek().edge(900).unwrap()
  assert_true(e.to == { node: 3, port: 1, } && e.from == { node: 1, port: 3, })
  assert_true(r.made.is_empty())
  r.picked.set({ nodes: [], edges: [10], })
  r.go()
  let route = r.doc.peek().route(10).unwrap()
  r.drag(route.handle(false, HandleRoom), r.port(3, 3))
  assert_true(r.doc.peek().edge(10).unwrap().from == { node: 3, port: 3, })
  assert_eq(r.sent.length(), 2)
}

///|
test "two clicks connect, the edge follows the pointer between them, and Escape ends it" {
  let r = plain_desk()
  let (x, y) = r.port(2, 3)
  r.tap(x, y)
  r.ptr(600, 300, Move)
  let k = (d : Desk) => {
    let s = d.driver.scene()
    let layers = s.children_ids(d.graph.content.id())
    let (x, y) = (
      Float::from_double(600.0 + d.view.offset().0),
      Float::from_double(300.0 + d.view.offset().1),
    )
    s.stroke_at(layers[layers.length() - 1], x, y, reach=2)
  }
  assert_true(k(r) is Some(_))
  r.tap(r.port(3, 1).0, r.port(3, 1).1)
  assert_true(r.doc.peek().edge(900) is Some(_))
  r.tap(x, y)
  assert_false(
    r.driver.push_key(@signal.KeyInput::key(@engine.vk_escape)) is Unhandled,
  )
  r.go()
  r.tap(r.port(3, 2).0, r.port(3, 2).1)
  assert_eq(r.doc.peek().edge_count(), 2)
}

///|
test "what the app refuses is dropped and its reason is shown" {
  let r = plain_desk()
  r.no = Some("Not today")
  r.drag((150, 160), (250, 160))
  assert_eq(r.sent.length(), 1)
  assert_eq(r.line(), "Not today")
  assert_eq(r.graph.doc.get().node(1).unwrap().x, 100)
}

///|
test "a document that changes under a drag ends it only when it touches what is dragged" {
  let r = plain_desk()
  let set = (a : Action) => r.doc.set(r.doc.peek().apply(r.doc.peek().plan(a)))
  r.ptr(150, 160, Down)
  r.ptr(246, 160, Move)
  set(Move([3], 0, 48))
  r.go()
  r.ptr(246, 160, Up)
  assert_eq(r.spot(1), (192, 100))
  r.ptr(450, 290, Down)
  r.ptr(450, 350, Move)
  // One more in the group that is dragged.
  set(Reparent([3], Some(5)))
  r.go()
  assert_eq(r.line(), "The graph has changed")
  let sent = r.sent.length()
  r.ptr(450, 350, Up)
  assert_eq(r.sent.length(), sent)
}

///|
test "a port under another node cannot be taken, and none that is not drawn" {
  let r = desk(Document::new([box(1, 100, 100), box(2, 160, 90)], []))
  let at = (node : UInt64) => {
    let (x, y) = r.port(node, 3)
    let k = r.view.scale()
    let (dx, dy) = r.view.offset()
    r.graph.hit_window(
      Float::from_double(x * k + dx),
      Float::from_double(y * k + dy),
    )
  }
  assert_eq(at(1), Some(OnNode(2)))
  assert_eq(at(2), Some(OnPort({ node: 2, port: 3, })))
  r.view.zoom_to(0.39)
  r.go()
  assert_false(at(2) is Some(OnPort(_)))
}

///|
test "at the edge of the viewport a drag scrolls, also while the pointer moves" {
  let r = plain_desk()
  let mut now = 0UL
  let tick = () => {
    now += 20_000_000UL
    r.driver.set_frame_time_ns(now)
    r.go()
  }
  tick()
  r.ptr(150, 160, Down)
  r.driver.push_pointer(500, 160, Move)
  tick()
  let before = r.view.offset().0
  for i in 0..<10 {
    r.driver.push_pointer(985 + Float::from_int(i), 160, Move)
    tick()
  }
  assert_true(r.view.offset().0 < before - 60)
  let there = r.graph.doc.get().node(1).unwrap().x
  r.driver.push_pointer(994, 160, Up)
  tick()
  assert_eq(r.spot(1).0, there)
  assert_true(there > 900)
  // It rests once the drag is over.
  tick()
  let after = r.view.offset().0
  tick()
  assert_eq(r.view.offset().0, after)
}

///|
test "a drag of all 5,000 nodes, or of every second of 1,000, makes only what is in view" {
  for every in [1, 2] {
    let doc = large(count=if every == 1 { 5000 } else { 1000 })
    let r = desk(doc)
    r.view.zoom_to(0.3)
    r.go()
    let scene = r.driver.scene()
    let keys = doc
      .nodes()
      .map(n => n.key)
      .filter(k => k % every.to_uint64() == 0)
    r.picked.set({ nodes: keys, edges: [], })
    r.go()
    let before = scene.live_node_count()
    let at = doc
      .nodes_at(
        around(
          500 / 0.3 - r.view.offset().0 / 0.3,
          300 / 0.3 - r.view.offset().1 / 0.3,
          300,
        ),
      )
      .iter()
      .find_first(n => n.key % every.to_uint64() == 0)
      .unwrap()
    let shaper = @engine.DeterministicMetricsShaper::new()
    r.ptr(at.x + 80, at.y + 60, Down)
    let mut dx = 20.0
    let step = () => {
      dx += 4
      r.ptr(at.x + 80 + dx, at.y + 60, Move, mods=@engine.mod_alt, shows=false) catch {
        _ => ()
      }
      r.driver.frame_ext(shaper, viewport_w=1000, viewport_h=600) |> ignore
    }
    time("drag \{keys.length()} nodes, first step", 1, step)
    time("drag \{keys.length()} nodes, a step", 5, step)
    r.go()
    assert_true(scene.live_node_count() < before + 200)
    assert_true(r.graph.doc.get().at(at.key).x > at.x + 30)
    r.ptr(at.x + 80 + dx, at.y + 60, Up)
    assert_eq(r.sent.length(), 1)
    assert_eq(r.sent[0].0.nodes.length(), keys.length())
  }
}
