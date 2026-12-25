///|
test "appear progress is one linear timing and reduced motion finishes" {
  assert_eq(@charts.appear_progress(0, false), 0.0)
  assert_eq(@charts.appear_progress(300, false), 0.5)
  assert_eq(@charts.appear_progress(600, false), 1.0)
  assert_eq(@charts.appear_progress(9999, false), 1.0)
  assert_eq(@charts.appear_progress(-5, false), 0.0)
  assert_eq(@charts.appear_progress(0, true), 1.0)
  @charts.chart_replay("test-key")
  assert_eq(@charts.chart_drawn_in("test-key"), false)
}

///|
test "frame draws in from the start and bars grow from their base" {
  let plot = @charts.bar_chart(3, i => [2.0, 5.0, 3.0].get(i))
  let frame = plot.frame(200.0, 120.0)
  let count = (t : Double) => {
    let bitmap = @vector.Bitmap::new(200, 120)
    frame.draw_at(@vector.Canvas::new(bitmap), t)
    bitmap.png().length()
  }
  assert_eq(count(0.0) < count(0.5), true)
  assert_eq(count(0.5) < count(1.0), true)
  assert_eq(count(1.0), count(2.0))
}
