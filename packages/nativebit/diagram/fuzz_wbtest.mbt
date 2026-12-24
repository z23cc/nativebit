///|
/// Longer runs by hand raise this. The seed is fixed.
let fuzz_rounds : Int32 = 300

///|
priv struct Dice {
  mut state : UInt32
}

///|
fn Dice::below(self : Dice, n : Int32) -> Int32 {
  self.state = self.state ^ (self.state << 13)
  self.state = self.state ^ (self.state >> 17)
  self.state = self.state ^ (self.state << 5)
  (self.state % n.reinterpret_as_uint()).reinterpret_as_int()
}

///|
let pieces : Array[String] = [
  "A", "B", "C", "d1", "e-f", "中文", " ", " ", "\n", "\n", ";", "-->", "---",
  "-.->", "==>", "~~~", "--o", "x--x", "<-->", "-- yes<br/>or<br/>no -->", "-. no .->",
  "== so ==>", "|label|", "|\"a|b\"|", "[text]", "[\"quo[ted\"]", "(round)", "((circle))",
  "{ask?}", "{{hex}}", "[(store)]", "[[sub]]", "[/in/]", "[\\out/]", ">flag]", "([pill])",
  "[a<br/>b]", "[#35; &amp;]", "&", " & ", ":::hot", "\nsubgraph S\n", "\nsubgraph T [title]\n",
  "\nend\n", "\ndirection LR\n", "\nstyle A fill:#fff\n", "\nclassDef hot x\n", "\naccDescr {",
  "}", "\n%% note\n", "\n%%{init: {}}%%\n", "\n---\n", "[", "]", "(", ")", "\"",
  "|", "<", "`", "\\n", "@{ shape: x }", "subgraph", "end", "-", "=", ".", "\u{0}",
  "😀",
]

///|
fn Box::meets(a : Box, b : Box) -> Bool {
  a.x + 0.01 < b.x + b.w &&
  b.x + 0.01 < a.x + a.w &&
  a.y + 0.01 < b.y + b.h &&
  b.y + 0.01 < a.y + a.h
}

///|
/// Everything has its own room: no text meets another text, a node that is not its own or a line, no
/// node meets another, and nothing lies outside.
fn check_layout(g : Graph, source : String) -> Unit raise {
  let d = g.diagram(_ => "")
  let sizes = d.texts.map(guess_size)
  let placed = (d.place)(sizes) catch { Refused => return }
  assert_eq(placed.boxes.length(), g.nodes.length())
  assert_eq(placed.middles.length(), d.texts.length())
  let { width, height, .. } = placed
  guard width < 1.0e7 && height < 1.0e7 else { fail("too large: \{source}") }
  let inside = (what, x0 : Double, y0 : Double, x1 : Double, y1 : Double) => {
    guard x0 >= -0.01 &&
      y0 >= -0.01 &&
      x1 <= width + 0.01 &&
      y1 <= height + 0.01 else {
      fail(
        "\{what} at \{x0} \{y0} \{x1} \{y1} outside \{width} \{height} of \{source}",
      )
    }
  }
  // Subgraphs come first.
  let nodes = placed.boxes[g.nodes.iter().filter(n => n.group).count():]
  let texts = placed.middles.mapi((i, at) => {
    let (w, h) = sizes[i]
    Box::{ x: at.0 - w / 2, y: at.1 - h / 2, w, h, }
  })
  for box in placed.boxes {
    inside("a box", box.x, box.y, box.x + box.w, box.y + box.h)
  }
  for i, a in nodes {
    for b in nodes[i + 1:] {
      guard !a.meets(b) else { fail("two nodes at one place in \{source}") }
    }
  }
  for i, a in texts {
    guard d.texts[i].text != "" else { continue }
    inside("a text", a.x, a.y, a.x + a.w, a.y + a.h)
    let own = if i < g.nodes.length() && !g.nodes[i].group { 1 } else { 0 }
    guard nodes.iter().filter(b => a.meets(b)).count() == own else {
      fail("'\{d.texts[i].text}' lies over a node in \{source}")
    }
    for b in texts[i + 1:] {
      guard !a.meets(b) else {
        fail("'\{d.texts[i].text}' lies over a text in \{source}")
      }
    }
  }
  let palette = @widgets.Palette::light()
  // The outlines of the nodes come before the links. Each stays in its box, and no side turns back.
  let outlines = []
  let at = Array::make(g.nodes.length(), 0)
  for i, layer in g.layers() {
    at[layer.1] = i
  }
  for i, node in g.nodes {
    guard !node.group else { continue }
    let box = placed.boxes[at[i]]
    node.shape.draw(box, palette, outlines)
    let corners = node.shape.corners(box)
    for corner in corners {
      let (x, y) = corner
      guard x >= box.x - 0.01 &&
        x <= box.x + box.w + 0.01 &&
        y >= box.y - 0.01 &&
        y <= box.y + box.h + 0.01 else {
        fail("a corner outside of its box in \{source}")
      }
    }
    guard corners.is_empty() || corners[0].0 <= corners[1].0 + 0.01 else {
      fail("an outline that crosses itself in \{source}")
    }
  }
  for stroke in (placed.strokes)(palette)[outlines.length():] {
    let steps = (stroke.length() / 4).to_int() + 1
    for k in 0..<=steps {
      let (x, y) = stroke.point_at(k.to_double() / steps.to_double())
      // Half of a thick one.
      inside("a line", x - 1.25, y - 1.25, x + 1.25, y + 1.25)
      for t, a in texts {
        guard d.texts[t].text != "" else { continue }
        guard x <= a.x || x >= a.x + a.w || y <= a.y || y >= a.y + a.h else {
          fail("a line through '\{d.texts[t].text}' in \{source}")
        }
      }
    }
  }
}

///|
test "loops, titles and tall labels have room" {
  for
    body in [
      "TD; A -->|retry<br/>after<br/>five<br/>seconds| A", "LR; A -->|retry on timeout| A; A --> B; B -->|retry on failure| B",
      "TD;subgraph Payments;B;end;A-->B", "BT;subgraph Payments;B;end;B-->A", "TD;subgraph P [Paid];subgraph Q [Quick];B;end;end;A-->B-->C",
      "TD;A-->|one<br/>1|A;A-->|two<br/>2|A;A-->A;A-->|four|A;A-->B", "LR;A{a}-->|one|A;A-->|two<br/>2<br/>3|A;B((b))-->B;B-->|x|B;A-->B",
      "TD;A{{a<br/>b<br/>c<br/>d<br/>e<br/>f<br/>g}} --x B>flag]", "RL;A[/a/]-->A<-->B{b};B--oB",
    ] {
    let source = "graph " + body
    check_layout(read_flowchart(Reader::new(source)), source)
  }
}

///|
test "any text is a whole diagram or none" {
  let dice : Dice = { state: 20261223, }
  let mut shown = 0
  for round in 0..<fuzz_rounds {
    let text = StringBuilder()
    text.write_string(["flowchart TD\n", "graph LR\n", "graph BT;"][round % 3])
    // Half of them are links between nodes, so that more than the first statement is read.
    for _ in 0..<(1 + dice.below(24)) {
      if round % 2 == 0 || dice.below(40) == 0 {
        text.write_string(pieces[dice.below(pieces.length())])
      } else {
        let link = pieces[11 + dice.below(11)]
        text.write_string("n\{dice.below(9)}\{pieces[26 + dice.below(10)]}")
        let to = if dice.below(9) == 0 {
          "g\{dice.below(4)}"
        } else {
          "n\{dice.below(9)}"
        }
        text.write_string("\{link}\{to}\n")
        if dice.below(6) == 0 {
          text.write_string(
            "subgraph g\{dice.below(4)}\nn\{dice.below(9)}\nend\n",
          )
        }
      }
    }
    let source = text.to_string()
    let g = read_flowchart(Reader::new(source)) catch { Refused => continue }
    shown += 1
    check_layout(g, source)
  }
  // Otherwise the test says nothing about layouts.
  assert_true(shown > fuzz_rounds / 5)
}
