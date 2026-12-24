///|
/// Read the clusters of a single styled span in visual order.
pub fn outline_paths(
  data : FixedArray[Double],
) -> Array[(Int32, Double, Path)] raise TextError {
  guard data.length() >= 10 else { raise NoOutlines }
  let run : GlyphRun = { data, i: 9, }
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
