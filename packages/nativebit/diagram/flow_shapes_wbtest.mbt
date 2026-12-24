///|
test "shape metadata on a chain accepts names, aliases, quoted commas and braces" {
  assert_eq(
    summary(
      "flowchart LR; A@{ label: \"One, } two\", shape: manual-file } --> B@{shape:docs} --> C@{shape:processes}",
    ),
    "flip:One, } two docs:B stack:C 0->1 1->2",
  )
  assert_eq(
    summary("graph; A[Queue] --> B@{shape: datastore}; A@{shape:paper-tape}"),
    "tape:Queue store:B 0->1",
  )
  assert_eq(
    summary("graph; A@{shape: document,\n label:\"\\nhello <br> 中\"}"),
    "doc:hello\n中",
  )
}

///|
test "unknown shapes refuse the whole source at the start of the bad name" {
  let prefix = "flowchart TD\nA --> B@{shape: "
  let reader = Reader::new(prefix + "mispelled}")
  try {
    read_flowchart(reader) |> ignore
    fail("expected refusal")
  } catch {
    Refused => assert_eq(reader.at, prefix.length())
    e => raise e
  }
}

///|
test "invalid metadata and unbounded images stay as source" {
  for
    tail in [
      "shape:}",
      "shape:docs, shape:rect}",
      "shape:rect, action:go}",
      "shape:tri",
      "shape:doc,label:\"bad}",
      "icon:\"unknown\"}",
      "img: x, w:0}",
      "img:x,h:1025}",
      "img:x,h:4.1}",
      "img:x,pos:left}",
      "shape:doc,label:" + "a".repeat(1001) + "}",
    ] {
    assert_true(refused("graph; A@{" + tail))
  }
}

///|
test "the text block has no outline and the disk has three rims" {
  let out = []
  let p = @widgets.Palette::dark()
  let b : Box = { x: 0, y: 0, w: 120, h: 50, }
  named_shape("text").unwrap().draw(b, p, out)
  assert_true(out.is_empty())
  named_shape("disk").unwrap().draw(b, p, out)
  assert_eq(out.length(), 6)
}

///|
test "every extended outline fits a multiline label with an incoming and an outgoing edge" {
  for
    name in [
      "rect", "rounded", "stadium", "subproc", "cyl", "circle", "odd", "diamond",
      "hex", "lean-r", "lean-l", "datastore", "trap-b", "trap-t", "dbl-circ", "text",
      "notch-rect", "lin-rect", "sm-circ", "framed-circle", "fork", "hourglass",
      "comment", "brace-r", "braces", "bolt", "doc", "delay", "das", "lin-cyl", "curv-trap",
      "div-rect", "tri", "win-pane", "f-circ", "lin-doc", "notch-pent", "flip-tri",
      "sl-rect", "docs", "processes", "flag", "bow-rect", "cross-circ", "tag-doc",
      "tag-rect",
    ] {
    let s = "flowchart TD; A --> T@{shape: " +
      name +
      ",label:\"One line<br/>Another\"} --> B"
    assert_true(check_layout(chart(s), s))
  }
}

///|
test "pictures reserve the requested area above or below their spoken caption" {
  for pos in ["t", "b"] {
    let s = "graph; A@{img:\"example\",label:\"Peak\", w:92,h:57,pos:" +
      pos +
      "}"
    let g = chart(s)
    let d = g.diagram(in_english)
    let frame = (d.place)(d.texts.map(guess_size))
    assert_true(d.texts[0].said.contains("Peak"))
    let b = frame.boxes[0]
    assert_eq(b.w, 92)
    assert_true(b.h > 57)
    assert_eq(frame.middles[0].1 < b.y + b.h / 2, pos == "t")
    assert_true(check_layout(g, s))
  }
  assert_eq(
    summary("graph; A@{icon:\"fa:user\",form:square,label:Guest}"),
    "user:Guest",
  )
}

///|
test "markdown and inline icons in flow labels preserve newlines and similar words" {
  assert_eq(
    summary(
      "graph; A[\"`**A** _B_\nfile_name`\"] -->|\"`**go**`\"| C[fa:fa-ban stop]",
    ),
    "box:A B\nfile_name box:⊘ stop 0->1:go",
  )
  assert_eq(
    flow_label("fa:fa-twitter-square fa:fa-spinner"),
    "fa:fa-twitter-square ⟳",
  )
}

///|
test "class contrast follows the painted background for every shape and alias" {
  for
    name in [
      "doc", "rect", "process", "rectangle", "proc", "rounded", "event", "stadium",
      "pill", "terminal", "circle", "circ", "diam", "diamond", "decision", "question",
      "hex", "hexagon", "prepare", "subproc", "fr-rect", "framed-rectangle", "subprocess",
      "subroutine", "db", "cyl", "database", "cylinder", "odd", "lean-r", "lean-right",
      "in-out", "lean-l", "lean-left", "out-in", "trap-b", "priority", "trapezoid",
      "trapezoid-bottom", "trap-t", "manual", "inv-trapezoid", "trapezoid-top", "data-store",
      "datastore", "double-circle", "dbl-circ", "card", "notch-rect", "notched-rectangle",
      "lin-rect", "lined-rectangle", "lined-process", "lin-proc", "shaded-process",
      "comment", "brace-l", "brace", "document", "delay", "half-rounded-rectangle",
      "das", "horizontal-cylinder", "h-cyl", "disk", "lin-cyl", "lined-cylinder",
      "display", "curv-trap", "curved-trapezoid", "div-rect", "div-proc", "divided-rectangle",
      "divided-process", "extract", "tri", "triangle", "internal-storage", "window-pane",
      "win-pane", "lin-doc", "lined-document", "loop-limit", "notch-pent", "notched-pentagon",
      "manual-file", "flip-tri", "flipped-triangle", "manual-input", "sloped-rectangle",
      "sl-rect", "docs", "documents", "st-doc", "stacked-document", "st-rect", "processes",
      "procs", "stacked-rectangle", "flag", "paper-tape", "bow-rect", "stored-data",
      "bow-tie-rectangle", "tag-doc", "tagged-document", "tag-rect", "tagged-rectangle",
      "tag-proc", "tagged-process", "text", "brace-r", "braces", "start", "sm-circ",
      "small-circle", "stop", "framed-circle", "fr-circ", "junction", "f-circ", "filled-circle",
      "cross-circ", "summary", "crossed-circle", "fork", "join", "bolt", "com-link",
      "lightning-bolt", "hourglass", "collate",
    ] {
    for
      (p, style, fill) in [
        (
          @widgets.Palette::light(),
          "fill:#111,color:#fff",
          @nb.Color::rgb(17, 17, 17),
        ),
        (
          @widgets.Palette::dark(),
          "fill:#ffe,color:#000",
          @nb.Color::rgb(255, 255, 238),
        ),
      ] {
      let g = chart(
        "flowchart TD;classDef dark " +
        style +
        ";A@{shape: " +
        name +
        ", label: \"Invoice\"}:::dark",
      )
      let d = g.diagram(in_english)
      let l = (d.place)(d.texts.map(guess_size))
      let paint = d.paints[0](p, l.boxes[0])
      let (x, y) = l.middles[0]
      let fg = g.styles.labels[0].text(p.text_primary)
      for dx in [-16.0, 0.0, 16.0] {
        let mut bg = if paint.bg.a() == 0 { p.bg_surface } else { paint.bg }
        for s in (l.strokes)(p) {
          if s.distance(x + dx + 0.33, y + 0.17) <= 0 {
            bg = s.color
          }
        }
        assert_true(@nb.contrast_ratio(fg, bg) >= 4.5, msg=name)
        if g.nodes[0].shape
          is (Symbol(_)
          | Outline("brace" | "brace-r" | "braces" | "store" | "text")) {
          assert_eq(fg, p.text_primary)
        } else {
          assert_true(bg == fill, msg=name)
        }
      }
    }
  }
}

///|
test "the manual input fill follows the rising roof all the way to the right edge" {
  let g = chart("graph TD; A@{shape:manual-input}")
  let d = g.diagram(in_english)
  let placed = (d.place)(d.texts.map(guess_size))
  let b = placed.boxes[0]
  let p = @widgets.Palette::dark()
  let strokes = (placed.strokes)(p)
  for t in [0.1, 0.5, 0.9] {
    let x = b.x + b.w * t
    let y = b.y + 14 * (1 - t)
    for offset in [-2.0, 2.0] {
      let filled = strokes.any(s => {
        s.color == p.bg_input && s.distance(x, y + offset) <= 0
      })
      assert_eq(filled, offset > 0)
    }
  }
}
