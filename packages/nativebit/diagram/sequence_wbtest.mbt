///|
fn story(source : String) -> Sequence raise Refused {
  read_sequence(Reader::new("sequenceDiagram\n" + source))
}

///|
/// The participants, the boxes around them and the events of a diagram on one line.
fn told(source : String) -> String raise Refused {
  let s = story(source)
  let tip = (t : Tip) => {
    match t {
      Plain => ""
      Arrow => ">"
      Cross => "x"
      Open => ")"
      Dot => "?"
    }
  }
  let out = s.people.map(p => {
    let mark = if p.actor { "!" } else { "" }
    p.name + mark + (if p.box < 0 { "" } else { "@\{p.box}" })
  })
  for title in s.boxes {
    out.push("box:\{title}")
  }
  letrec tell = (events : Array[Event]) => {
    for event in events {
      out.push(
        match event {
          Message(e) => {
            let pen = if e.pen is Dotted { "." } else { "-" }
            "\{e.from}\{tip(e.start)}\{pen}\{tip(e.end)}\{e.to}:\{e.label}"
          }
          Note(a, b, side~, text) => "note\{side}(\{a},\{b}):\{text}"
          Start(i) => "+\{i}"
          End(i) => "-\{i}"
          Frame(parts) => {
            for part in parts {
              out.push("\{part.word}[\{part.text}]")
              tell(part.events)
            }
            "end"
          }
        },
      )
    }
  }
  tell(s.events)
  out.join(" ")
}

///|
/// Whether it is shown as its source.
fn untold(source : String) -> Bool {
  let _ = story(source).diagram(_ => "") catch { Refused => return true }
  false
}

///|
test "participants have names of their own and stand in the order of the text" {
  let text = "participant b as 商店\nactor 访客\nA->>b: hi\nparticipant A as Later\n" +
    "actor b\nparticipant two words\ntwo words->>A-B: x\n"
  assert_eq(told(text), "商店 访客! Later two words A-B 2->0:hi 3->4:x")
}

///|
test "each arrow has its line and its marks" {
  let text = [
    "->", "-->", "->>", "-->>", "<<->>", "<<-->>", "-x", "--X", "-)", "--)",
  ]
  assert_eq(
    told(text.map(arrow => "A\{arrow}B:").join("\n")),
    "A B 0-1: 0.1: 0->1: 0.>1: 0>->1: 0>.>1: 0-x1: 0.x1: 0-)1: 0.)1:",
  )
}

///|
test "a text ends at its line, a semicolon or a comment, and an entity ends nothing" {
  let text = "A->>B: a #35; b; B->>A: \"q\" <br/> \\n **c** # rest; A->>A: no\n" +
    "Note right of A: wrap:x #amp; y %% z\n%% all\n# all\nA->>B:"
  assert_eq(
    told(text),
    "A B 0->1:a # b 1->0:\"q\"\n\\n **c** note1(0,0):x & y %% z 0->1:",
  )
}

///|
test "numbers count every message, seen or not" {
  let text = "A->>B: a\nautonumber\nA->>B: b\nautonumber off\nA->>B: c\n" +
    "autonumber 10 5\nA->>B: d\nA->>B: e"
  assert_eq(told(text), "A B 0->1:a 0->1:2. b 0->1:c 0->1:10. d 0->1:15. e")
}

///|
test "both forms of activation begin at the message before" {
  let text = "A->>+B: a\nA->>B: b\nactivate B\nactivate A\nB-->>-A: c\ndeactivate B"
  assert_eq(told(text), "A B +1 0->1:a +1 0->1:b +0 1.>0:c -1 -1")
}

///|
test "frames keep their parts, their conditions and what is within" {
  let text = "loop 每天\nalt x > 1\nA->>B: a\nelse\nNote over B,A: b\nend\nend\n" +
    "par p\nand q\nend\nrect rgb(1, 2, 3)\ncritical c\noption d\nend\nend\nopt\nend\nBREAK z\nEND"
  assert_eq(
    told(text),
    "A B loop[每天] alt[x > 1] 0->1:a else[] note0(0,1):b end end " +
    "par[p] and[q] end rect[] critical[c] option[d] end end opt[] end break[z] end",
  )
}

///|
test "a box has a title without its color" {
  let text = "box Light Blue\nparticipant A\nend\nbox lightblue 前台\nactor B\nend\n" +
    "box rgba(1, 2, 3, 0.5) x\nparticipant C\nend\nbox gold\nparticipant D\nend"
  assert_eq(told(text), "A@0 B!@1 C@2 D@3 box:Light Blue box:前台 box:x box:")
}

///|
test "sequence diagrams that cannot be shown whole are refused" {
  assert_false(untold("A->>B: x"))
  for
    text in [
      "", "A->>B", "A->B->C: x", "create participant A\nA->>B: x", "A->>B: x\ndestroy B",
      "title: x\nA->>B: x", "link A: x @ y\nA->>B: x", "participant A@{ \"type\": \"queue\" }",
      "A->>()B: x", "A-|\\B: x", "A--//B: x", "A//-B: x", "A->>-B: x", "deactivate A",
      "A->>+B: x\nB->>-A: x\nB->>-A: x", "loop x\nA->>B: x", "A->>B: x\nend", "loop x\nelse y\nend",
      "alt x\nand y\nend", "box x\nend\nA->>B: x", "box x\nparticipant A\nA->>B: x\nend",
      "box x\nparticipant A", "box x\nparticipant A\nend\nbox y\nparticipant A\nend",
      "participant A\nparticipant B\nparticipant C\nbox x\nparticipant A\nparticipant C\nend",
      "Note A: x", "Note over A: x\nNote over A,B,C: x", "end->>A: x", "activate",
    ] {
    assert_true(untold(text), msg=text)
  }
}

///|
test "the last permitted sequence diagram is shown and a larger one refused" {
  let cases : Array[(String, Int32, (Int32) -> String)] = [
    ("people", 50, n => Array::makei(n, i => "actor p\{i}").join("\n")),
    ("events", 500, n => "A->>B: x\n".repeat(n)),
    ("depth", 8, n => "loop\n".repeat(n) + "A->>B: x\n" + "end\n".repeat(n)),
    ("label", 1000, n => "A->>B: " + "字".repeat(n)),
    ("name", 1000, n => "A->>" + "B".repeat(n) + ": x"),
    ("alias", 1000, n => "actor A as " + "字".repeat(n)),
  ]
  for (name, limit, make) in cases {
    assert_false(story(make(limit)).people.is_empty(), msg=name)
    assert_true((story(make(limit + 1)) is _) catch { _ => true }, msg=name)
  }
}

///|
test "a text that would cut the lines into too many pieces is refused" {
  let pieces = source => {
    let d = story(source).diagram(_ => "") catch { Refused => return -1 }
    let strokes = (d.place)(d.texts.map(guess_size)).strokes
    strokes(@widgets.Palette::light()).length()
  }
  let people = Array::makei(50, i => "participant p\{i}\n").join("")
  // Notes, messages and frames over 50 lifelines, or over many bars. Of these, the first is small enough.
  let long = "word ".repeat(7)
  for
    i, source in [
      people + "p0->>p1: x\n".repeat(13) + "Note over p0,p49: x\n".repeat(437),
      "A->>B: x\n" +
      "activate A\n".repeat(249) +
      "Note over A,B: x\n".repeat(249),
      Array::makei(200, i => "activate p\{i % 40}\n").join("") +
      "Note over p0,p39: x\n".repeat(299),
      "actor A\nactor B\nactor C\n" +
      "activate B\n".repeat(56) +
      "A->>C: \{long}\n".repeat(440),
      "A->>B:\n" + "activate A\n".repeat(249) + "opt \{long}\nend\n".repeat(124),
    ] {
    let count = pieces(source)
    assert_true(count < 32000, msg="\{i}: \{count}")
    assert_eq(count > 0, i == 0)
  }
}

///|
/// Everything has its own room. A text, a note, a title or a head meets no other of them, no line
/// and no border: it is within a frame or beside it. Nothing lies outside.
fn check_rows(s : Sequence, source : String) -> Bool raise {
  let d = s.diagram(_ => "") catch { Refused => return false }
  let sizes = d.texts.map(guess_size)
  let placed = (d.place)(sizes)
  assert_eq(placed.boxes.length(), d.paints.length())
  assert_eq(placed.middles.length(), d.texts.length())
  let { width, height, .. } = placed
  guard width < 1.0e6 && height < 1.0e6 else { fail("too large: \{source}") }
  let all : Box = { x: 0, y: 0, w: width, h: height, }
  let holds = (a : Box, b : Box) => {
    a.x - 0.01 <= b.x &&
    a.y - 0.01 <= b.y &&
    b.x + b.w <= a.x + a.w + 0.01 &&
    b.y + b.h <= a.y + a.h + 0.01
  }
  // The boxes around participants are a ground for the frames, and come first.
  let around = s.boxes.length()
  let boxes = placed.boxes[around:]
  // Which of them are closed: all but the frames. Those beside a lifeline are over none.
  let solid = s.people.map(_ => true)
  let beside = []
  letrec walk = (events : Array[Event]) => {
    for event in events {
      match event {
        Note(_, _, side~, _) => {
          if side != 0 {
            beside.push(solid.length())
          }
          solid.push(true)
        }
        Frame(parts) => {
          solid.push(false)
          for part in parts {
            if part.word != "rect" {
              solid.push(true)
            }
            walk(part.events)
          }
        }
        _ => ()
      }
    }
  }
  walk(s.events)
  let feet = boxes.length() - solid.length()
  assert_true(feet == 0 || feet == s.people.length())
  for _ in 0..<feet {
    solid.push(true)
  }
  for i in beside {
    for head in boxes[:s.people.length()] {
      let x = head.x + head.w / 2
      guard x + 5 <= boxes[i].x || boxes[i].x + boxes[i].w <= x - 5 else {
        fail("a note over another lifeline in \{source}")
      }
    }
  }
  for i, a in placed.boxes {
    guard holds(all, a) else { fail("a box outside of \{source}") }
    guard i >= around else { continue }
    for j, b in boxes[i - around + 1:] {
      let apart = solid[i - around] && solid[i - around + 1 + j]
      guard !a.meets(b) || (!apart && (holds(a, b) || holds(b, a))) else {
        fail("two boxes at one place in \{source}")
      }
    }
  }
  let texts : Array[(String, Box)] = []
  for i, at in placed.middles {
    let (w, h) = sizes[i]
    let { text, within, .. } = d.texts[i]
    guard text != "" else { continue }
    let a : Box = { x: at.0 - w / 2, y: at.1 - h / 2, w, h, }
    guard holds(all, a) else { fail("'\{text}' outside of \{source}") }
    for b in placed.boxes[:around] {
      // The titles of these boxes and the heads in them. The rest may lie over two of them.
      guard i >= around + s.people.length() || !a.meets(b) || holds(b, a) else {
        fail("'\{text}' lies over the border of a box in \{source}")
      }
    }
    for b in boxes {
      guard !a.meets(b) || holds(b, a) else {
        fail("'\{text}' lies over a border in \{source}")
      }
    }
    guard within < 0 || holds(placed.boxes[d.groups[within].box], a) else {
      fail("'\{text}' outside of its frame in \{source}")
    }
    for other in texts {
      guard !a.meets(other.1) else {
        fail("'\{text}' lies over '\{other.0}' in \{source}")
      }
    }
    texts.push((text, a))
  }
  // The figures of persons are within their heads.
  let n = s.people.length()
  let figures = boxes
    .mapi((i, box) => {
      let head = if i < n { i } else { i - boxes.length() + n }
      (box, solid[i] && !(head >= 0 && s.people[head].actor))
    })
    .filter(box => box.1)
  for stroke in (placed.strokes)(@widgets.Palette::light()) {
    let (x0, y0, x1, y1) = stroke.bounds()
    // The bounds go on past the ends by half of the width, and a line has no such ends.
    let (w, h, length) = (x1 - x0, y1 - y0, stroke.length())
    let past_x = if (h + length - w).abs() < 0.01 { h / 2 } else { 0 }
    let past_y = if (w + length - h).abs() < 0.01 { w / 2 } else { 0 }
    let line : Box = {
      x: x0 + past_x,
      y: y0 + past_y,
      w: w - past_x * 2,
      h: h - past_y * 2,
    }
    guard holds(all, line) else { fail("a line outside of \{source}") }
    for a in texts {
      guard !line.meets(a.1) else {
        fail("a line through '\{a.0}' in \{source}")
      }
    }
    for box in figures {
      guard !line.meets(box.0) else {
        fail(
          "a line at \{line.x} \{line.y} \{line.w} \{line.h} through a note or a head at \{box.0.x} \{box.0.y} \{box.0.w} \{box.0.h} in \{source}",
        )
      }
    }
  }
  true
}

///|
test "bars on top of each other have room beside a note and at the side" {
  let source = "A->>B: x\nactivate B\nactivate B\nactivate B\nNote left of B: x\nNote right of B: y"
  let s = story(source)
  assert_true(check_rows(s, source))
  let d = s.diagram(_ => "")
  let strokes = (d.place)(d.texts.map(guess_size)).strokes
  let bars = strokes(@widgets.Palette::light()).filter(line => line.width == 10)
  // The notes cut none of them.
  assert_eq(bars.length(), 3)
  let last = "A->>B:\n" + "activate B\n".repeat(8)
  assert_true(check_rows(story(last), last))
}

///|
let lines : Array[String] = [
  "A->>B: x", "B-->>A: a longer text<br/>in two lines", "C->>C: self", "A-xC: across",
  "A->>+B: on", "B-->>-A: off", "Note over A: n", "Note over A,C: wide enough for a line",
  "Note left of A: l", "Note left of C: on the left of the last", "Note right of C: 右边的说明",
  "Note right of B: r", "activate B", "deactivate B", "loop often", "alt a condition that is much longer than the messages in it",
  "else other", "opt", "rect red", "par", "and", "end", "end", "end", "autonumber",
  "D-)A: far", "D<<-->>E: 双向", "E->>+E: ", "participant F as A long name<br/>in lines",
  "actor G", ";", "%% x", "A", "->>", "+", ":", "\n",
]

///|
/// Longer runs by hand raise this. The seed is fixed.
let sequence_rounds : Int32 = 300

///|
test "any sequence diagram is whole and has room for everything" {
  let dice : Dice = { state: 20261224, }
  let mut shown = 0
  for round in 0..<sequence_rounds {
    let text = StringBuilder()
    if dice.below(3) == 0 {
      text.write_string("box gray 一个盒子 with a long title\nactor A\n")
      text.write_string(
        "participant B as 名字\nend\nbox\nparticipant C\nend\n",
      )
    }
    // Half of them are of whole statements that fit, so that more than the first ones are read.
    let whole = round % 2 == 0
    let open = []
    let mut active = 0
    for _ in 0..<(1 + dice.below(20)) {
      let line = lines[dice.below(if whole { 30 } else { lines.length() })]
      let kind = line.split(" ").next().unwrap_or("").to_owned()
      let on = line is ("A->>+B: on" | "activate B")
      let off = line is ("B-->>-A: off" | "deactivate B")
      let fits = match line {
        "end" => !open.is_empty()
        "else other" => open.last() is Some("alt")
        "and" => open.last() is Some("par")
        _ => !off || active > 0
      }
      guard fits || !whole else { continue }
      if on {
        active += 1
      }
      if off {
        active -= 1
      }
      if line == "end" {
        open.pop() |> ignore
      }
      if kind is ("opt" | "par" | "rect" | "alt" | "loop") {
        open.push(kind)
      }
      text.write_string(line + "\n")
    }
    if whole {
      text.write_string("end\n".repeat(open.length()))
    }
    let source = text.to_string()
    let s = story(source) catch { Refused => continue }
    if check_rows(s, source) {
      shown += 1
    }
  }
  assert_true(shown > sequence_rounds / 3)
}
