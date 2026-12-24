///|
/// Every letter is a square of half its size that stands on the baseline, half as wide as the
/// step to the next letter.
fn squares(q : @vector.FontQuery) -> FixedArray[Double] {
  let s = q.size
  let n = q.text.length()
  let out = [
    n.to_double() * s,
    s * 0.8,
    s * 0.2,
    s * 0.5,
    s * 0.15,
    s * 0.3,
    s * 0.1,
    s * 0.1,
    s * 0.4,
    n.to_double(),
  ]
  for i in 0..<n {
    out.append([i.to_double(), i.to_double() * s, 0, 0])
    if q.text[i] == ' ' {
      out.push(0)
    } else {
      let h = s / 2
      out.append([5, 0, 0, 0, 1, h, 0, 1, h, -h, 1, 0, -h, 4])
    }
  }
  FixedArray::from_array(out)
}

///|
/// The boxes of what `body` paints in 100 by 100 pixels, one for each color.
fn text_boxes(
  body : String,
  colors : Array[@nb.Color],
) -> Array[(Int32, Int32, Int32, Int32)] raise {
  let svg = @vector.parse_svg(
    "<svg xmlns='http://www.w3.org/2000/svg' width='100' height='100' font-size='10'>\{body}</svg>",
    glyphs=squares,
  )
  let b = @vector.Bitmap::new(100, 100)
  svg.render(
    @vector.Canvas::new(b),
    { x: 0, y: 0, w: 100, h: 100, },
    @nb.Color::rgb(0, 0, 0),
  )
  colors.map(c => {
    let mut l = 100
    let mut t = 100
    let mut r = 0
    let mut d = 0
    for y in 0..<100 {
      for x in 0..<100 {
        let at = (y * 100 + x) * 4
        if b.bytes[at + 3] == b'\xff' &&
          b.bytes[at] == c.b().to_byte() &&
          b.bytes[at + 1] == c.g().to_byte() &&
          b.bytes[at + 2] == c.r().to_byte() {
          l = l.min(x)
          t = t.min(y)
          r = r.max(x + 1)
          d = d.max(y + 1)
        }
      }
    }
    (l, t, r, d)
  })
}

///|
let black : @nb.Color = @nb.Color::rgb(0, 0, 0)

///|
let red : @nb.Color = @nb.Color::rgb(255, 0, 0)

///|
test "letters stand at x and y, and an anchor moves the line" {
  let box = body => text_boxes(body, [black])[0]
  assert_eq(box("<text x='20' y='50'>ab</text>"), (20, 45, 35, 50))
  assert_eq(
    box("<text x='50' y='50' text-anchor='middle'>ab</text>"),
    (40, 45, 55, 50),
  )
  assert_eq(
    box("<text x='50' y='50' text-anchor='end'>ab</text>"),
    (30, 45, 45, 50),
  )
  // A list of places starts a line for each letter.
  assert_eq(box("<text x='20 60' y='50 90'>ab</text>"), (20, 45, 65, 90))
  assert_eq(box("<text x='20' y='50' dx='0 30'>ab</text>"), (20, 45, 65, 50))
  assert_eq(
    box("<text x='20' y='50' letter-spacing='4'>ab</text>"),
    (20, 45, 39, 50),
  )
  assert_eq(
    box("<text x='20' y='50' textLength='50'>ab</text>"),
    (20, 45, 65, 50),
  )
  assert_eq(
    box("<text x='20' y='50' dominant-baseline='text-before-edge'>ab</text>"),
    (20, 53, 35, 58),
  )
}

///|
test "white space collapses across elements" {
  let boxes = text_boxes(
    "<text x='10' y='50'>\n  a  <tspan fill='red'> \n b</tspan>\n</text>",
    [black, red],
  )
  assert_eq(boxes, [(10, 45, 15, 50), (30, 45, 35, 50)])
  let kept = text_boxes(
    "<text x='10' y='50' xml:space='preserve'>  a  <tspan fill='red'> b</tspan></text>",
    [black, red],
  )
  assert_eq(kept, [(30, 45, 35, 50), (70, 45, 75, 50)])
}

///|
test "a tspan has its own paint, size, shift and lines" {
  let boxes = text_boxes(
    "<text x='10' y='50'>a<tspan fill='red' dy='20' font-size='20'>b</tspan></text>",
    [black, red],
  )
  assert_eq(boxes, [(10, 45, 15, 50), (20, 60, 30, 70)])
  let shifted = text_boxes(
    "<text x='10' y='50'>a<tspan fill='red' baseline-shift='super'>b</tspan></text>",
    [red],
  )
  assert_eq(shifted, [(20, 41, 25, 46)])
  // The line has the paint of the element that asks for it.
  let lined = text_boxes(
    "<text x='10' y='50' fill='red' style='text-decoration:underline'>a<tspan fill='black'>b</tspan></text>",
    [red],
  )
  assert_true(lined[0] is (10, 45, 30, 52))
}

///|
test "text clips, is bounded as a whole and takes a gradient over all of it" {
  let clipped = text_boxes(
    "<clipPath id='c'><text x='20' y='50'>ab</text></clipPath><rect width='100' height='100' clip-path='url(#c)'/>",
    [black],
  )
  assert_eq(clipped, [(20, 45, 35, 50)])
  let stops = "<linearGradient id='g'><stop offset='.5' stop-color='red'/><stop offset='.5'/></linearGradient>"
  let boxes = text_boxes(
    "\{stops}<text x='20' y='50' fill='url(#g)'>abcd</text>",
    [red, black],
  )
  assert_eq(boxes, [(20, 45, 35, 50), (40, 45, 55, 50)])
}

///|
test "text without outlines is reported, and too much of it is refused" {
  let head = "<svg xmlns='http://www.w3.org/2000/svg'>"
  let plain = @vector.parse_svg("\{head}<text>a</text></svg>")
  assert_eq(plain.unsupported, ["text"])
  let none = @vector.parse_svg("\{head}<text>a</text></svg>", glyphs=_ => [])
  assert_eq(none.unsupported, ["text"])
  // An answer that stops in the middle, or counts too many.
  let short = @vector.parse_svg("\{head}<text>a</text></svg>", glyphs=_ => {
    [10, 8, 2, 5, 1, 3, 1, 1, 4, 1.0e9, 0, 0, 0, 0, 1.0e9, 1]
  })
  assert_true(short.unsupported.is_empty())
  let many = "<text>\{"a".repeat(600000)}</text>"
  let error = Some(@vector.parse_svg("\{head}\{many}</svg>", glyphs=squares)) catch {
    Limit(_) => None
    e => raise e
  }
  assert_true(error is None)
}

///|
test "the font shorthand and the font properties reach the host" {
  let seen : Array[@vector.FontQuery] = []
  let body = "<g font-family='Serif, &quot;A B&quot;' font-weight='bold'><text>x<tspan font-weight='bolder' font-style='italic'>y</tspan></text>" +
    "<text style='font: 20px/1.5 Menlo, monospace' direction='rtl' letter-spacing='1'>z</text></g>"
  ignore(
    @vector.parse_svg("<svg xmlns='http://www.w3.org/2000/svg'>\{body}</svg>", glyphs=q => {
      seen.push(q)
      squares(q)
    }),
  )
  assert_eq(seen.map(q => q.families), [
    ["Serif", "A B"],
    ["Serif", "A B"],
    ["Menlo", "monospace"],
  ])
  assert_eq(seen.map(q => (q.weight, q.italic, q.size)), [
    (700, false, 16),
    (900, true, 16),
    (400, false, 20),
  ])
  assert_true(seen[2].rtl && !seen[2].ligatures && seen[0].ligatures)
}
