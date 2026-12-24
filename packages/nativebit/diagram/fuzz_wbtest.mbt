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
  "-.->", "==>", "~~~", "--o", "x--x", "<-->", "-- yes -->", "-. no .->", "== so ==>",
  "|label|", "|\"a|b\"|", "[text]", "[\"quo[ted\"]", "(round)", "((circle))", "{ask?}",
  "{{hex}}", "[(store)]", "[[sub]]", "[/in/]", "[\\out/]", ">flag]", "([pill])",
  "[a<br/>b]", "[#35; &amp;]", "&", " & ", ":::hot", "\nsubgraph S\n", "\nsubgraph T [title]\n",
  "\nend\n", "\ndirection LR\n", "\nstyle A fill:#fff\n", "\nclassDef hot x\n", "\naccDescr {",
  "}", "\n%% note\n", "\n%%{init: {}}%%\n", "\n---\n", "[", "]", "(", ")", "\"",
  "|", "<", "`", "\\n", "@{ shape: x }", "subgraph", "end", "-", "=", ".", "\u{0}",
  "😀",
]

///|
/// What is shown has only finite places, and no node lies over another or outside.
fn check_layout(g : Graph, source : String) -> Unit raise {
  let d = g.diagram(_ => "")
  let placed = (d.place)(d.texts.map(guess_size)) catch { Refused => return }
  assert_eq(placed.boxes.length(), g.nodes.length())
  assert_eq(placed.middles.length(), d.texts.length())
  assert_true(placed.width >= 0 && placed.width < 1.0e7)
  assert_true(placed.height >= 0 && placed.height < 1.0e7)
  // Subgraphs come first.
  let nodes = placed.boxes[g.nodes.iter().filter(n => n.group).count():]
  for i, a in nodes {
    let inside = a.x >= -0.01 &&
      a.y >= -0.01 &&
      a.x + a.w <= placed.width + 0.01 &&
      a.y + a.h <= placed.height + 0.01
    guard inside else { fail("a node outside of \{source}") }
    for b in nodes[i + 1:] {
      let apart = a.x + a.w <= b.x + 0.01 ||
        b.x + b.w <= a.x + 0.01 ||
        a.y + a.h <= b.y + 0.01 ||
        b.y + b.h <= a.y + 0.01
      guard apart else { fail("two nodes at one place in \{source}") }
    }
  }
  for stroke in (placed.strokes)(@widgets.Palette::light()) {
    let length = stroke.length()
    guard length >= 0 && length < 1.0e7 else {
      fail("a line without end in \{source}")
    }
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
        text.write_string("\{link}n\{dice.below(9)}\n")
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
