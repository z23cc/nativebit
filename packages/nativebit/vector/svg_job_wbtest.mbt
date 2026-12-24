///|
let everything : String =
  #|<svg viewBox="0 0 48 48">
  #|<linearGradient id="g"><stop stop-color="red"/><stop offset="1" stop-color="blue" stop-opacity=".3"/></linearGradient>
  #|<pattern id="p" width="6" height="6" patternUnits="userSpaceOnUse"><circle cx="3" cy="3" r="2" fill="url(#g)"/></pattern>
  #|<mask id="m"><rect width="40" height="40" fill="url(#g)"/></mask>
  #|<clipPath id="c"><circle cx="24" cy="24" r="22"/></clipPath>
  #|<marker id="k" markerWidth="4" markerHeight="4"><path d="M0 0L4 2L0 4"/></marker>
  #|<g clip-path="url(#c)" opacity=".8"><rect width="48" height="48" fill="url(#p)"/>
  #|<path d="M4 4L40 9L20 40" fill="none" stroke="url(#g)" stroke-width="3" marker-mid="url(#k)" stroke-dasharray="4 1"/></g>
  #|<filter id="f"><feGaussianBlur in="SourceAlpha" stdDeviation="2" result="b"/><feOffset dx="1" dy="2" result="o"/><feFlood flood-color="navy"/><feComposite in2="o" operator="in"/><feMorphology radius=".5" result="s"/><feFlood result="unused"/><feMerge><feMergeNode in="s"/><feMergeNode in="SourceGraphic"/></feMerge></filter>
  #|<filter id="d"><feDropShadow stdDeviation="1"/></filter>
  #|<g filter="url(#f)"><path d="M10 30L40 26L30 44Z" fill="orange" transform="rotate(5)" filter="url(#d)"/></g>
  #|<circle cx="20" cy="20" r="14" fill="lime" mask="url(#m)" style="mix-blend-mode:multiply"/>
  #|</svg>

///|
test "drawing in the smallest steps gives the pixels of one step" {
  let doc = parse_svg(everything)
  let d : VectorRect = { x: 0, y: 0, w: 400, h: 400, }
  let color = @nb.Color::rgb(0, 0, 0)
  let once = Canvas::new(try! Bitmap::new(400, 400))
  doc.render(once, d, color)
  let sliced = Canvas::new(try! Bitmap::new(400, 400))
  let job = doc.start(sliced, d, color)
  let mut steps = 1
  while !job.step(() => true) {
    steps += 1
  }
  assert_true(steps > 5, msg="\{steps} steps")
  assert_true(once.bitmap.bytes == sliced.bitmap.bytes)
  assert_eq(
    once.dirty.map(d => (d.x, d.y, d.w, d.h)),
    sliced.dirty.map(d => (d.x, d.y, d.w, d.h)),
  )
  assert_eq(
    job.layer_bytes,
    job.tiles.fold(init=0L, (n, t) => {
      n + t.canvas.bitmap.bytes.length().to_int64()
    }),
  )
}

///|
test "a canvas draws the same after a file that went over its limit" {
  let bad = parse_svg(
    "<svg viewBox='0 0 9 9'><defs><g id='a'>" +
    "<rect width='9' height='9' opacity='.5' stroke='red'/>".repeat(20) +
    "</g><g id='b'>" +
    "<use href='#a'/>".repeat(100) +
    "</g></defs>" +
    "<use href='#b'/>".repeat(100) +
    "</svg>",
  )
  let doc = parse_svg(everything)
  let d : VectorRect = { x: 0, y: 0, w: 200, h: 200, }
  let color = @nb.Color::rgb(0, 0, 0)
  let fresh = Canvas::new(try! Bitmap::new(200, 200))
  doc.render(fresh, d, color)
  let used = Canvas::new(try! Bitmap::new(200, 200))
  assert_true(limited(bad, used, d))
  used.clear()
  doc.render(used, d, color)
  assert_true(fresh.bitmap.bytes == used.bitmap.bytes)
}

///|
test "references in a circle end, whatever they go through" {
  let c = Canvas::new(try! Bitmap::new(24, 24))
  let rect = "<rect width='9' height='9' fill='red' stroke='blue'"
  for
    body in [
      "<g id='a'>\{rect}/><use href='#a'/></g>",
      "<mask id='a'>\{rect} mask='url(#a)'/></mask>\{rect} mask='url(#a)'/>",
      "<mask id='a' mask='url(#b)'>\{rect}/></mask><mask id='b' mask='url(#a)'>\{rect}/></mask>\{rect} mask='url(#a)'/>",
      "<pattern id='a' width='4' height='4'>\{rect} fill-opacity='.5' style='fill:url(#a)'/></pattern>\{rect} style='fill:url(#a)'/>",
      "<marker id='a'><path d='M0 0L4 4' marker-end='url(#a)'/></marker><path d='M0 0L4 4' marker-end='url(#a)'/>",
      "<clipPath id='a' clip-path='url(#a)'>\{rect}/></clipPath>\{rect} clip-path='url(#a)'/>",
      "<linearGradient id='a' href='#b'/><linearGradient id='b' href='#a'/>\{rect} style='fill:url(#a)'/>",
      "<pattern id='a' width='4' height='4'>\{rect} mask='url(#b)'/></pattern><mask id='b'><path d='M0 0L4 4' marker-end='url(#c)'/></mask><marker id='c'>\{rect} style='fill:url(#a)'/></marker>\{rect} style='fill:url(#a)'/>",
      "<filter id='a'><feImage href='#b'/></filter><rect id='b' width='9' height='9' filter='url(#a)'/>",
    ] {
    let doc = parse_svg("<svg viewBox='0 0 24 24'>\{body}</svg>")
    let job = doc.start(
      c,
      { x: 0, y: 0, w: 24, h: 24, },
      @nb.Color::rgb(0, 0, 0),
    )
    assert_true(job.step(() => false))
    assert_true(doc.work - job.work.left < 200000L, msg=body)
  }
}

///|
test "long selectors over a deep tree cost what they are charged" {
  let deep = "<g>".repeat(250) + "</g>".repeat(250)
  let work : Work = { left: WorkUnits, }
  ignore(
    parse_within(
      "<svg><style>" +
      "* ".repeat(200) +
      "rect g{fill:red}</style>\{deep}</svg>",
      work,
      0,
    ),
  )
  assert_true(work.left > 0L)
}
