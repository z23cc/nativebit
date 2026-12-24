///|
/// Compressed 4×5 sRGB matrix. The RGB rows share a luminance term and a bias.
/// Alpha passes through unchanged. Brightness comes before contrast.
#derive(Eq, Debug)
pub struct PictureMatrix {
  brightness : Float
  contrast : Float
  grayscale : Float
}

///|
pub fn PictureMatrix::new(
  brightness~ : Float = 1,
  contrast~ : Float = 1,
  grayscale~ : Float = 0,
) -> PictureMatrix {
  {
    brightness: @nb.sanitize_float(brightness).clamp(min=0, max=8),
    contrast: @nb.sanitize_float(contrast).clamp(min=0, max=8),
    grayscale: @nb.sanitize_float(grayscale).clamp(min=0, max=1),
  }
}

///|
/// Attach to the node drawing the surface. An identity matrix removes the effect.
pub fn Scene::set_picture_matrix(
  self : Scene,
  id : StableId,
  matrix : PictureMatrix,
) -> Bool {
  guard self.is_valid(id) else { return false }
  let ext = self.ensure_cold().ensure_ext()
  let pk = pack_stable_id(id)
  if matrix == PictureMatrix::new() {
    if ext.matrices is Some(m) {
      m.remove(pk)
    }
  } else {
    let m = match ext.matrices {
      Some(m) => m
      None => {
        let m = Map([])
        ext.matrices = Some(m)
        m
      }
    }
    m[pk] = matrix
  }
  self.mark_slot_paint_dirty(id.idx)
  true
}
