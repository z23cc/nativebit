///|
priv struct Reader {
  f : Fx
  view : @widgets.TextView
  source : @signal.Signal[@widgets.TextSource]
  shaper : @engine.DeterministicMetricsShaper
  height : @signal.Signal[Float]
}

///|
fn reader(
  initial : @widgets.TextSource,
  bounded : Bool,
  w~ : Float = 480.0,
  h~ : Float = 400.0,
  follow_end~ : Bool = false,
  selectable~ : Bool = true,
  options? : @widgets.TextViewOptions,
  on_link? : (@markdown.Link) -> Unit,
  image? : (@markdown.Image) -> @signal.ImageSource?,
  highlight? : (@markdown.CodeBlock, @widgets.Palette) -> Array[@engine.TextRun],
) -> Reader raise {
  let f = layered_fx(w~)
  if bounded || image is Some(_) {
    f.driver.set_surface_host(
      Some(
        @signal.SurfaceHost::new(
          @engine.MockPixelPort::new(),
          images=@engine.MockImagePort::new(),
        ),
      ),
    )
  }
  let source = f.scope.signal(initial)
  let height = f.scope.signal(h)
  let view = f.ui.text_view(
    f.scope,
    f.root,
    10UL,
    () => source.get(),
    height?=if bounded { Some(() => height.get()) } else { None },
    follow_end~,
    selectable~,
    options?,
    on_link?,
    image?,
    highlight?,
    label="Article",
  )
  let r : Reader = {
    f,
    view,
    source,
    height,
    shaper: @engine.DeterministicMetricsShaper::new(),
  }
  r.frame()
  r
}

///|
fn Reader::frame(self : Reader) -> Unit raise {
  let d = self.f.driver
  if d.surface_host() is None {
    self.f.frame_with(self.shaper)
    return
  }
  for _ in 0..<6 {
    match d.frame_ext(self.shaper, viewport_w=480.0, viewport_h=640.0) {
      Staged(Accepted) => ()
      Unchanged => ()
      _ => fail("frame rejected")
    }
    if !d.ext_needs_frame() {
      break
    }
  }
}

///|
fn Reader::nodes(self : Reader) -> Array[@engine.StableId] {
  let scene = self.f.scene()
  let ids = [self.view.node.id()]
  for i = 0; i < ids.length(); i = i + 1 {
    ids.append(scene.children_ids(ids[i]))
  }
  ids
}

///|
fn Reader::text_id(self : Reader, text : String) -> @engine.StableId raise {
  for id in self.nodes() {
    if self.f.scene().text_of(id) is Some((s, _)) && s == text {
      return id
    }
  }
  fail("missing text \{text.escape()}")
}

///|
fn Reader::ax(self : Reader) -> Array[AxView] {
  ax_view(self.f.driver.encode_ax_packet_v7(1U).unwrap())
}

///|
fn Reader::named(self : Reader, label : String) -> @engine.StableId raise {
  for row in self.ax() {
    if row.label == label {
      for id in self.nodes() {
        if row.packed == ((id.gen.to_uint64() << 32) | id.idx.to_uint64()) {
          return id
        }
      }
    }
  }
  fail("missing label \{label}")
}

///|
fn Reader::point(
  self : Reader,
  text : String,
  offset : Int32,
) -> (Float, Float) raise {
  let id = self.text_id(text)
  let r = self.f.scene().text_range_rects(self.shaper, id, offset, offset + 1)[0]
  (r.x + 1.0, r.y + r.h / 2.0)
}

///|
fn Reader::drag(
  self : Reader,
  from : (Float, Float),
  to : (Float, Float),
) -> Unit {
  let d = self.f.driver
  d.push_pointer(from.0, from.1, Down)
  d.push_pointer(to.0, to.1, Move)
  d.push_pointer(to.0, to.1, Up)
}

///|
fn Reader::chord(self : Reader, key : Char) -> Unit {
  let d = self.f.driver
  d.push_key(@signal.KeyInput::chord(d.primary_mod(), key)) |> ignore
}

///|
test "text view copies a drag through a list, table cells and code in reading order" {
  let md = "begin\n\n- one\n- **two**\n\nA|B\n-|-\nx|y\n\n```mbt\ncode line\n```"
  for bounded in [false, true] {
    let r = reader(Markdown(md), bounded)
    let writes = r.f.capture_copies()
    r.drag(r.point("begin", 1), r.point("code line", 4))
    r.chord('c')
    assert_eq(writes, ["egin\none\ntwo\nA\tB\nx\ty\ncode"])
    check_selection(r.view.region.unwrap(), 1, 4, writes[0])
  }
}

///|
test "word and line clicks in cells and code are local to that item" {
  let code = "first line\nsecond line"
  let md = "A|B\n-|-\ncell text|y\n\n```\n" + code + "\n```"
  for bounded in [false, true] {
    let r = reader(Markdown(md), bounded)
    for
      (text, offset, start, word, line) in [
        ("cell text", 1, 0, "cell", "cell text"),
        (code, 12, 11, "second", "second line"),
      ] {
      let (x, y) = r.point(text, offset)
      for i in 1..<4 {
        r.f.driver.push_pointer(
          x,
          y,
          Down,
          now_ns=i.to_uint64() * 100_000_000UL,
        )
        r.f.driver.push_pointer(x, y, Up)
        if i > 1 {
          let expected = if i == 2 { word } else { line }
          check_selection(
            r.view.region.unwrap(),
            start,
            start + expected.length(),
            expected,
          )
        }
      }
    }
  }
}

///|
test "text view links activate on click and Return but a drag only selects" {
  for bounded in [false, true] {
    let calls = []
    let r = reader(Markdown("[Read more](/url \"Details\")"), bounded, on_link=l => {
      calls.push((l.url, l.title))
    })
    let start = r.point("Read more", 1)
    r.f.click_at(start.0, start.1)
    assert_eq(calls, [("/url", "Details")])
    r.f.press(@engine.vk_return) |> ignore
    assert_eq(calls.length(), 2)
    r.drag(start, r.point("Read more", 6))
    check_selection(r.view.region.unwrap(), 1, 6, "ead m")
    assert_eq(calls, [("/url", "Details"), ("/url", "Details")])
  }
}

///|
test "text view exposes heading levels, task labels and states, a rule, a link and its name" {
  let md = "# One\n## Two\n### Three\n#### Four\n##### Five\n###### Six\n\n- [ ] Todo\n- [x] Done\n\n---\n\n[link](u)"
  for bounded in [false, true] {
    let r = reader(Markdown(md), bounded, h=600.0)
    let ax = r.ax()
    assert_true(ax.any(a => a.role == 1U && a.label == "Article"))
    assert_eq(ax.filter(a => a.role == 34U).map(a => a.row_index), [
      1, 2, 3, 4, 5, 6,
    ])
    assert_eq(
      ax
      .filter(a => a.role == 11U)
      .map(a => (a.label, has(a.flags, ax_checked))),
      [("Todo", false), ("Done", true)],
    )
    assert_eq(ax.filter(a => a.role == 30U).length(), 1)
    assert_eq(ax.filter(a => a.role == 25U).map(a => a.label), ["link"])
  }
}

///|
test "disabling selection leaves no region or copy shortcut" {
  for bounded in [false, true] {
    let r = reader(Markdown("plain"), bounded, selectable=false)
    assert_true(r.view.region is None)
    let writes = r.f.capture_copies()
    r.drag(r.point("plain", 0), r.point("plain", 4))
    r.chord('a')
    r.chord('c')
    assert_eq(writes, [])
    assert_true(r.f.driver.cursor() != Some(IBeam))
  }
}

///|
test "the code toolbar waits for a receipt and highlight ranges follow the palette" {
  let code = "let x = 1\n  x"
  for bounded in [false, true] {
    let seen = []
    let r = reader(Markdown("```mbt\n" + code + "\n```"), bounded, highlight=(
      block,
      p,
    ) => {
      seen.push((block.language, block.code, p.accent))
      [@engine.TextRun::colored(0, 3, p.accent)]
    })
    let id = r.text_id(code)
    for p in [@widgets.Palette::light(), @widgets.Palette::dark()] {
      r.f.ui.set_palette(p)
      r.frame()
      assert_eq(seen.last(), Some(("mbt", code, p.accent)))
      let runs = r.f.scene().text_runs(id)
      assert_eq(runs.length(), 1)
      assert_eq(
        (runs[0].start, runs[0].end, runs[0].color()),
        (0, 3, Some(p.accent)),
      )
    }
    let writes = []
    let receipts : Array[(@signal.ClipboardResult) -> Unit] = []
    r.f.driver.set_clipboard_writer(
      Some((text, done) => {
        writes.push(text)
        receipts.push(done)
      }),
    )
    let button = r.named("Copy")
    let (x, y) = center(r.f.scene().abs_rect(button).unwrap())
    r.f.click_at(x, y)
    assert_eq(writes, [code])
    r.frame()
    assert_eq(r.named("Copy"), button)
    receipts[0](Done)
    r.frame()
    assert_eq(r.named("Copied"), button)
  }
}

///|
test "streaming preserves finished text nodes and selection at every prefix" {
  let first = "# Title\n\nstart here\n\n"
  let tail = "**bold** and `inline`\n\n```mbt\nx = 1\n```\n\n| a | b |\n| - | - |\n| c | d |"
  for bounded in [false, true] {
    let r = reader(Growing(first), bounded)
    let title = r.text_id("Title")
    let start = r.text_id("start here")
    r.drag(r.point("start here", 0), r.point("start here", 5))
    let mut table = None
    let mut code = None
    for i in 0..<(tail.length() + 1) {
      let text = first + tail[:i].to_owned()
      r.source.set(Growing(text))
      r.frame()
      assert_eq(r.text_id("Title"), title)
      assert_eq(r.text_id("start here"), start)
      check_selection(r.view.region.unwrap(), 0, 5, "start")
      let words = r
        .nodes()
        .filter_map(id => r.f.scene().text_of(id).map(t => t.0))
      for word in words {
        assert_false(
          word.contains("*") || word.contains("`") || word.contains("|"),
          msg=text,
        )
      }
      if code is Some(id) {
        assert_eq(r.text_id("mbt"), id)
      } else if words.contains("mbt") {
        code = Some(r.text_id("mbt"))
      }
      if table is Some(id) {
        assert_eq(r.inner_scroll("a"), id)
      } else if words.contains("a") {
        table = Some(r.inner_scroll("a"))
      }
    }
    assert_true(code is Some(_) && table is Some(_))
    r.source.set(Markdown(first + tail))
    r.frame()
    assert_eq(r.text_id("start here"), start)
    assert_eq(r.text_id("mbt"), code.unwrap())
    assert_eq(r.inner_scroll("a"), table.unwrap())
    check_selection(r.view.region.unwrap(), 0, 5, "start")
  }
}

///|
test "follow end tracks growth and height changes until a user scrolls up and back" {
  let text = "line\n\n".repeat(93) + "anchor\n\n" + "line\n\n".repeat(6)
  let r = reader(Growing(text), true, h=120.0, follow_end=true)
  let s = r.view.scroll.unwrap()
  assert_true(s.at_edge().3 && s.offset().1 > 0.0)
  let before = s.offset().1
  r.source.set(Growing(text + "more\n\n"))
  r.frame()
  assert_true(s.at_edge().3 && s.offset().1 > before)
  assert_true(r.f.driver.push_scroll(40.0, 60.0, 0.0, -200.0))
  r.frame()
  assert_false(s.at_edge().3)
  // Row measurements can change the estimated scroll offset while the same text stays put.
  let held = r.f.scene().abs_rect(r.text_id("anchor")).unwrap().y
  r.source.set(Growing(text + "more\n\nlast"))
  r.frame()
  assert_eq(r.f.scene().abs_rect(r.text_id("anchor")).unwrap().y, held)
  assert_false(s.at_edge().3)
  assert_true(r.f.driver.push_scroll(40.0, 60.0, 0.0, 10000.0))
  r.frame()
  assert_true(s.at_edge().3)
  r.source.set(Growing(text + "more\n\nlast\n\nagain"))
  r.frame()
  assert_true(s.at_edge().3)
  r.height.set(180.0)
  r.frame()
  assert_eq(s.viewport().1, 180.0)
  assert_true(s.at_edge().3)
}

///|
test "an unresolved image remains inline with its link, label and surrounding text" {
  for bounded in [false, true] {
    for ask in [false, true] {
      let calls = []
      let r = reader(
        Markdown("a [![missing](pic)](url) b"),
        bounded,
        image?=if ask { Some(_ => None) } else { None },
        on_link=l => calls.push(l.url),
      )
      let (x, y) = r.point("a missing b", 3)
      r.f.click_at(x, y)
      assert_eq(calls, ["url"])
      let writes = r.f.capture_copies()
      let region = r.view.region.unwrap()
      region.select_all()
      region.copy()
      assert_eq(writes, ["a missing b"])
    }
  }
}

///|
test "a linked picture fits its column and activates on press and Return" {
  for bounded in [false, true] {
    let calls = []
    let r = reader(
      Markdown("[![photo](pic)](/full \"Full size\")"),
      bounded,
      w=24.0,
      image=img => {
        if img.url == "pic" {
          Some(Data("test", widget_png))
        } else {
          None
        }
      },
      on_link=l => calls.push((l.url, l.title)),
    )
    let id = r.named("photo")
    let rect = r.f.scene().abs_rect(id).unwrap()
    assert_eq((rect.w, rect.h), (24.0, 12.0))
    assert_true(r.ax().any(a => a.label == "photo" && a.role == 25U))
    let (x, y) = center(rect)
    r.f.click_at(x, y)
    assert_eq(calls, [("/full", "Full size")])
    r.f.press(@engine.vk_return) |> ignore
    assert_eq(calls, [("/full", "Full size"), ("/full", "Full size")])
  }
}

///|
test "image auto height follows the width after the maximum is applied" {
  let auto = @engine.LayoutStyle::default()
  for (layout, w) in [(auto, 40.0F), (auto.with_max_w(Pt(16.0)), 16.0F)] {
    let (f, _) = picture_fx()
    let image = f.ui.image(
      f.scope,
      f.root,
      () => Data("photo", widget_png),
      alt="photo",
      layout~,
    )
    f.picture_frames()
    for id in [image.id(), f.scene().children_ids(image.id())[0]] {
      let box = f.scene().abs_rect(id).unwrap()
      assert_eq((box.w, box.h), (w, w * 0.5))
    }
  }
}

///|
test "a document table ignores cells beyond its header" {
  let cell = (s : String) => [@markdown.Inline::Text(@markdown.Span::new(s))]
  let table : @markdown.Table = {
    align: [Natural],
    header: [cell("A")],
    rows: [[cell("one"), cell("extra")]],
  }
  for bounded in [false, true] {
    let r = reader(Document({ blocks: [Table(table)], }), bounded)
    let region = r.view.region.unwrap()
    region.select_all()
    assert_eq(region.selected_text(), "A\none")
    assert_true(r.text_id("one").is_present())
  }
}

///|
test "ten thousand paragraphs copy in full without building offscreen rows" {
  let r = reader(Markdown("a\n\n".repeat(9999) + "last"), true, h=120.0)
  let d = r.f.driver
  let writes = r.f.capture_copies()
  let count = r.f.scene().live_node_count()
  assert_true(count < 500)
  r.view.region.unwrap().take_focus()
  r.chord('a')
  r.chord('c')
  assert_eq(writes.length(), 1)
  assert_true(writes[0] == "a\n".repeat(9999) + "last")
  assert_eq(d.scene().live_node_count(), count)
}

///|
test "a virtual selection repaints on return and Shift+Right reveals an unmounted row" {
  let r = reader(
    Markdown("first\n\nsecond\n\n" + "later\n\n".repeat(500)),
    true,
    h=120.0,
  )
  let s = r.view.scroll.unwrap()
  let region = r.view.region.unwrap()
  let writes = r.f.capture_copies()
  let first = r.text_id("first")
  let second = r.text_id("second")
  let (x, y) = r.point("first", 0)
  r.drag((x, y), (x + 60.0, y))
  check_selection(region, 0, 5, "first")
  s.set_offset(0.0, 5000.0)
  r.frame()
  assert_false(r.f.scene().is_valid(first))
  assert_false(r.f.scene().is_valid(second))
  check_selection(region, 0, 5, "first")
  s.set_offset(0.0, 0.0)
  r.frame()
  let now = r.text_id("first")
  assert_true(now != first)
  let paint = @engine.decode_packet(r.f.driver.staged_packet().unwrap())
  let ink = r.f.ui.palette.peek().selection()
  assert_true(paint.quads.any(q => q.fill == ink && q.w > 0.0))
  r.chord('c')
  assert_eq(writes, ["first"])
  let next = r.text_id("second")
  s.set_offset(0.0, 5000.0)
  r.frame()
  assert_false(r.f.scene().is_valid(next))
  r.f.press(@engine.vk_right, mods=@engine.mod_shift) |> ignore
  r.frame()
  check_selection(region, 0, 0, "first\n")
  assert_true(
    r.f
    .scene()
    .settled_node(r.text_id("second"), 480.0, 640.0)
    .unwrap()
    .visible_rect()
    is Some(_),
  )
}

///|
test "dragging below a text viewport scrolls and extends the selection" {
  let r = reader(Markdown("start\n\n" + "next\n\n".repeat(100)), true, h=90.0)
  let d = r.f.driver
  let s = r.view.scroll.unwrap()
  let (x, y) = r.point("start", 0)
  d.push_pointer(x, y, Down)
  d.push_pointer(70.0, 155.0, Move)
  let region = r.view.region.unwrap()
  let initial = region.selected_text()
  for i in 0..<9 {
    d.set_frame_time(100UL + i.to_uint64() * 16UL)
    r.frame()
  }
  let after = region.selected_text()
  assert_true(s.offset().1 > 0.0)
  assert_true(after.has_prefix(initial) && after.length() > initial.length())
  assert_true(after.has_prefix("start\nnext\nnext\nnext"))
  d.push_pointer(70.0, 155.0, Up)
}

///|
fn Reader::inner_scroll(self : Reader, text : String) -> @engine.StableId raise {
  let scene = self.f.scene()
  let ids = self.nodes()
  let mut child = self.text_id(text)
  while child != self.view.node.id() {
    guard ids.iter().find_first(id => scene.children_ids(id).contains(child))
      is Some(parent) else {
      fail("missing parent")
    }
    if scene.is_scroll_container(parent) {
      return parent
    }
    child = parent
  }
  fail("no inner scroller")
}

///|
test "code and tables take horizontal input only when wider than the view" {
  for table in [false, true] {
    for wide in [false, true] {
      let text = if wide { "wide".repeat(30) } else { "short" }
      let block = if table {
        "A|B\n-|-\n" + text + "|c"
      } else {
        "```\n" + text + "\n```"
      }
      let r = reader(
        Markdown(block + "\n\n" + "more\n\n".repeat(40)),
        true,
        w=220.0,
        h=160.0,
      )
      let scene = r.f.scene()
      let outer = r.view.scroll.unwrap()
      let inner = r.inner_scroll(text)
      assert_true(inner != outer.node.id())
      assert_eq(scene.scroll_limits(inner).0 > 0.0, wide)
      let mut focused = false
      for _ in 0..<8 {
        r.f.press(@engine.vk_tab) |> ignore
        r.frame()
        if r.f.focused() == inner {
          focused = true
          break
        }
      }
      assert_eq(focused, wide)
      if !wide {
        continue
      }
      r.f.press(@engine.vk_right) |> ignore
      r.frame()
      assert_true(scene.scroll_offset_d(inner).unwrap().0 > 0.0)
      r.f.press(@engine.vk_left) |> ignore
      r.frame()
      assert_eq(scene.scroll_offset_d(inner).unwrap().0, 0.0)
      let (x, y) = r.point(text, 1)
      let top = outer.offset().1
      assert_true(r.f.driver.push_scroll(x, y, 50.0, 0.0))
      r.frame()
      let left = scene.scroll_offset_d(inner).unwrap().0
      assert_true(left > 0.0)
      assert_eq(outer.offset().1, top)
      assert_true(r.f.driver.push_scroll(x, y, 0.0, 36.0))
      r.frame()
      assert_true(outer.offset().1 > top)
      assert_eq(scene.scroll_offset_d(inner).unwrap().0, left)
    }
  }
}

///|
test "adding and removing a column keeps the selected cells in the same row" {
  let narrow = "A|B\n-|-\napple|berry"
  let wide = "A|B|C\n-|-|-\napple|berry|cherry"
  for bounded in [false, true] {
    let r = reader(Markdown(narrow), bounded)
    let region = r.view.region.unwrap()
    let a = r.text_id("apple")
    let b = r.text_id("berry")
    for text in [wide, narrow] {
      r.drag(r.point("apple", 0), r.point("berry", 3))
      check_selection(region, 0, 3, "apple\tber")
      let selected = region.selection()
      r.source.set(Markdown(text))
      r.frame()
      assert_eq(r.text_id("apple"), a)
      assert_eq(r.text_id("berry"), b)
      assert_true(region.selection() == selected)
      check_selection(region, 0, 3, "apple\tber")
    }
  }
}

///|
test "a selection in a growing header survives every new column and the delimiter" {
  let first = "| apple |"
  let tail = " berry | cherry |\n| - | - | - |\n| a | b | c |"
  for bounded in [false, true] {
    let r = reader(Growing(first), bounded)
    let region = r.view.region.unwrap()
    let id = r.text_id("apple")
    r.drag(r.point("apple", 1), r.point("apple", 4))
    let selected = region.selection()
    for i in 0..<(tail.length() + 1) {
      let md = first + tail[:i].to_owned()
      r.source.set(if i == tail.length() { Markdown(md) } else { Growing(md) })
      r.frame()
      assert_eq(r.text_id("apple"), id, msg=md)
      assert_true(region.selection() == selected, msg=md)
      check_selection(region, 1, 4, "ppl")
    }
  }
}

///|
test "vertical wheel over code in a popup leaves the page behind it still" {
  let r = reader(Markdown("page\n\n".repeat(80)), true, h=600.0)
  let page = r.view.scroll.unwrap()
  let d = r.f.driver
  let line = "wide".repeat(40)
  let code : Ref[@widgets.TextView?] = Ref(None)
  assert_true(
    d.show_layer(r.f.scope, () => true, @signal.LayerSpec::new(20UL), (
      sc,
      mount,
    ) => {
      let panel = @signal.NodeHandle::box(sc, d.scene(), 21UL, layout={
        ..@engine.LayoutStyle::default().with_w(Pt(220.0)),
        direction: Column,
      })
      mount.append(panel) |> ignore
      code.val = Some(
        r.f.ui.text_view(sc, panel, 22UL, () => {
          Markdown("```\n" + line + "\n```")
        }),
      )
    }),
  )
  r.frame()
  let popup = { ..r, view: code.val.unwrap(), }
  let inner = popup.inner_scroll(line)
  let (x, y) = popup.point(line, 1)
  assert_true(d.push_scroll(x, y, 30.0, 0.0))
  assert_eq(d.scene().scroll_offset(inner), Some((30.0, 0.0)))
  assert_false(d.push_scroll(x, y, 0.0, 36.0))
  r.frame()
  assert_eq(page.offset().1, 0.0)
  assert_true(d.push_scroll(20.0, 20.0, 0.0, 36.0))
  r.frame()
  assert_true(page.offset().1 > 0.0)
}

///|
test "text view exposes document lists, quotes and tables without repeating task names" {
  for bounded in [false, true] {
    let r = reader(
      Markdown(
        "> Quote\n\n- One\n- [x] Done\n\n| A | B |\n|---|---|\n| X | Y |",
      ),
      bounded,
      h=600.0,
    )
    let nodes = r.ax()
    let quote = nodes.filter(n => n.label == "Quote")[0]
    assert_eq(nodes[quote.parent_idx].role, 1U)
    assert_eq(
      nodes.filter(n => n.role == 7U).map(n => (n.row_index, n.row_count)),
      [(1, 2), (2, 2)],
    )
    assert_eq(nodes.filter(n => n.label == "Done").map(n => n.role), [11U])
    let table = nodes.filter(n => n.role == 38U)[0]
    assert_eq((table.row_index, table.row_count), (2, 2))
    assert_eq(nodes.filter(n => n.role == 39U).map(n => n.row_index), [1, 2])
    assert_eq(nodes.filter(n => n.role == 40U).map(n => n.label), ["A", "B"])
    assert_eq(
      nodes
      .filter(n => n.role == 42U)
      .map(n => (n.label, n.row_index, n.row_count)),
      [("X", 2, 1), ("Y", 2, 2)],
    )
  }
}

///|
test "virtual text list uses the complete list even after an append" {
  let md = Array::makei(150, i => "- entry \{i}").join("\n")
  let r = reader(Markdown(md), true, h=120.0)
  for total in [150, 151] {
    if total == 151 {
      r.source.set(Markdown(md + "\n- last"))
      r.frame()
    }
    let items = r.ax().filter(n => n.role == 7U)
    assert_true(items.length() > 0 && items.length() < total)
    assert_eq((items[0].row_index, items[0].row_count), (1, total))
  }
}

///|
test "TextView exports backwards selections with clipped links, list numbers and table headers" {
  let r = reader(
    Markdown(
      "3. **hello** [world](https://example.org)\n\n|City|Zone|\n|----|----|\n|Rome|East|\n|York|West|",
    ),
    true,
  )
  let v = r.view
  let region = v.region.unwrap()
  assert_eq(v.selected_html(), "")
  let items = region.text_items()
  assert_true(
    region.select({ key: (items.key)(4), offset: 2, }, {
      key: (items.key)(0),
      offset: 2,
    }),
  )
  let out = v.selected_markdown()
  assert_true(out.contains("3. **llo** [world](https://example.org)"))
  assert_true(
    out.contains("City") &&
    out.contains("Rome") &&
    out.contains("Ea") &&
    !out.contains("East") &&
    !out.contains("York"),
  )
  let html = v.selected_html()
  assert_true(
    html.contains("<strong>llo</strong>") &&
    html.contains("<a href=") &&
    html.contains("<th"),
  )
  assert_true(
    region.select({ key: (items.key)(5), offset: 1, }, {
      key: (items.key)(5),
      offset: 3,
    }),
  )
  let one = v.selected_markdown()
  assert_true(
    one.contains("City") &&
    one.contains("or") &&
    !one.contains("Rome") &&
    !one.contains("York"),
  )
}

///|
test "export keeps the details whose summary is selected" {
  let md = "Before\n\n- item\n\n  <details open>\n  <summary>Outer</summary>\n\n  Body\n\n  <details open>\n  <summary>Inner</summary>\n\n  > Deep\n\n  </details>\n\n  Behind\n\n  </details>\n\n<details>\n<summary>Closed</summary>\n\nHidden\n\n</details>\n\nAfter"
  let r = reader(Markdown(md), false)
  let region = r.view.region.unwrap()
  // Each paragraph behind its levels, from the outside: `-` an item, `>` a quote, and a number for
  // each of the details.
  let shape_of = (document : @richdoc.Document) => {
    let seen : Array[UInt64] = []
    document.blocks
    .map(b => {
      let levels = b.levels
        .iter()
        .map(level => {
          match level {
            Item(_, _) => "-"
            Quote(_) => ">"
            Fold(id) => {
              if !seen.contains(id) {
                seen.push(id)
              }
              seen.search(id).unwrap().to_string()
            }
          }
        })
        .join("")
      let text = if b.body is Paragraph(text) { text.text() } else { "?" }
      "\{levels}:\{text}"
    })
    .join(" ")
  }
  let shape = () => {
    let shape = shape_of(
      @richdoc.read_markdown(r.view.selected_markdown()).document,
    )
    assert_eq(
      shape_of(@richdoc.read_html(r.view.selected_html()).document),
      shape,
    )
    shape
  }
  // 0 Before, 1 item, 2 Outer, 3 Body, 4 Inner, 5 Deep, 6 Behind, 7 Closed, 8 After
  let select = (i, a, j, b) => {
    let key = region.text_items().key
    assert_true(
      region.select({ key: key(i), offset: a, }, { key: key(j), offset: b, }),
    )
  }
  let whole = ":Before -:item -0:Outer -0:Body -01:Inner -01>:Deep -0:Behind 2:Closed :After"
  select(0, 0, 8, 5)
  assert_eq(shape(), whole)
  // Backwards, and from the summary on.
  select(6, 6, 2, 0)
  assert_eq(shape(), "-0:Outer -0:Body -01:Inner -01>:Deep -0:Behind")
  // The outer summary is not selected, or not from its start.
  select(3, 0, 6, 6)
  assert_eq(shape(), "-:Body -0:Inner -0>:Deep -:Behind")
  select(2, 1, 5, 4)
  assert_eq(shape(), "-:uter -:Body -0:Inner -0>:Deep")
  // It ends in a summary.
  select(3, 0, 4, 2)
  assert_eq(shape(), "-:Body -0:In")
  // Nothing of a summary that it stops before.
  select(2, 0, 4, 0)
  assert_eq(shape(), "-0:Outer -0:Body")
  select(5, 0, 7, 0)
  assert_eq(shape(), "->:Deep -:Behind")
  // A summary alone is text.
  select(4, 0, 4, 5)
  assert_eq(shape(), "-:Inner")
  select(5, 0, 6, 6)
  assert_eq(shape(), "->:Deep -:Behind")
  // Another block before them moves the state of the details, not what is copied.
  r.source.set(Markdown("New\n\n" + md))
  r.frame()
  select(1, 0, 9, 5)
  assert_eq(shape(), whole)
  // Details that an item and a quote begin with. The marker is only at the summary.
  r.source.set(
    Markdown(
      "- <details open>\n  <summary>S</summary>\n\n  A\n\n  B\n\n  </details>\n- next\n\n> <details open>\n> <summary>T</summary>\n>\n> C\n>\n> </details>",
    ),
  )
  r.frame()
  select(0, 0, 5, 1)
  assert_eq(shape(), "-0:S -0:A -0:B -:next >1:T >1:C")
}

///|
test "export clips a link on both sides and escapes markup" {
  let r = reader(Markdown("[hello <& world](https://example.org)"), false)
  let region = r.view.region.unwrap()
  let key = (region.text_items().key)(0)
  assert_true(region.select({ key, offset: 1, }, { key, offset: 11, }))
  assert_eq(region.selected_text(), "ello <& wo")
  assert_true(r.view.selected_html().contains("ello &lt;&amp; wo"))
  assert_true(r.view.selected_markdown().contains("](https://example.org)"))
}

///|
test "wide Markdown tables retain the last selected cell beyond one rich table" {
  let header = Array::make(66, "Title").join("|")
  let divider = Array::make(66, "---").join("|")
  let data = Array::make(65, "cell").join("|") + "|Last"
  let r = reader(Markdown(header + "\n" + divider + "\n" + data), true)
  r.view.region.unwrap().select_all()
  assert_true(r.view.selected_html().contains("Last"))
  assert_true(r.view.selected_markdown().contains("Last"))
}

///|
test "a details summary opens and closes its body" {
  let md = "<details>\n<summary>More</summary>\n\nHidden body text.\n\n</details>\n\nAfter."
  let r = reader(Markdown(md), false)
  let labels = () => r.ax().map(a => a.label)
  assert_true(labels().any(l => l.contains("More")))
  assert_true(!labels().any(l => l.contains("Hidden body text.")))
  let row = r.ax().filter(a => a.role == 27U)
  assert_eq(row.map(a => (a.label, has(a.flags, ax_expanded))), [
    ("More", false),
  ])
  let at = r.point("▸ ", 0)
  r.f.click_at(at.0, at.1)
  r.frame()
  assert_true(labels().any(l => l.contains("Hidden body text.")))
  assert_eq(
    r.ax().filter(a => a.role == 27U).map(a => has(a.flags, ax_expanded)),
    [true],
  )
  let at = r.point("▾ ", 0)
  r.f.click_at(at.0, at.1)
  r.frame()
  assert_true(!labels().any(l => l.contains("Hidden body text.")))
}

///|
test "details that start open show their body" {
  let md = "<details open>\n<summary>Shown</summary>\n\nVisible body.\n\n</details>"
  let r = reader(Markdown(md), false)
  assert_true(r.ax().any(a => a.label.contains("Visible body.")))
  assert_eq(
    r.ax().filter(a => a.role == 27U).map(a => has(a.flags, ax_expanded)),
    [true],
  )
}

///|
test "streamed details show the same rows as a fresh view at every prefix" {
  let full = "First.\n\n<details open>\n<summary>One</summary>\n\nBody one.\n\n</details>\n\nMiddle.\n\n<details>\n<summary>Two</summary>\n\nBody two.\n\n</details>\n\nLast.\n\nEnd.\n\nReally."
  let texts = (r : Reader) => {
    r.ax().map(a => a.label).filter(l => l != "" && l != "Article")
  }
  let r = reader(Growing(""), false)
  let mut bad = 0
  for n in 1..<=full.length() {
    let part = full[:n].to_owned()
    r.source.set(Growing(part))
    r.frame()
    let fresh = reader(Growing(part), false)
    if texts(r) != texts(fresh) {
      bad += 1
    }
  }
  assert_eq(bad, 0)
}

///|
test "a summary still opens after streaming" {
  let full = "<details>\n<summary>One</summary>\n\nBody one.\n\n</details>\n\nMiddle.\n\nLast.\n\nEnd."
  let r = reader(Growing(""), false)
  for n in [10, 40, 60, full.length()] {
    r.source.set(Growing(full[:n].to_owned()))
    r.frame()
  }
  let at = r.point("▸ ", 0)
  r.f.click_at(at.0, at.1)
  r.frame()
  assert_true(r.ax().any(a => a.label.contains("Body one.")))
}

///|
test "opening one details does not move another's state" {
  let md = "<details>\n<summary>A</summary>\n\n<details>\n<summary>N</summary>\n\nBody N.\n\n</details>\n\n</details>\n\n<details>\n<summary>B</summary>\n\nBody B.\n\n</details>\n\nEnd."
  let r = reader(Markdown(md), false)
  let labels = () => r.ax().map(a => a.label)
  let at = r.point("▸ ", 0)
  // The first summary on the page is A; open B by its own mark instead:
  // marks are identical, so press by summary position via labels order.
  ignore(at)
  let b = r.ax().filter(a => a.role == 27U)
  assert_eq(b.map(a => a.label), ["A", "B"])
  // Open B through its row's text point.
  let at_b = r.point("B", 0)
  r.f.click_at(at_b.0, at_b.1)
  r.frame()
  assert_true(labels().any(l => l.contains("Body B.")))
  assert_true(!labels().any(l => l.contains("Body N.")))
}

///|
test "an author's own hash link reaches the app" {
  let heard : Array[String] = []
  let r = reader(Markdown("[Go](#details) now"), false, on_link=l => {
    heard.push(l.url)
  })
  let at = r.point("Go now", 0)
  r.f.click_at(at.0, at.1)
  r.frame()
  assert_eq(heard, ["#details"])
}

///|
test "footnote references and their notes keep unique keys" {
  let r = reader(
    Markdown("Notes[^one] here.\n\n[^one]: The first note.\n"),
    true,
  )
  r.frame()
  assert_eq(r.f.driver.scene().duplicate_key_count(), 0)
}

///|
test "details keep the focus when a key turns them" {
  let r = reader(
    Markdown("<details>\n<summary>A</summary>\n\nBody.\n\n</details>\n\nEnd."),
    false,
  )
  let shown = () => {
    r
    .ax()
    .filter(a => a.role == 27U)
    .map(a => {
      (has(a.flags, ax_expanded), r.f.focused().idx == a.packed.to_int())
    })
  }
  // The first Tab goes to the text, which can be selected.
  for _ in 0..<2 {
    r.f.press(@engine.vk_tab) |> ignore
    r.frame()
  }
  assert_eq(shown(), [(false, true)])
  for open in [true, false, true] {
    r.f.press(@engine.vk_space) |> ignore
    r.frame()
    assert_eq(shown(), [(open, true)])
  }
}

///|
test "another text begins with its own details closed" {
  let details = (name : String) => {
    "<details>\n<summary>\{name}</summary>\n\nBody of \{name}.\n\n</details>\n\nEnd."
  }
  let r = reader(Markdown(details("A")), false)
  let at = r.point("A", 0)
  r.f.click_at(at.0, at.1)
  r.frame()
  assert_true(r.ax().any(a => a.label.contains("Body of A.")))
  r.source.set(Markdown(details("B")))
  r.frame()
  assert_true(!r.ax().any(a => a.label.contains("Body of B.")))
}
