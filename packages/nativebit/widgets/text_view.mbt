///|
/// What `Ui::text_view` shows.
pub(all) enum TextSource {
  /// Markdown, as `@markdown.parse` reads it.
  Markdown(String)
  /// Markdown that is still being written. What is open at its end shows as if it were closed.
  /// Change to `Markdown` when the last piece is there.
  Growing(String)
  /// A document that the app has made.
  Document(@markdown.Document)
}

///|
pub struct TextView {
  finder : TextFinder
  node : @signal.NodeHandle
  /// The selection, unless the view was made without one.
  region : @signal.TextRegion?
  /// How far a view with a height is scrolled.
  scroll : @signal.Scroll?
}

///|
/// What the rows of one view share.
priv struct TextViewBuild {
  options : TextViewOptions
  ui : Ui
  rows : TextRows
  toggle_details : (String) -> Unit
  padding : Float
  on_link : (@markdown.Link) -> Unit
  highlight : ((@markdown.CodeBlock, Palette) -> Array[@engine.TextRun])?
  copy_label : String?
  copied_label : String?
}

///|
/// A document to read: headings, paragraphs, quotes, lists, code, tables, pictures and rules, in
/// a default typography with the colors of the theme.
///
/// `source` is a tracked read. A change builds only the blocks that differ, and the others keep
/// their nodes and the selection in them. A text that grows at its end is read again from its last
/// block.
///
/// With `height` the view scrolls and builds only the blocks near the screen, so a document may
/// have any number of them. `padding` is then inside it, and `follow_end` keeps the end in view
/// while the text grows, until the user scrolls up. It needs a window with a `SurfaceHost`, as
/// pictures do. Without `height` the view is as high as its text, and everything is built. In both
/// a code block or a table is built whole.
///
/// The text is selectable as in `Ui::selectable`, across the blocks and also over those that are
/// not built. A copy has a line for each block, a table's cells separated by tabs, and no list
/// markers.
///
/// `on_link` hears which link was pressed. The view opens nothing. The target comes from the text:
/// check its scheme before you open it. `image` gives the picture for an image, which then stands
/// on its own between the text around it. Without it, or where it gives none, and in headings and
/// table cells always, the alternative text is part of the text. It is asked once for each image of
/// a text and should only name the source: `ImageSource` does the loading. `math` shows formulas, and
/// without it `$` is text: see `@math.markdown`. A formula in a line that is wider than the view shows
/// its source. `fence` shows something else in place of a code block, such as a diagram: see
/// `@diagram.markdown`. In a text that grows it is asked when the block is closed. `highlight` colors
/// code: ranges in order, over the plain text of the block.
pub fn Ui::text_view(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  source : () -> TextSource,
  options~ : TextViewOptions = TextViewOptions::new(),
  height? : () -> Float,
  padding~ : Float = 0.0,
  follow_end~ : Bool = false,
  on_link~ : (@markdown.Link) -> Unit = _ => (),
  image? : (@markdown.Image) -> @signal.ImageSource?,
  math? : TextMath,
  fence? : (@markdown.CodeBlock) -> ShowFence?,
  highlight? : (@markdown.CodeBlock, Palette) -> Array[@engine.TextRun],
  selectable~ : Bool = true,
  label~ : String = "",
  copy_label? : String,
  copied_label? : String,
  select_all_label? : String,
  on_copy? : (@signal.ClipboardResult) -> Unit,
) -> TextView {
  let driver = self.driver
  let rows = TextRows::new(
    sc,
    picture => image.bind(ask => ask(picture)),
    math~,
    fence~,
  )
  let details_tick = sc.signal(0)
  sc.effect(() => {
    details_tick.get() |> ignore
    let now = source()
    sc.graph().untrack(() => sc.graph().batch(() => rows.update(now)))
  })
  let build : TextViewBuild = {
    options,
    ui: self,
    rows,
    toggle_details: key => {
      rows.toggle_details(key)
      details_tick.update(x => x + 1)
    },
    padding,
    on_link,
    highlight,
    copy_label,
    copied_label,
  }
  let node = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_shrink: 0.0,
  })
  driver.set_ax_role(node, Some(Group)) |> ignore
  if label != "" {
    driver.set_ax_label(node, label) |> ignore
  }
  if math is Some(_) {
    // What a layout tells about formulas is for this frame: how wide the view is, and the words in them.
    let after_layout = _ => {
      let graph = sc.graph()
      if driver.scene().layout_rect(node.id()) is Some(rect) &&
        rect.w > 0.0 &&
        !graph.is_write_gate_closed() &&
        rows.set_width(rect.w - 2.0 * padding) {
        graph.untrack(() => graph.batch(() => rows.update(source())))
      }
      graph.pending_effects() > 0
    }
    driver.surface_ext().attach(@signal.ExtPart::new(after_layout~), owner=sc)
  }
  let mut reveal : (Int32) -> Unit = _ => ()
  let mut focus = node
  let mut scroll = None
  match height {
    None =>
      @signal.for_each_in(
        sc,
        node,
        () => {
          rows.log.get() |> ignore
          rows.rows.map(row => row.key)
        },
        (rsc, k) => {
          let row = self.new_box(rsc, 0UL, layout=column_layout())
          build.row(rsc, row, k)
          row
        },
      )
    Some(height) => {
      let list = @signal.mount_var_list(
        driver.surface_ext(),
        sc,
        node,
        part_key(key, 0x524F5753UL),
        viewport_h=sc.graph().untrack(height).to_double(),
        () => {
          rows.log.get() |> ignore
          rows.rows.length()
        },
        (rsc, row, i) => {
          if rows.rows.get(i) is Some(at) {
            build.row(rsc, row, at.key)
          }
        },
        edit_log=() => rows.log.get(),
        initial_est_pt=48.0,
        overscan_pt=400.0,
        anchor_mode=if follow_end { BottomAnchor } else { TopAnchor },
        row_key=i => rows.rows.get(i).map_or(0UL, row => row.key),
      )
      list.keep_focus(driver)
      driver.set_ax_role(list.node(), Some(Group)) |> ignore
      if follow_end {
        list.scroll_to(1.0e12)
      }
      sc.effect(() => list.set_viewport_h(height().to_double()) |> ignore)
      let s = driver.watch_scroll(list.node())
      driver.on_keys(list.node(), () => scroll_keys(s, false), repeat=_ => true)
      |> ignore
      self.scrollbar(sc, node, s) |> ignore
      reveal = i => s.variable_row(list, i)
      focus = list.node()
      scroll = Some(s)
    }
  }
  focus.bind_style_deltas(() => {
    [
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(
          2.0,
          self.palette.get().focus_ring,
          offset_pt=-2.0,
        ),
      },
    ]
  })
  let region = if selectable {
    let region = driver.text_region(
      node,
      color=() => self.palette.get().selection(),
      items=() => rows.items(reveal),
      focus?=if height is Some(_) { Some(focus) } else { None },
      on_copy?,
    )
    self.selection_menu(sc, region, copy_label, select_all_label)
    Some(region)
  } else {
    // Nor is it in the selection of what is around it.
    driver.skip_selection(node) |> ignore
    None
  }
  let finder = TextFinder::new(
    self,
    sc,
    () => rows.items(reveal),
    scroll,
    article=rows,
  )
  { node, region, scroll, finder, }
}

///|
fn column_layout() -> @engine.LayoutStyle {
  {
    ..@engine.LayoutStyle::default(),
    direction: Column,
    align_items: Stretch,
    flex_shrink: 0.0,
  }
}

///|
/// Takes the room its row leaves, whatever is in it.
fn rest_layout() -> @engine.LayoutStyle {
  { ..column_layout().with_w(Pt(0.0)), flex_grow: 1.0, }
}

///|
/// Fills `parent` with the row whose key is `key`.
fn TextViewBuild::row(
  self : TextViewBuild,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
) -> Unit {
  let rows = self.rows
  let ui = self.ui
  guard rows.index.get(key) is Some(at) else { return }
  let first = rows.rows[at]
  let cell = sc.signal(first)
  rows.cells[key] = cell
  sc.on_cleanup(() => {
    if rows.cells.get(key) is Some(now) && physical_equal(now, cell) {
      rows.cells.remove(key)
    }
  })
  // A virtual row is a block, not necessarily an item in a document list.
  let mut item = parent
  for i, _ in first.positions {
    let owner = item
    sc.effect(() => {
      ui.driver.set_ax_role(owner, Some(ListItem(cell.get().positions[i])))
      |> ignore
    })
    if i + 1 < first.positions.length() {
      item = ui.add_box(sc, item, 0UL, layout=column_layout())
    }
  }
  if first.positions.is_empty() {
    ui.driver.set_ax_role(parent, Some(Group)) |> ignore
  }
  if first.body is End {
    ui.driver.set_ax_hidden(parent, true) |> ignore
    ui.add_box(sc, parent, 0UL, layout=column_layout().with_h(Pt(self.padding)))
    |> ignore
    return
  }
  let top = () => {
    // Only the first row has none above it.
    let row = cell.get()
    if row.top > 0.0 || rows.index.get(key) != Some(0) {
      row.top
    } else {
      self.padding
    }
  }
  let line = ui.add_box(sc, item, 0UL, layout={
    ..column_layout(),
    direction: Row,
    pad_l: self.padding,
    pad_r: self.padding,
  })
  if !first.positions.is_empty() && first.levels.any(l => !(l.bar is NoBar)) {
    ui.driver.set_ax_role(line, Some(Group)) |> ignore
  }
  for i, level in first.levels {
    let on_task = if level.marker is Some(Task(done)) &&
      self.options.on_task is Some(toggle) {
      Some(() => {
        // Earlier list edits can retain this row, so read its ordinal at activation.
        let mut index = 0
        for row in rows.rows {
          for j, l in row.levels {
            if row.key == key && i == j {
              return toggle(index, !done)
            }
            if l.marker is Some(Task(_)) {
              index += 1
            }
          }
        }
      })
    } else {
      None
    }
    ui.text_level(
      sc,
      line,
      level,
      top,
      () => cell.get().tasks[i],
      on_task?,
      focus_task=true,
    )
  }
  let content = ui.add_box(sc, line, 0UL)
  content.bind_layout(() => { ..rest_layout(), pad_t: top(), })
  match first.body {
    Words(level~, soft~, struck~, _) => {
      let node = self.words(
        sc,
        content,
        () => {
          match cell.get().body {
            Words(inlines, ..) => inlines
            _ => []
          }
        },
        key=item_key(key, 0, 0),
        level~,
        soft~,
        struck~,
      )
      if level > 0 {
        ui.driver.set_ax_role(node, Some(Heading(level))) |> ignore
      } else if first.levels.any(l => l.marker is Some(Task(_))) {
        sc.effect(() => {
          let row = cell.get()
          let duplicate = row.body is Words(inlines, ..) &&
            inlines.all(i => {
              i is (Text({ link: None, .. }) | Math({ link: None, .. }))
            }) &&
            row.tasks.contains(text_with(inlines, f => f.tex))
          ui.driver.set_ax_hidden(node, duplicate) |> ignore
        })
      }
    }
    Code(_) =>
      self.code(sc, content, item_key(key, 0, 0), () => {
        match cell.get().body {
          Code(code) => code
          _ => { language: "", code: "", open: false, }
        }
      })
    Grid(table) =>
      self.table(sc, content, key, () => {
        match cell.get().body {
          Grid(table) => table
          _ => table
        }
      })
    Disclosure(_, _, _) => {
      let state = () => {
        match cell.get().body {
          Disclosure(inlines, open, key) => (inlines, open, key)
          _ => ([], false, "")
        }
      }
      let row = ui.add_box(sc, content, 0UL, layout={
        ..column_layout(),
        direction: Row,
      })
      let mark = ui.text(
        sc,
        row,
        () => if state().1 { "▾ " } else { "▸ " },
        size=text_size,
        color=p => p.text_muted,
      )
      ui.driver.set_ax_hidden(mark, true) |> ignore
      let toggle = () => (self.toggle_details)(state().2)
      let node = self.words(
        sc,
        row,
        () => state().0,
        key=item_key(key, 0, 0),
        press=toggle,
      )
      ui.driver.set_ax_hidden(node, true) |> ignore
      // The text takes the pointer for selection; the press is the
      // row's, so it is registered on the text as well.
      row.bind_control_flags(() => @engine.ctrl_focusable)
      ui.driver.on_action(row, toggle, keys=() => {
        [
          (return_chord(), toggle),
          (@engine.chord_key(0U, @engine.vk_space), toggle),
        ]
      })
      |> ignore
      ui.driver.on_ax_expand(row, want => if want != state().1 { toggle() })
      |> ignore
      sc.effect(() => {
        let (_, open, _) = state()
        ui.driver.set_ax_role(row, Some(Disclosure(open))) |> ignore
      })
      ui.bind_ax_label(sc, row, () => @markdown.plain_text(state().0))
    }
    Picture(image) => self.picture(sc, content, image)
    Formula(formula, soft~) =>
      self.formula(sc, content, item_key(key, 0, 0), formula, soft)
    Fence(fence) => self.fence(sc, content, item_key(key, 0, 0), fence)
    Rule => {
      let rule = ui.surface(
        sc,
        content,
        layout=column_layout().with_h(Pt(1.0)),
        paint=p => { ..@engine.PaintStyle::default(), bg: p.border, },
      )
      ui.driver.set_ax_role(rule, Some(Separator)) |> ignore
    }
    End => ()
  }
}

///|
/// What a quote or an item draws beside the row: its bar, its bullet or number, or its box, which
/// `on_task` makes one to press.
fn Ui::text_level(
  self : Ui,
  sc : @signal.Scope,
  line : @signal.NodeHandle,
  level : TextLevel,
  top : () -> Float,
  task : () -> String,
  on_task? : () -> Unit,
  focus_task~ : Bool = false,
) -> Unit {
  let ui = self
  let slot = ui.add_box(
    sc,
    line,
    0UL,
    layout=column_layout().with_w(Pt(level.width)),
  )
  if !(level.bar is NoBar) {
    let bar = ui.surface(sc, slot, paint=p => {
      ..@engine.PaintStyle::default(),
      bg: p.border,
    })
    bar.bind_layout(() => {
      ..column_layout().with_w(Pt(3.0)),
      flex_grow: 1.0,
      align_self: Start,
      margin_t: if level.bar is Below {
        top()
      } else {
        0.0
      },
    })
  }
  match level.marker {
    None | Some(Turn(_)) => ()
    Some(Sign(sign)) => {
      slot.bind_layout(() => {
        ..column_layout().with_w(Pt(level.width)),
        pad_t: top(),
        pad_r: 7.0,
      })
      let bullet = ui.text(
        sc,
        slot,
        () => sign,
        size=text_size,
        color=p => p.text_muted,
        format=@engine.TextFormat::new(align=End, line_height=1.7),
        layout={
          ..@engine.LayoutStyle::default(),
          // A number that is too long for its place grows to the left.
          margin_l: (level.width - 2.0 - Float::from_int(sign.length()) * 9.0).min(
            0.0,
          ),
        },
      )
      ui.driver.set_ax_hidden(bullet, true) |> ignore
    }
    Some(Task(done)) => {
      let box = ui.surface(sc, slot, paint=p => {
        ..@engine.PaintStyle::default(),
        bg: if done {
          p.accent
        } else {
          @nb.Color::transparent()
        },
        border_color: if done {
          p.accent
        } else {
          p.text_muted
        },
        radius: @nb.Corners::all(4.0),
      })
      box.bind_layout(() => {
        ..column_layout().with_w(Pt(15.0)).with_h(Pt(15.0)),
        border_width: 1.0,
        margin_t: top() + 5.0,
        align_items: Center,
        justify_content: Center,
      })
      if done {
        let mark = ui.text(
          sc,
          box,
          () => "✓",
          size=11.0,
          color=_ => @nb.Color::rgb(255, 255, 255),
          format=@engine.TextFormat::new(weight=Bold),
        )
        ui.driver.set_ax_hidden(mark, true) |> ignore
      }
      ui.driver.set_ax_role(box, Some(CheckBox(done))) |> ignore
      ui.bind_ax_label(sc, box, task)
      if on_task is Some(press) {
        // The rich editor keeps the caret when a task is clicked.
        if !focus_task {
          ui.driver.on_action(box, press) |> ignore
          return
        }
        box.bind_control_flags(() => @engine.ctrl_focusable)
        box.bind_style_deltas(() => {
          ui.palette.get().control_style(Ghost).deltas(0)
        })
        ui.driver.on_action(box, press, keys=() => [(return_chord(), press)])
        |> ignore
      }
    }
  }
}

///|
/// A paragraph, a heading or a cell. `key` names its text in the selection.
fn TextViewBuild::words(
  self : TextViewBuild,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  inlines : () -> Array[@markdown.Inline],
  key~ : UInt64,
  level~ : Int32 = 0,
  soft~ : Bool = false,
  struck~ : Bool = false,
  header~ : Bool = false,
  cell~ : Bool = false,
  align~ : @engine.TextAlign = Start,
  press? : () -> Unit,
) -> @signal.NodeHandle {
  let ui = self.ui
  let (size, line_height) = if level > 0 {
    let (size, line_height, _) = heading_metrics(level)
    (size, line_height)
  } else if header {
    (header_size, 1.5)
  } else if cell {
    (cell_size, 1.5)
  } else {
    (text_size, 1.7)
  }
  let muted = soft || header
  let color = (p : Palette) => if muted { p.text_muted } else { p.text_primary }
  let links : TextLinks = { known: [], next: 0UL, }
  let formulas = if self.rows is { math: Some(math), rooms: Some(rooms), .. } {
    Some((math.formulas)(sc, size, rooms))
  } else {
    None
  }
  let (node, text) = ui.rich_paragraph(
    sc,
    parent,
    () => {
      self.runs(inlines(), links, formulas, ui.palette.get(), struck, press?)
    },
    size~,
    color~,
    wrap=true,
    format=@engine.TextFormat::new(
      weight=if level > 0 || header { Semibold } else { Regular },
      line_height~,
      align~,
    ),
    key=0UL,
    layout=@engine.LayoutStyle::default(),
    menu?=if self.options.link_menu {
      Some((owner, link, k) => {
        if links.known.iter().find_first(l => l.key == k) is Some(l) {
          self.link_menu(owner, link, l.link)
        }
      })
    } else {
      None
    },
  )
  if formulas is Some(formulas) {
    (formulas.mount)(ui, text, inlines, color, cell || header)
  }
  self.add_leaf(sc, key, node)
  node
}

///|
/// Tells the selection which node has the text of an item: `node`, or the text in it.
fn TextViewBuild::add_leaf(
  self : TextViewBuild,
  sc : @signal.Scope,
  key : UInt64,
  node : @signal.NodeHandle,
) -> Unit {
  let scene = self.ui.scene()
  let leaves = self.rows.leaves
  let id = if scene.text_of(node.id()) is Some(_) {
    node.id()
  } else {
    scene
    .children_ids(node.id())
    .iter()
    .find_first(id => scene.text_of(id) is Some(_))
    .unwrap_or(node.id())
  }
  leaves[key] = id
  sc.on_cleanup(() => if leaves.get(key) == Some(id) { leaves.remove(key) })
}

///|
/// A link of one text: where it leads, what it says, and a key that no other link there had.
priv struct TextLink {
  link : @markdown.Link
  text : String
  key : UInt64
}

///|
priv struct TextLinks {
  mut known : Array[TextLink]
  mut next : UInt64
}

///|
/// The links of `inlines` in order. One that was there keeps its key: the one with its target and
/// text, or the only one left with its target. Where several could be it, it is a new link, so that
/// a press or the focus never goes over to one it was not for.
fn TextLinks::update(
  self : TextLinks,
  inlines : Array[@markdown.Inline],
) -> Unit {
  let now : Array[TextLink] = []
  let mut before = None
  for inline in inlines {
    let (link, text) = match inline {
      Text(span) => (span.link, span.text)
      Image(image) => (image.link, image.alt)
      Math(formula) => (formula.link, formula.source)
    }
    if link is Some(to) {
      if link == before && now.last() is Some(last) {
        now[now.length() - 1] = { ..last, text: last.text + text, }
      } else {
        now.push({ link: to, text, key: 0UL, })
      }
    }
    before = link
  }
  let mut left = self.known
  for by_text in [true, false] {
    let name = (l : TextLink) => {
      (l.link.url, l.link.title, if by_text { l.text } else { "" })
    }
    let were : Map[(String, String, String), Array[UInt64]] = Map([])
    for l in left {
      were.get_or_init(name(l), () => []).push(l.key)
    }
    let are : Map[(String, String, String), Array[Int32]] = Map([])
    for i, l in now {
      if l.key == 0UL {
        are.get_or_init(name(l), () => []).push(i)
      }
    }
    for name, places in are {
      if were.get(name) is Some(keys) &&
        keys.length() == places.length() &&
        (by_text || keys.length() == 1) {
        for n, i in places {
          now[i] = { ..now[i], key: keys[n], }
        }
        were.remove(name)
      }
    }
    left = left.filter(l => were.contains(name(l)))
  }
  for i, l in now {
    if l.key == 0UL {
      self.next += 1UL
      now[i] = { ..l, key: self.next, }
    }
  }
  self.known = now
}

///|
fn TextViewBuild::runs(
  self : TextViewBuild,
  inlines : Array[@markdown.Inline],
  links : TextLinks,
  formulas : TextFormulas?,
  palette : Palette,
  struck : Bool,
  press? : () -> Unit,
) -> Array[RichRun] {
  links.update(inlines)
  let boxes = formulas.map_or([], f => (f.update)(inlines))
  let mut formulas_seen = 0
  let runs = []
  let mut at = -1
  let mut before = None
  for inline in inlines {
    let (span, picture) = match inline {
      Text(span) => (span, false)
      Image(image) => (@markdown.Span::new(image.alt, link?=image.link), true)
      Math(formula) =>
        (@markdown.Span::new(object_character, link?=formula.link), false)
    }
    let joined = span.link is Some(_) && span.link == before
    if span.link is Some(_) && !joined {
      at += 1
    }
    before = span.link
    runs.push(
      RichRun::new(
        span.text,
        color?=if picture && span.link is None {
          Some(palette.text_muted)
        } else if press is Some(_) && span.link is None {
          Some(palette.text_primary)
        } else {
          None
        },
        background=if span.code || span.tag is @markdown.Keyboard {
          mix_color(palette.bg_hover, palette.bg_input, 128)
        } else if span.tag is @markdown.Marked {
          mix_color(palette.warning, palette.bg_surface, 96)
        } else {
          @nb.Color::transparent()
        },
        weight?=if span.strong { Some(Semibold) } else { None },
        italic?=if span.emphasis || picture { Some(true) } else { None },
        family?=if span.code || span.tag is @markdown.Keyboard {
          Some(Mono)
        } else {
          None
        },
        scale=if span.code {
          0.88
        } else if span.tag is @markdown.Subscript ||
          span.tag is @markdown.Superscript ||
          span.tag is @markdown.Footnote {
          0.78
        } else {
          1.0
        },
        underline?=if span.tag is @markdown.Underlined {
          Some(true)
        } else if press is Some(_) && span.link is None {
          Some(false)
        } else {
          None
        },
        strikethrough=span.strikethrough || struck,
        on_press?=match span.link {
          Some(link) => Some(() => (self.on_link)(link))
          None => press
        },
        key?=if span.link is Some(_) { Some(links.known[at].key) } else { None },
        joined~,
      ),
    )
    if inline is Math({ tex: said, .. }) &&
      boxes.get(formulas_seen) is Some(box) &&
      runs.pop() is Some(run) {
      formulas_seen += 1
      runs.push({ ..run, said, style: (start, _, _, _) => box(start), })
    }
  }
  runs
}

///|
/// Code under a bar with its language and a button that copies it. Long lines scroll sideways.
fn TextViewBuild::code(
  self : TextViewBuild,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  code : () -> @markdown.CodeBlock,
) -> Unit {
  let ui = self.ui
  let frame = ui.text_frame(sc, parent)
  let bar = ui.add_box(sc, frame, 0UL, layout={
    ..column_layout(),
    direction: Row,
    align_items: Center,
    justify_content: SpaceBetween,
    pad_l: 14.0,
    pad_r: 4.0,
    pad_t: 4.0,
  })
  if self.options.show_language {
    ui.text(sc, bar, () => code().language, size=12.0, color=p => p.text_muted)
    |> ignore
  }
  if self.options.code_actions is Some(add) {
    add(sc, bar, code)
  }
  ui.copy_button(
    sc,
    bar,
    ui.next_key(),
    () => code().code,
    label?=self.copy_label,
    done?=self.copied_label,
  )
  |> ignore
  let wrap = self.options.wrap_code
  let view = if wrap {
    frame
  } else {
    self.sideways(sc, frame, () => code().language)
  }
  let text = ui.text(
    sc,
    view,
    () => code().code,
    wrap~,
    size=13.0,
    color=p => p.text_primary,
    format=@engine.TextFormat::new(family=Mono, line_height=1.6),
    layout={
      ..@engine.LayoutStyle::default(),
      flex_shrink: 0.0,
      margin_l: 14.0,
      margin_r: 14.0,
      margin_t: 4.0,
      margin_b: 14.0,
    },
  )
  if self.highlight is Some(highlight) {
    text.bind_text_runs(() => highlight(code(), ui.palette.get()))
  }
  self.add_leaf(sc, key, text)
}

///|
/// The rounded box of code and of a table.
fn Ui::text_frame(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
) -> @signal.NodeHandle {
  let ui = self
  let frame = ui.surface(
    sc,
    parent,
    layout={ ..column_layout(), border_width: 1.0, overflow: Clip, },
    paint=p => {
      ..@engine.PaintStyle::default(),
      bg: p.bg_input,
      border_color: p.border,
      radius: @nb.Corners::all(8.0),
    },
  )
  ui.scene().set_control_flags(frame.id(), @engine.ctrl_clip_rounded) |> ignore
  frame
}

///|
/// A box that scrolls sideways when what is in it is wider, and is then a stop in the Tab order.
fn TextViewBuild::sideways(
  self : TextViewBuild,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  label : () -> String,
) -> @signal.NodeHandle {
  let ui = self.ui
  let view = ui.surface(
    sc,
    parent,
    layout={ ..column_layout(), direction: Row, overflow: Clip, },
    deltas=p => {
      [
        {
          mask: @engine.StateMask::focus_visible(),
          patch: @engine.patch().outline(2.0, p.focus_ring, offset_pt=-2.0),
        },
      ]
    },
  )
  let scroll = ui.driver.watch_scroll(view)
  let wide = sc.memo(() => scroll.content().0 > scroll.viewport().0 + 0.5)
  view.bind_control_flags(() => control_flags(true, 0U, focusable=wide.get()))
  ui.driver.set_ax_role(view, Some(Group)) |> ignore
  ui.bind_ax_label(sc, view, label)
  ui.driver.on_keys(
    view,
    () => {
      if wide.get() {
        scroll_keys(scroll, true).filter(k => {
          k.0 == @engine.chord_key(0U, @engine.vk_left) ||
          k.0 == @engine.chord_key(0U, @engine.vk_right) ||
          k.0 == @engine.chord_key(0U, @engine.vk_home) ||
          k.0 == @engine.chord_key(0U, @engine.vk_end)
        })
      } else {
        []
      }
    },
    repeat=_ => true,
  )
  |> ignore
  ui.scrollbar(sc, parent, scroll, horizontal=true, enabled=() => wide.get())
  |> ignore
  view
}

///|
fn TextViewBuild::picture(
  self : TextViewBuild,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  shown : TextPicture,
) -> Unit {
  let ui = self.ui
  let driver = ui.driver
  let image = shown.image
  let picture = ui.image(
    sc,
    parent,
    () => shown.source,
    alt=image.alt,
    radius=8.0,
    layout={
      ..@engine.LayoutStyle::default().with_max_w(Pct(100.0)),
      align_self: Start,
      flex_shrink: 0.0,
    },
  )
  guard image.link is Some(link) else {
    if self.options.on_image is Some(show) {
      let press = () => show(image)
      picture.bind_control_flags(() => {
        @engine.ctrl_focusable | @engine.ctrl_clip_rounded
      })
      picture.bind_style_deltas(() => {
        ui.palette.get().control_style(Ghost).deltas(0)
      })
      driver.set_ax_role(picture, Some(Button)) |> ignore
      driver.on_action(picture, press, keys=() => [(return_chord(), press)])
      |> ignore
    }
    return
  }
  let press = () => (self.on_link)(link)
  if shown.aside {
    driver.on_action(picture, press) |> ignore
    driver.mark_link(picture) |> ignore
  } else {
    ui.make_link(sc, picture, press, ring=2.0, label=() => {
      if image.alt.is_blank() {
        link.url
      } else {
        image.alt
      }
    })
  }
  if self.options.link_menu {
    self.link_menu(sc, picture, link)
  }
  picture.bind_control_flags(() => {
    control_flags(true, @engine.ctrl_clip_rounded, focusable=!shown.aside)
  })
}

///|
/// How wide a text is about: enough to share out columns before anything is laid out.
fn guess_width(text : String, size : Float) -> Float {
  let mut n : Float = 0.0
  for c in text {
    n += if c.to_int() >= 0x1100 { 1.0 } else { 0.56 }
  }
  n * size
}

///|
/// The least width of each column, and its share of the room that is left. A column may wrap down
/// to about half of its widest text. All rows get the same widths, so they line up.
fn TextRows::column_widths(
  self : TextRows,
  table : @markdown.Table,
) -> Array[(Float, Float)] {
  // The widest text, and the widest formula: that one does not wrap.
  let widest : Array[(Float, Float)] = table.header.map(_ => (0.0, 0.0))
  for r, row in [table.header, ..table.rows] {
    let size = if r == 0 { header_size } else { cell_size }
    for i, cell in row {
      // An app's own document may have a row that is too long.
      guard i < widest.length() else { break }
      let mut whole = guess_width(text_with(cell, _ => ""), size)
      let mut formula : Float = 0.0
      for inline in cell {
        if inline is Math(f) &&
          self.rooms is Some(rooms) &&
          (rooms.box)(f, size) is Some(box) {
          whole += box.width
          formula = formula.max(box.width)
        }
      }
      widest[i] = (widest[i].0.max(whole), widest[i].1.max(formula))
    }
  }
  widest.map(w => {
    let whole = w.0 + 26.0
    let least = if whole <= 160.0 {
      whole.max(48.0)
    } else {
      (whole * 0.5).clamp(min=160.0, max=420.0)
    }
    (least.max(w.1 + 26.0), whole)
  })
}

///|
fn TextViewBuild::table(
  self : TextViewBuild,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  table : () -> @markdown.Table,
) -> Unit {
  let ui = self.ui
  let frame = ui.text_frame(sc, parent)
  if self.options.table_actions is Some(add) {
    let bar = ui.add_box(sc, frame, 0UL, layout={
      ..column_layout(),
      direction: Row,
      align_items: Center,
    })
    add(sc, bar, table)
  }
  let view = self.sideways(sc, frame, () => "")
  sc.effect(() => {
    let t = table()
    ui.driver.set_ax_role(
      view,
      Some(Table(t.rows.length() + 1, t.align.length())),
    )
    |> ignore
  })
  let widths = sc.memo(() => self.rows.column_widths(table()))
  // The lines between the rows are what shows of it.
  let grid = ui.surface(sc, view, paint=p => {
    ..@engine.PaintStyle::default(),
    bg: p.border,
  })
  grid.bind_layout(() => {
    let least = widths.get().fold(init=(0.0 : Float), (sum, w) => sum + w.0)
    { ..column_layout().with_w(Pct(100.0)).with_min_w(Pt(least)), gap: 1.0, }
  })
  @signal.for_each_in(
    sc,
    grid,
    () => Array::makei(table().rows.length() + 1, r => r.to_uint64() + 1UL),
    (rsc, k) => {
      let r = (k - 1UL).to_int()
      let row = ui.surface(
        rsc,
        grid,
        layout={ ..column_layout(), direction: Row, },
        paint=p => {
          ..@engine.PaintStyle::default(),
          bg: if r == 0 {
            p.bg_input
          } else {
            p.bg_surface
          },
        },
      )
      ui.driver.set_ax_role(row, Some(TableRow(r + 1, false))) |> ignore
      let aligns = rsc.memo(() => table().align)
      @signal.for_each_in(
        rsc,
        row,
        // A column whose alignment arrives later is another one.
        () => {
          aligns
          .get()
          .mapi((c, align) => {
            c.to_uint64() * 4UL +
            (match align {
              Natural | Left => 1UL
              Center => 2UL
              Right => 3UL
            })
          })
        },
        (csc, k) => {
          let c = (k / 4UL).to_int()
          let cell = ui.new_box(csc, 0UL)
          let loc = @signal.AxCell::new(r + 1, c + 1).unwrap()
          ui.driver.set_ax_role(
            cell,
            Some(
              if r == 0 {
                ColumnHeader(loc, Unsorted)
              } else {
                Cell(loc, false)
              },
            ),
          )
          |> ignore
          cell.bind_layout(() => {
            let (least, share) = widths.get().get(c).unwrap_or((48.0, 1.0))
            {
              ..column_layout().with_w(Pt(least)),
              flex_grow: share,
              pad_l: 12.0,
              pad_r: 12.0,
              pad_t: 7.0,
              pad_b: 7.0,
            }
          })
          // While a table grows, the cells that are there do nothing.
          let inlines = csc.memo(() => table_cell(table(), r, c))
          ui.bind_ax_label(csc, cell, () => text_with(inlines.get(), f => f.tex))
          self.words(
            csc,
            cell,
            () => inlines.get(),
            key=item_key(key, r, c),
            header=r == 0,
            cell=true,
            align=match k % 4UL {
              2UL => Center
              3UL => End
              _ => Start
            },
          )
          |> ignore
          cell
        },
      )
      row
    },
  )
}
