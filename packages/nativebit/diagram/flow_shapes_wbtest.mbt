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
