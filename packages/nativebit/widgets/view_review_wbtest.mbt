///|
fn lin(v : Int32) -> Double {
  let c = v.to_double() / 255.0
  if c <= 0.03928 {
    c / 12.92
  } else {
    @math.pow((c + 0.055) / 1.055, 2.4)
  }
}

///|
fn ratio(a : @nb.Color, b : @nb.Color) -> Double {
  let l = (c : @nb.Color) => {
    0.2126 * lin(c.r()) + 0.7152 * lin(c.g()) + 0.0722 * lin(c.b())
  }
  let (x, y) = (l(a) + 0.05, l(b) + 0.05)
  let r = if x > y { x / y } else { y / x }
  r
}

///|
test "P1-5 wrap fragments borrow the original line including LF" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let sc = driver.root_scope()
  let state : DiffState = {
    target: None,
    ready: () => true,
    pick: sc.signal(None),
    undrag: None,
    map: LineMap::new(),
    comments: {
      list: () => [],
      spots: sc.signal([]),
      rows: Map([]),
      current: None,
      goal: None,
    },
    context: 3,
    files: sc.signal([]),
    collapsed: Map([]),
    gaps: Map([]),
    revision: sc.signal(0),
    y: 0.0,
    changes: [],
    headers: [],
    current: -1,
    change: None,
  }
  let rows : DiffRows = {
    pending: PendingComments([]),
    spots: [],
    map: LineMap::new(),
    ui: Ui::new(driver, sc),
    state,
    left: CodeRows::new(),
    right: None,
    columns: 80,
    cache: CutCache::new(),
    tr: (_, s) => s,
    highlight: None,
    actions: None,
  }
  let text = "x".repeat(1000000) + "\n"
  let s = diff_files(Texts("", text), "", false)[0].sections[0]
  rows.chunk(s, -1, 0, 1, true)
  let b = rows.left.at(1)
  assert_true(physical_equal((b.read)(0).text, s.model.new[0]))
}

///|
test "ANSI text passes 4.5 against its painted background" {
  for p in [Palette::light(), Palette::dark()] {
    for i in 0..<256 {
      for code in [38, 48] {
        let b = @terminal.LogBuffer::new()
        b.append_text("\u001b[\{code};5;\{i}mx")
        for q in ["", "x"] {
          let r = log_runs(b.line(0).unwrap(), q, p)[0]
          assert_true(
            ratio(
              r.color().unwrap(),
              if r.background.a() == 0 {
                p.bg_surface
              } else {
                r.background
              },
            ) >=
            4.5,
          )
        }
      }
    }
  }
}

///|
test "diff and log never put selection items inside a grapheme" {
  let cuts = CutCache::new()
  for cluster in ["e\u0301", "👩‍💻", "🇨🇳"] {
    let s = "abcdefg" + cluster + "more"
    let parts = cuts.cuts(1UL, s, 8)
    for offset in parts {
      assert_true(offset <= 7 || offset >= 7 + cluster.length())
    }
  }
}

///|
test "the height of a thread is forgotten with the thread" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver
    .mount_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(800.0)).with_h(Pt(640.0)),
    )
    .unwrap()
  let sc = root.scope()
  let ui = Ui::new(driver, sc)
  let list = sc.signal([])
  let view = ui.diff_view(
    sc,
    root,
    2UL,
    () => Texts("x\n", "y\n"),
    name="f",
    viewport_h=220.0,
    comments=() => list.get(),
    comment=(child, card, _) => {
      ui.surface(
        child,
        card,
        layout=@engine.LayoutStyle::default().with_h(Pt(26.0)),
      )
      |> ignore
    },
  )
  for key in 1UL..<6UL {
    list.set([{ key, path: "f", side: After, line: 1, }])
    for _ in 0..<2 {
      driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
    }
    assert_eq(view.state.comments.rows.keys().collect(), [key])
  }
  // A closed file keeps its threads, and so their heights.
  view.toggle_file(0)
  driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  assert_eq(view.state.comments.rows.length(), 1)
  list.set([])
  driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  assert_eq(view.state.comments.rows.length(), 0)
}

///|
test "diff chunks consume each thread once" {
  let s = diff_files(Texts("", "a\n".repeat(5000)), "", false)[0].sections[0]
  let list : Array[DiffComment] = Array::makei(5000, i => {
    key: i.to_uint64(),
    path: "",
    side: After,
    line: i + 1,
  })
  let pending = PendingComments(list)
  for i in 0..<5000 {
    assert_eq(pending.comments_in(s, -1, i, 1).length(), 1)
    assert_eq(pending.after.length(), 4999 - i)
  }
}
