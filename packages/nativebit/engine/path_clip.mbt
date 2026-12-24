///|
/// An immutable path in node-relative coordinates. Contours close automatically.
#derive(Eq, Debug)
struct PathClip {
  points : ReadOnlyArray[(Bool, Float, Float)]
  odd : Bool
}

///|
pub fn PathClip::new(
  contours : Array[Array[(Float, Float)]],
  even_odd~ : Bool = false,
) -> PathClip {
  let points = []
  for contour in contours {
    if contour.length() < 3 {
      continue
    }
    for i, p in contour {
      if points.length() > 512 {
        break
      }
      points.push((i == 0, p.0, p.1))
    }
  }
  { points: ReadOnlyArray::from_array(points), odd: even_odd, }
}

///|
fn PathClip::contains(self : PathClip, x : Float, y : Float) -> Bool {
  guard x >= 0 && x < 1 && y >= 0 && y < 1 else { return false }
  let mut a = 0
  let mut winding = 0
  for i, p in self.points {
    if p.0 {
      a = i
    }
    let q = self.points[if i + 1 == self.points.length() || self.points[i + 1].0 {
        a
      } else {
        i + 1
      }]
    if (p.2 > y) != (q.2 > y) && x < p.1 + (q.1 - p.1) * (y - p.2) / (q.2 - p.2) {
      winding += if q.2 > p.2 { 1 } else { -1 }
    }
  }
  if self.odd {
    winding % 2 != 0
  } else {
    winding != 0
  }
}

///|
fn FrameRounds::mask(
  self : FrameRounds,
  pk : UInt64,
  hit : (Float, Float) -> Bool,
) -> Unit {
  if self.paths is None {
    self.paths = Some(Map([]))
  }
  self.paths.unwrap()[pk] = hit
}
