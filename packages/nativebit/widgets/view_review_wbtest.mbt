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
    pick: sc.signal(None),
    undrag: None,
    map: LineMap::new(),
    comments: {
      list: () => [],
      spots: sc.signal([]),
      rows: Map([]),
      current: None,
      goal: None,
      focus: None,
    },
    context: 3,
    files: sc.signal([]),
    collapsed: Map([]),
    gaps: Map([]),
    revision: sc.signal(0),
    changes: [],
    headers: [],
    current: -1,
    change: None,
  }
  let rows : DiffRows = {
    notes: Map([]),
    spots: [],
    map: LineMap::new(),
    ui: Ui::new(driver, sc),
    state,
    left: CodeRows::new(),
    right: None,
    columns: 80,
    cache: CutCache::new(),
    tr: s => s,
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
