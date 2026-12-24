///|
/// Read the clusters of one styled line in visual order.
pub fn outline_paths(
  data : FixedArray[Double],
  spans~ : Int32 = 1,
) -> Array[(Int32, Double, Path)] raise TextError {
  guard spans > 0 && spans <= (data.length() - 2) / 8 else { raise NoOutlines }
  let run : GlyphRun = { data, i: 1 + 8 * spans, }
  let out = []
  if run.paths((at, x, y) => {
      if out.last() is Some((start, left, path)) && start == at {
        return Some((path, Affine::translate(x - left, y)))
      }
      let path = Path::new()
      out.push((at, x, path))
      Some((path, Affine::translate(0, y)))
    }) {
    raise ColorGlyph
  }
  guard run.i <= data.length() else { raise NoOutlines }
  out
}

///|
pub fn Path::visit(
  p : Path,
  start : (Point) -> Unit,
  line : (Point) -> Unit,
  cubic : (Point, Point, Point) -> Unit,
  close : () -> Unit,
) -> Unit {
  for cmd in p.commands {
    match cmd {
      Move(a) => start(a)
      Line(a) => line(a)
      Curve(a, b, c) => cubic(a, b, c)
      Close => close()
    }
  }
}
