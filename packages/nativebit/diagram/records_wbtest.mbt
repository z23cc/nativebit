///|
test "classDiagram accepts complete records and refuses the entire malformed source" {
  let examples = [
    ("classDiagram\nclass A", true),
    ("classDiagram\nclass Cart~T~ {\n+List~T~ items\n+size() int\n}", true),
    ("classDiagram\nclass Bag <<service>>", true),
    ("classDiagram\nclass Box\n<<abstract>> Box", true),
    ("classDiagram\nRecord: +get() String", true),
    ("classDiagram\nclass A[\"Welcome\"]", true),
    ("classDiagram\ndirection RL\nA <|-- B\nB ..> C", true),
    ("classDiagram\nA \"1\" *-- \"many\" B : packs", true),
    ("classDiagram\nclass Root\nnote for Root \"First\\nSecond\"", true),
    ("classDiagram\nnote \"Reminder\"\nDoc ()-- B", true),
    ("classDiagram\nnamespace X {\nnamespace Y {\nclass Z\n}\n}", true),
    ("classDiagram\nAddress o-- Person\nSite --|> Org", true),
    ("classDiagram\nA <|.. B\nB -- C", true),
    ("classDiagram\nA --() B", true),
    ("classDiagram\nclass A {\n+x", false),
    ("classDiagram\nA === B", false),
    ("classDiagram\nclass ", false),
    ("classDiagram\nA \"1\" *--", false),
    ("classDiagram\nnamespace Q {\nclass Trial", false),
    ("classDiagram\nA -- B\nA ?? X", false),
  ]
  for pair in examples {
    let (code, expected) = pair
    let seen = try {
      let g = read_classes(Reader::new(code))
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
test "erDiagram accepts complete records and refuses the entire malformed source" {
  let examples = [
    ("erDiagram\nRECEIPT", true),
    ("erDiagram\n\"Order Item\" ||--o{ Line : \"has many\"", true),
    ("erDiagram\nTABLE {int id PK}", true),
    ("erDiagram\nUSER {\nstring alias UK\nint code FK \"optional\"\n}", true),
    ("erDiagram\nA {string name int seq PK, FK}", true),
    ("erDiagram\nC {string[] tags}", true),
    ("erDiagram\nA { varchar(25) title }", true),
    ("erDiagram\nA ||..o{ B : tracks", true),
    ("erDiagram\nA }|--|{ B : reads", true),
    ("erDiagram\ndirection LR\nA |o--o| B : needs", true),
    ("erDiagram\nA }o..|| B : joins", true),
    ("erDiagram\nA[\"A label\"] { int id }", true),
    ("erDiagram\nA ||--|| B : \"\"", true),
    ("erDiagram\nA ||--|| B", false),
    ("erDiagram\nA ||--|| B : too long", false),
    ("erDiagram\nA { int id FK PK }", false),
    ("erDiagram\nA { int }", false),
    ("erDiagram\nA { int id PK", false),
    ("erDiagram\nA }o-- B : error", false),
    ("erDiagram\nA ||==o{ B : error", false),
  ]
  for pair in examples {
    let (code, expected) = pair
    let seen = try {
      let g = read_er(Reader::new(code))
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
fn check_records(g : Graph) -> Unit raise {
  let d = g.diagram(in_english)
  let sizes = d.texts.map(guess_size)
  let placed = (d.place)(sizes)
  assert_eq(placed.middles.length(), sizes.length())
  let boxes : Array[Box] = []
  for i, mid in placed.middles {
    let (w, h) = sizes[i]
    if w == 0 {
      continue
    }
    let b : Box = { x: mid.0 - w / 2, y: mid.1 - h / 2, w, h, }
    assert_true(
      b.x >= 0 &&
      b.y >= 0 &&
      b.x + w <= placed.width &&
      b.y + h <= placed.height,
    )
    assert_false(boxes.any(prev => prev.meets(b)), msg=d.texts[i].text)
    boxes.push(b)
  }
  ignore((placed.strokes)(@widgets.Palette::dark()))
}

///|
test "bounded random class and ER bodies never produce clipped tables" {
  let dice : Dice = { state: 91021, }
  let parts = [
    "A", "B", "}", "class ", "namespace ", " \"0\" ", "--", "||", "||..|{ ", " : note",
    " { int ix PK }", "01", " ", " \n", " \n", "\u{0}", "中", "+get() T", "~", "\"",
    ">>>", "note for ", "*--", " ; ",
  ]
  for i in 0..<fuzz_rounds {
    let code = StringBuilder()
    let er = i % 2 == 0
    code.write_string(
      if er {
        "erDiagram\nA { int id PK }\n"
      } else {
        "classDiagram\nclass A { +x }\n"
      },
    )
    for _ in 0..<dice.below(25) {
      code.write_string(parts[dice.below(parts.length())])
    }
    let g = try {
      let r = Reader::new(code.to_string())
      if er {
        read_er(r)
      } else {
        read_classes(r)
      }
    } catch {
      Refused => continue
    }
    check_records(g)
  }
}

///|
test "attribute quota, nesting and source limits are checked before layout" {
  for
    body in [
      "classDiagram\nclass A {\n" + "+x\n".repeat(1001) + "}",
      "classDiagram\nclass " + "a".repeat(1001),
      "classDiagram\n" +
      "namespace X {\n".repeat(9) +
      "class B\n" +
      "}\n".repeat(9),
      "classDiagram\n" + "x".repeat(50000),
    ] {
    let ok = try {
      ignore(read_classes(Reader::new(body)))
      true
    } catch {
      Refused => false
    }
    assert_false(ok)
  }
  let code = "erDiagram\nA {\n" + "int id\n".repeat(1001) + "}"
  let ok = try {
    ignore(read_er(Reader::new(code)))
    true
  } catch {
    Refused => false
  }
  assert_false(ok)
}

///|
test "qualified namespaces, nested returns and an interface per lollipop" {
  let g = read_classes(
    Reader::new(
      "classDiagram\naccTitle: Index\nnamespace Store.Remote {\nclass Reader:::remote {\n +rows() Array~List~Item~~\n}\n}\nnamespace Store {\nclass Cache\n}\nReader --() read\nCache --() read\nclassDef remote fill:#222",
    ),
  )
  assert_eq(g.nodes.filter(n => n.group).map(n => n.label), ["Store", "Remote"])
  assert_eq(g.nodes.filter(n => n.label == "read").length(), 2)
  assert_true(g.edges[0].to != g.edges[1].to)
  let d = g.diagram(in_english, kind="class")
  let i = d.texts.length() - 1
  assert_eq(d.texts[i].text, "+rows() Array<List<Item>>")
  assert_eq(g.styles.labels[i].fill, Some(@nb.Color::rgb(34, 34, 34)))
  check_records(g)
}

///|
test "ER subgraphs preserve aliases, direction, nullable attributes and written cardinalities" {
  let g = read_er(
    Reader::new(
      "erDiagram\naccDescr: Cargo\nsubgraph Freight\ndirection LR\nShip[Vessel] {string? code UK}\nShip one or more optionally to zero or one Dock : enters\nend\nDock many(0) to 1 Ship : receives\nstyle Dock stroke-dasharray:2 3",
    ),
  )
  assert_true(g.nodes[0].group)
  assert_eq(g.nodes[1].label, "Vessel")
  assert_eq(g.tables[1].fields, [["string?", "code", "UK", ""]])
  assert_true(
    g.edges[0]
    is { start: Relation("1..*"), end: Relation("0..1"), pen: Dotted, .. },
  )
  assert_true(
    g.edges[1]
    is { start: Relation("0..*"), end: Relation("1"), pen: Solid, .. },
  )
  check_records(g)
  assert_eq(g.styles.labels[2].dash, Some((23.0, 23.0)))
}
