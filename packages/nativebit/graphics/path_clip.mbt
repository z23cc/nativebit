///|
/// Fit the supplied view box to the node at resolve. The origin is (0,0).
pub fn clip_path(
  path : @vector.Path,
  width~ : Double,
  height~ : Double,
  rule~ : @vector.FillRule = NonZero,
) -> @engine.PathClip {
  guard width > 0 && height > 0 else { return @engine.PathClip::new([]) }
  let contours = path
    .flatten(0.1)
    .map(c => {
      c.points.map(p => {
        (Float::from_double(p.x / width), Float::from_double(p.y / height))
      })
    })
  @engine.PathClip::new(contours, even_odd=rule is EvenOdd)
}
