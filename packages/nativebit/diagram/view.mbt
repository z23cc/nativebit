///|
/// What a diagram tells assistive technology.
pub(all) enum Said {
  /// A whole flowchart.
  Flowchart(nodes~ : Int32, links~ : Int32)
  /// A whole state diagram. Its states are those with a name.
  States(states~ : Int32, transitions~ : Int32)
  Classes(Int32, Int32)
  Entities(Int32, Int32)
  /// What a state without a name is called, by its word: `start`, `end`, `choice`, `fork` or `join`.
  Mark(String)
  /// A node or a state, and its links but for those that only lead to it.
  Node(String, Array[NodeLink])
  /// A whole sequence diagram.
  Sequence(participants~ : Int32, messages~ : Int32)
  /// Who sends a message, and the message with who gets it.
  Message(String, NodeLink)
  /// Whom or what a note is for, and its text.
  Note(Array[String], String)
  /// A frame around messages or the next part of one: its word in Mermaid, such as `loop` or `else`,
  /// and its condition.
  Frame(String, String)
  /// A whole pie chart.
  Pie(slices~ : Int32)
  /// One part of a pie chart: its name, its value and its share in percent.
  Slice(String, Double, Double)
  /// A whole Gantt chart.
  Gantt(sections~ : Int32, tasks~ : Int32)
  /// A whole timeline.
  Timeline(periods~ : Int32)
  /// A whole user journey.
  Journey(tasks~ : Int32)
  /// A whole mindmap.
  Mindmap(nodes~ : Int32)
  /// A whole git graph.
  Git(commits~ : Int32, branches~ : Int32)
  /// A whole quadrant chart.
  Quadrant(points~ : Int32)
  /// A whole xy chart.
  Xy(series~ : Int32, points~ : Int32)
  /// A whole Sankey diagram.
  Sankey(nodes~ : Int32, links~ : Int32)
  /// A whole block diagram.
  Blocks(blocks~ : Int32, links~ : Int32)
  /// A whole requirement diagram.
  Requirements(items~ : Int32, relations~ : Int32)
  /// A whole C4 diagram.
  C4(elements~ : Int32, relations~ : Int32)
  /// A task or a point in time of a Gantt chart, from one day to another, or on one day when
  /// the second day is "".
  Dated(String, String, String)
  /// A time of a timeline, with its events.
  Period(String, Array[String])
  /// A task of a user journey, with its score and who takes part.
  Scored(String, Int32, Array[String])
  /// A commit of a git graph, on its branch.
  Commit(String, String)
  /// A commit that a git graph cherry-picks: its own name, the one it comes from, its branch.
  Picked(String, String, String)
  /// A point of a quadrant chart, with its two numbers as they stand in the source.
  Point(String, String, String)
  /// A row of an xy chart: bars or a line, its number, its name in the source (or ""),
  /// and its values.
  Row(Bool, Int32, String, Array[String])
}

///|
/// A link as one of its nodes has it, or a message as its sender has it.
pub(all) struct NodeLink {
  /// The node at its other end, or who gets the message.
  node : String
  /// Its text, or "".
  label : String
  way : LinkWay
}

///|
/// Which way a link leads.
pub(all) enum LinkWay {
  /// To the other node.
  To
  /// To both. The other node has the link, too.
  Both
  /// Nowhere: it has no mark at its ends. The other node has it, too.
  Plain
}

///|
fn in_english(said : Said) -> String {
  let count = fn(n : Int32, one : String, many : String) {
    n.to_string() + " " + (if n == 1 { one } else { many })
  }
  match said {
    Flowchart(nodes~, links~) => "Flowchart, \{nodes} nodes, \{links} links"
    States(states~, transitions~) =>
      "State diagram, \{states} states, \{transitions} transitions"
    Classes(n, m) =>
      "Class diagram, " +
      count(n, "class", "classes") +
      ", " +
      count(m, "relation", "relations")
    Entities(n, m) =>
      "ER diagram, " +
      count(n, "entity", "entities") +
      ", " +
      count(m, "relation", "relations")
    Mark(word) => word
    Node(name, links) => name + links.map(NodeLink::in_english).join(",")
    Sequence(participants~, messages~) =>
      "Sequence diagram, \{participants} participants, \{messages} messages"
    Message(from, link) => from + link.in_english()
    Note(names, text) => "Note, \{names.join(", ")}: \{text}"
    Frame(kind, text) => if text == "" { kind } else { "\{kind}: \{text}" }
    Pie(slices~) => "Pie chart, \{slices} slices"
    Slice(name, value, share) =>
      "\{name}: \{show_number(value)}, \{show_number(share)}%"
    Gantt(sections~, tasks~) =>
      "Gantt chart, \{sections} sections, \{tasks} tasks"
    Timeline(periods~) => "Timeline, \{periods} times"
    Journey(tasks~) => "User journey, \{tasks} tasks"
    Mindmap(nodes~) => "Mindmap, \{nodes} nodes"
    Git(commits~, branches~) =>
      "Git graph, \{commits} commits, \{branches} branches"
    Quadrant(points~) => "Quadrant chart, \{points} points"
    Xy(series~, points~) => "XY chart, \{series} rows, \{points} points"
    Sankey(nodes~, links~) =>
      "Sankey diagram, \{count(nodes, "node", "nodes")}, \{count(links, "link", "links")}"
    Blocks(blocks~, links~) =>
      "Block diagram, \{count(blocks, "block", "blocks")}, \{count(links, "link", "links")}"
    Requirements(items~, relations~) =>
      "Requirement diagram, \{count(items, "item", "items")}, \{count(relations, "relation", "relations")}"
    C4(elements~, relations~) =>
      "C4 diagram, \{count(elements, "element", "elements")}, \{count(relations, "relation", "relations")}"
    Dated(name, from, to) =>
      if to == "" {
        "\{name}, \{from}"
      } else {
        "\{name}, \{from} to \{to}"
      }
    Period(name, events) => "\{name}: \{events.join(", ")}"
    Scored(name, score, who) =>
      "\{name}: score \{score}" +
      (if who.is_empty() { "" } else { " (\{who.join(", ")})" })
    Commit(id, branch) => "\{id} on \{branch}"
    Picked(id, from, branch) =>
      "\{id} cherry-picked from \{from} onto \{branch}"
    Point(name, x, y) => "\{name}: [\{x}, \{y}]"
    Row(bar, n, title, values) =>
      (if title != "" {
        title
      } else if bar {
        "bar " + n.to_string()
      } else {
        "line " + n.to_string()
      }) +
      ": " +
      values.join(", ")
  }
}

///|
fn NodeLink::in_english(self : NodeLink) -> String {
  let { node, label, way, } = self
  let mark = match way {
    To => "→"
    Both => "↔"
    Plain => "–"
  }
  " \{mark} \{node}" + (if label == "" { "" } else { ": \{label}" })
}

///|
/// Shows the diagrams of a text view: pass it as `fence` to `Ui::text_view`.
///
/// A code block whose language is `mermaid` shows as a diagram. One that this package cannot show
/// whole stays a code block. `say` gives the words for assistive technology, in English without it.
/// With on_link, HTTP, HTTPS and mailto destinations in flowcharts are interactive.
pub fn markdown(
  on_link? : (@markdown.Link) -> Unit,
  say~ : (Said) -> String = in_english,
) -> (@markdown.CodeBlock) -> @widgets.ShowFence? {
  block => {
    guard block.language == "mermaid" else { return None }
    try {
      let reader = Reader::new(block.code)
      let mut styles = Styles::new()
      let diagram = if reader.has("sequenceDiagram") {
        read_sequence(reader).diagram(say)
      } else if reader.has("stateDiagram") {
        let g = read_states(reader)
        styles = g.styles
        g.diagram(say, states=true)
      } else if reader.has("erDiagram") {
        let g = read_er(reader)
        styles = g.styles
        g.diagram(say, kind="er")
      } else if reader.has("classDiagram") {
        let g = read_classes(reader)
        styles = g.styles
        g.diagram(say, kind="class")
      } else if reader.has("pie") {
        read_pie(reader).diagram(say)
      } else if reader.has("gantt") {
        read_gantt(reader).diagram(say)
      } else if reader.has("timeline") {
        read_timeline(reader).diagram(say)
      } else if reader.has("journey") {
        read_journey(reader).diagram(say)
      } else if reader.has("mindmap") {
        read_mindmap(block.code).diagram(say)
      } else if reader.has("gitGraph") {
        read_git(reader).diagram(say)
      } else if reader.has("quadrantChart") {
        read_quadrant(reader).diagram(say)
      } else if reader.has("xychart") {
        read_xy(reader).diagram(say)
      } else if reader.has("sankey") {
        read_sankey(reader).diagram(say)
      } else if is_block_header(reader) {
        let b = read_block(reader)
        styles = b.styles
        b.diagram(say)
      } else if is_req_header(reader) {
        let g = read_requirements(reader)
        styles = g.styles
        g.diagram(say, kind="req")
      } else if c4_header_of(reader) is Some(_) {
        let g = read_c4(reader)
        styles = g.styles
        g.diagram(say, kind="c4")
      } else {
        let g = read_flowchart(reader)
        styles = g.styles
        g.diagram(say)
      }
      let first = (diagram.place)(diagram.texts.map(guess_size))
      Some((ui, sc, parent, width) => {
        diagram.show(first, ui, sc, parent, width, styles, on_link)
      })
    } catch {
      Refused => None
    }
  }
}

///|
/// A text in a diagram.
priv struct Label {
  text : String
  size : Float
  muted : Bool
  /// It wraps at this width.
  width : Double
  /// What it is called, or "" where another text tells of it.
  said : String
  /// The group it is in, or -1.
  within : Int32
}

///|
/// A group for assistive technology, around texts that follow each other. They come in the order of
/// their groups.
priv struct Group {
  said : String
  /// The group it is in, or -1.
  within : Int32
  /// The box that shows it.
  box : Int32
}

///|
priv struct Placed {
  width : Double
  height : Double
  boxes : Array[Box]
  /// The middle of each text.
  middles : Array[(Double, Double)]
  strokes : (@widgets.Palette) -> Array[@engine.Stroke]
  /// Bands, grid lines and connecting lines, in this order below the boxes.
  behind : (@widgets.Palette) -> Array[@engine.Stroke]
}

///|
/// A diagram before its texts are measured. Its boxes lie below its strokes, and those below its
/// texts.
priv struct Diagram {
  said : String
  texts : Array[Label]
  groups : Array[Group]
  paints : Array[(@widgets.Palette, Box) -> @engine.PaintStyle]
  /// Lays it out for the size of each text. It is `Refused` for all sizes or for none.
  place : (Array[(Double, Double)]) -> Placed raise Refused
}

///|
let label_width : Double = 200

///|
let line_height : Float = 1.4

///|
/// About how large a text is, before anything is laid out.
fn guess_size(label : Label) -> (Double, Double) {
  let mut width = 0.0
  let mut lines = 0.0
  for line in label.text.split("\n") {
    let mut w = 0.0
    for c in line {
      w += if c.to_int() >= 0x1100 { 1.0 } else { 0.56 }
    }
    w *= label.size.to_double()
    lines += (w / label.width).ceil().max(1)
    width = width.max(w.min(label.width))
  }
  (width, lines * (label.size * line_height).to_double())
}

///|
fn ink_lum(c : @nb.Color) -> Double {
  let f = (v : Int32) => {
    let s = v.to_double() / 255
    if s <= 0.03928 {
      s / 12.92
    } else {
      @math.pow((s + 0.055) / 1.055, 2.4)
    }
  }
  0.2126 * f(c.r()) + 0.7152 * f(c.g()) + 0.0722 * f(c.b())
}

///|
fn ink_contrast(a : @nb.Color, b : @nb.Color) -> Double {
  let (hi, lo) = if ink_lum(a) > ink_lum(b) {
    (ink_lum(a), ink_lum(b))
  } else {
    (ink_lum(b), ink_lum(a))
  }
  (hi + 0.05) / (lo + 0.05)
}

///|
/// The word colour on a filled shape: whichever of the surface and the primary ink reads
/// better against the fill.
fn ink_on(p : @widgets.Palette, fill : @nb.Color) -> @nb.Color {
  if ink_contrast(p.bg_surface, fill) >= ink_contrast(p.text_primary, fill) {
    p.bg_surface
  } else {
    p.text_primary
  }
}

///|
/// The fill under the middle of text `i`, if any.
fn Diagram::fill_at(
  self : Diagram,
  all : Placed,
  i : Int32,
  p : @widgets.Palette,
) -> @nb.Color? {
  guard i < all.middles.length() else { return None }
  let (mx0, my0) = all.middles[i]
  let within = self.texts[i].within
  let (mx, my) = if within >= 0 {
    let b = all.boxes[self.groups[within].box]
    (mx0 + b.x, my0 + b.y)
  } else {
    (mx0, my0)
  }
  for j, b in all.boxes {
    if mx > b.x && mx < b.x + b.w && my > b.y && my < b.y + b.h {
      let bg = self.paints[j](p, b).bg
      if bg.a() > 0 {
        return Some(bg)
      }
    }
  }
  None
}

///|
/// Adds the diagram to `parent`, for a view of this width: at its own size, down to 80 % of it where
/// that helps, and below that as wide as it is.
fn Diagram::show(
  self : Diagram,
  first : Placed,
  ui : @widgets.Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  width : () -> Float,
  styles : Styles,
  on_link : ((@markdown.Link) -> Unit)?,
) -> Unit {
  let scene = ui.driver.scene()
  let fixed = {
    ..@engine.LayoutStyle::default(),
    flex_shrink: 0.0,
    align_self: Start,
  }
  let placed = sc.signal(first)
  let holder = ui.surface(sc, parent, layout=fixed)
  ui.driver.set_ax_role(holder, Some(Group)) |> ignore
  ui.driver.set_ax_label(holder, self.said) |> ignore
  // The texts are measured in a width of their own, not in the one that the diagram had before.
  let sheet = ui.surface(sc, holder, layout=fixed.with_w(Pt(1000)))
  ui.strokes(sc, sheet, () => (placed.get().behind)(ui.palette.get())) |> ignore
  let boxes = self.paints.mapi((i, paint) => {
    let layout = { ..fixed, border_width: 1.0, }
    ui.surface(sc, sheet, layout~, paint=p => paint(p, placed.get().boxes[i]))
  })
  let lines = ui
    .strokes(sc, sheet, () => (placed.get().strokes)(ui.palette.get()))
    .node()
  let groups = []
  let hits = []
  let texts = self.texts.mapi((i, label) => {
    let ink = styles.labels.get(i).unwrap_or(theme)
    while groups.length() <= label.within {
      let { said, within, .. } = self.groups[groups.length()]
      let parent = if within < 0 { lines } else { groups[within] }
      let group = ui.surface(sc, parent, layout=fixed)
      ui.driver.set_ax_role(group, Some(Group)) |> ignore
      ui.driver.set_ax_label(group, said) |> ignore
      groups.push(group)
    }
    let text = ui.text(
      sc,
      if label.within < 0 {
        lines
      } else {
        groups[label.within]
      },
      () => label.text,
      size=label.size,
      color=p => {
        ink.text(
          if label.muted {
            p.text_muted
          } else {
            match self.fill_at(placed.peek(), i, p) {
              Some(fill) => ink_on(p, fill)
              None => p.text_primary
            }
          },
        )
      },
      wrap=true,
      format=@engine.TextFormat::new(align=Center, line_height~),
      layout=fixed.with_max_w(Pt(Float::from_double(label.width))),
    )
    // The diagram is one character of a selection, and its texts are none.
    ui.driver.skip_selection(text) |> ignore
    if on_link is Some(open) && styles.hits.get(i) is Some((index, link)) {
      ui.driver.set_ax_hidden(text, true) |> ignore
      let node = ui.surface(sc, lines, layout=fixed, deltas=p => {
        p.control_style(Ghost, disabled=false).deltas(2.0)
      })
      node.bind_control_flags(() => @engine.ctrl_focusable)
      ui.driver.set_ax_role(node, Some(Link)) |> ignore
      ui.driver.set_ax_label(node, label.said) |> ignore
      let press = () => open(link)
      ui.driver.on_action(node, press, keys=() => {
        [(@engine.chord_key(0U, @engine.vk_return), press)]
      })
      |> ignore
      hits.push((node, index))
    } else if label.said == "" {
      ui.driver.set_ax_hidden(text, true) |> ignore
    } else {
      ui.driver.set_ax_label(text, label.said) |> ignore
    }
    text
  })
  let mut sizes = []
  let mut size = (-1.0, -1.0)
  ui.driver.on_layout(holder, _ => {
    let shapes = texts.filter_map(text => scene.shaped_of(text.id()))
    guard shapes.length() == texts.length() else { return false }
    let now = shapes.map(s => (s.width_pt.to_double(), s.height_pt.to_double()))
    if now != sizes && !ui.driver.graph().is_write_gate_closed() {
      sizes = now
      placed.set((self.place)(now) catch { _ => first })
    }
    let all = placed.peek()
    let zoom = (width().to_double() / all.width).clamp(min=0.8, max=1.0)
    let put = (node : @signal.NodeHandle, x : Double, y : Double, w : Double, h) => {
      let (x, y) = (Float::from_double(x), Float::from_double(y))
      let (w, h) = (Float::from_double(w), Float::from_double(h))
      scene.set_layout_rect(node.id(), {
        x,
        y,
        w,
        h,
        content_w: w,
        content_h: h,
      })
    }
    put(sheet, 0, 0, all.width, all.height)
    put(lines, 0, 0, all.width, all.height)
    for i, box in all.boxes {
      put(boxes[i], box.x, box.y, box.w, box.h)
    }
    for pair in hits {
      let (node, i) = pair
      let b = all.boxes[i]
      put(node, b.x, b.y, b.w, b.h)
    }
    // Places in a group count from its corner.
    let corner = within => {
      guard within >= 0 else { return (0.0, 0.0) }
      let { x, y, .. } = all.boxes[self.groups[within].box]
      (x, y)
    }
    for i, group in groups {
      let { x, y, w, h, } = all.boxes[self.groups[i].box]
      let from = corner(self.groups[i].within)
      put(group, x - from.0, y - from.1, w, h)
    }
    for i, at in all.middles {
      let (w, h) = now[i]
      // A mark has no text, but a place to be read out at.
      let w = if w == 0 { 14.0 } else { w }
      let from = corner(self.texts[i].within)
      put(texts[i], at.0 - w / 2 - from.0, at.1 - h / 2 - from.1, w, h)
    }
    scene.set_node_zoom(sheet.id(), zoom, 0, 0) |> ignore
    let was = size
    size = (all.width * zoom, all.height * zoom)
    if size != was {
      let (w, h) = (Float::from_double(size.0), Float::from_double(size.1))
      scene.set_layout(holder.id(), fixed.with_w(Pt(w)).with_h(Pt(h))) |> ignore
    }
    size != was
  })
  |> ignore
}
