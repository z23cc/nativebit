///|
/// The rows of an editor that have nodes, under the names that `RichLayer::key` gives them.
priv struct RichRows {
  ui : Ui
  scope : @signal.Scope
  editor : RichEditor
  padding : Float
  placeholder : String
  image : ((@richdoc.Picture) -> @signal.ImageSource?)?
  highlight : ((@markdown.CodeBlock, Palette) -> Array[@engine.TextRun])?
  focused : () -> Bool
  read_only : () -> Bool
  /// What each of them shows.
  cells : Map[UInt64, @signal.Signal[RichRow]]
  /// The node with the text of each, or all of an atom.
  leaves : Map[UInt64, @engine.StableId]
  /// The boxes of the cells.
  boxes : Map[UInt64, @engine.StableId]
  /// The tables that had nodes.
  grids : Map[UInt64, RichGrid]
  has_tables : () -> Bool
  /// What `image` said for each `url`.
  sources : Map[String, @signal.ImageSource?]
  /// Whether a click where the pointer is opens a link.
  mut over_link : () -> Bool
}

///|
#derive(Eq)
priv struct RichRow {
  /// The block that it is, or is a part of.
  id : UInt64
  body : RichBody
  within : ReadOnlyArray[@richdoc.Level]
  levels : Array[TextLevel]
  /// Text of a quote.
  soft : Bool
  /// Text of a task that is done.
  done : Bool
  /// The room above and below it.
  top : Float
  bottom : Float
}

///|
/// A row of a table has no more of that than it shows, or each key would compare all of it.
#derive(Eq)
priv enum RichBody {
  Whole(@richdoc.Body)
  Row(RichTableRow)
}

///|
/// What needs other nodes when it changes.
#derive(Eq)
priv enum RichShape {
  /// A paragraph at level 0, else a heading.
  Words(Int32)
  Code
  Divider
  Picture(@richdoc.Picture)
  Custom(@richdoc.Custom)
  Row
}

///|
fn RichShape::of(body : RichBody) -> RichShape {
  match body {
    Whole(Paragraph(_)) => Words(0)
    Whole(Heading(level, _)) => Words(level.to_int())
    Whole(Code(_, _)) => Code
    Whole(Divider) => Divider
    Whole(Picture(picture)) => Picture(picture)
    Whole(Custom(custom)) => Custom(custom)
    Whole(Table(_)) | Row(_) => Row
  }
}

///|
/// The rows from `from` to before `to`, which are read together as the markers of a list need the
/// items before them.
fn RichRows::read(self : RichRows, from : Int32, to : Int32) -> Array[RichRow] {
  let { doc, layer, .. } = self.editor
  let count = layer.row_at(doc.count())
  // The blocks from the row before them on, without those between that do not show.
  let outline : Map[Int32, Array[@richdoc.OutlineLevel]] = Map([])
  let mut a = (from - 1).max(0)
  while a < to.min(count) {
    let start = layer.row(a).0
    let mut end = start + 1
    a += 1
    while a < to.min(count) && layer.row(a).0 <= end {
      end = layer.row(a).0 + 1
      a += 1
    }
    for k, levels in doc.outline(start, end) {
      outline[start + k] = levels
    }
  }
  let rows = []
  for r in from..<to.min(count) {
    let (i, part) = layer.row(r)
    guard doc.block(i) is Some(block) && outline.get(i) is Some(around) else {
      break
    }
    let is_first = part is (None | Some((_, 0)))
    let before = if r > 0 &&
      layer.row(r - 1).0 is j &&
      doc.block(j) is Some(before) &&
      outline.get(j) is Some(levels) {
      Some((before.body, levels))
    } else {
      None
    }
    let mut lists = 0
    let mut soft = false
    let mut done = false
    let levels = around.map(level => {
      let first = level.first && is_first
      match level.level {
        Quote(_) => {
          soft = true
          {
            width: quote_width,
            bar: if first {
              Below
            } else {
              Through
            },
            marker: None,
          }
        }
        Item(_, marker) => {
          let (width, sign) = match marker {
            Bullet => (bullet_width, TextMarker::Sign(bullet_sign(lists)))
            // One width for all of the list, whose length is not known here.
            Ordered(_) => (number_width(1), Sign("\{level.number}."))
            Task(checked) => (bullet_width, Task(checked))
          }
          lists += 1
          done = marker is Task(true)
          { width, bar: NoBar, marker: if first { Some(sign) } else { None }, }
        }
        Fold(id) =>
          {
            width: bullet_width,
            bar: NoBar,
            marker: if first {
              Some(Turn(id))
            } else {
              None
            },
          }
      }
    })
    rows.push({
      id: block.id,
      body: match part {
        Some((table, k)) => Row(RichTableRow(table, k))
        None => Whole(block.body)
      },
      within: block.levels,
      levels,
      soft,
      done,
      top: match before {
        _ if !is_first => 0.0
        Some((body, levels)) => rich_gap(body, levels, block.body, around)
        None => self.padding
      },
      bottom: if r + 1 == count {
        self.padding
      } else {
        0.0
      },
    })
  }
  rows
}

///|
/// The room between two rows, as a text view has it. A list has no blank lines between its items.
fn rich_gap(
  before : @richdoc.Body,
  around_before : Array[@richdoc.OutlineLevel],
  body : @richdoc.Body,
  around : Array[@richdoc.OutlineLevel],
) -> Float {
  let mut shared = 0
  while shared < around.length() &&
        shared < around_before.length() &&
        !around[shared].first {
    shared += 1
  }
  let level = (levels : Array[@richdoc.OutlineLevel], i : Int32) => {
    levels.get(i).map(level => level.level)
  }
  let is_tight = match (level(around_before, shared), level(around, shared)) {
    // Another item of the list.
    (Some(Item(_, a)), Some(Item(_, b))) =>
      match (a, b) {
        (Bullet, Bullet) | (Ordered(_), Ordered(_)) | (Task(_), Task(_)) => true
        _ => false
      }
    // The first one of a list in the item.
    (None, Some(Item(_, _))) => level(around, shared - 1) is Some(Item(_, _))
    _ => false
  }
  match (before, body) {
    (Heading(_, _), _) => 9.0
    // As much above as below.
    (Divider | Picture(_), _) | (_, Divider | Picture(_)) => 16.0
    (_, Heading(level, _)) => heading_metrics(level.to_int()).2
    _ => if is_tight { tight_gap } else { block_gap }
  }
}

///|
/// Reads the rows that have nodes again. After an edit the text, the markers or the room above it
/// may differ in any of them, and there are no more than a screen has.
fn RichRows::refresh(self : RichRows) -> Unit {
  let places = []
  let { layer, .. } = self.editor
  for _, cell in self.cells {
    if layer.row_of(cell.peek()) is Some(r) {
      places.push(r)
    }
  }
  places.sort()
  let mut a = 0
  while a < places.length() {
    let mut b = a + 1
    while b < places.length() && places[b] == places[b - 1] + 1 {
      b += 1
    }
    for row in self.read(places[a], places[b - 1] + 1) {
      if self.cells.get(row.key()) is Some(cell) {
        cell.set_if_changed(row) |> ignore
      }
    }
    a = b
  }
}

///|
/// One box in `parent` with what `build` puts there for a value. Another value gets another box.
fn[T : Eq] Ui::switch_box(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  layout : @engine.LayoutStyle,
  value : () -> T,
  build : (@signal.Scope, @signal.NodeHandle, T) -> Unit,
) -> Unit {
  let value = sc.memo(value)
  let mut key = 0UL
  @signal.for_each_in(
    sc,
    parent,
    () => {
      value.get() |> ignore
      key += 1UL
      [key]
    },
    (sc, _) => {
      let box = self.new_box(sc, 0UL, layout~)
      build(sc, box, value.peek())
      box
    },
  )
}

///|
/// Fills `parent` with row `i`.
fn RichRows::row(
  self : RichRows,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  i : Int32,
) -> Unit {
  let ui = self.ui
  guard self.read(i, i + 1) is [first] else { return }
  let id = first.id
  let key = first.key()
  let cell = sc.signal(first)
  self.cells[key] = cell
  sc.on_cleanup(() => {
    // The row that comes for the same block is there already.
    if self.cells.get(key) is Some(now) && physical_equal(now, cell) {
      self.cells.remove(key)
    }
  })
  sc.effect(() => {
    // The outline of a table has its rows, and among them a row of the list has no number to tell.
    let role : @signal.AxRole? = if (self.has_tables)() {
      Some(Group)
    } else {
      None
    }
    ui.driver.set_ax_role(parent, role) |> ignore
  })
  let line = ui.add_box(sc, parent, 0UL, layout={
    ..column_layout(),
    direction: Row,
    pad_l: self.padding,
    pad_r: self.padding,
  })
  let top = () => cell.get().top
  ui.switch_box(
    sc,
    line,
    { ..column_layout(), direction: Row, },
    () => (cell.get().levels, (self.read_only)()),
    (sc, box, value) => {
      let (levels, is_read_only) = value
      let label = () => {
        if cell.get().body is Whole(body) && body.inlines() is Some(text) {
          text.plain_text()
        } else {
          ""
        }
      }
      for k, level in levels {
        if level.marker is Some(Turn(details)) {
          self.arrow(sc, box, details, cell, label)
          continue
        }
        ui.text_level(
          sc,
          box,
          level,
          top,
          label,
          on_task?=if level.marker is Some(Task(_)) && !is_read_only {
            Some(() => {
              // Other levels with the same look do not build the box anew.
              if cell.peek().within.get(k) is Some(Item(item, Task(done))) {
                self.editor.run(SetChecked(id, item, !done)) |> ignore
              }
            })
          } else {
            None
          },
        )
      }
    },
  )
  let content = ui.add_box(sc, line, 0UL)
  content.bind_layout(() => {
    let { top, bottom, .. } = cell.get()
    { ..rest_layout(), pad_t: top, pad_b: bottom, }
  })
  ui.switch_box(
    sc,
    content,
    // A picture in it is no wider than this.
    column_layout().with_w(Pct(100.0)),
    () => RichShape::of(cell.get().body),
    (sc, box, shape) => {
      match shape {
        Row => self.table_row(sc, box, id, cell)
        Words(level) => self.words(sc, box, id, cell, level)
        Code => self.code(sc, box, id, cell)
        Divider | Picture(_) | Custom(_) => {
          add_node(sc, self.leaves, id, box)
          let atom = match shape {
            Picture(picture) => self.picture(sc, box, picture)
            Custom(custom) => self.stand_in(sc, box, custom.kind, custom.text)
            _ => self.divider(sc, box)
          }
          self.ring(sc, box, id, atom)
        }
      }
    },
  )
}

///|
/// The arrow before a summary, on its first line. It opens and closes the details also where the
/// document can only be read, and the caret stays where it is.
fn RichRows::arrow(
  self : RichRows,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  id : UInt64,
  cell : @signal.Signal[RichRow],
  label : () -> String,
) -> Unit {
  let { ui, editor, .. } = self
  let is_open = sc.memo(() => {
    editor.rev.get() |> ignore
    !editor.layer.is_closed(id)
  })
  let button = ui.add_box(sc, parent, 0UL)
  button.bind_layout(() => {
    let { top, body, .. } = cell.get()
    let line = if body is Whole(Heading(level, _)) {
      let (size, line_height, _) = heading_metrics(level.to_int())
      size * line_height
    } else {
      text_size * 1.7
    }
    {
      ..column_layout().with_w(Pt(bullet_width)).with_h(Pt(line)),
      margin_t: top,
      align_items: Center,
      justify_content: Center,
    }
  })
  let sign = () => {
    if is_open.get() {
      "▾"
    } else if ui.driver.direction(sc) is Rtl {
      "◂"
    } else {
      "▸"
    }
  }
  let size = text_size + 2.0
  let mark = ui.text(sc, button, sign, size~, color=p => p.text_muted)
  ui.driver.set_ax_hidden(mark, true) |> ignore
  sc.effect(() => {
    ui.driver.set_ax_role(button, Some(Disclosure(is_open.get()))) |> ignore
  })
  ui.bind_ax_label(sc, button, () => {
    let label = label()
    if label == "" {
      (ui.words)(Details, "Details")
    } else {
      label
    }
  })
  ui.driver.on_action(button, () => editor.turn(id)) |> ignore
}

///|
/// Says which node is that of a block or a cell in `leaves` or `boxes`, as long as `sc` lives.
fn add_node(
  sc : @signal.Scope,
  nodes : Map[UInt64, @engine.StableId],
  id : UInt64,
  node : @signal.NodeHandle,
) -> Unit {
  nodes[id] = node.id()
  sc.on_cleanup(() => if nodes.get(id) == Some(node.id()) { nodes.remove(id) })
}

///|
fn RichRows::text(self : RichRows, id : UInt64) -> String {
  self.editor.doc.shown(id).map_or("", shown => shown.text)
}

///|
/// The text of a block or a cell, with its styles. `look` says whether it is soft and whether it is
/// done, as `RichRow` has it, and is read again with each change of the text.
fn RichRows::lettering(
  self : RichRows,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  id : UInt64,
  look : () -> (Bool, Bool),
  size~ : Float,
  format~ : @engine.TextFormat,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  let ui = self.ui
  let node = ui.text(
    sc,
    parent,
    () => {
      look() |> ignore
      self.text(id)
    },
    size~,
    color=p => {
      let (soft, done) = look()
      if soft || done {
        p.text_muted
      } else {
        p.text_primary
      }
    },
    wrap=true,
    format~,
    layout~,
  )
  node.bind_text_runs(() => {
    let (_, done) = look()
    let palette = ui.palette.get()
    match self.editor.doc.shown(id) {
      Some(shown) => rich_runs(shown, palette, done)
      None => []
    }
  })
  self.add_text(sc, id, node)
  if self.editor.spell is Some(bind) {
    bind(self, id, node)
  }
  node
}

///|
/// A paragraph or a heading.
fn RichRows::words(
  self : RichRows,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  id : UInt64,
  cell : @signal.Signal[RichRow],
  level : Int32,
) -> Unit {
  let ui = self.ui
  let (size, line_height) = if level > 0 {
    let (size, line_height, _) = heading_metrics(level)
    (size, line_height)
  } else {
    (text_size, 1.7)
  }
  let format = @engine.TextFormat::new(
    weight=if level > 0 { Semibold } else { Regular },
    line_height~,
  )
  let look = () => {
    let { soft, done, .. } = cell.get()
    (soft, done)
  }
  let node = self.lettering(sc, parent, id, look, size~, format~)
  if level > 0 {
    ui.driver.set_ax_role(node, Some(Heading(level))) |> ignore
  }
  // On its line.
  let above = -size * line_height
  if self.placeholder != "" {
    @signal.show_in(
      sc,
      parent,
      () => {
        self.editor.rev.get() |> ignore
        cell.get().levels.is_empty() &&
        self.editor.doc.count() == 1 &&
        self.text(id).is_empty()
      },
      sc => {
        let box = ui.new_box(sc, 0UL, layout={
          ..column_layout(),
          margin_t: above,
        })
        ui.text(
          sc,
          box,
          () => self.placeholder,
          size~,
          color=p => p.text_disabled,
          format~,
        )
        |> ignore
        box
      },
    )
  }
  // Without text there is nothing for the selection to be drawn behind.
  @signal.show_in(
    sc,
    parent,
    () => {
      self.editor.rev.get() |> ignore
      cell.get() |> ignore
      (self.focused)() &&
      self.editor.doc.text(id) is Some(text) &&
      text.is_empty() &&
      self.is_passed(id)
    },
    sc => {
      ui.surface_box(
        sc,
        {
          ..column_layout().with_w(Pt(5.0)).with_h(Pt(-above)),
          margin_t: above,
          align_self: Start,
        },
        _ => {
          ..@engine.PaintStyle::default(),
          bg: @engine.TextOverlayStyle::default().selection_bg,
        },
      )
    },
  )
}

///|
/// A box that is not in a parent yet, for `show_in`.
fn Ui::surface_box(
  self : Ui,
  sc : @signal.Scope,
  layout : @engine.LayoutStyle,
  paint : (Palette) -> @engine.PaintStyle,
) -> @signal.NodeHandle {
  let box = self.new_box(sc, 0UL, layout~)
  box.bind_paint(() => Some(paint(self.palette.get())))
  box
}

///|
/// Whether the selection goes over the end of a block.
fn RichRows::is_passed(self : RichRows, id : UInt64) -> Bool {
  let doc = self.editor.doc
  guard doc.selection() is Range(a, b) &&
    a.text != b.text &&
    doc.selected_in(id) is Some(_) &&
    doc.index_of(id) is Some(i) else {
    return false
  }
  doc.index_of(a.text) is Some(a) &&
  doc.index_of(b.text) is Some(b) &&
  i < a.max(b)
}

///|
/// Makes a text node one that the caret can be in.
fn RichRows::add_text(
  self : RichRows,
  sc : @signal.Scope,
  id : UInt64,
  node : @signal.NodeHandle,
) -> Unit {
  self.ui.scene().set_control_flags(node.id(), @engine.ctrl_editable_text)
  |> ignore
  self.ui.driver.bind_cursor(node, _ => {
    if (self.over_link)() {
      Some(PointingHand)
    } else {
      None
    }
  })
  |> ignore
  add_node(sc, self.leaves, id, node)
}

///|
/// Code under its language. Long lines scroll sideways.
fn RichRows::code(
  self : RichRows,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  id : UInt64,
  cell : @signal.Signal[RichRow],
) -> Unit {
  let ui = self.ui
  let frame = ui.text_frame(sc, parent)
  let sc = ui.driver.physical_scope(sc, frame)
  let language = sc.memo(() => {
    match cell.get().body {
      Whole(Code(language, _)) => language
      _ => ""
    }
  })
  @signal.show_in(sc, frame, () => language.get() != "", sc => {
    let bar = ui.new_box(sc, 0UL, layout={
      ..column_layout(),
      pad_l: 14.0,
      pad_t: 8.0,
    })
    ui.text(sc, bar, () => language.get(), size=12.0, color=p => p.text_muted)
    |> ignore
    bar
  })
  let view = ui.add_box(sc, frame, 0UL, layout={
    ..column_layout(),
    direction: Row,
    overflow: Clip,
  })
  let node = ui.text(
    sc,
    view,
    () => {
      cell.get() |> ignore
      self.text(id)
    },
    size=13.0,
    color=p => p.text_primary,
    format=@engine.TextFormat::new(family=Mono, line_height=1.6),
    layout={
      ..@engine.LayoutStyle::default(),
      flex_shrink: 0.0,
      margin_l: 14.0,
      margin_r: 14.0,
      margin_t: 10.0,
      margin_b: 12.0,
    },
  )
  if self.highlight is Some(highlight) {
    node.bind_text_runs(() => {
      let language = language.get()
      cell.get() |> ignore
      highlight(
        { language, code: self.text(id), open: false, },
        ui.palette.get(),
      )
    })
  }
  self.add_text(sc, id, node)
  let scroll = ui.driver.watch_scroll(view)
  let wide = sc.memo(() => scroll.content().0 > scroll.viewport().0 + 0.5)
  ui.scrollbar(sc, frame, scroll, horizontal=true, enabled=() => wide.get())
  |> ignore
}

///|
/// Draws a ring around `atom`, the last thing in `parent`, while its block is selected.
fn RichRows::ring(
  self : RichRows,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  id : UInt64,
  atom : @signal.NodeHandle,
) -> Unit {
  let ui = self.ui
  let size = ui.driver.watch_node_size(atom)
  @signal.show_in(
    sc,
    parent,
    () => {
      self.editor.rev.get() |> ignore
      (self.focused)() &&
      self.editor.doc.selected_in(id) is Some((from, to)) &&
      from < to
    },
    sc => {
      let ring = ui.surface_box(sc, column_layout(), p => {
        ..@engine.PaintStyle::default(),
        border_color: p.accent,
        radius: @nb.Corners::all(8.0),
      })
      ring.bind_layout(() => {
        let (w, h) = size()
        // Around it, as a picture is drawn over all boxes.
        {
          ..column_layout().with_w(Pt(w + 8.0)).with_h(Pt(h + 8.0)),
          margin_t: -h - 4.0,
          margin_b: -4.0,
          margin_l: -4.0,
          align_self: Start,
          border_width: 2.0,
        }
      })
      ring
    },
  )
}

///|
fn RichRows::divider(
  self : RichRows,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
) -> @signal.NodeHandle {
  let ui = self.ui
  // There is more to press than the line.
  let box = ui.add_box(sc, parent, 0UL, layout={
    ..column_layout(),
    pad_t: 7.0,
    pad_b: 7.0,
  })
  let rule = ui.surface(sc, box, layout=column_layout().with_h(Pt(1.0)), paint=p => {
    ..@engine.PaintStyle::default(),
    bg: p.border,
  })
  ui.driver.set_ax_role(rule, Some(Separator)) |> ignore
  box
}

///|
/// What the app has for a picture. It is not asked again when a row comes back into sight.
fn RichRows::source(
  self : RichRows,
  picture : @richdoc.Picture,
) -> @signal.ImageSource? {
  let { sources, image, editor, .. } = self
  guard image is Some(ask) else { return None }
  if sources.get(picture.url) is Some(source) {
    return source
  }
  let kept : Map[String, Unit] = Map([])
  for i in 0..<editor.doc.count() {
    if editor.doc.block(i) is Some({ body: Picture(picture), .. }) {
      kept[picture.url] = ()
    }
  }
  sources.retain((url, _) => kept.contains(url))
  let source = ask(picture)
  sources[picture.url] = source
  source
}

///|
fn RichRows::picture(
  self : RichRows,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  picture : @richdoc.Picture,
) -> @signal.NodeHandle {
  guard self.source(picture) is Some(source) else {
    let text = if picture.alt == "" { picture.url } else { "" }
    return self.stand_in(sc, parent, picture.alt, text)
  }
  let layout = {
    ..@engine.LayoutStyle::default().with_max_w(Pct(100.0)),
    align_self: Start,
    flex_shrink: 0.0,
  }
  self.ui.image(
    sc,
    parent,
    () => source,
    alt=picture.alt,
    radius=8.0,
    layout=match picture.width {
      Some(width) => layout.with_w(Pt(Float::from_int(width)))
      None => layout
    },
  )
}

///|
/// What stands for a block that cannot be shown.
fn RichRows::stand_in(
  self : RichRows,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  title : String,
  text : String,
) -> @signal.NodeHandle {
  let ui = self.ui
  let box = ui.surface(
    sc,
    parent,
    layout={
      ..column_layout(),
      pad_l: 14.0,
      pad_r: 14.0,
      pad_t: 10.0,
      pad_b: 10.0,
      gap: 2.0,
    },
    paint=p => {
      ..@engine.PaintStyle::default(),
      bg: p.bg_input,
      radius: @nb.Corners::all(8.0),
    },
  )
  for part in [(title, true), (text, false)] {
    let (text, is_title) = part
    if text != "" {
      ui.text(
        sc,
        box,
        () => text,
        size=13.0,
        color=p => if is_title { p.text_muted } else { p.text_primary },
        wrap=true,
        format=@engine.TextFormat::new(line_height=1.5),
      )
      |> ignore
    }
  }
  box
}

///|
/// The styles of a text, over what is drawn of it.
fn rich_runs(
  shown : @richdoc.Shown,
  palette : Palette,
  done : Bool,
) -> Array[@engine.TextRun] {
  let runs = []
  for run in shown.runs {
    let { style, atom, .. } = run
    guard run.start < run.end &&
      (done || atom is Some(_) || style != @richdoc.Style::plain()) else {
      continue
    }
    let is_link = style.link is Some(_)
    let ink = match style.color {
      Some(ink) => Some(palette.ink(ink))
      None =>
        if is_link || atom is Some(Mention(_)) {
          // It has to be read on a selection too.
          Some(mix_color(palette.accent, palette.text_primary, 72))
        } else if atom is Some(_) {
          Some(palette.text_muted)
        } else {
          None
        }
    }
    let background = match style.highlight {
      Some(ink) => mix_color(palette.bg_elevated, palette.ink(ink), 56)
      None =>
        if style.code {
          palette.bg_hover
        } else if atom is Some(Mention(_)) {
          mix_color(palette.bg_elevated, palette.accent, 28)
        } else {
          @nb.Color::transparent()
        }
    }
    runs.push(
      @engine.TextRun::new(
        run.start,
        run.end,
        color?=ink,
        background~,
        weight?=if style.bold { Some(Semibold) } else { None },
        italic?=if style.italic || atom is Some(Picture(_)) {
          Some(true)
        } else {
          None
        },
        family?=if style.code { Some(Mono) } else { None },
        scale=if style.code { 0.88 } else { 1.0 },
        underline=style.underline || is_link,
        strikethrough=style.strike || done,
      ),
    )
  }
  runs
}

///|
/// A color of the document. A tone is one that can be read on the background of the theme.
fn Palette::ink(self : Palette, ink : @richdoc.Ink) -> @nb.Color {
  let rgb = (r, g, b) => @nb.Color::rgb(r, g, b)
  match ink {
    Rgb({ r, g, b, }) => rgb(r.to_int(), g.to_int(), b.to_int())
    Tone(tone) =>
      if contrast_ratio(self.text_primary, rgb(0, 0, 0)) >
        contrast_ratio(self.text_primary, rgb(255, 255, 255)) {
        match tone {
          Gray => rgb(148, 163, 184)
          Red => rgb(248, 113, 113)
          Orange => rgb(251, 146, 60)
          Yellow => rgb(250, 204, 21)
          Green => rgb(74, 222, 128)
          Blue => rgb(96, 165, 250)
          Purple => rgb(192, 132, 252)
          Pink => rgb(244, 114, 182)
        }
      } else {
        match tone {
          Gray => rgb(100, 116, 139)
          Red => rgb(185, 28, 28)
          Orange => rgb(194, 65, 12)
          Yellow => rgb(133, 77, 14)
          Green => rgb(21, 128, 61)
          Blue => rgb(29, 78, 216)
          Purple => rgb(126, 34, 206)
          Pink => rgb(190, 24, 93)
        }
      }
  }
}

///|
/// The texts for the pointer and the caret. A block that is an atom is one character. `reveal` shows a
/// row of the list.
fn RichRows::items(
  self : RichRows,
  reveal : (Int32) -> Unit,
) -> @signal.TextItems {
  let { doc, layer, .. } = self.editor
  {
    count: () => layer.text_at(doc.count()),
    key: i => layer.id(i),
    index: id => layer.index_of(id),
    text: i => doc.shown(layer.id(i)).map_or("\u{FFFC}", shown => shown.text),
    // A copy is of the document.
    copied: None,
    shown: () => {
      let shown = []
      for id, node in self.leaves {
        if layer.index_of(id) is Some(i) {
          shown.push((i, node))
        }
      }
      shown.sort_by_key(item => item.0)
      shown
    },
    joint: _ => "\n",
    reveal: i => reveal(layer.row_of_text(i)),
  }
}
