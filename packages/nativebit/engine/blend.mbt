///|
pub(all) enum SharedScale {
  Fit
  Cover
  Unscaled
}

///|
priv struct Face {
  id : StableId
  rect : LayoutRect
  alpha : Float
}

///|
priv struct PictureStack {
  faces : Array[Face]
  radius : @nb.Corners
  mode : SharedScale
  clip : Bool
}

///|
priv struct Blend {
  from : PictureStack
  mode : SharedScale
  clip : Bool
}

///|
fn Glides::mix(
  self : Glides,
  item : GlideItem,
  sample : GlideSample,
) -> PictureStack? {
  guard sample.active && item.blend is Some((b, d)) else { return None }
  let t = sample.alpha
  let faces = []
  for old in b.from.faces {
    if !self.scene.is_valid(old.id) {
      guard self.ghosts.search_by(g => g.original == old.id) is Some(idx) else {
        continue
      }
      self.ghosts[idx].next = 1
    }
    if t < 1 {
      faces.push({ ..old, alpha: old.alpha * (1 - t), })
    }
  }
  if t > 0 || faces.is_empty() {
    faces.push({
      ..d.stack.faces[0],
      alpha: if faces.is_empty() {
        1
      } else {
        t
      },
    })
  }
  // A covered navigation page can stay mounted through any number of
  // reversals. Bound its history like detached pictures, keeping the new face.
  if faces.length() > 16 {
    let mut faint = 0
    for i in 1..<(faces.length() - 1) {
      if faces[i].alpha < faces[faint].alpha {
        faint = i
      }
    }
    faces.remove(faint) |> ignore
  }
  let from = b.from.radius
  let to = d.stack.radius
  let mix = (a : Float, b : Float) => a + (b - a) * t
  let radius = @nb.Corners::{
    tl: mix(from.tl, to.tl),
    tr: mix(from.tr, to.tr),
    br: mix(from.br, to.br),
    bl: mix(from.bl, to.bl),
  }
  d.stack = { faces, radius, mode: b.mode, clip: b.clip, }
  Some(d.stack)
}
