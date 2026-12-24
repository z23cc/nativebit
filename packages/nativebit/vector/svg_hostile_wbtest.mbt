// Files made to cost far more than they look like. Each has to end in a picture or in an error,
// with its work, its memory and its depth inside of the limits.

///|
/// The work that most of the files here may cost. One of them has the budget of an app.
const SmallBudget : Int64 = WorkUnits / 16L

///|
/// Draw `body` step by step, with no step more than `slice` times as long as planned. The answer
/// is whether it was drawn to the end.
fn survives(
  name : String,
  body : String,
  size~ : String = "",
  slice~ : Int64 = 40,
  budget~ : Int64 = SmallBudget,
) -> Bool raise {
  let clock = @bench.monotonic_clock_start()
  let view = if size == "" { "viewBox='0 0 64 64'" } else { size }
  let source = "<svg \{view}>\{body}</svg>"
  let doc = parse_within(source, { left: budget, }, 0, None) catch {
    Limit(_, _) => return false
    e => raise e
  }
  let c = Canvas::new(try! Bitmap::new(64, 64))
  let job = doc.start(c, { x: 0, y: 0, w: 64, h: 64, }, @nb.Color::rgb(0, 0, 0))
  // A slice may do the piece of work it is in, but no more.
  let mut before = job.work.left
  let mut longest = 0L
  let mut waiting = 0
  let done = try {
    while !job.step(() => true) {
      longest = longest.max(before - job.work.left)
      before = job.work.left
      waiting = waiting.max(job.tasks.length())
    }
    true
  } catch {
    Limit(_, reason) => {
      assert_true(reason != "", msg=name)
      false
    }
    e => raise e
  }
  assert_true(longest < slice * StepUnits, msg="\{name}: a slice of \{longest}")
  assert_true(waiting < 100000, msg="\{name}: \{waiting} steps wait")
  assert_true(job.layer_bytes <= job.max_layer_bytes, msg=name)
  if done {
    assert_eq(job.layer_bytes, held(job), msg=name)
  }
  assert_true(job.step(() => true), msg=name)
  // A tenth of a second in a debug build. Busy machines get far more.
  let seconds = @bench.monotonic_clock_end(clock) / 1.0e6
  assert_true(seconds < 5, msg="\{name}: \{seconds} s")
  done
}

///|
/// `n` elements where `make` gets the number and the one before.
fn chain(n : Int32, make : (Int32) -> String) -> String {
  let b = StringBuilder()
  for i in 0..<n {
    b.write_string(make(i))
  }
  b.to_string()
}

///|
test "references that multiply stop at the limit of work" {
  let r = "<rect width='9' height='9'/>"
  let ten = (i : Int32, tag : String) => {
    "<\{tag} href='#a\{i}' xlink:href='#a\{i}'/>".repeat(10)
  }
  let laughs = "<g id='a0'>\{r}</g>" +
    chain(9, i => "<g id='a\{i + 1}'>\{ten(i, "use")}</g>")
  let within = (tag : String, use_ : String) => {
    "<\{tag} id='a0' width='4' height='4'>\{r}</\{tag}>" +
    chain(9, i => {
      let k = "<rect width='9' height='9' \{use_}='url(#a\{i})'/>"
      "<\{tag} id='a\{i + 1}' width='4' height='4'>" +
      k.repeat(10) +
      "</\{tag}>"
    }) +
    "<rect width='64' height='64' \{use_}='url(#a9)'/>"
  }
  for
    k in [
      (
        "use in a clip",
        "<defs>\{laughs}</defs><g clip-path='url(#c)'/><clipPath id='c'><use href='#a9'/></clipPath>",
      ),
      ("patterns in patterns", within("pattern", "fill")),
      ("patterns of strokes", within("pattern", "stroke")),
      ("masks in masks", within("mask", "mask")),
      ("clips in clips", within("clipPath", "clip-path")),
      (
        "markers in markers",
        "<marker id='a0'>\{r}</marker>" +
        chain(9, i => {
          "<marker id='a\{i + 1}'><path d='M0 0" +
          "h1".repeat(10) +
          "' marker-mid='url(#a\{i})'/></marker>"
        }) +
        "<path d='M0 0L9 9L20 9' marker-mid='url(#a9)'/>",
      ),
      (
        "filters over filters",
        "<defs><g id='a0'>\{r}</g>" +
        chain(9, i => {
          "<filter id='f\{i}'><feImage href='#a\{i}'/></filter><g id='a\{i + 1}'>" +
          "<rect width='9' height='9' filter='url(#f\{i})'/>".repeat(10) +
          "</g>"
        }) +
        "</defs><use href='#a9'/>",
      ),
    ] {
    ignore(survives(k.0, k.1))
  }
  assert_true(
    !survives(
      "use",
      "<defs>\{laughs}</defs><use href='#a9'/>",
      budget=WorkUnits,
    ),
  )
}

///|
test "references that follow each other stop at the limit of depth" {
  let r = "<rect width='9' height='9'/>"
  let links = (tag : String, make : (Int32) -> String) => {
    "<\{tag} id='a0'>\{r}</\{tag}>" +
    chain(3000, i => "<\{tag} id='a\{i + 1}' \{make(i)}</\{tag}>")
  }
  for
    k in [
      ("use", links("g", i => "><use href='#a\{i}'/>") + "<use href='#a3000'/>"),
      (
        "clip of a clip",
        links("clipPath", i => "clip-path='url(#a\{i})'>\{r}") +
        "<g clip-path='url(#a3000)'>\{r}</g>",
      ),
      (
        "mask of a mask",
        links("mask", i => "mask='url(#a\{i})'>\{r}") +
        "<g mask='url(#a3000)'>\{r}</g>",
      ),
      (
        "mask in a mask",
        links("mask", i => "><rect width='9' height='9' mask='url(#a\{i})'/>") +
        "<g mask='url(#a3000)'>\{r}</g>",
      ),
      (
        "pattern in a pattern",
        links("pattern", i => {
          "width='9' height='9'><rect width='9' height='9' fill='url(#a\{i})'/>"
        }) +
        "<rect width='9' height='9' fill='url(#a3000)'/>",
      ),
      (
        "gradient from a gradient",
        links("linearGradient", i => "href='#a\{i}'>") +
        "<rect width='9' height='9' fill='url(#a3000)'/>",
      ),
      (
        "pattern from a pattern",
        links("pattern", i => "href='#a\{i}'>") +
        "<rect width='9' height='9' fill='url(#a3000)'/>",
      ),
      (
        "marker in a marker",
        links("marker", i => "><path d='M0 0L4 4' marker-end='url(#a\{i})'/>") +
        "<path d='M0 0L4 4' marker-end='url(#a3000)'/>",
      ),
      (
        "filter of an image",
        links("g", i => {
          "filter='url(#f\{i})'>\{r}</g><filter id='f\{i}'><feImage href='#a\{i}'/></filter><g>"
        }) +
        "<use href='#a3000'/>",
      ),
      ("elements", "<g>".repeat(3000) + "</g>".repeat(3000)),
      ("svg", "<svg>".repeat(250) + "</svg>".repeat(250)),
      ("opacity", "<g opacity='.9'>".repeat(250) + r + "</g>".repeat(250)),
      (
        "css nesting",
        "<style>" +
        "@media all{".repeat(3000) +
        "}".repeat(3000) +
        "</style>\{r}",
      ),
      (
        "transforms",
        "<g transform='" + "scale(1e30)".repeat(3000) + "'>\{r}</g>",
      ),
    ] {
    ignore(survives(k.0, k.1))
  }
}

///|
test "numbers without a sensible size leave a picture" {
  let blur = "<filter id='f' x='-1e9' y='-1e9' width='1e9' height='1e9' filterUnits='userSpaceOnUse'><feGaussianBlur stdDeviation='1e9'/></filter>"
  for
    n in [
      "1e300", "-1e300", "1e-300", "NaN", "Infinity", "1e999999999", "99999999999999999999",
      "0", "-0", "1e9", "1e9%", "1e9em", "",
    ] {
    for
      body in [
        "<rect x='\{n}' y='\{n}' width='\{n}' height='\{n}' rx='\{n}' stroke='red' stroke-width='\{n}'/>",
        "<circle cx='\{n}' cy='9' r='\{n}' stroke='red'/><ellipse rx='\{n}' ry='4'/><line x2='\{n}' y2='\{n}' stroke='red'/>",
        "<path d='M0 0L\{n} \{n}C\{n} 0 0 \{n} 9 9A\{n} \{n} \{n} 1 1 \{n} 4z' stroke='red' stroke-dasharray='\{n} 1' stroke-dashoffset='\{n}' pathLength='\{n}' stroke-miterlimit='\{n}'/>",
        "<path d='M0 0L40 40' stroke='red' stroke-dasharray='1 \{n}'/><path d='M0 0L40 40L0 9' stroke='red' stroke-width='\{n}' stroke-linejoin='round' stroke-linecap='round'/>",
        "<g transform='scale(\{n}) rotate(\{n}) translate(\{n} \{n}) skewX(\{n}) matrix(\{n} 0 0 1 \{n} 0)'><rect width='9' height='9' stroke='red'/></g>",
        "<linearGradient id='g' x1='\{n}' x2='\{n}' gradientTransform='scale(\{n})'><stop offset='\{n}'/><stop offset='1' stop-color='red' stop-opacity='\{n}'/></linearGradient><rect width='40' height='40' fill='url(#g)'/>",
        "<radialGradient id='g' r='\{n}' fx='\{n}' fr='\{n}' spreadMethod='repeat'><stop/><stop offset='1' stop-color='red'/></radialGradient><rect width='40' height='40' fill='url(#g)'/>",
        "<pattern id='p' x='\{n}' width='\{n}' height='\{n}' viewBox='0 0 \{n} \{n}'><rect width='9' height='9'/></pattern><rect width='40' height='40' fill='url(#p)'/>",
        "<pattern id='p' width='1e-9' height='1e-9' patternTransform='scale(\{n})'><rect width='9' height='9'/></pattern><rect width='40' height='40' fill='url(#p)'/>",
        "<mask id='m' x='\{n}' width='\{n}' height='\{n}'><rect width='9' height='9' fill='white'/></mask><rect width='40' height='40' mask='url(#m)'/>",
        "<marker id='k' markerWidth='\{n}' markerHeight='\{n}' refX='\{n}' orient='\{n}' viewBox='0 0 \{n} 1'><rect width='9' height='9'/></marker><path d='M0 0L9 9' marker-end='url(#k)'/>",
        "<filter id='f' x='\{n}' width='\{n}' height='\{n}' filterUnits='userSpaceOnUse' primitiveUnits='objectBoundingBox'><feOffset dx='\{n}'/><feMorphology radius='\{n}'/><feGaussianBlur stdDeviation='\{n}'/><feTile/></filter><rect width='9' height='9' filter='url(#f)'/>",
        "<filter id='f'><feTurbulence baseFrequency='\{n}' numOctaves='\{n}' seed='\{n}' result='a'/><feDisplacementMap in='SourceGraphic' in2='a' scale='\{n}'/><feDiffuseLighting surfaceScale='\{n}'><fePointLight x='\{n}'/></feDiffuseLighting></filter><rect width='9' height='9' filter='url(#f)'/>",
        "<filter id='f'><feConvolveMatrix order='\{n}' kernelMatrix='\{n}' divisor='\{n}'/><feColorMatrix values='\{n}'/><feComponentTransfer><feFuncR type='gamma' exponent='\{n}' amplitude='\{n}'/></feComponentTransfer></filter><rect width='9' height='9' filter='url(#f)'/>",
        "<symbol id='s' viewBox='\{n} \{n} \{n} \{n}'><rect width='9' height='9'/></symbol><use href='#s' width='\{n}' height='\{n}'/><svg width='\{n}' height='\{n}' viewBox='0 0 1 \{n}'><rect width='9' height='9'/></svg>",
      ] {
      ignore(survives(body, body))
    }
    let size = "width='\{n}' height='\{n}' viewBox='\{n} 0 \{n} \{n}'"
    ignore(survives(size, "<rect width='9' height='9'/>", size~))
  }
  for
    size in [
      "viewBox='0 0 1e9 1e9'", "viewBox='0 0 1e-9 1e-9'", "width='1e30' height='1'",
    ] {
    ignore(
      survives(
        size,
        "\{blur}<rect width='1e9' height='1e9' filter='url(#f)'/>",
        size~,
      ),
    )
  }
}

///|
test "a few bytes do not order gigabytes of pixels" {
  let r = "<rect width='9' height='9'/>"
  let steps = [
    "<feGaussianBlur stdDeviation='900'/>",
    "<feMorphology radius='900'/>",
    "<feTurbulence baseFrequency='.4' numOctaves='99999'/>",
    "<feConvolveMatrix order='99' kernelMatrix='" + "1 ".repeat(9801) + "'/>",
    "<feFlood/>",
    "<feTile/>",
    "<feSpecularLighting><feSpotLight/></feSpecularLighting>",
  ]
  for i, step in steps {
    ignore(
      survives(
        "filter \{i}",
        "<filter id='f' x='-9' y='-9' width='99' height='99'>" +
        step.repeat(if step.length() > 1000 { 50 } else { 100 }) +
        "</filter>" +
        "<g filter='url(#f)'>\{r}</g>".repeat(50),
      ),
    )
  }
  let named = chain(300, i => "<feFlood result='r\{i}'/>") +
    "<feMerge>" +
    chain(300, i => "<feMergeNode in='r\{i}'/>") +
    "</feMerge>"
  for
    k in [
      (
        "images kept",
        "<filter id='f'>\{named}</filter><rect width='64' height='64' filter='url(#f)'/>",
      ),
      (
        "list of filters",
        "<filter id='f'><feOffset/></filter><rect width='64' height='64' filter='" +
        "url(#f) ".repeat(5000) +
        "'/>",
      ),
      (
        "layers",
        "<g opacity='.9'>".repeat(200) +
        "<rect width='64' height='64'/>" +
        "</g>".repeat(200),
      ),
      (
        "tiles",
        chain(400, i => {
          "<pattern id='p\{i}' width='60' height='60' patternUnits='userSpaceOnUse'>\{r}</pattern><rect width='64' height='64' fill='url(#p\{i})'/>"
        }),
      ),
    ] {
    ignore(survives(k.0, k.1))
  }
}

///|
test "long lists cost what they are charged" {
  let r = "<rect id='r' width='9' height='9'/>"
  let long = "1 ".repeat(20000)
  let curves = (n : Int32) => "M0 0" + "C900 0 0 900 900 900S0 0 9 9".repeat(n)
  let dashed = "stroke='red' pathLength='9' stroke-dasharray='1'"
  let zigzag = "M0 0" + "h9v9h-9v-8".repeat(6000)
  for
    k in [
      (
        "viewBox",
        "<g id='g'><svg viewBox='\{long}'>\{r}</svg></g>" +
        "<use href='#g' width='5%'/>".repeat(2000),
      ),
      ("transform", "<g transform='" + "rotate(1)".repeat(50000) + "'>\{r}</g>"),
      (
        "paints",
        "<rect width='9' height='9' fill='" + "url(#r) ".repeat(50000) + "'/>",
      ),
      (
        "class names",
        "<style>.a.a.a{fill:red}</style>" + "<g class='\{long}'/>".repeat(5),
      ),
      (
        "selectors",
        "<style>" + "[id]".repeat(5000) + "{fill:red}</style>" + r.repeat(500),
      ),
      (
        "rules",
        "<style>" +
        chain(600, i => ".c\{i} *{fill:red}") +
        "</style>" +
        "<g>\{r}</g>".repeat(300),
      ),
      ("tag names", chain(20000, i => "<x\{i}/>")),
      ("attributes", "<rect " + chain(20000, i => "a\{i}='1' ") + "/>"),
      ("dashes", "<path d='M0 0H1e6' stroke='red' stroke-dasharray='\{long}'/>"),
      (
        "fine dashes",
        "<path d='\{zigzag}' stroke='red' stroke-dasharray='.01'/>",
      ),
      (
        "points with markers",
        "<marker id='k' orient='auto'>\{r}</marker><path d='M0 0" +
        "h1v1h-1v-1".repeat(20000) +
        "' stroke='red' marker-mid='url(#k)'/>",
      ),
      ("lengths", "<path d='\{curves(100)}' \{dashed}/>".repeat(80)),
      ("one length", "<path d='\{curves(8000)}' \{dashed}/>"),
      (
        "lengths in units of the view",
        "<g id='g'><path d='\{curves(500)}' \{dashed} stroke-width='1%'/></g>" +
        "<svg width='7' height='7'><use href='#g'/></svg><svg width='8' height='8'><use href='#g'/></svg>".repeat(
          200,
        ),
      ),
      (
        "declarations",
        "<style>" +
        "rect{fill:red;stroke:blue;width:9px}".repeat(700) +
        "</style>" +
        r.repeat(1500),
      ),
      (
        "subpaths",
        "<marker id='k' orient='auto'>\{r}</marker><path d='M0 0" +
        "h1z".repeat(20000) +
        "' marker-mid='url(#k)' marker-end='url(#k)'/>",
      ),
      (
        "a path in boxes of its own",
        "<clipPath id='c' clipPathUnits='objectBoundingBox'><path d='\{zigzag}'/></clipPath>" +
        "<rect width='9' height='9' clip-path='url(#c)'/>".repeat(200),
      ),
      (
        "a path in units of the view",
        "<g id='g'><path d='\{zigzag}' stroke='red' stroke-width='1%' pathLength='9'/></g>" +
        "<svg width='7' height='7'><use href='#g'/></svg><svg width='8' height='8'><use href='#g'/></svg>".repeat(
          200,
        ),
      ),
    ] {
    ignore(survives(k.0, k.1))
  }
  // Every rule finds its name in the list of the group, for every element in it.
  let names = chain(200, i => "a\{i} ")
  assert_true(
    !survives(
      "many class names",
      "<style>" +
      chain(200, i => ".a\{i} rect{fill:red}") +
      "</style><g class='\{names}'>" +
      r.repeat(400) +
      "</g>",
    ),
  )
  // The table of a gradient is made in one go.
  let stops = "<stop offset='.5'/>".repeat(10000)
  ignore(
    survives(
      "stops",
      "<linearGradient id='g'>\{stops}</linearGradient><rect width='64' height='64' fill='url(#g)'/>",
      slice=200,
    ),
  )
}

///|
test "entities cannot multiply" {
  let b = StringBuilder()
  b.write_string("<!DOCTYPE svg [<!ENTITY a0 'ha'>")
  for i in 0..<9 {
    b.write_string("<!ENTITY a\{i + 1} '" + "&a\{i};".repeat(10) + "'>")
  }
  b.write_string("<!ENTITY s '&s;'>]>")
  for body in ["<text>&a9;</text>", "<text>&s;</text>", "<g id='&a9;'/>"] {
    assert_true(
      try parse_svg("\{b.to_string()}<svg>\{body}</svg>") catch {
        _ => true
      } noraise {
        _ => false
      },
      msg=body,
    )
  }
}

///|
test "a picture of a picture has one budget and a limit of depth" {
  let mut doc = "<svg xmlns='http://www.w3.org/2000/svg' width='9' height='9'><rect width='9' height='9'/></svg>"
  for _ in 0..<7 {
    let data = @base64.encode(@utf8.encode(doc))
    doc = "<svg xmlns='http://www.w3.org/2000/svg' width='9' height='9'>" +
      "<image width='9' height='9' href='data:image/svg+xml;base64,\{data}'/>".repeat(
        2,
      ) +
      "</svg>"
  }
  ignore(survives("pictures", doc))
}

///|
test "what texts inherit is not read again for free" {
  let long = "ab, ".repeat(20000)
  let around = "<g>".repeat(250)
  let ends = "</g>".repeat(250)
  for
    item in [
      (
        "decoration",
        "<g text-decoration='\{long}'>",
        "<text>a</text>",
        2000,
        "</g>",
      ),
      ("family", "<g font-family='\{long}'>", "<text>a</text>", 2000, "</g>"),
      ("depth", around, "<text/>", 20000, ends),
      ("depth with letters", around, "<text>a</text>", 20000, ends),
    ] {
    let (name, before, text, n, after) = item
    let clock = @bench.monotonic_clock_start()
    let svg = "<svg viewBox='0 0 64 64'>\{before}\{text.repeat(n)}\{after}</svg>"
    (parse_within(
      svg,
      { left: SmallBudget, },
      0,
      Some(q => {
        [
          q.spans[0].size,
          q.spans[0].size,
          0,
          0,
          0,
          0,
          1,
          0,
          0,
          1,
          0,
          0,
          0,
          0,
          3,
          0,
          0,
          0,
          1,
          9,
          0,
          4,
        ]
      }),
    )
    |> ignore) catch {
      e => assert_true(e is Limit(_, _), msg=name)
    }
    let seconds = @bench.monotonic_clock_end(clock) / 1.0e6
    assert_true(seconds < 5, msg="\{name}: \{seconds} s")
  }
}
