///|
/// A colour at a place along a gradient: `0` is where the gradient starts, `1` where it ends,
/// and a place outside that range is as good as one inside. Colours between two stops are
/// interpolated with premultiplied alpha, as in CSS.
#derive(Eq, Debug)
pub(all) struct Stop {
  offset : Double
  color : Color
}

///|
/// A gradient laid out against the box it fills, with the geometry of CSS. Outside its first and
/// last stop it keeps their colour. Angles are in degrees, clockwise.
///
/// The one gradient a box (`engine.BoxFill::gradient`) and a drawing (`vector.Paint::gradient`)
/// share, so a value made for one draws the same on the other.
#derive(Eq, Debug)
pub(all) enum Gradient {
  /// Along a line at an angle: `0` runs to the top, `90` to the right. The line is as long as it
  /// takes for the first and the last colour to reach the corners.
  Linear(Double, Array[Stop])
  /// Out from a centre, given in fractions of the box, to the ellipse through the farthest
  /// corner, or the circle through it when `circle`.
  Radial(center_x~ : Double, center_y~ : Double, circle~ : Bool, Array[Stop])
  /// Around a centre, given in fractions of the box, from an angle: `0` starts at the top.
  Conic(center_x~ : Double, center_y~ : Double, from~ : Double, Array[Stop])
}
