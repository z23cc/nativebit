///|
/// A body, one of its pixels as premultiplied 0xRRGGBBAA, and what has to be reported.
priv struct Spot {
  body : String
  x : Int32
  y : Int32
  color : UInt32
  missing : Array[String]
  root : String
}

///|
fn spot(
  body : String,
  color : UInt32,
  x~ : Int32 = 50,
  y~ : Int32 = 50,
  missing~ : Array[String] = [],
  root~ : String = "viewBox='0 0 300 300'",
) -> Spot {
  { body, x, y, color, missing, root, }
}

///|
/// Every pixel may be off by 1 in a channel.
fn check_spots(spots : Array[Spot]) -> Unit raise {
  let wrong : Array[String] = []
  for s in spots {
    let doc = @vector.parse_svg("<svg \{s.root}>\{s.body}</svg>")
    let c = surface(300, 300)
    doc.render(c, { x: 0, y: 0, w: 300, h: 300, }, @nb.Color::rgb(0, 0, 0))
    let i = s.y * 1200 + s.x * 4
    let mut got = 0U
    let mut near = true
    for k in [2, 1, 0, 3] {
      let v = c.bitmap.bytes[i + k].to_int()
      let want = ((
        s.color >>
        (
          24 -
          8 *
          (match k {
            2 => 0
            1 => 1
            0 => 2
            _ => 3
          })
        )
      ) &
      255U).reinterpret_as_int()
      got = (got << 8) | v.reinterpret_as_uint()
      near = near && (v - want).abs() <= 1
    }
    if !near || doc.unsupported != s.missing {
      wrong.push(
        "\{s.body}\n    is \{got.to_string(radix=16)}, wanted \{s.color.to_string(radix=16)}; missing \{doc.unsupported.join("|")}",
      )
    }
  }
  assert_true(wrong.is_empty(), msg="\n" + wrong.join("\n"))
}

///|
const Red : UInt32 = 0xff0000ffU

///|
const Blue : UInt32 = 0x0000ffffU

///|
const Clear : UInt32 = 0U

///|
let red_box : String = "<rect width='100' height='100' fill='red'/>"

///|
let blue_box : String = "<rect width='100' height='100' fill='blue'/>"

///|
fn with_filter(
  steps : String,
  region~ : String = "x='0' y='0' width='300' height='300'",
  shape~ : String = "width='100' height='100' fill='red'",
) -> String {
  "<filter id='f' filterUnits='userSpaceOnUse' \{region}>\{steps}</filter><rect \{shape} filter='url(#f)'/>"
}

///|
test "SVG filters are left out as a whole when a part of them is not supported" {
  let flood = "<feFlood flood-color='blue'/>"
  check_spots([
    spot(with_filter(flood + "<feOffset in='FillPaint' dx='100'/>"), Red, missing=[
      "in: FillPaint",
    ]),
    spot(with_filter("<feOffset in='StrokePaint'/>"), Red, missing=[
      "in: StrokePaint",
    ]),
    spot(
      with_filter("<feMerge><feMergeNode in='BackgroundImage'/></feMerge>"),
      Red,
      missing=["in: BackgroundImage"],
    ),
    spot(with_filter(flood + "<feBlend in2='BackgroundAlpha'/>"), Red, missing=[
      "in: BackgroundAlpha",
    ]),
    spot(with_filter(flood + "<feNewEffect/>"), Red, missing=["feNewEffect"]),
    spot(with_filter(flood + "<feTurbulence/>"), Red, missing=["feTurbulence"]),
    spot(
      with_filter("<feGaussianBlur stdDeviation='6' edgeMode='duplicate'/>"),
      Red,
      x=0,
      missing=["edgeMode: duplicate"],
    ),
    spot(with_filter("<feGaussianBlur edgeMode='none'/>"), Red),
    // Through a reference, too.
    spot(
      "<filter id='g'><feNewEffect/></filter><filter id='f' href='#g'/><rect width='100' height='100' fill='red' filter='url(#f)'/>",
      Red,
      missing=["feNewEffect"],
    ),
  ])
}

///|
test "SVG masks and clips are left out as a whole when they are lists" {
  let masks = "<mask id='a'><rect width='10' height='20' fill='white'/></mask><mask id='b'/><clipPath id='c'/>"
  check_spots([
    spot(
      masks +
      "<rect width='100' height='100' fill='red' style='mask:url(#a),url(#b)'/>",
      Red,
      missing=["mask: url(#a),url(#b)"],
    ),
    spot(
      masks +
      "<rect width='100' height='100' fill='red' style='clip-path:url(#c) border-box'/>",
      Red,
      missing=["clip-path: url(#c) border-box"],
    ),
  ])
}

///|
test "SVG filter primitives stay in the filter region and see what they need" {
  check_spots([
    // The flood lies outside of the first region, so there is nothing to move into it.
    spot(
      "<filter id='g' filterUnits='userSpaceOnUse' x='0' y='0' width='300' height='300'><feOffset/></filter><filter id='f' filterUnits='userSpaceOnUse' x='100' y='0' width='100' height='100'><feFlood x='0' width='100' flood-color='blue'/><feOffset x='100' width='100' dx='100'/></filter><rect x='100' width='100' height='100' fill='red' filter='url(#f) url(#g)'/>",
      Clear,
      x=150,
    ),
    spot(
      with_filter(
        "<feOffset dx='600'/>",
        region="x='-600' y='0' width='900' height='300'",
        shape="x='-600' width='100' height='100' fill='red'",
      ),
      Red,
    ),
    spot(
      with_filter(
        "<feOffset dx='90000000'/><feOffset dx='-90000000'/>",
        region="x='-600' y='0' width='1e9' height='300'",
      ),
      Red,
    ),
    spot(
      with_filter(
        "<feDropShadow dx='600' stdDeviation='1' flood-color='blue'/>",
        region="x='-600' y='0' width='900' height='300'",
        shape="x='-600' width='100' height='100' fill='red'",
      ),
      Blue,
    ),
    spot(
      with_filter(
        "<feOffset/>",
        region="x='-100' y='0' width='100' height='100'",
        shape="transform='rotate(-90)' x='-100' width='100' height='100' fill='red'",
      ),
      Red,
    ),
  ])
}

///|
test "SVG filter primitives that do nothing keep every value" {
  let dark = "width='100' height='100' fill='#060606' opacity='.1'"
  for
    step in [
      "<feGaussianBlur stdDeviation='0'/>", "<feColorMatrix type='saturate' values='1'/>",
      "<feColorMatrix type='hueRotate' values='0'/>", "<feColorMatrix/>", "<feComponentTransfer/>",
      "<feComponentTransfer><feFuncR type='identity'/><feFuncG type='linear'/></feComponentTransfer>",
      "<feMorphology/>", "<feMorphology radius='0'/>", "<feOffset/>", "<feMerge><feMergeNode/></feMerge>",
    ] {
    let a = svg_feature(with_filter(step, shape=dark))
    let b = svg_feature("<rect \{dark}/>")
    assert_true(a.bytes == b.bytes, msg=step)
  }
}

///|
test "SVG elements that are never drawn get no effects" {
  let flood = "<filter id='f' filterUnits='userSpaceOnUse' x='0' y='0' width='300' height='300'><feFlood flood-color='blue'/></filter>"
  for
    tag in [
      "defs", "mask", "clipPath", "pattern", "marker", "symbol", "linearGradient",
      "filter", "title",
    ] {
    check_spots([
      spot("\{flood}<\{tag} filter='url(#f)'>\{red_box}</\{tag}>", Clear),
    ])
  }
  check_spots([spot("\{flood}<rect filter='url(#f)'/>", Clear)])
}

///|
test "SVG viewports have one size for layout, bounds, clips and paint" {
  check_spots([
    // The size on a `use` belongs to an `svg` it refers to, not to one deeper down.
    spot(
      "<defs><g id='a'><svg width='100' height='100' viewBox='0 0 100 100'>\{red_box}</svg></g></defs><use href='#a' width='10' height='10'/>",
      Red,
    ),
    spot(
      "<defs><svg id='i' width='10' height='10' viewBox='0 0 100 100'>\{red_box}</svg></defs><use href='#i' width='100' height='100' opacity='.5'/>",
      0x80000080U,
    ),
    spot("<svg width='30'>\{red_box}</svg>", Clear),
    spot("<svg height='30'>\{red_box}</svg>", Clear),
    spot(
      "<svg x='10' width='30' height='30' overflow='hidden'>\{red_box}</svg>",
      Clear,
      y=20,
    ),
    // Percentages in a symbol are of the size it is shown with.
    spot(
      "<symbol id='s'><rect width='50%' height='100%' fill='red'/></symbol><use href='#s' width='90' height='90'/>",
      Clear,
    ),
    spot(
      "<symbol id='s'><rect width='50%' height='100%' fill='red'/></symbol><use href='#s' width='120' height='90'/>",
      Red,
    ),
    spot(
      "<symbol id='s'><rect width='50%' height='100%' fill='red'/></symbol><use href='#s' width='90' height='90'/><use href='#s' width='120' height='90'/>",
      Red,
    ),
    // Font sizes pass on to what a `use` shows.
    spot(
      "<defs><rect id='r' width='1em' height='1em' fill='currentColor'/></defs><use href='#r' font-size='100' color='red'/>",
      Red,
    ),
    // A gradient in user space counts in the space of what it paints.
    spot(
      "<linearGradient id='g' gradientUnits='userSpaceOnUse'><stop stop-color='red'/><stop offset='100%' stop-color='blue'/></linearGradient><svg width='100' height='100' viewBox='0 0 100 100'><rect width='100' height='100' fill='url(#g)'/></svg>",
      0x7f0080ffU,
    ),
  ])
}

///|
test "SVG sizes and view boxes of zero draw nothing, missing ones have defaults" {
  let root = root => spot(red_box, Clear, root~)
  check_spots([
    root("width='300' height='300' viewBox='0 0 0 300'"),
    root("width='300' height='300' viewBox='0 0 300 0'"),
    root("width='0' height='0'"),
    root("width='0' viewBox='0 0 300 300'"),
    spot(red_box, Red, root="width='300' height='300' viewBox='0 0 -1 300'"),
    spot(red_box, Red, root="width='300' height='300' viewBox='0 0 300'"),
    spot("<svg viewBox='0 0 0 9'>\{red_box}</svg>", Clear),
    spot("<svg width='0'>\{red_box}</svg>", Clear),
    spot(
      "<symbol id='s' viewBox='0 0 9 0'>\{red_box}</symbol><use href='#s'/>",
      Clear,
    ),
  ])
  let doc = @vector.parse_svg("<svg width='0' height='20'/>")
  assert_eq((doc.width, doc.height), (0, 20))
}

///|
test "SVG clip transforms move the box of the element, as in browsers" {
  let clip = "<clipPath id='c' clipPathUnits='objectBoundingBox' transform='translate(.5 0)'><rect width='.5' height='1'/></clipPath><rect width='100' height='100' fill='red' clip-path='url(#c)'/>"
  check_spots([spot(clip, Red, x=25, y=25), spot(clip, Clear, x=75, y=25)])
}

///|
test "SVG clips with soft edges take a group as one picture" {
  check_spots([
    spot(
      "<clipPath id='c'><rect width='50.5' height='100'/></clipPath><g clip-path='url(#c)'>\{red_box}\{red_box}</g>",
      0x80000080U,
      y=25,
    ),
    spot("<svg width='50.5'>\{red_box}\{red_box}</svg>", 0x80000080U, y=25),
  ])
}

///|
test "SVG markers stand at the points of the author, in their own style" {
  let square = (size : String, fill : String) => {
    "<marker id='m' \{size}><rect width='100' height='100' fill='\{fill}'/></marker>"
  }
  let ten = "markerWidth='10' markerHeight='10' refX='5' refY='5'"
  check_spots([
    // An arc is one segment, however many curves it takes.
    spot(
      square(ten, "red") +
      "<path d='M50 150 A100 100 0 0 1 250 150' fill='none' marker-mid='url(#m)'/>",
      Clear,
      x=150,
    ),
    spot(
      square(ten, "red") +
      "<path d='M50 150 A100 100 0 0 1 250 150 L250 200' fill='none' marker-mid='url(#m)'/>",
      Red,
      x=250,
      y=150,
    ),
    spot(
      square(
        "markerWidth='100' markerHeight='100' viewBox='0 0 100 100' refX='50%' refY='50%'",
        "red",
      ) +
      "<path d='M150 150h50' fill='none' marker-start='url(#m)'/>",
      Red,
      x=190,
      y=190,
    ),
    spot(
      square(ten, "currentColor") +
      "<path d='M50 50L150 50' color='red' marker-start='url(#m)'/>",
      0xffU,
    ),
    spot(
      "<g color='red'>" +
      square(ten, "currentColor") +
      "</g><path d='M50 50L150 50' marker-start='url(#m)'/>",
      Red,
    ),
  ])
}

///|
test "SVG radial gradients repeat between their circles and end at their cone" {
  let g = (attrs : String) => {
    "<radialGradient id='g' gradientUnits='userSpaceOnUse' \{attrs}><stop stop-color='red'/><stop offset='1' stop-color='blue'/></radialGradient><rect width='300' height='300' fill='url(#g)'/>"
  }
  let around = "cx='0' cy='0' r='50' fr='25'"
  check_spots([
    // Halfway through each ring of 25.
    spot(g("\{around} spreadMethod='repeat'"), 0x7f0080ffU, x=62, y=0),
    spot(g("\{around} spreadMethod='repeat'"), 0x7f0080ffU, x=12, y=0),
    spot(g("\{around} spreadMethod='reflect'"), 0x2e00d1ffU, x=54, y=0),
    spot(g(around), Red, x=10, y=0),
    spot(g(around), Blue, x=80, y=0),
    // From a point outside of the circle the paint fills a cone.
    spot(g("cx='150' cy='150' r='50' fx='50' fy='150'"), Blue, x=250, y=150),
    spot(g("cx='150' cy='150' r='50' fx='50' fy='150'"), Clear, x=20, y=150),
    spot(g("cx='150' cy='150' r='50' fx='50' fy='150'"), Clear, x=60, y=250),
  ])
}

///|
test "SVG paint servers that cannot paint give way to the fallback" {
  let box = fill => "<rect width='100' height='100' fill='\{fill}'/>"
  check_spots([
    spot("<defs><g id='p'/></defs>" + box("url(#p) red"), Red),
    spot("<linearGradient id='p'/>" + box("url(#p) red"), Red),
    spot(box("url(#p) red"), Red),
    spot(box("url(other.svg#p) red"), Red, missing=["fill: not in the file"]),
  ])
}

///|
test "SVG selectors see the attributes of the author" {
  check_spots([
    spot(
      "<style>g{fill:blue}g[fill='red'] rect{fill:red}</style><g fill='red'><rect width='100' height='100'/></g>",
      Red,
    ),
    spot(
      "<style>g{fill:red}g[fill='red'] rect{fill:blue}</style><g fill='lime'><rect width='100' height='100'/></g>",
      Red,
    ),
  ])
}

///|
test "SVG style sheets follow the case and space rules of CSS" {
  let plain = "<rect id='a' class='k' width='100' height='100'/>"
  check_spots([
    spot(
      "<style>rect{fill:red !IMPORTANT}</style><rect width='100' height='100' style='fill:blue'/>",
      Red,
    ),
    spot(
      "<style>rect{fill:red ! important }</style><rect width='100' height='100' style='fill:blue'/>",
      Red,
    ),
    // Any white space of XML divides names, also when it is written as a reference.
    spot(
      "<style>.b{fill:red}</style><rect width='100' height='100' class='a&#9;b&#10;c'/>",
      Red,
    ),
    spot(
      "<style>[class~='b']{fill:red}</style><rect width='100' height='100' class='a&#13;b'/>",
      Red,
    ),
    spot("<style>[id = 'a']{fill:red}</style>" + plain, Red),
    spot("<style>[ id=\"a\" ]{FILL : RED}</style>" + plain, Red),
    spot("<style>\n.k\n,\n#z\n{\n\tfill\n:\nred\n}\n</style>" + plain, Red),
    spot("<rect width='100' height='100' style='fill:red;stroke:NONE'/>", Red),
    // A declaration that is wrong does not count, one that comes later does.
    spot("<rect width='100' height='100' style='fill:red;fill:badcolor'/>", Red),
    spot("<rect width='100' height='100' fill='red' style='fill:12'/>", Red),
    spot(
      "<style>rect{fill:red;opacity:x;display:0}</style><rect width='100' height='100'/>",
      Red,
    ),
    spot("<style>g + rect{fill:blue}</style><g/>" + red_box, Red, missing=[
      "selector: g + rect",
    ]),
    // One mistake takes the whole list with it.
    spot("<style>rect,{fill:blue}</style>" + red_box, Red),
    spot("<style media='print'>rect{fill:blue}</style>" + red_box, Red),
    spot("<style media=' Screen '>rect{fill:red}</style>" + blue_box, Red),
    spot("<style>@media print{rect{fill:blue}}</style>" + red_box, Red),
    spot("<style>@media screen{rect{fill:red}}</style>" + blue_box, Red),
    spot(
      "<style media='(min-width:1px)'>rect{fill:blue}</style>" + red_box,
      Red,
      missing=["media: (min-width:1px)"],
    ),
  ])
}

///|
test "SVG geometry can come from CSS, with units" {
  check_spots([
    spot("<rect style='fill:red;width:100px;height:100px'/>", Red),
    spot(
      "<style>rect{width:100px}</style><rect width='9' height='100' fill='red'/>",
      Red,
    ),
    spot(
      "<style>circle{r:40px;cx:50px;cy:50px}</style><circle fill='red'/>",
      Red,
    ),
    spot("<rect height='100' style='fill:red;width:100'/>", Clear),
    // A gradient has no such properties.
    spot(
      "<linearGradient id='g' x1='0' style='x1:200px;x2:300px'><stop stop-color='red'/><stop offset='1' stop-color='red'/></linearGradient><rect width='100' height='100' fill='url(#g)'/>",
      Red,
    ),
  ])
}

///|
test "SVG conditions" {
  check_spots([
    spot("<switch><title>Choice</title>\{red_box}</switch>", Clear),
    spot(
      "<switch><rect width='100' height='100' fill='red' systemLanguage='EN'/>\{blue_box}</switch>",
      Red,
    ),
    spot(
      "<switch><rect width='100' height='100' fill='red' requiredFeatures='anything'/>\{blue_box}</switch>",
      Red,
    ),
    spot(
      "<switch><rect width='100' height='100' fill='red' systemLanguage='fr, En-gb'/>\{blue_box}</switch>",
      Red,
    ),
  ])
}

///|
test "SVG dashes against a path length of zero" {
  let line = (dash : String, cap : String) => {
    "<path d='M10 50H90' stroke='red' stroke-width='40' pathLength='0' stroke-linecap='\{cap}' stroke-dasharray='\{dash}'/>"
  }
  check_spots([
    spot(line("5 5", "butt"), Red),
    // A dash without a length at the start, and then a gap without an end.
    spot(line("0 5", "butt"), Clear),
    spot(line("0 5", "round"), Red, x=20),
    spot(line("0 5", "round"), Clear),
  ])
}

///|
test "SVG colors with commas do not mix numbers and percentages" {
  let box = fill => "<rect width='100' height='100' fill='\{fill}'/>"
  check_spots([
    spot(box("rgba(100%, 0%, 0%, 50%)"), 0x80000080U),
    spot(box("rgb(100% 0 0)"), Red),
  ])
  assert_true(@nb.parse_color("rgba(0,50%,0,0.5)") is None)
  assert_true(@nb.parse_color("rgb(255,0,1_0)") is None)
}

///|
test "SVG pictures keep their bytes and only markup is text" {
  let doc = @vector.parse_svg(
    "<svg><image href='data:image/png,%89PNG%0D%0A%1A%0A%00a'/><image href='data:image/png;base64,%69VBORw=='/></svg>",
  )
  assert_eq(doc.pictures[0].bytes, b"\x89PNG\x0d\x0a\x1a\x0a\x00a")
  assert_eq(doc.pictures[1].bytes, b"\x89PNG")
}

///|
test "SVG percentages in the units of a box still refer to the viewport, as in browsers" {
  let half = fill => "<rect width='50%' height='100%' fill='\{fill}'/>"
  let box = by => "<rect width='100' height='100' \{by}/>"
  check_spots([
    spot(
      "<clipPath id='a' clipPathUnits='objectBoundingBox'>\{half("red")}</clipPath>" +
      box("fill='red' clip-path='url(#a)'"),
      Red,
      x=75,
    ),
    spot(
      "<mask id='a' maskContentUnits='objectBoundingBox'>\{half("white")}</mask>" +
      box("fill='red' mask='url(#a)'"),
      Red,
      x=75,
    ),
    spot(
      "<pattern id='a' width='1' height='1' patternContentUnits='objectBoundingBox'>\{half("red")}</pattern>" +
      box("fill='url(#a)'"),
      Red,
      x=75,
    ),
  ])
}

///|
test "SVG strokes keep their own space when the fill shows the same element in another" {
  let shape = "<rect id='r' y='10' width='50%' height='20' stroke='red' stroke-width='6' pathLength='28' stroke-dasharray='4 4'"
  let draw = (fill : String) => {
    let doc = @vector.parse_svg(
      "<svg viewBox='0 0 200 100'><pattern id='p' width='1' height='1'><svg width='20' height='20'><use href='#r'/></svg></pattern>\{shape} fill='\{fill}'/></svg>",
    )
    let c = @vector.Canvas::new(@vector.Bitmap::new(200, 100))
    doc.render(c, { x: 0, y: 0, w: 200, h: 100, }, @nb.Color::rgb(0, 0, 0))
    c.bitmap.bytes
  }
  let plain = draw("none")
  let filled = draw("url(#p)")
  // Outside of the rectangle there is only the stroke.
  for y in 7..<10 {
    for x in 0..<104 {
      let i = (y * 200 + x) * 4 + 3
      assert_eq(filled[i], plain[i], msg="\{x} \{y}")
    }
  }
}
