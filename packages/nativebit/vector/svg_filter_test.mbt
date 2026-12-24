///|
fn filtered(primitives : String, attrs~ : String = "") -> @vector.Bitmap raise {
  svg_feature(
    "<filter id='f' filterUnits='userSpaceOnUse' x='0' y='0' width='24' height='16' color-interpolation-filters='sRGB' \{attrs}>\{primitives}</filter>" +
    "<rect x='8' y='4' width='8' height='8' fill='red' filter='url(#f)'/>",
  )
}

///|
/// The part of a normal distribution below `x`.
fn below(x : Double) -> Double {
  let mut sum = 0.0
  let step = 0.001
  let mut t = 0.0
  while t < x.abs() {
    let m = t + step / 2
    sum += @math.exp(-m * m / 2) * step
    t += step
  }
  0.5 + (if x < 0 { -sum } else { sum }) / (2.0 * @math.PI).sqrt()
}

///|
test "SVG blur follows the normal distribution of its deviation on both axes" {
  for sigma in [1.4, 1.9, 2.0, 5.0, 17.0] {
    let doc = @vector.parse_svg(
      "<svg viewBox='0 0 200 200'><filter id='f' filterUnits='userSpaceOnUse' x='-200' y='-200' width='600' height='600'><feGaussianBlur stdDeviation='\{sigma} \{sigma * 1.6}'/></filter><path d='M-300 -300H100V100H-300Z' filter='url(#f)'/></svg>",
    )
    let c = surface(200, 200)
    doc.render(c, { x: 0, y: 0, w: 200, h: 200, }, @nb.Color::rgb(0, 0, 0))
    // A deviation that is wrong by a tenth is off by 0.024.
    for i in 0..<200 {
      let d = i.to_double() + 0.5 - 100
      near(
        alpha(c.bitmap, i, 20).to_double() / 255,
        1 - below(d / sigma),
        0.02,
      )
      near(
        alpha(c.bitmap, 20, i).to_double() / 255,
        1 - below(d / (sigma * 1.6)),
        0.02,
      )
    }
  }
}

///|
test "SVG filters mix colors in linear light unless told otherwise" {
  let body = (light : String) => {
    "<filter id='f' \{light}><feFlood flood-color='#ff0000' result='a'/><feComposite in='SourceGraphic' in2='a' operator='arithmetic' k2='.5' k3='.5'/></filter><rect width='24' height='16' fill='#0000ff' filter='url(#f)'/>"
  }
  check_color(svg_feature(body("")), 12, 8, @nb.Color::rgb(188, 0, 188))
  check_color(
    svg_feature(body("color-interpolation-filters='sRGB'")),
    12,
    8,
    @nb.Color::rgb(128, 0, 128),
  )
}

///|
test "SVG filter primitives" {
  let red = @nb.Color::rgb(255, 0, 0)
  let blue = @nb.Color::rgb(0, 0, 255)
  let b = filtered("<feOffset dx='4' dy='-2'/>")
  assert_eq(area(b), 64.0)
  check_color(b, 12, 2, red)
  let b = filtered(
    "<feFlood flood-color='blue' x='2' y='2' width='3' height='3'/>",
  )
  assert_eq(area(b), 9.0)
  check_color(b, 2, 2, blue)
  let b = filtered("<feMorphology operator='dilate' radius='2 1'/>")
  assert_eq(area(b), 120.0)
  let b = filtered("<feMorphology radius='2 1'/>")
  assert_eq(area(b), 24.0)
  assert_eq(area(filtered("<feMorphology radius='2 0'/>")), 64.0)
  let b = filtered(
    "<feColorMatrix values='0 0 0 0 0 0 0 0 0 0 1 0 0 0 0 0 0 0 1 0'/>",
  )
  check_color(b, 10, 6, blue)
  let b = filtered(
    "<feComponentTransfer><feFuncR type='linear' slope='0'/><feFuncB type='table' tableValues='1 0'/></feComponentTransfer>",
  )
  check_color(b, 10, 6, blue)
  let b = filtered(
    "<feFlood flood-color='blue' result='a'/><feBlend in='SourceGraphic' in2='a' mode='screen'/>",
  )
  check_color(b, 10, 6, @nb.Color::rgb(255, 0, 255))
  check_color(b, 1, 1, blue)
  let b = filtered(
    "<feOffset dx='4' result='a'/><feMerge><feMergeNode in='a'/><feMergeNode in='SourceAlpha'/></feMerge>",
  )
  assert_eq(area(b), 96.0)
  check_color(b, 10, 6, @nb.Color::rgb(0, 0, 0))
  check_color(b, 18, 6, red)
  let b = filtered(
    "<feDropShadow dx='4' dy='0' stdDeviation='0' flood-color='blue'/>",
  )
  check_color(b, 10, 6, red)
  check_color(b, 18, 6, blue)
  for
    item in [
      ("over", 96.0),
      ("in", 32),
      ("out", 32),
      ("atop", 64),
      ("xor", 64),
      ("lighter", 96),
    ] {
    let (operator, expected) = item
    let b = filtered(
      "<feFlood x='4' y='4' width='8' height='8' flood-color='blue' result='a'/><feComposite in='SourceGraphic' in2='a' operator='\{operator}'/>",
    )
    assert_eq(area(b), expected, msg=operator)
  }
}

///|
test "SVG filters that cannot be used" {
  let rect = "<rect x='8' y='4' width='8' height='8'"
  let plain = rect + "/>"
  // One that is not there does nothing, and so does one with a part that is not supported.
  same_picture(rect + " filter='url(#none)'/>", plain)
  same_picture(
    "<filter id='f'><feFlood/><feTurbulence/></filter>\{rect} filter='url(#f)'/>",
    plain,
  )
  let doc = @vector.parse_svg(
    "<svg><filter id='f'><feFlood/><feTurbulence/></filter></svg>",
  )
  assert_eq(doc.unsupported, ["feTurbulence"])
  // One that is there and says nothing draws nothing.
  let b = svg_feature("<filter id='f'/>\{rect} filter='url(#f)'/>")
  assert_eq(area(b), 0.0)
}

///|
test "SVG filters turn with their element and reach over the edge of the canvas" {
  let shadow = "<filter id='f' filterUnits='userSpaceOnUse' x='-50' y='-50' width='100' height='100'><feOffset dx='6'/></filter>"
  let b = svg_feature(
    shadow +
    "<g transform='translate(12 2) rotate(90)'><rect width='4' height='4' filter='url(#f)'/></g>",
  )
  near(area(b), 16, 0.1)
  assert_eq(alpha(b, 10, 10), 255)
  let b = svg_feature(
    shadow + "<rect x='-5' y='4' width='4' height='4' filter='url(#f)'/>",
  )
  assert_eq(area(b), 16.0)
  assert_eq(alpha(b, 2, 5), 255)
}
