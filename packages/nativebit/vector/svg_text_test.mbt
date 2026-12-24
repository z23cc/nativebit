///|
/// Every letter is a square of half its size that stands on the baseline, half as wide as the
/// step to the next letter. With `rtl` the last letter is the first from the left.
fn squares(q : @vector.FontQuery) -> FixedArray[Double] {
  let out = [0.0]
  let sizes : Array[Double] = []
  for span in q.spans {
    let s = span.size
    out.append([
      s * 0.8,
      s * 0.2,
      s * 0.5,
      s * 0.15,
      s * 0.3,
      s * 0.1,
      s * 0.1,
      s * 0.4,
    ])
    for _ in 0..<span.length {
      sizes.push(s)
    }
  }
  let n = q.text.length()
  out.push(n.to_double())
  let mut x = 0.0
  for k in 0..<n {
    let i = if q.rtl { n - 1 - k } else { k }
    out.append([i.to_double(), x, 0, 0])
    x += sizes[i]
    if q.text[i] == ' ' {
      out.push(0)
    } else {
      let h = sizes[i] / 2
      out.append([5, 0, 0, 0, 1, h, 0, 1, h, -h, 1, 0, -h, 4])
    }
  }
  out[0] = x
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
    [10, 8, 2, 5, 1, 3, 1, 1, 4, 1.0e8, 0, 0, 0, 0, 1.0e8, 1]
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
  let names : Array[String] = []
  let body = "<g font-family='Serif,&quot;A B&quot;' font-weight='bold'><text>x<tspan font-weight='bolder' font-style='italic'>y</tspan></text>" +
    "<text style='font: 20px/1.5 Menlo, monospace' direction='rtl' letter-spacing='1'>z</text></g>"
  ignore(
    @vector.parse_svg("<svg xmlns='http://www.w3.org/2000/svg'>\{body}</svg>", glyphs=q => {
      if q.text == "" {
        names.push(q.spans[0].families[0])
        return if names.last() is Some("Serif") { [] } else { [1] }
      }
      seen.push(q)
      squares(q)
    }),
  )
  // One question for each name until one is installed.
  assert_eq(names, ["Serif", "A B", "Menlo"])
  // One question for one line, whatever fonts it has.
  assert_eq(seen.map(q => (q.text, q.rtl, q.packed().0)), [
    ("xy", false, "A BA B"),
    ("z", true, "Menlo"),
  ])
  assert_eq(seen.map(q => q.packed().1), [
    [1, 3, 16, 700, 0, 2, 6, 16, 900, 1],
    [1, 5, 20, 400, 2],
  ])
}

///|
test "a line from the right is one line, and moves count by the letter" {
  let marks = "<tspan font-weight='bold' fill='red'>b</tspan>"
  let boxes = body => text_boxes(body, [black, red])
  // The first letter stands on the right, and the bold one to its left.
  assert_eq(boxes("<text x='60' y='50' direction='rtl'>a\{marks}</text>"), [
    (50, 45, 55, 50),
    (40, 45, 45, 50),
  ])
  // One move for all letters, not one for each.
  assert_eq(
    boxes("<text x='60' y='50' dy='20' direction='rtl'>a\{marks}c</text>"),
    [(30, 65, 55, 70), (40, 65, 45, 70)],
  )
  // The move of the second letter is for those after it too, which stand to its left.
  assert_eq(
    boxes("<text x='60' y='50' dy='0 20' direction='rtl'>a\{marks}</text>"),
    [(50, 45, 55, 50), (40, 65, 45, 70)],
  )
  assert_eq(
    boxes("<text x='60' y='50' dx='0 -20' direction='rtl'>a\{marks}</text>"),
    [(50, 45, 55, 50), (20, 45, 25, 50)],
  )
}

///|
test "every use lays out a text for itself" {
  let boxes = text_boxes(
    "<defs><text id='t' y='50'>ab</text></defs><use href='#t'/><use href='#t' x='30' font-size='20' fill='red'/><use href='#t' y='30' letter-spacing='5'/>",
    [black, red],
  )
  assert_eq(boxes, [(0, 45, 20, 80), (30, 40, 60, 50)])
  let middle = text_boxes(
    "<symbol id='s'><text x='50%' y='50%' text-anchor='middle'>ab</text></symbol><use href='#s' width='40' height='40'/><use href='#s' width='80' height='80' fill='red'/>",
    [black, red],
  )
  assert_eq(middle, [(10, 15, 25, 20), (30, 35, 45, 40)])
  // A clip path shows it with the style at its own place.
  let clipped = text_boxes(
    "<g font-size='20'><clipPath id='c'><text y='50'>a</text></clipPath></g><g font-size='40'><rect width='100' height='100' clip-path='url(#c)'/></g>",
    [black],
  )
  assert_eq(clipped, [(0, 40, 10, 50)])
}

///|
test "every use of a text is paid for" {
  let uses = StringBuilder()
  for i in 0..<400 {
    uses.write_string("<use href='#t' font-size='\{i % 2 + 5}'/>")
  }
  let svg = @vector.parse_svg(
    "<svg xmlns='http://www.w3.org/2000/svg' width='100' height='100'><defs><text id='t' y='50'>\{"a".repeat(20000)}</text></defs>\{uses}</svg>",
    glyphs=squares,
  )
  let canvas = @vector.Canvas::new(@vector.Bitmap::new(10, 10))
  let done = try
    svg.render(canvas, { x: 0, y: 0, w: 10, h: 10, }, @nb.Color::rgb(0, 0, 0))
  catch {
    Limit(_) => false
    e => raise e
  } noraise {
    _ => true
  }
  assert_false(done)
}

///|
test "what makes a group of a tspan works on all of its letters" {
  // Half of red over white, also where two letters or a letter and its stroke meet.
  let at = (body : String, x : Int32, y : Int32) => {
    let svg = @vector.parse_svg(
      "<svg xmlns='http://www.w3.org/2000/svg' width='100' height='100' font-size='40'>\{body}</svg>",
      glyphs=squares,
    )
    let b = @vector.Bitmap::new(100, 100)
    svg.render(
      @vector.Canvas::new(b),
      { x: 0, y: 0, w: 100, h: 100, },
      @nb.Color::rgb(0, 0, 0),
    )
    b.bytes[(y * 100 + x) * 4 + 3]
  }
  let text = (a : String) => "<text y='50'>A<tspan \{a}>BB</tspan></text>"
  assert_eq(at(text(""), 45, 45), b'\xff')
  assert_eq(at(text("opacity='0'"), 45, 45), b'\x00')
  assert_eq(at(text("opacity='.5'"), 45, 45), b'\x80')
  assert_eq(at(text("opacity='.5' dx='0 -30'"), 55, 45), b'\x80')
  assert_eq(at(text("opacity='.5' x='40 50'"), 55, 45), b'\x80')
  assert_eq(
    at(text("opacity='.5' stroke='red' stroke-width='4'"), 41, 45),
    b'\x80',
  )
  assert_eq(at(text("opacity='.5'"), 5, 45), b'\xff')
  let clip = "<clipPath id='c'><rect x='40' width='10' height='99'/></clipPath>"
  assert_eq(at(clip + text("clip-path='url(#c)'"), 45, 45), b'\xff')
  assert_eq(at(clip + text("clip-path='url(#c)'"), 55, 45), b'\x00')
  // Inside of a clip path only the shape counts.
  let inside = "<clipPath id='t'>\{text("opacity='.5'")}</clipPath><rect width='99' height='99' clip-path='url(#t)'/>"
  assert_eq(at(inside, 45, 45), b'\xff')
}
