///|
/// The count of glyphs and the bounds of the first one, in points.
fn outline_of(
  text : String,
  families : String,
  weight~ : Int32 = 400,
  flags~ : Int32 = 0,
) -> (Int32, Double, FixedArray[Double]) {
  let n = @engine.OutlinePort::outline(
    @macos_host.MacosOutlinePort::{ },
    text,
    families~,
    size=100,
    weight~,
    flags~,
  )
  (n[9].to_int(), n[0], n)
}

///|
test "CoreText answers the outline of a letter" {
  let (count, width, n) = outline_of("I", "Missing Family\nHelvetica")
  assert_eq(count, 1)
  assert_true(width > 20 && width < 35)
  // It stands on the baseline and is as high as a capital letter.
  assert_true(n[1] > 60 && n[2] > 10 && n[3] > 40 && n[3] < 60)
  assert_eq((n[10], n[11], n[13]), (0, 0, 0))
  assert_true(n[14] >= 5 && n[15] == 0)
  let mut top = 0.0
  let mut i = 15
  for _ in 0..<n[14].to_int() {
    let points = [1, 1, 2, 3, 0][n[i].to_int()]
    for k in 0..<points {
      top = top.min(n[i + 2 + k * 2])
    }
    i += 1 + points * 2
  }
  assert_true(top < -65 && top > -80)
}

///|
test "weight, ligatures and direction change what CoreText answers" {
  let (_, regular, _) = outline_of("Weight", "Helvetica")
  let (_, bold, _) = outline_of("Weight", "Helvetica", weight=700)
  assert_true(bold > regular)
  let (joined, _, _) = outline_of("fi", "Times")
  let (split, _, _) = outline_of("fi", "Times", flags=2)
  assert_eq((joined, split), (1, 2))
  // The last letter in memory is the first from the left.
  let (_, _, n) = outline_of("\u{5d0}\u{5d1}", "Arial Hebrew", flags=4)
  assert_eq(n[10], 1)
}
