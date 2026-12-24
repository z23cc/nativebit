///|
test "style and click syntax agrees with Mermaid 11.17.2 on twenty fences" {
  let cases = [
    ("flowchart TD\nA:::hold --> B\nclassDef hold fill:#ffc,color:#111", true),
    (
      "flowchart TD\nA --> B\nclass A,B warn\nclassDef warn fill:#fed,stroke:#ed8",
      true,
    ),
    ("flowchart TD\nA --> B\nstyle B stroke-dasharray:5 3,fill:#aaa", true),
    ("flowchart TD\nA --> B --> C\nlinkStyle 0,1 stroke:#123,color:#456", true),
    ("flowchart TD\nA --> B\nlinkStyle default stroke-dasharray:3 4", true),
    (
      "flowchart TD\nA --> B\nclick A href \"https://example.org\" \"Example\" _blank",
      true,
    ),
    ("flowchart TD\nA --> B\nclick A \"mailto:support@example.org\"", true),
    ("flowchart TD\nA --> B\nclick B call fn()", true),
    ("flowchart TD\nA --> B\nclick A href \"javascript:noop()\"", true),
    ("flowchart TD\nA --> B\nstyle A fill:nonsense", true),
    ("flowchart TD\nA[broken\nstyle A fill:red", false),
    ("flowchart TD\nA --> B\nclick A \"incomplete", false),
    ("stateDiagram-v2\nIdle:::calm --> Busy\nclassDef calm fill:#dff", true),
    (
      "stateDiagram-v2\nstate \"At work\" as Busy\nstyle Busy fill:#ffa,color:#550",
      true,
    ),
    (
      "stateDiagram-v2\nIdle --> Stop\nclass Idle,Stop done\nclassDef done stroke:#222",
      true,
    ),
    ("stateDiagram-v2\nIdle --> Pause\nstyle Idle stroke-dasharray:4 3", true),
    ("stateDiagram-v2\nIdle --> Busy\nlinkStyle 0 stroke:#789", true),
    ("stateDiagram-v2\nstate Working:::active\nclassDef active fill:#fdf", true),
    ("stateDiagram-v2\nIdle --> [*]\nclassDef default color:#123", false),
    ("stateDiagram-v2\nstate Missing {\nIdle:::calm --> Busy", false),
  ]
  for pair in cases {
    let (code, expected) = pair
    let seen = try {
      let r = Reader::new(code)
      let g = if r.has("state") { read_states(r) } else { read_flowchart(r) }
      check_records(g)
      true
    } catch {
      Refused => false
      err => raise err
    }
    assert_eq(seen, expected, msg=code)
  }
}

///|
test "forward classes, direct overrides, fallback contrast and dashed nodes and edges in both themes" {
  let g = read_flowchart(
    Reader::new(
      "flowchart TD\nA[Read]:::warm -->|go| B --> C\nclass B,C warm\nstyle A fill:#fff,stroke-dasharray:5 4\nclassDef warm fill:#111,stroke:#abc,color:#eee\nstyle B color:#111\nstyle C fill:bad,stroke:bad,stroke-dasharray:0 0\nlinkStyle default stroke:#456\nlinkStyle 0,1 stroke-dasharray:6 2\nlinkStyle 0 color:#abc,fill:#bbb",
    ),
  )
  let d = g.diagram(in_english)
  let layout = (d.place)(d.texts.map(guess_size))
  let white = @nb.Color::rgb(255, 255, 255)
  let black = @nb.Color::rgb(0, 0, 0)
  let blue = @nb.Color::rgb(170, 187, 204)
  for p in [@widgets.Palette::light(), @widgets.Palette::dark()] {
    assert_eq(d.paints[0](p, layout.boxes[0]).bg, white)
    assert_eq(d.paints[2](p, layout.boxes[2]).border_color, blue)
    assert_eq(g.styles.labels[0].text(p.text_primary), black)
    assert_eq(g.styles.labels[1].text(p.text_primary), white)
    assert_eq(
      g.styles.labels[2].text(p.text_primary),
      @nb.Color::rgb(238, 238, 238),
    )
    assert_eq(g.styles.labels[2].dash, None)
    assert_eq(g.styles.labels[3].text(p.text_muted), black)
    let strokes = (layout.strokes)(p)
    assert_true(strokes.any(s => s.color == blue && s.dash == 5 && s.gap == 4))
    assert_true(
      strokes.any(s => {
        s.color == @nb.Color::rgb(68, 85, 102) && s.dash == 6 && s.gap == 2
      }),
    )
    assert_true(strokes.any(s => s.color == @nb.Color::rgb(187, 187, 187)))
  }
}

///|
test "state styling preserves the case of class names and reaches declarations and transitions" {
  let g = read_states(
    Reader::new(
      "stateDiagram-v2\nstate A:::Hot\nA --> B:::Hot\nclassDef Hot fill:#abc\nclassDef hot fill:#111\nstyle A color:white;\nlinkStyle 0 stroke:#111,stroke-dasharray:5 3",
    ),
  )
  let d = g.diagram(in_english, states=true)
  let layout = (d.place)(d.texts.map(guess_size))
  for i in 0..<2 {
    assert_eq(g.styles.labels[i].fill, Some(@nb.Color::rgb(170, 187, 204)))
  }
  assert_true(
    (layout.strokes)(@widgets.Palette::dark()).any(s => {
      s.dash == 5 && s.gap == 3
    }),
  )
}

///|
test "only URL destinations get a link and no state becomes a link" {
  for
    target in [
      "call fn()", "myHandler", "\"javascript:noop()\"", "href \"data:,x\"", "href \"https://\"",
      "href \"file:///example\"", "href \"//example.org\"", "\"http://a b\"", "\"https://a\" call nope()",
    ] {
    let g = read_flowchart(Reader::new("graph TD\nA\nclick A " + target))
    assert_true(g.styles.urls.is_empty(), msg=target)
  }
  for
    url in [
      "http://example.org/a", "HTTPS://example.org/", "mailto:review@example.org",
    ] {
    let code = "A --> B\nclick B \"\{url}\""
    let g = read_flowchart(Reader::new("graph TD\n" + code))
    assert_eq(g.styles.urls["B"].url, url)
    assert_true(
      read_states(Reader::new("stateDiagram-v2\n" + code)).styles.urls.is_empty(),
    )
  }
}

///|
test "malformed style tokens and decorated shapes stay bounded" {
  let dice : Dice = { state: 42, }
  let parts = [
    "fill:", "stroke:", "color:", "rgb(1,2,3)", "#aab", "5 3", ",stroke-dasharray:",
    "7\\,5", " ", "Nan", "Infinity", "999999999999999999", ",", ")", "(",
  ]
  let shapes = ["A[/Read/]", "A>Read]", "A{Read}", "A((Read))", "A{{Read}}"]
  for _ in 0..<fuzz_rounds {
    let tail = Array::makei(12, _ => parts[dice.below(parts.length())]).join("")
    let shape = shapes[dice.below(shapes.length())]
    let g = read_flowchart(
      Reader::new(
        "graph TD\n" +
        shape +
        "\nstyle A fill:#abc,stroke-dasharray:4 2," +
        tail,
      ),
    )
    check_records(g)
  }
}
