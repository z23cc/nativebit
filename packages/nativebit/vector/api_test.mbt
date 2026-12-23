///|
test "checked bitmap dimensions and shared BGRA storage" {
  let bytes : FixedArray[Byte] = FixedArray::make(24, 0)
  let b = @vector.Bitmap::from_bytes(3, 2, bytes)
  @vector.Canvas::new(b).clear(color=@nb.Color::rgb(1, 2, 3))
  assert_eq(bytes[20].to_int(), 3)
  assert_eq(b.stride, 12)
  assert_true(
    try {
      ignore(@vector.Bitmap::new(-1, 1))
      false
    } catch {
      @vector.BitmapError::InvalidSize => true
      _ => false
    },
  )
  assert_true(
    try {
      ignore(@vector.Bitmap::new(6016, 3384))
      false
    } catch {
      @vector.BitmapError::InvalidSize => true
      _ => false
    },
  )
  assert_true(
    try {
      ignore(@vector.Bitmap::from_bytes(2, 2, bytes))
      false
    } catch {
      @vector.BitmapError::InvalidBuffer => true
      _ => false
    },
  )
  assert_true(
    try {
      ignore(@vector.Bitmap::from_bytes(3, 3, bytes))
      false
    } catch {
      @vector.BitmapError::InvalidBuffer => true
      _ => false
    },
  )
}

///|
test "clear resets path origin and tolerance queries" {
  let p = box_path(1, 1, 10, 20)
  p.clear()
  assert_eq(p.length(tolerance=0.001), 0.0)
  p.line_to(3, 4)
  assert_eq(p.length(), 5.0)
  assert_eq(p.bounds(tolerance=0.005).x, 0.0)
  assert_false(p.contains(8, 8, EvenOdd, tolerance=0.01))
}
