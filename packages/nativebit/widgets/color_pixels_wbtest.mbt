///|
test "sliders sample once per coordinate and preserve alpha checks" {
  for vertical in [false, true] {
    let mut work = 0
    let sample = (x : Double, y : Double) => {
      work += 1
      @nb.Color::rgba(
        30,
        50,
        80,
        ((if vertical { y } else { x }) * 255).to_int(),
      )
    }
    let output = () => @engine.PixelBuffer::new(480, 44).unwrap()
    let got = paint_colors(output(), 2, slider=vertical, sample)
    assert_eq(work, if vertical { 44 } else { 480 })
    assert_eq(got.pixels, paint_colors(output(), 2, sample).pixels)
  }
}
