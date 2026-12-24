///|
/// A `node_graph` in which the user selects, moves and connects. The app owns the document: each
/// gesture ends in at most one `on_edit`, which writes the document after the edit
/// (`Document::apply`) and gives `None`, or a reason to refuse it. The flag is true for the repeats of
/// a held key. What a drag shows before that is the widget's own, and Escape takes it back.
///
/// A drag moves a node, or all selected ones if it is one of them, joins two ports, or selects with a
/// frame on the empty canvas, which it pans while `hand` is true. A click on a port begins an edge and
/// one on a second port ends it. A selected edge has a handle near each end that takes it to another
/// port. Nodes stop at the lines of `grid`, unless Alt is held.
///
/// The canvas is one stop for Tab, and the keyboard has a cursor in it: the arrows go to the next node
/// that way, with Shift they select it too, N and P go through all nodes and `[` and `]` through the
/// edges of the node, Space selects, Alt and the arrows move what is selected, Delete removes it, C
/// lists the ports to connect to, and Enter goes to the widgets in the node, where Tab stays until
/// Escape. Several steps of a held key are one to undo with `Edit::merge`.
///
/// The list is a layer, so the driver needs a layered root (`mount_layered_root`), and `key` is one that
/// no other editor has. Otherwise the function aborts.
///
/// `new_edge` makes the edge between an output and an input, with a key that is not in use. It is asked
/// once when the edge is made; without it only edges that are there can be changed. `selection` is a
/// tracked read of what is selected and `on_selection` hears what the user selects; without the first
/// the widget keeps it. The rest is as in `node_graph`.
pub fn node_editor(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  source : () -> Document,
  view : @widgets.ZoomPan,
  on_edit~ : (Edit, Bool) -> String?,
  new_edge? : (End, End) -> Edge,
  selection? : () -> Selection,
  on_selection~ : (Selection) -> Unit = _ => (),
  hand~ : () -> Bool = () => false,
  build? : (@signal.Scope, @signal.NodeHandle, () -> Node) -> Unit,
  grid~ : Double = 24,
  label? : () -> String,
  words~ : Words = Words::english(),
  edit_words~ : EditWords = EditWords::english(),
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> NodeGraph {
  let doc = sc.memo(source)
  let gesture : @signal.Signal[Gesture?] = sc.signal(None)
  let pointer : @signal.Signal[Pointer] = sc.signal({
    x: 0,
    y: 0,
    free: false,
    over: false,
    down: false,
  })
  let own = sc.signal(Selection::none())
  let raw = selection.unwrap_or(() => own.get())
  // The graph knows how far its view can move, and is made below.
  let mover = Ref(() => view)
  let to = () => {
    let { x, y, .. } = pointer.get()
    at_view((mover.val)(), x, y)
  }
  let hold = sc.memo(() => Hold::new(gesture.get(), doc.get()))
  let chosen = sc.memo(() => {
    let { gesture, doc, .. } = hold.get()
    let all = match gesture {
      Some(Boxing(base, from)) => doc.framed(base, frame_area(from, to()))
      _ => raw()
    }
    let seen = (keys : Array[UInt64], is_there : (UInt64) -> Bool) => {
      let out = Map([])
      for k in keys {
        if is_there(k) {
          out[k] = ()
        }
      }
      out
    }
    let nodes = seen(all.nodes, k => doc.nodes.contains(k))
    let edges = seen(all.edges, k => doc.edges.contains(k))
    let all : Selection = {
      nodes: nodes.keys().to_array(),
      edges: edges.keys().to_array(),
    }
    ({ all, nodes, edges, } : Chosen)
  })
  let target = sc.memo(() => {
    guard hold.get() is { gesture: Some(Drawing(d)), doc, .. } &&
      pointer.get().over else {
      return None
    }
    let (x, y) = to()
    let k = (mover.val)().scale()
    match doc.grip_at(x, y, k, doc.node_at(x, y), Map([])) {
      Some(OnPort(end)) if end != d.fixed => Some(end)
      _ => None
    }
  })
  // The rules are asked once for each port the pointer comes to.
  let problem = sc.memo(() => {
    guard hold.get().gesture is Some(Drawing(d)) && target.get() is Some(end) else {
      return None
    }
    d.problem(doc.get(), end)
  })
  let shown = sc.memo(() => {
    let hold = hold.get()
    let chosen = chosen.get()
    let at = match hold.gesture {
      Some(Moving(_) | Boxing(_) | Drawing(_)) => to()
      _ => (0.0, 0.0)
    }
    let near = if hold.gesture is Some(Moving(_)) && !pointer.get().free {
      6.0 / (mover.val)().scale()
    } else {
      0.0
    }
    {
      doc: hold.moved(at, grid, near),
      gesture: hold.gesture,
      to: at,
      target: target.get(),
      problem: problem.get(),
      picks: chosen.all,
      grips: if hold.gesture is None {
        chosen.edges
      } else {
        Map([])
      },
    }
  })
  let cursor : @signal.Signal[Cursor?] = sc.signal(None)
  let focus : @signal.Signal[UInt64?] = sc.signal(None)
  let here = sc.memo(() => {
    let at = match focus.get() {
      Some(node) => Some({ node, edge: None, })
      None => cursor.get()
    }
    at.map(c => c.on(doc.get())).unwrap_or(None)
  })
  let inside = Map([])
  let graph = mount(
    ui,
    sc,
    parent,
    key,
    () => shown.get(),
    view,
    build,
    grid,
    label,
    words,
    layout,
    marks={
      node: k => chosen.get().nodes.contains(k),
      edge: k => chosen.get().edges.contains(k),
      cursor: () => here.get().map(c => c.node),
      inside,
      focus,
    },
  )
  mover.val = graph.view
  ui.driver.set_ax_role(graph.root, Some(ListBox)) |> ignore
  let ed : Editor = {
    ui,
    graph,
    doc: () => doc.peek(),
    submit: on_edit,
    new_edge,
    hand,
    grid,
    words: edit_words,
    chosen,
    select: next => {
      if next != chosen.peek().all {
        if selection is None {
          own.set(next)
        }
        on_selection(next)
      }
    },
    gesture,
    pointer,
    hold,
    shown,
    note: sc.signal({ text: "", bad: false, turn: 0, }),
    press: None,
    cursor,
    here,
    place: None,
    pointed: sc.signal(false),
    again: false,
    run: None,
    inside,
    ports: sc.signal({
      title: "",
      starts: [],
      draft: None,
      ends: [],
      items: [],
    }),
    list: sc.signal(@widgets.CommandPaletteModel::closed()),
  }
  // The app took away what was held.
  sc.effect(() => {
    guard hold.get().ended is Some(p) else { return }
    sc
    .graph()
    .untrack(() => {
      gesture.set(None)
      ed.refuse(p)
    })
  })
  let focused = ui.driver.watch_focus(graph.root)
  sc.effect(() => if !focused() { ed.pointed.set_if_changed(false) |> ignore })
  ui.strokes(sc, graph.content, () => {
    let out = if focused() && !ed.pointed.get() { ed.ring() } else { [] }
    out.append(ed.overlay())
    out
  })
  |> ignore
  ed.status(sc)
  ed.pointer(sc)
  ed.keys()
  let listed = ui.command_palette(
    sc,
    key ^ 0x4E47_434F_4E4E,
    ed.list,
    () => ed.ports.get().items,
    i => ed.choose(i.reinterpret_as_int()),
    title=() => ed.ports.get().title,
    placeholder=edit_words.find,
    empty_text=() => edit_words.nothing,
  )
  if !listed {
    abort("node_editor needs a layered root and a key of its own")
  }
  graph
}

///|
fn Route::traced(
  self : Route,
  width : Double,
  color : @nb.Color,
) -> Array[@engine.Stroke] {
  [..self.curves.map(c => inked(c, width, color))]
}

///|
/// Lines `w` thick around `b`.
fn framed(b : Box, w : Double, color : @nb.Color) -> Array[@engine.Stroke] {
  let line = (x0, y0, x1, y1) => {
    @engine.Stroke::line(x0, y0, x1, y1, width=w, color~)
  }
  [
    line(b.x0, b.y0, b.x1, b.y0),
    line(b.x0, b.y1, b.x1, b.y1),
    line(b.x0, b.y0, b.x0, b.y1),
    line(b.x1, b.y0, b.x1, b.y1),
  ]
}

///|
/// What an editor draws over the graph: the frame, the edge that is drawn, and the handles.
fn Editor::overlay(self : Editor) -> Array[@engine.Stroke] {
  let p = self.ui.palette.get()
  let scale = () => (self.graph.view)().scale()
  let out = []
  let dot = (at : (Double, Double), sizes : Array[(Double, @nb.Color)]) => {
    for size in sizes {
      let (width, color) = size
      out.push(
        @engine.Stroke::line(at.0, at.1, at.0, at.1, width~, color~).round_ends(),
      )
    }
  }
  let shown = self.shown.get()
  match shown.gesture {
    Some(Boxing(_, from)) => {
      let { x0, y0, x1, y1, } as area = frame_area(from, shown.to)
      let y = (y0 + y1) * 0.5
      let color = p.accent.with_opacity(0.12)
      out.push(@engine.Stroke::line(x0, y, x1, y, width=y1 - y0, color~))
      out.append(framed(area, 1 / scale(), p.accent))
    }
    Some(Drawing(d)) => {
      let color = if shown.problem is Some(_) { p.text_error } else { p.accent }
      if d.sketch(shown) is Some(route) {
        out.append(route.traced(EdgeWidth.max(EdgeWidth / scale()), color))
      }
      if shown.target is Some(end) && shown.doc.end_at(end) is Some(at) {
        let room = PortDot + 6
        dot((at.x, at.y), [(room, color), (PortDot, p.bg_elevated), (7, color)])
      }
    }
    _ => ()
  }
  if !shown.grips.is_empty() &&
    (self.graph.look)() is Some({ detail: true, area, .. }) {
    let doc = shown.doc
    let k = scale()
    for e in doc.edges_at(area) {
      if shown.grips.contains(e.key) {
        let route = doc.run(e)
        for input in [false, true] {
          let at = route.handle(input, HandleRoom / k)
          dot(at, [(11 / k, p.accent), (7 / k, p.bg_elevated)])
        }
      }
    }
  }
  out
}

///|
fn Document::end_at(self : Document, end : End) -> RouteEnd? {
  guard self.node(end.node) is Some(n) && n.port(end.port) is Some(p) else {
    return None
  }
  Some(RouteEnd::of(n, p, 0))
}

///|
/// The way of the edge that is drawn, to the port it would end at or to the pointer. That is at a
/// node which is not in the document, and the edge says so too.
fn Draft::sketch(self : Draft, shown : Shown) -> Route? {
  let doc = shown.doc
  guard doc.end_at(self.fixed) is Some(fixed) else { return None }
  let target : End = match shown.target {
    Some(end) => end
    None => { node: unused(k => doc.nodes.contains(k)), port: 0, }
  }
  let loose = match doc.end_at(target) {
    Some(end) => end
    None => {
      let (x, y) = shown.to
      let side : Side = match fixed.side {
        Left => Right
        Right => Left
        Top => Bottom
        Bottom => Top
      }
      { x, y, side, top: y, middle: x, lane: 0, node: target.node, }
    }
  }
  let edge = self.to(doc, target)
  Some(
    if self.input {
      doc.way(edge, fixed, loose)
    } else {
      doc.way(edge, loose, fixed)
    },
  )
}

///|
/// One line in the bottom left corner with what was done or refused last.
fn Editor::status(self : Editor, sc : @signal.Scope) -> Unit {
  let ui = self.ui
  let root = self.graph.root
  let note = sc.memo(() => self.line())
  let room = ui.driver.watch_layout(root)
  let row = ui.new_box(sc, 0)
  root.append(row) |> ignore
  placed(ui, row, () => (8, -32, (room().w.to_double() - 16).max(0), 24), layout=() => {
    ..@engine.LayoutStyle::default(),
    direction: Row,
  })
  let plate = ui.surface(
    sc,
    row,
    layout={
      ..@engine.LayoutStyle::default(),
      direction: Row,
      align_items: Center,
      pad_l: 8,
      pad_r: 8,
    },
    paint=p => {
      ..@engine.PaintStyle::default(),
      bg: if note.get().text == "" {
        @nb.Color::transparent()
      } else {
        p.bg_elevated
      },
      radius: @nb.Corners::all(4),
    },
  )
  let line = ui.text(
    sc,
    plate,
    () => note.get().text,
    size=12,
    color=p => if note.get().bad { p.text_error } else { p.text_primary },
    format=@engine.TextFormat::new(max_lines=1, ellipsis=true),
  )
  ui.driver.set_ax_role(line, Some(Status)) |> ignore
  sc.effect(() => {
    let { text, turn, .. } = note.get()
    let label = if text == "" { "" } else { text + "\u{a0}".repeat(turn) }
    ui.driver.set_ax_label(line, label) |> ignore
  })
}

///|
/// Within this many points of an edge of the viewport a drag scrolls, by `ScrollStep` in each frame.
const ScrollRoom : Double = 24

///|
const ScrollStep : Double = 12

///|
fn Editor::pointer(self : Editor, sc : @signal.Scope) -> Unit {
  let driver = self.ui.driver
  let root = self.graph.root
  // In place of the drag and the cursor of `zoom_pan`: a node keeps the last one it got.
  driver.on_drag(root, touch_x=true, touch_y=true, e => {
    match e.phase {
      Down => self.down(e)
      Move => self.drag(e)
      Up => self.up(e)
      Cancel => {
        self.follow(e)
        self.press = None
        self.drop()
      }
    }
  })
  |> ignore
  driver.bind_cursor(root, at => {
    self.cursor((at.x - at.rect.x).to_double(), (at.y - at.rect.y).to_double())
  })
  |> ignore
  let hover = driver.watch_pointer(root)
  sc.effect(() => {
    let at = hover()
    let was = self.pointer.peek()
    if self.gesture.peek() is Some(Drawing(_)) && !was.down {
      self.pointer.set_if_changed(
        match at {
          Some((x, y)) =>
            { ..was, x: x.to_double(), y: y.to_double(), over: true, }
          None => { ..was, over: false, }
        },
      )
      |> ignore
    }
  })
  let room = driver.watch_layout(root)
  let speed = () => {
    let r = room()
    let one = (at : Double, size : Double) => {
      if at < ScrollRoom {
        ScrollStep
      } else if at > size - ScrollRoom {
        -ScrollStep
      } else {
        0
      }
    }
    match self.hold.get().gesture {
      Some(Panning | Held) | None => (0.0, 0.0)
      _ => {
        let { x, y, down, .. } = self.pointer.get()
        guard down else { return (0.0, 0.0) }
        (one(x, r.w.to_double()), one(y, r.h.to_double()))
      }
    }
  }
  let timer = driver.timer(sc, () => {
    let (dx, dy) = sc.graph().untrack(speed)
    (self.graph.view)().pan_by(dx, dy) |> ignore
  })
  // Each step moves the view, which asks for the next one.
  sc.effect(() => {
    (self.graph.view)().offset() |> ignore
    if speed() == (0.0, 0.0) {
      timer.stop()
    } else if !timer.is_pending() {
      timer.start(17)
    }
  })
}

///|
/// Gives up the gesture. Nothing was written.
fn Editor::drop(self : Editor) -> Unit {
  self.gesture.set(None)
  self.say("")
}

///|
fn Editor::cursor(self : Editor, x : Double, y : Double) -> @signal.CursorKind? {
  match self.graph.accepted() {
    { gesture: Some(Held), .. } | { problem: Some(_), .. } =>
      return Some(NotAllowed)
    { gesture: Some(Moving(_) | Panning), .. } => return Some(ClosedHand)
    { gesture: Some(_), .. } => return Some(Crosshair)
    _ => ()
  }
  match self.hit(x, y) {
    Some(OnPort(_)) => Some(Crosshair)
    Some(OnHandle(_, _)) => Some(OpenHand)
    None if (self.hand)() => Some(OpenHand)
    _ => None
  }
}
