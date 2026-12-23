///|
fn vector_sample(name : String, draw : () -> Unit) -> Unit raise {
  let times = []
  for i in 0..<(Warmup + Samples) {
    let start = @bench.monotonic_clock_start()
    draw()
    let dt = @bench.monotonic_clock_end(start)
    if i >= Warmup {
      times.push(dt)
    }
  }
  report(name, times)
}

///|
test "vector native raster costs" {
  let c = @vector.Canvas::new(try! @vector.Bitmap::new(1600, 800))
  let chart = @vector.Path::new()
  chart.move_to(0, 400)
  for i in 1..<=1000 {
    let x = i.to_double()
    chart.line_to(
      x * 1.6,
      400 + 300 * @math.sin(x * 0.03) + 50 * @math.sin(x * 0.13),
    )
  }
  let blue = @nb.Color::rgb(0, 80, 255)
  let style = @vector.StrokeStyle::new(2)
  vector_sample("vector chart", () => c.stroke(chart, Solid(blue), style))
  let rect = @vector.Path::new()
  rect.rect({ x: 0, y: 0, w: 1600, h: 800, })
  let paint = @vector.Paint::Linear(
    { x: 0, y: 0, },
    { x: 1600, y: 0, },
    [
      { offset: 0, color: blue, },
      { offset: 0.5, color: @nb.Color::rgb(255, 0, 0), },
      { offset: 1, color: @nb.Color::rgb(255, 255, 0), },
    ],
    Pad,
  )
  vector_sample("vector horizontal gradient", () => c.fill(rect, paint))
  if paint is Linear(origin, _, stops, spread) {
    let angled = @vector.Paint::Linear(
      origin,
      { x: 800.0 * 3.0.sqrt(), y: 800, },
      stops,
      spread,
    )
    vector_sample("vector 30 degree gradient", () => c.fill(rect, angled))
    let rounded = @vector.Path::new()
    rounded.round_rect({ x: 0, y: 0, w: 1600, h: 800, }, 96, 96, 96, 96)
    let center : @vector.Point = { x: 800, y: 400, }
    let radial = @vector.Paint::Radial(
      center,
      850,
      { x: 520, y: 250, },
      stops,
      Pad,
    )
    let conic = @vector.Paint::Conic(center, 0.3, stops, Pad)
    let alpha = @vector.Paint::Linear(
      origin,
      { x: 800.0 * 3.0.sqrt(), y: 800, },
      [
        { offset: 0, color: @nb.Color::rgba(0, 80, 255, 32), },
        { offset: 0.5, color: @nb.Color::rgba(255, 0, 0, 200), },
        { offset: 1, color: @nb.Color::rgba(255, 255, 0, 80), },
      ],
      Pad,
    )
    vector_sample("rounded linear", () => c.fill(rounded, angled))
    vector_sample("rounded focal radial", () => c.fill(rounded, radial))
    vector_sample("rounded conic", () => c.fill(rounded, conic))
    vector_sample("rounded alpha", () => c.fill(rounded, alpha))
  }
  let icon = @vector.parse_svg(
    "<svg viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'><circle cx='12' cy='12' r='9'/><path d='M8 12l3 3 5-6'/></svg>",
  )
  let small = @vector.Canvas::new(try! @vector.Bitmap::new(48, 48), scale=2)
  vector_sample("vector icon", () => {
    ignore(icon.render(small, { x: 0, y: 0, w: 24, h: 24, }, blue))
  })
}
