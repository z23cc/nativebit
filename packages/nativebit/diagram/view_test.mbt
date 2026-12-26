///|
priv struct Page {
  ui : @widgets.Ui
  scene : @engine.Scene
  view : @widgets.TextView
  source : @signal.Signal[@widgets.TextSource]
  shaper : @engine.DeterministicMetricsShaper
}

///|
fn page(
  initial : @widgets.TextSource,
  bounded~ : Bool = false,
  width~ : Float = 480,
  fence~ : ((@markdown.CodeBlock) -> @widgets.ShowFence?)? = Some(
    @diagram.markdown(),
  ),
) -> Page raise {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let layout = @engine.LayoutStyle::default().with_w(Pt(480)).with_h(Pt(640))
  let root = d.mount_layered_root(1UL, layout~).unwrap()
  let sc = root.scope()
  let pixels = @engine.MockPixelPort::new()
  d.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
  let ui = @widgets.Ui::new(d, sc, palette=@widgets.Palette::light())
  let source = sc.signal(initial)
  let height = if bounded { Some(() => (140.0 : Float)) } else { None }
  let view = ui.text_view(sc, root, 2UL, () => source.get(), fence?, height?)
  let layout = @engine.LayoutStyle::default().with_w(Pt(width))
  d.scene().set_layout(view.node.id(), layout) |> ignore
  let shaper = @engine.DeterministicMetricsShaper::new()
  let p : Page = { ui, view, scene: d.scene(), source, shaper, }
  p.frame()
  p
}

///|
fn Page::frame(p : Page) -> Unit raise {
  let d = p.ui.driver
  for _ in 0..<8 {
    let frame = d.frame_ext(p.shaper, viewport_w=480, viewport_h=640)
    assert_true(frame is (Staged(Accepted) | Unchanged))
    if !d.ext_needs_frame() {
      break
    }
  }
}

///|
fn Page::nodes(p : Page) -> Array[@engine.StableId] {
  let ids = [p.view.node.id()]
  for i = 0; i < ids.length(); i = i + 1 {
    ids.append(p.scene.children_ids(ids[i]))
  }
  ids
}

///|
fn Page::text(p : Page, value : String) -> @engine.StableId? {
  let texts = p.nodes().iter()
  texts.find_first(id => p.scene.text_of(id) is Some((s, _)) && s == value)
}

///|
fn Page::names(p : Page) -> Array[String] {
  let b = p.ui.driver.encode_ax_packet_v7(1U).unwrap()
  let unit = i => b[i].to_int() | (b[i + 1].to_int() << 8)
  let read = i => unit(i) | (unit(i + 2) << 16)
  Array::makei(read(16), i => {
    let r = 32 + i * 72
    let at = read(20) + read(r + 32)
    let name = StringBuilder()
    for j in 0..<read(r + 36) {
      name.write_char(unit(at + 2 * j).unsafe_to_char())
    }
    name.to_string()
  })
}

///|
let route = "graph LR\nA[仓库] -->|发货| B[门店]"

///|
let block : String = "```mermaid\n" + route + "\n```"

///|
test "only a supported Mermaid block with the hook replaces its code" {
  let p = page(Markdown(block))
  for label in ["仓库", "发货", "门店"] {
    assert_true(p.text(label) is Some(_))
  }
  assert_true(p.text(route) is None)
  let names = p.names()
  assert_true(names.contains("Flowchart, 2 nodes, 1 links"))
  assert_true(names.contains("仓库 → 门店: 发货"))
  let fence = Some(@diagram.markdown(say=_ => "配送路线"))
  let spoken = page(Markdown(block), fence~).names()
  assert_true(spoken.contains("配送路线"))
  let bad = "graph\nA[broken"
  for
    (other, code) in [
      (page(Markdown("```text\n" + route + "\n```")), route),
      (page(Markdown("```mermaid\n" + bad + "\n```")), bad),
      (page(Markdown(block), fence=None), route),
    ] {
    assert_true(other.text(code) is Some(_))
    assert_true(other.text("\u{fffc}") is None)
  }
}

///|
test "one selection step takes the diagram and copy lengthens its fence" {
  let code = "graph; a[\"text ``` here\"] --> b"
  let p = page(Markdown("left\n\n~~~mermaid\n" + code + "\n~~~\n\nright"))
  let r = p.view.region.unwrap()
  let d = p.ui.driver
  let writes = []
  d.set_clipboard_writer(Some((s, _) => writes.push(s)))
  r.select_all()
  r.copy()
  let source = "````mermaid\n" + code + "\n````"
  assert_eq(writes, ["left\n" + source + "\nright"])
  let start = { ..r.selection().unwrap().0, offset: 4, }
  assert_true(r.select(start, start))
  let step = @signal.KeyInput::key(@engine.vk_right, mods=@engine.mod_shift)
  for offset in [0, 1] {
    d.push_key(step) |> ignore
    assert_eq(r.selection().unwrap().1.offset, offset)
  }
  assert_eq(r.selected_text(), "\n" + source)
}

///|
test "growing fences become diagrams once at the closing mark or container end" {
  let open = "```mermaid\n" + route
  for
    (prefix, finish) in [("", false), ("", true), ("> ", false), ("- ", false)] {
    let mut calls = 0
    let show = @diagram.markdown()
    let hook = code => {
      calls += 1
      show(code)
    }
    let indent = if prefix == "- " { "  " } else { prefix }
    let text = prefix + open.replace_all(old="\n", new="\n" + indent)
    let p = page(Growing(text), fence=Some(hook))
    assert_true(p.text(route) is Some(_))
    assert_eq(calls, 0)
    let update = fn(source) raise {
      p.source.set(source)
      p.frame()
    }
    if prefix == "" {
      for marks in ["``", "```"] {
        update(Growing(text + "\n" + marks))
        assert_true(p.text(route) is Some(_))
        assert_eq(calls, 0)
      }
    }
    let end = text + (if prefix == "" { "\n```" } else { "\n\noutside" })
    update(if finish { Markdown(end) } else { Growing(end + "\n") })
    let id = p.text("门店").unwrap()
    assert_eq(calls, 1)
    if !finish {
      update(Growing(end + "\n\nmore"))
      assert_eq(p.text("门店"), Some(id))
      assert_eq(calls, 1)
    }
  }
  assert_true(page(Markdown(open)).text("门店") is Some(_))
}

///|
test "rebuilding a virtual diagram restores its row and the total content height" {
  // One tall neighbour, so there are no other rows left to measure.
  let text = block + "\n\n```\n" + "row\n".repeat(160) + "```"
  let p = page(Markdown(text), bounded=true)
  let s = p.view.scroll.unwrap()
  let id = p.text("\u{fffc}").unwrap()
  let height = p.scene.window_rect(id).unwrap().h
  let total = s.content().1
  s.set_offset(0, 2200)
  p.frame()
  assert_false(p.scene.is_valid(id))
  s.set_offset(0, 0)
  p.frame()
  let now = p.text("\u{fffc}").unwrap()
  assert_eq(p.scene.window_rect(now).unwrap().h, height)
  assert_eq(s.content().1, total)
}

///|
test "a narrow diagram stops at eighty percent and scrolls, then grows back" {
  let p = page(Markdown(block))
  let rect = () => p.scene.window_rect(p.text("仓库").unwrap()).unwrap()
  let wide = rect()
  let resize = fn(w) raise {
    let layout = @engine.LayoutStyle::default().with_w(Pt(w))
    p.scene.set_layout(p.view.node.id(), layout) |> ignore
    p.frame()
  }
  resize(80)
  let narrow = rect()
  assert_true((narrow.w / wide.w - 0.8).abs() < 0.001)
  assert_true(p.ui.driver.push_scroll(narrow.x + 2, narrow.y + 2, 30, 0))
  p.frame()
  assert_true(rect().x < narrow.x)
  resize(480)
  assert_eq(rect().w, wide.w)
}

///|
test "changing theme recolors the diagram without moving its labels" {
  let p = page(Markdown(block))
  let id = p.text("\u{fffc}").unwrap()
  let size = p.scene.window_rect(id)
  for palette in [@widgets.Palette::light(), @widgets.Palette::dark()] {
    p.ui.palette.set(palette)
    p.frame()
    assert_eq(p.scene.window_rect(id), size)
    let ink = s => p.scene.text_of(p.text(s).unwrap()).unwrap().1.color
    assert_eq(ink("门店"), palette.text_primary)
    assert_eq(ink("发货"), palette.text_muted)
    let fills = p.nodes().map(id => p.scene.resolved_paint(id).unwrap().bg)
    assert_true(fills.contains(palette.bg_input))
  }
}

///|
test "a link tells both of its nodes which way it leads" {
  let names = body => {
    page(Markdown("```mermaid\ngraph TD; \{body}\n```")).names()
  }
  for
    (body, a, b) in [
      ("A -->|x| B", "A → B: x", "B"),
      ("A <-->|x| B", "A ↔ B: x", "B ↔ A: x"),
      ("A --- B", "A – B", "B – A"),
      ("A <--- B", "A", "B → A"),
    ] {
    let all = names(body)
    assert_true(all.contains(a), msg=a)
    assert_true(all.contains(b), msg=b)
    assert_true(all.contains("Flowchart, 2 nodes, 1 links"))
  }
}

///|
test "a sequence diagram tells its messages with both names, in the groups of its frames" {
  let code = "sequenceDiagram\nactor A as 访客\nA->>B: go\nalt x > 1\nloop\nB->>+B: again\nend\n" +
    "Note over A,B: 注意\nelse\nB--xA: no\nend\nA<<->>B: both\nA->B: line\nB-)A:"
  let p = page(Markdown("```mermaid\n\{code}\n```"))
  let names = p.names()
  let at = names.search("Sequence diagram, 2 participants, 6 messages").unwrap()
  let end = at + 11
  assert_eq(names[at + 1:end].to_owned(), [
    "访客", "B", "访客 → B: go", "alt: x > 1", "loop", "B → B: again", "Note, 访客, B: 注意",
    "else", "B → 访客: no", "访客 ↔ B: both",
  ])
  assert_eq(names[end:end + 2].to_owned(), [
    "访客 – B: line", "B → 访客",
  ])
  // A text in two frames is where the message is.
  let middle = (text : String) => {
    let rect = p.scene.window_rect(p.text(text).unwrap()).unwrap()
    (rect.x + rect.w / 2, rect.y)
  }
  assert_true(
    (middle("no").0 * 2 - middle("访客").0 - middle("B").0).abs() < 12,
  )
  assert_true(middle("again").0 > middle("B").0)
  let rows = ["B", "go", "alt [x > 1]", "loop", "again", "注意", "else", "no"].map(t => {
      middle(t).1
    },
  )
  for i in 1..<rows.length() {
    assert_true(rows[i - 1] < rows[i])
  }
  let bad = code + "\ncreate participant C"
  let p = page(Markdown("```mermaid\n\{bad}\n```"))
  assert_true(p.text(bad) is Some(_))
  assert_true(p.text("\u{fffc}") is None)
}

///|
test "a state diagram is read out by state, with its marks and notes" {
  let code = "stateDiagram-v2\n[*] --> 空闲\n空闲 --> Run: go<br/>on\nRun --> Run\nstate Run {\n[*] --> c\n" +
    "state c <<choice>>\nc --> [*]: done\n}\nnote right of Run: 注意"
  let p = page(Markdown("```mermaid\n\{code}\n```"))
  assert_true(p.text(code) is None)
  assert_eq(
    p.names().filter(name => name.contains_any(chars="→,") || name == "end"),
    [
      "State diagram, 2 states, 5 transitions", "start → 空闲", "空闲 → Run: go\non",
      "Run → Run", "start → choice", "choice → end: done", "end", "Note, Run: 注意",
    ],
  )
  let marks = p.nodes().filter(id => p.scene.text_of(id) is Some(("", _)))
  assert_eq(marks.length(), 4)
  for id in marks {
    let rect = p.scene.window_rect(id).unwrap()
    assert_true(rect.w > 9 && rect.h > 9)
  }
  let say = said => {
    match said {
      @diagram.Mark("start") => "开始"
      Node(name, _) => name
      _ => "x"
    }
  }
  let fence = Some(@diagram.markdown(say~))
  assert_true(
    page(Markdown("```mermaid\n\{code}\n```"), fence~)
    .names()
    .contains("开始"),
  )
  let bad = code + "\n--"
  let p = page(Markdown("```mermaid\n\{bad}\n```"))
  assert_true(p.text(bad) is Some(_))
  assert_true(p.text("\u{fffc}") is None)
}

///|
test "the size depends on the width alone, whatever was before" {
  let long = "字".repeat(100)
  let size = (p : Page) => {
    let rect = p.scene.window_rect(p.text("\u{fffc}").unwrap()).unwrap()
    (rect.w, rect.h)
  }
  for
    body in [
      "flowchart TD\nA[\{long}]",
      "flowchart TD\nA[We need to perform another operation each time]",
      "flowchart TD\nsubgraph S [\{long}]\nA\nend",
      "flowchart TD\nA -->|\{long}| B",
      "stateDiagram\nA: \{long}\nA --> [*]: \{long}\nnote left of A: \{long}",
      "sequenceDiagram\nloop \{long}\nA->>B: \{long}\nend\nNote over A: \{long}",
    ] {
    let text = "```mermaid\n\{body}\n```\n\n```\n" +
      "row\n".repeat(160) +
      "```\n\n"
    let p = page(Growing(text), bounded=true)
    let scroll = p.view.scroll.unwrap()
    let mut more = ""
    for width in [87, 160, 320, 120, 60, 400, 230] {
      let width = Float::from_int(width)
      let fresh = size(page(Growing(text), bounded=true, width~))
      let layout = @engine.LayoutStyle::default().with_w(Pt(width))
      p.scene.set_layout(p.view.node.id(), layout) |> ignore
      p.frame()
      assert_eq(size(p), fresh)
      more += "a"
      p.source.set(Growing(text + more))
      p.frame()
      assert_eq(size(p), fresh)
      scroll.set_offset(0, 2600)
      p.frame()
      assert_true(p.text("\u{fffc}") is None)
      scroll.set_offset(0, 0)
      p.frame()
      assert_eq(size(p), fresh)
    }
  }
}

///|
test "the hook is asked once for each block of a text that arrives in pieces" {
  let text = "> ~~~a\n> one\n> two\n> ~~~\n\n- > ```b\n  > x\n\n    indented\n\n    more\n\n> > ```c\n> > y\n\nend\n"
  let calls = []
  let hook = (block : @markdown.CodeBlock) => {
    calls.push(block.code)
    None
  }
  let p = page(Growing(""), fence=Some(hook))
  for i in 1..<=text.length() {
    p.source.set(Growing(text[:i].to_owned()))
    p.frame()
  }
  assert_eq(calls, ["one\ntwo", "x", "y"])
}

///|
test "record diagrams read totals, members, keys and relationship ends" {
  let code = "classDiagram\nclass Box~T~ { +get() T }\nBox *-- Item : stores"
  let a = page(Markdown("```mermaid\n\{code}\n```"))
  assert_eq(
    a.names().filter(s => s.contains("Box") || s.contains("relation")),
    [
      "Class diagram, 2 classes, 1 relation", "Box<T>, +get() T – Item: * -- stores",
    ],
  )
  let er = "erDiagram\nScan {int id PK \"number\"}\nScan ||..o{ Item : lists"
  let b = page(Markdown("```mermaid\n\{er}\n```"))
  assert_eq(
    b.names().filter(s => s.contains("Scan") || s.contains("relation")),
    [
      "ER diagram, 2 entities, 1 relation", "Scan, int id PK number – Item: 1 .. 0..* lists",
    ],
  )
}

///|
fn Page::link_ids(p : Page) -> Array[UInt64] {
  let b = p.ui.driver.encode_ax_packet_v7(1U).unwrap()
  let unit = i => b[i].to_int() | (b[i + 1].to_int() << 8)
  let read = i => unit(i) | (unit(i + 2) << 16)
  let links = []
  for i in 0..<read(16) {
    let r = 32 + i * 72
    if read(r + 12) == 25 && (read(r + 56) & 4) != 0 {
      links.push(
        (read(r + 4).reinterpret_as_uint().to_uint64() << 32) |
        read(r).reinterpret_as_uint().to_uint64(),
      )
    }
  }
  links
}

///|
test "an opted-in node answers pointer, Return, Space and AX once each" {
  let code = "graph\nA[Review] --> B\nclick A href \"https://example.org/check\" \"Check\" _blank"
  let md = @widgets.Markdown("```mermaid\n" + code + "\n```")
  assert_eq(page(md).link_ids(), [])
  let sent = []
  let fence = Some(@diagram.markdown(on_link=l => sent.push(l)))
  let p = page(md, fence~)
  let d = p.ui.driver
  let ids = p.link_ids()
  assert_eq(ids.length(), 1)
  assert_eq(p.names().filter(s => s.contains("Review")), ["Review → B"])
  let id = p
    .nodes()
    .iter()
    .find_first(n => ((n.gen.to_uint64() << 32) | n.idx.to_uint64()) == ids[0])
    .unwrap()
  let b = p.scene.window_rect(id).unwrap()
  for phase in [@engine.PointerPhase::Down, Up] {
    d.push_pointer(b.x + b.w / 2, b.y + b.h / 2, phase) |> ignore
  }
  assert_eq(sent.length(), 1)
  assert_true(d.focus_id(id))
  for key in [@engine.vk_return, @engine.vk_space] {
    d.push_key(@signal.KeyInput::key(key)) |> ignore
  }
  assert_eq(sent.length(), 3)
  assert_true(d.push_ax_action_packed(1, ids[0]))
  assert_eq(
    sent,
    Array::make(
      4,
      @markdown.Link::new("https://example.org/check", title="Check"),
    ),
  )
  p.source.set(Markdown("done"))
  p.frame()
  assert_false(d.push_ax_action_packed(1, ids[0]))
}

///|
test "sankey fence renders in light and dark, speaks flows, and falls back on cycles" {
  let good = "sankey-beta\nSolar,Grid,30\nWind,Grid,20\nGrid,Homes,50"
  let p = page(Markdown("```mermaid\n" + good + "\n```"))
  for label in ["Solar 30", "Grid 50", "Homes 50"] {
    assert_true(p.text(label) is Some(_), msg=label)
  }
  let names = p.names()
  assert_true(names.contains("Sankey diagram, 4 nodes, 3 links"))
  assert_true(names.contains("Solar → Grid: 30"))
  assert_true(names.contains("Homes"))
  p.ui.palette.set(@widgets.Palette::dark())
  p.frame()
  assert_eq(
    p.scene.text_of(p.text("Grid 50").unwrap()).unwrap().1.color,
    @widgets.Palette::dark().text_primary,
  )
  let cyclic = "sankey-beta\nA,B,10\nB,A,5"
  let bad = page(Markdown("```mermaid\n" + cyclic + "\n```"))
  assert_true(bad.text(cyclic) is Some(_))
}

///|
test "block-beta renders grid, dispatches click links by keyboard, and refuses 10000 columns" {
  let code = "block-beta\ncolumns 2\nA[\"Portal\"] B<[\"Go\"]>(right)\nblock:g[\"Backend\"]:2\nC D\nend\nA --> g\nclick A href \"https://example.org/portal\" \"Portal\""
  let sent = []
  let fence = Some(@diagram.markdown(on_link=l => sent.push(l)))
  let p = page(Markdown("```mermaid\n" + code + "\n```"), fence~)
  for label in ["Portal", "Go", "Backend", "C", "D"] {
    assert_true(p.text(label) is Some(_), msg=label)
  }
  let names = p.names()
  assert_true(names.contains("Block diagram, 4 blocks, 1 link"))
  assert_true(names.contains("Portal → Backend"))
  let ids = p.link_ids()
  assert_eq(ids.length(), 1)
  let id = p
    .nodes()
    .iter()
    .find_first(n => ((n.gen.to_uint64() << 32) | n.idx.to_uint64()) == ids[0])
    .unwrap()
  assert_true(p.ui.driver.focus_id(id))
  p.ui.driver.push_key(@signal.KeyInput::key(@engine.vk_return)) |> ignore
  assert_eq(sent.length(), 1)
  let hostile = "block-beta\ncolumns 10000\na b"
  let bad = page(Markdown("```mermaid\n" + hostile + "\n```"))
  assert_true(bad.text(hostile) is Some(_))
}

///|
test "requirementDiagram renders boxes and relationships and speaks item summaries" {
  let code = "requirementDiagram\nrequirement Login {\nid: R-1\nrisk: high\nverifymethod: test\n}\nelement Auth {\ntype: service\n}\nAuth - satisfies -> Login"
  let p = page(Markdown("```mermaid\n" + code + "\n```"))
  for
    label in [
      "«Requirement»\nLogin", "ID: R-1", "Risk: High", "«satisfies»",
    ] {
    assert_true(p.text(label) is Some(_), msg=label)
  }
  let names = p.names()
  assert_true(names.contains("Requirement diagram, 2 items, 1 relation"))
  assert_true(
    names.any(s => {
      s.contains("Auth") &&
      s.contains("Type: service") &&
      s.contains("«satisfies»")
    }),
  )
  let invalid = "requirementDiagram\na - unknown -> b"
  let bad = page(Markdown("```mermaid\n" + invalid + "\n```"))
  assert_true(bad.text(invalid) is Some(_))
}

///|
test "C4 renders title and boundaries, dispatches $link by keyboard, and speaks concise element names" {
  let code = "C4Container\ntitle Online shop architecture\nSystem_Boundary(s, \"Shop\") {\nContainer(web, \"Storefront\", \"MoonBit\", \"Catalog\", $link=\"https://example.org/shop\")\nContainerDb(db, \"Orders\", \"SQLite\")\n}\nPerson_Ext(u, \"Guest\", \"Browses<br/>items\")\nRel(u, web, \"Browses\", \"HTTPS\")\nRel(web, db, \"Queries\", \"SQL\")"
  let sent = []
  let fence = Some(@diagram.markdown(on_link=l => sent.push(l)))
  let p = page(Markdown("```mermaid\n" + code + "\n```"), fence~)
  assert_true(p.text("Online shop architecture") is Some(_))
  assert_true(p.text("Shop [System]") is Some(_))
  assert_true(p.text("Browses\n[HTTPS]") is Some(_))
  let names = p.names()
  assert_true(names.contains("C4 diagram, 3 elements, 2 relations"))
  assert_true(
    names.contains("Guest, Browses items → Storefront: Browses [HTTPS]"),
  )
  assert_true(
    names.contains("Storefront [MoonBit], Catalog → Orders: Queries [SQL]"),
  )
  let ids = p.link_ids()
  assert_eq(ids.length(), 1)
  let id = p
    .nodes()
    .iter()
    .find_first(n => ((n.gen.to_uint64() << 32) | n.idx.to_uint64()) == ids[0])
    .unwrap()
  assert_true(p.ui.driver.focus_id(id))
  p.ui.driver.push_key(@signal.KeyInput::key(@engine.vk_space)) |> ignore
  assert_eq(sent.length(), 1)
  let bad_c4 = "C4Context\nUnknownMacro(a, \"A\")"
  let bad = page(Markdown("```mermaid\n" + bad_c4 + "\n```"))
  assert_true(bad.text(bad_c4) is Some(_))
}
