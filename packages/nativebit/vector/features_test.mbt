///|
fn svg_feature(body : String, prefix~ : String = "") -> @vector.Bitmap raise {
  let doc = @vector.parse_svg("\{prefix}<svg viewBox='0 0 24 16'>\{body}</svg>")
  let c = surface(24, 16)
  assert_true(
    doc.render(c, { x: 0, y: 0, w: 24, h: 16, }, @nb.Color::rgb(0, 0, 0)),
  )
  c.bitmap
}

///|
test "SVG percentage dimensions cover the viewport" {
  let b = svg_feature("<rect width='100%' height='100%' fill='red'/>")
  check_color(b, 23, 15, @nb.Color::rgb(255, 0, 0))
  assert_eq(area(b), 384.0)
}

///|
test "SVG percentage coordinates and ellipse radii use the corresponding axis" {
  let b = svg_feature("<ellipse cx='50%' cy='50%' rx='25%' ry='25%'/>")
  assert_eq(alpha(b, 12, 8), 255)
  assert_eq(alpha(b, 16, 8), 255)
  assert_eq(alpha(b, 18, 8), 0)
  assert_eq(alpha(b, 12, 10), 255)
  assert_eq(alpha(b, 12, 12), 0)
}

///|
test "SVG percentage circle center uses viewport coordinates" {
  let b = svg_feature("<circle cx='50%' cy='50%' r='3'/>")
  assert_eq(alpha(b, 12, 8), 255)
  assert_eq(alpha(b, 0, 0), 0)
}

///|
test "SVG clip-rule on the child preserves its evenodd hole" {
  let body =
    #|<clipPath id="c">
    #|  <path clip-rule="evenodd" d="M0 0H24V16H0Z M6 4H18V12H6Z"/>
    #|</clipPath>
    #|<rect width="24" height="16" clip-path="url(#c)"/>
  let b = svg_feature(body)
  assert_eq(alpha(b, 12, 8), 0)
  assert_eq(alpha(b, 2, 2), 255)
  assert_eq(area(b), 288.0)
}

///|
test "SVG clip children form a union despite opposite winding in their overlap" {
  let body =
    #|<clipPath id="c">
    #|  <path d="M2 2H16V14H2Z"/>
    #|  <path d="M8 2V14H22V2Z"/>
    #|</clipPath>
    #|<rect width="24" height="16" clip-path="url(#c)"/>
  let b = svg_feature(body)
  for x in [4, 12, 20] {
    assert_eq(alpha(b, x, 8), 255)
  }
  assert_eq(area(b), 240.0)
}

///|
test "SVG objectBoundingBox clip uses both origin and size of the target" {
  let body =
    #|<clipPath id="c" clipPathUnits="objectBoundingBox">
    #|  <rect x=".25" y=".25" width=".5" height=".5"/>
    #|</clipPath>
    #|<rect x="4" y="2" width="16" height="12" clip-path="url(#c)"/>
  let b = svg_feature(body)
  assert_eq(area(b), 48.0)
  assert_eq(alpha(b, 8, 5), 255)
  assert_eq(alpha(b, 15, 10), 255)
  assert_eq(alpha(b, 7, 5), 0)
  assert_eq(alpha(b, 15, 11), 0)
}

///|
test "SVG visibility inherits and a child may override hidden" {
  let body =
    #|<g visibility="hidden">
    #|  <rect width="24" height="16"/>
    #|  <rect visibility="visible" width="4" height="2"/>
    #|</g>
    #|<rect x="10" width="8" height="8" visibility="hidden"/>
  let b = svg_feature(body)
  assert_eq(alpha(b, 12, 2), 0)
  assert_eq(alpha(b, 1, 1), 255)
  assert_eq(area(b), 8.0)
}

///|
test "SVG quoted fragment URL selects the gradient in inline style" {
  let body =
    #|<linearGradient id="g"><stop stop-color="red"/></linearGradient>
    #|<rect width="24" height="16" style="fill:url('#g')"/>
  let b = svg_feature(body)
  check_color(b, 12, 8, @nb.Color::rgb(255, 0, 0))
}

///|
test "SVG hsl maps hue, saturation and lightness to RGB" {
  let b = svg_feature("<rect width='24' height='16' fill='hsl(120,100%,50%)'/>")
  check_color(b, 12, 8, @nb.Color::rgb(0, 255, 0))
}

///|
test "SVG hsla premultiplies the color by its alpha" {
  let b = svg_feature(
    "<rect width='24' height='16' fill='hsla(240,100%,50%,0.5)'/>",
  )
  check_color(b, 12, 8, @nb.Color::rgba(0, 0, 128, 128))
}

///|
test "nested SVG maps a nonzero viewBox into its positioned viewport" {
  let body =
    #|<svg x="10" y="4" width="12" height="8" viewBox="1 2 6 4">
    #|  <rect x="1" y="2" width="6" height="4"/>
    #|</svg>
  let b = svg_feature(body)
  assert_eq(alpha(b, 3, 3), 0)
  assert_eq(alpha(b, 10, 4), 255)
  assert_eq(alpha(b, 21, 11), 255)
  assert_eq(area(b), 96.0)
}

///|
test "SVG accepts a leading byte order mark" {
  let b = svg_feature("<rect width='3' height='4'/>", prefix="\u{FEFF}")
  assert_eq(area(b), 12.0)
}

///|
test "SVG accepts a DOCTYPE with an internal subset" {
  let b = svg_feature(
    "<rect width='3' height='4'/>",
    prefix="<!DOCTYPE svg [ <!ENTITY a 'b'> ]>",
  )
  assert_eq(area(b), 12.0)
}

///|
test "SVG transform none is the identity" {
  let b = svg_feature("<rect x='10' width='3' height='4' transform='none'/>")
  assert_eq(alpha(b, 10, 0), 255)
  assert_eq(area(b), 12.0)
}

///|
test "SVG inline CSS rotate accepts degrees and rotates about the origin" {
  let b = svg_feature(
    "<rect x='8' width='4' height='4' style='transform:rotate(45deg)'/>",
  )
  assert_eq(alpha(b, 5, 8), 255)
  assert_eq(alpha(b, 9, 1), 0)
  near(area(b), 16, 1.0 / 255)
}

///|
test "SVG reports unsupported CSS effects even without effect elements" {
  let source =
    #|<svg><rect width="1" height="1"
    #|  style="filter:blur(2px);mix-blend-mode:multiply;mask:url(#m)"/>
    #|</svg>
  let doc = @vector.parse_svg(source)
  let properties = ["filter", "mix-blend-mode", "mask"]
  let missing = properties.filter(key => !doc.unsupported.contains(key))
  debug_inspect(missing, content="[]")
}

///|
test "objectBoundingBox clips a transformed group by geometry without layer padding" {
  let body =
    #|<clipPath id="slice" clipPathUnits="objectBoundingBox"><rect width="50%" height="100%"/></clipPath>
    #|<g clip-path="url(#slice)" opacity=".5"><rect transform="translate(2 3)" width="12" height="8"/></g>
  let b = svg_feature(body)
  assert_eq(alpha(b, 7, 6), 128)
  assert_eq(alpha(b, 8, 6), 0)
}
