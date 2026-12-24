// What a file is charged: where the work is done, at its rate, and once for what is shared.

///|
fn reading(body : String, fonts? : Fonts) -> Int64 raise {
  let work = Work::new(ReadUnits)
  ignore(parse_within("<svg viewBox='0 0 64 64'>\{body}</svg>", work, 0, fonts))
  ReadUnits - work.left
}

///|
fn drawing(body : String) -> Int64 raise {
  let doc = parse_svg("<svg viewBox='0 0 64 64'>\{body}</svg>")
  let c = Canvas::new(Bitmap::new(64, 64))
  let job = doc.start(c, { x: 0, y: 0, w: 64, h: 64, }, @nb.Color::rgb(0, 0, 0))
  ignore(job.step(() => false))
  WorkUnits - job.work.left
}

///|
test "a rule costs nothing for the elements that cannot match it" {
  let sheet = "<style>" +
    chain(300, i => ".a\{i} *.b\{i}{fill:red}") +
    "</style>"
  let shapes = "<path id='c' class='d'/>".repeat(300)
  let apart = reading(sheet) + reading(shapes)
  assert_true(reading(sheet + shapes) - apart < 30000)
}

///|
test "names of spaces hold for the elements inside and end with them" {
  let doc = parse_svg(
    "<a:svg xmlns:a='http://www.w3.org/2000/svg'><g xmlns='x' xmlns:a='y'><a:g/></g><a:g/><g xmlns='x'/></a:svg>",
  )
  assert_eq(doc.root.children.map(n => n.tag), ["g"])
  let names = chain(200, i => " xmlns:p\{i}='x'")
  let one = reading("<g\{names}/>") + reading("<g xmlns:q='x'/>".repeat(500))
  let both = reading("<g\{names}>" + "<g xmlns:q='x'/>".repeat(500) + "</g>")
  assert_true(both < one + 1000)
}

///|
test "a pixel costs what its paint takes" {
  let r = "<rect width='64' height='64'"
  // One that starts again in the middle of every pixel has to be worked out for each.
  let gradient = (x2 : String) => {
    drawing(
      "<linearGradient id='g' gradientUnits='userSpaceOnUse' spreadMethod='repeat' x1='.5' x2='\{x2}'><stop stop-color='red'/><stop offset='1'/></linearGradient>\{r} fill='url(#g)'/>",
    )
  }
  assert_true(gradient("1.5") > gradient("64.5") + 5 * 4096)
  let layer = drawing("<g style='isolation:isolate'>\{r} fill='red'/></g>")
  let blend = drawing("<g style='mix-blend-mode:hue'>\{r} fill='red'/></g>")
  assert_true(blend >= layer + 2 * 4096)
}

///|
test "every drawing has a budget of its own" {
  let doc = parse_svg(
    "<svg viewBox='0 0 9 9'><rect width='9' height='9'/></svg>",
  )
  let job = () => {
    doc.start(
      Canvas::new(Bitmap::new(9, 9)),
      { x: 0, y: 0, w: 9, h: 9, },
      @nb.Color::rgb(0, 0, 0),
    )
  }
  let first = job()
  ignore(first.step(() => false))
  assert_true(first.work.left < WorkUnits)
  assert_eq(job().work.left, WorkUnits)
}

///|
test "a file inside of a file is as deep as its place" {
  let deep = (n : Int32, body : String) => {
    "<svg xmlns='http://www.w3.org/2000/svg' width='9' height='9'>" +
    "<g>".repeat(n) +
    body +
    "</g>".repeat(n) +
    "</svg>"
  }
  let inside = (n : Int32) => {
    let file = @base64.encode(@utf8.encode(deep(n, "")))
    deep(
      60,
      "<image width='9' height='9' href='data:image/svg+xml;base64,\{file}'/>",
    )
  }
  ignore(parse_svg(inside(40)))
  assert_true(
    try parse_svg(inside(80)) catch {
      Limit(_, reason) => reason.contains("deeper")
      _ => false
    } noraise {
      _ => false
    },
  )
}

///|
test "a document that keeps too much is refused" {
  let text = "<svg><style>g{fill:red}</style><text>\{"a".repeat(50)}</text></svg>"
  let keeps = (before : Int64) => {
    let work : Work = { left: ReadUnits, bytes: before, }
    parse_within(text, work, 0, Some(Fonts::new(triangle))).bytes
  }
  assert_true(keeps(0) > 2000)
  assert_true(
    try keeps(MaxBytes - 1000) catch {
      Limit(_, _) => true
      _ => false
    } noraise {
      _ => false
    },
  )
}

///|
test "the host is asked once whether it has a font" {
  let asked : Array[String] = []
  let fonts = Fonts::new(q => {
    if q.text == "" {
      asked.push(q.spans[0].family)
      return []
    }
    triangle(q)
  })
  let names = chain(20, i => "f\{i},")
  let cost = reading(
    "<text font-family='\{names} g'>a</text>".repeat(50),
    fonts~,
  )
  assert_eq(asked.length(), 21)
  assert_true(cost > 21 * 80000 && cost < 30 * 80000)
}
