///|
fn states(source : String) -> Graph raise Refused {
  read_states(Reader::new("stateDiagram-v2\n" + source))
}

///|
fn read_out(source : String) -> String raise Refused {
  let g = states(source)
  let notes = g.notes.map(note => {
    " \{if note.1 { "left" } else { "right" }} of \{note.0}:\{note.2}"
  })
  g.summary() + notes.join("")
}

///|
fn is_refused(source : String) -> Bool {
  let _ = states(source) catch { _ => return true }
  false
}

///|
test "a name is a state, and its first description takes the place of the name" {
  let text = "[*] --> 空闲\n空闲 --> b.c : go #35;1 : now\nb.c : <b>One</b><br/>line\nb.c: two\n" +
    "空闲 --> 空闲\nstate \"A long name\" as L\nL --> [*] %% end\nx/y # alone\nb.c:::hot --> L ::: hot\n" +
    "class : a name before a colon"
  assert_eq(
    read_out(text),
    "start: round:空闲 round:One\nline\ntwo round:A long name end: round:x/y round:a name before a colon " +
    "0->1 1->2:go #1 : now 1->1 3->4 2->3",
  )
}

///|
test "a composite state has its own start and end, and the last one that names a state has it" {
  let text = "Z --> B\nstate A {\n[*] --> B\nB --> [*]\nstate \"In it\" as C { direction LR\nD }\n}\n" +
    "A --> [*]\nstate one-two\n{\nE\n}\nstate A {\nF\n}"
  assert_eq(
    read_out(text),
    "round:Z round:B@2 group:A start:@2 end:@2 group:In it@2 round:D@5 end: group:one-two round:E@8 round:F@2 " +
    "0->1 3->1 1->4 2->7",
  )
  let g = states("direction BT\nstate A {\ndirection LR\nB\n}\nstate C {\nD\n}")
  assert_true(g.flow is Up)
  assert_true(g.nodes[0].flow is Some(Right))
  // Mermaid does not hand the direction on.
  assert_true(g.nodes[2].flow is Some(Down))
}

///|
test "choices, forks and joins have no names, and notes stand beside a state" {
  let text = "A --> c\nstate c <<choice>>\nstate f <<fork>>\nstate j [[JOIN]]\nc --> f: x\nf --> j\n" +
    "note right of A : one #amp; only\nNote left of A\n  two\n  lines: x; y\nEnd note\nj --> A"
  assert_eq(
    read_out(text),
    "round:A choice: fork: join: 0->1 1->2:x 2->3 3->0 right of 0:one & only left of 0:two\nlines: x; y",
  )
}

///|
test "styles, comments and what else says nothing is read over" {
  let text = "%% a\n# b\nclassDef hot fill:#f00,color:white;\nclass A,B hot\nstyle A fill:red\n" +
    "click A \"https://a.b\" \"x\"\naccTitle: a\naccDescr: b\naccDescr {\nC --> D\n}\nA --> B:"
  assert_eq(read_out(text), "round:A round:B 0->1")
}

///|
test "state diagrams that cannot be shown whole are refused" {
  assert_false(is_refused("A"))
  for
    text in [
      "", "A --> B; C", "A --> B: x;", "A --> B C", "A --> B --> C", "A -> B", "A-B --> C",
      "A -->", "--> A", "A --> #B", "state A {", "}", "state A {\n--\nB\n}", "state A B {\nC\n}",
      "state A {\nA --> B\n}", "state A {\nB --> A\n}", "state A {\nB\n}\nB --> A",
      "state A {\nstate B {\nC\n}\n}\nstate B {\nA\n}", "state c <<history>>", "state c <<choice>> x",
      "c: text\nstate c <<choice>>", "state c <<choice>>\nc: text", "state c <<fork>>\nstate c {\nA\n}",
      "[H] --> A", "[*]: x", "note right of [*]: x", "note right of A", "note right of A\nx",
      "note right of A: ", "note over A: x", "note \"x\" as N", "state \"x\" as",
      "state \"x", "\"A\" --> B", "A[x] --> B", "direction XY", "hide empty description",
      "A: #ne;",
    ] {
    assert_true(is_refused(text), msg=text)
  }
}

///|
test "the last permitted state diagram is shown and a larger one refused" {
  let cases : Array[(String, Int32, (Int32) -> String)] = [
    ("states", 500, n => Array::makei(n, i => "s\{i}").join("\n")),
    ("transitions", 500, n => "A --> B\n".repeat(n)),
    ("notes", 500, n => "note right of A: x\n".repeat(n)),
    (
      "composites",
      200,
      n => "A\n" + Array::makei(n, i => "state s\{i} {\n}").join("\n"),
    ),
    (
      "depth",
      8,
      n => {
        Array::makei(n, i => "state s\{i} {\n").join("") +
        "A\n" +
        "}\n".repeat(n)
      },
    ),
    (
      "transitions after notes",
      250,
      n => "note right of A: x\n".repeat(250) + "A --> B\n".repeat(n),
    ),
    (
      "composites that were closed",
      8,
      n => Array::makei(n, i => "state s\{i} {\ns\{i + 1}\n}\n").join(""),
    ),
    ("descriptions", 500, n => "A: x\n".repeat(n)),
    ("label", 1000, n => "A --> B: " + "字".repeat(n)),
    ("note", 1000, n => "note left of A: " + "字".repeat(n)),
  ]
  for (name, limit, make) in cases {
    assert_false(is_refused(make(limit)), msg=name)
    assert_true(is_refused(make(limit + 1)), msg=name)
  }
}

///|
/// Whether a point is on the outline of a state.
fn Shape::has_on_outline(self : Shape, b : Box, x : Double, y : Double) -> Bool {
  let (dx, dy) = ((x - b.x - b.w / 2).abs(), (y - b.y - b.h / 2).abs())
  let off = match self {
    Mark("start" | "end") => (dx * dx + dy * dy).sqrt() - b.w / 2
    Mark("choice") => (dx / b.w + dy / b.h - 0.5) * b.w
    _ => (dx - b.w / 2).max(dy - b.h / 2)
  }
  off.abs() < 0.01
}

///|
/// What `check_layout` finds, and that each transition is one line from the outline of its first
/// state to that of its second, and that each note stands on its side with a line to its state.
fn check_states(g : Graph, source : String) -> Bool raise {
  // Every walk from a state to what is around it ends.
  for i in 0..<g.nodes.length() {
    let mut at = i
    let mut steps = 0
    while at >= 0 {
      steps += 1
      guard steps <= max_depth + 1 else {
        fail("states that are too deep in \{source}")
      }
      at = g.nodes[at].parent
    }
  }
  guard check_layout(g, source) else { return false }
  let d = g.diagram(_ => "", states=true)
  let sizes = d.texts.map(guess_size)
  let placed = (d.place)(sizes)
  let texts = placed.middles.mapi((i, at) => {
    let (w, h) = sizes[i]
    Box::{ x: at.0 - w / 2, y: at.1 - h / 2, w, h, }
  })
  let palette = @widgets.Palette::light()
  let boxes = Array::make(g.nodes.length(), placed.boxes[0])
  for i, layer in g.layers() {
    boxes[layer.1] = placed.boxes[i]
  }
  let outlines = []
  for i, node in g.nodes {
    if !node.group {
      node.shape.draw(boxes[i], palette, outlines)
    }
  }
  let strokes = (placed.strokes)(palette)[outlines.length():]
  let mut at = 0
  let near = (a : Double, b : Double) => (a - b).abs() < 0.01
  let on = (i : Int32, x, y) => {
    guard g.nodes[i].shape.has_on_outline(boxes[i], x, y) else {
      fail("a line that does not touch state \{i} in \{source}")
    }
  }
  for edge in g.edges {
    let arrow = strokes[at]
    at += 1
    assert_eq(arrow.width, 8)
    on(edge.to, arrow.x3, arrow.y3)
    let first = strokes[at]
    let mut end = if first.width == 1.2 {
      (first.x0, first.y0)
    } else {
      (arrow.x0, arrow.y0)
    }
    on(edge.from, end.0, end.1)
    while at < strokes.length() && strokes[at].width == 1.2 {
      let { x0, y0, x3, y3, .. } = strokes[at]
      // It stops at its label and at a title, and goes on behind it.
      let on_label = texts.any(b => {
        b.x < x0.max(end.0) + 7 &&
        b.x + b.w > x0.min(end.0) - 7 &&
        b.y < y0.max(end.1) + 7 &&
        b.y + b.h > y0.min(end.1) - 7
      })
      guard (near(x0, end.0) && near(y0, end.1)) || on_label else {
        fail("a transition with a hole in \{source}")
      }
      end = (x3, y3)
      at += 1
    }
    guard near(arrow.x0, end.0) && near(arrow.y0, end.1) else {
      fail("an arrow beside its line in \{source}")
    }
  }
  assert_eq(strokes.length() - at, g.notes.length())
  for k, note in g.notes {
    let (i, left, _) = note
    let (own, box) = (boxes[i], placed.boxes[g.nodes.length() + k])
    let line = strokes[at + k]
    on(i, line.x0, line.y0)
    let text = texts[texts.length() - g.notes.length() + k]
    guard text.x >= box.x + 5 &&
      text.y >= box.y + 4 &&
      text.x + text.w <= box.x + box.w - 5 &&
      text.y + text.h <= box.y + box.h - 4 else {
      fail("a note that is too small for its text in \{source}")
    }
    let room = Box::{
      x: box.x - 6,
      y: box.y - 6,
      w: box.w + 12,
      h: box.h + 12,
    }
    for other in placed.boxes[g.nodes.length() + k + 1:] {
      guard !room.meets(other) else {
        fail("two notes too near to one another in \{source}")
      }
    }
    guard Rect.has_on_outline(box, line.x3, line.y3) else {
      fail("a line that does not touch the note of \{i} in \{source}")
    }
    // Where the states stand in a row, right is below.
    let right = box.x > own.x + own.w || box.y > own.y + own.h
    let before = box.x + box.w < own.x || box.y + box.h < own.y
    guard (if left { before } else { right }) else {
      fail("a note on the wrong side of \{i} in \{source}")
    }
  }
  true
}

///|
test "notes, loops and marks have room and are joined" {
  for
    body in [
      "note right of A: x\nnote left of A: y<br/>z\nA --> A: again\nA --> A", "[*] --> A\nA --> [*]\nstate c <<choice>>\nA --> c\nc --> c: x\nnote left of c: why",
      "state f <<fork>>\nstate j <<join>>\nA --> f\nf --> B: b\nf --> C\nB --> j\nC --> j\nj --> D\nnote right of f: two",
      "state P {\n[*] --> A\nA --> [*]\nnote left of A: in it\n}\nnote right of P: on it\nP --> P: again\nB --> P\nP --> [*]",
      "state P {\ndirection LR\nstate Q {\nA\n}\nnote right of Q: a<br/>b<br/>c<br/>d\nQ --> B: long label\n}\n[*] --> P",
      "state P {\n}\nP --> A\nnote left of P: empty",
    ] {
    for flow in ["TB", "BT", "LR", "RL"] {
      let source = "direction \{flow}\n\{body}"
      let g = states(source)
      assert_true(check_states(g, source))
      let d = g.diagram(_ => "", states=true)
      let placed = (d.place)(d.texts.map(guess_size))
      for i, layer in g.layers() {
        if g.nodes[layer.1].shape is Mark("fork" | "join") {
          let { w, h, .. } = placed.boxes[i]
          assert_eq(w > h, flow is ("TB" | "BT"))
        }
      }
    }
  }
}

///|
let state_pieces : Array[String] = [
  "A", "B", "c", "f", "[*]", "中文", " ", "\n", "\n", " --> ", " --> ", ":", ": x\n",
  ": a<br/>b\n", "state ", "state c <<choice>>\n", "state f <<fork>>\n", "state \"x y\" as A\n",
  " {\n", "\n}\n", "note right of A: x\n", "note left of B\n", "\nend note\n", "direction LR\n",
  "--\n", ";", "#", "#35;", "%%", "<<", ">>", ":::", "\"", "-", "accDescr {", "class A b\n",
  "\u{0}", "😀",
]

///|
test "any text is a whole state diagram or none" {
  let dice : Dice = { state: 20261224, }
  let mut shown = 0
  for round in 0..<fuzz_rounds {
    let text = StringBuilder()
    if round % 3 == 0 {
      for _ in 0..<(1 + dice.below(24)) {
        text.write_string(state_pieces[dice.below(state_pieces.length())])
      }
    } else {
      // States and what is around them, so that most of them are read.
      let mut open = 0
      let flow = () => ["TB", "BT", "LR", "RL"][dice.below(4)]
      let name = () => {
        match dice.below(12) {
          0 => "c1"
          1 => "f1"
          // One of those that may have states in it.
          2 => "p\{dice.below(5)}"
          _ => "s\{open}\{dice.below(5)}"
        }
      }
      let label = () => {
        ["", ": go", ": a longer label", ": a<br/>b<br/>c<br/>d"][dice.below(4)]
      }
      text.write_string(
        "direction \{flow()}\nstate c1 <<choice>>\nstate f1 <<fork>>\n",
      )
      for k in 0..<(1 + dice.below(16)) {
        let line = match dice.below(12) {
          0 => "[*] --> \{name()}\{label()}"
          1 => "\{name()} --> [*]\{label()}"
          2 | 3 =>
            "note \{["left", "right"][dice.below(2)]} of \{name()}: \{["x", "a long note", "a<br/>b<br/>c"][dice.below(3)]}"
          4 if open < 3 => {
            open += 1
            "state p\{k % 5} {\ndirection \{flow()}"
          }
          5 if open > 0 => {
            open -= 1
            "}"
          }
          6 => {
            let own = name()
            "\{own} --> \{own}\{label()}"
          }
          7 => "s\{open}\{dice.below(5)}: described"
          _ => "\{name()} --> \{name()}\{label()}"
        }
        text.write_string(line + "\n")
      }
      text.write_string("}\n".repeat(open))
    }
    let source = text.to_string()
    let g = states(source) catch { Refused => continue }
    if check_states(g, source) {
      shown += 1
    }
  }
  // Otherwise the test says nothing about layouts.
  assert_true(shown > fuzz_rounds / 4, msg="\{shown}")
}
