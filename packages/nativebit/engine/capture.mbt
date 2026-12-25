///|
#derive(Eq, Debug)
pub enum CaptureError {
  Unsupported
  Unmounted
  InvalidSize
  EncodeFailed
  ReadFailed
}

///|
/// Draw a packet on a fresh offscreen target in the source window's resource
/// domain. Return packed RGBA8 in the same format as read_all_rgba.
struct NodeReader {
  caps : UInt32
  straight : Bool
  read : (Int32, Int32, FixedArray[Byte], FixedArray[Byte]) -> FixedArray[Byte]?
}

///|
pub fn NodeReader::new(
  caps : UInt32,
  read : (Int32, Int32, FixedArray[Byte], FixedArray[Byte]) -> FixedArray[Byte]?,
) -> NodeReader {
  { caps, straight: false, read, }
}

///|
/// A target that hands back straight alpha, as a browser does.
pub fn NodeReader::straight(
  caps : UInt32,
  read : (Int32, Int32, FixedArray[Byte], FixedArray[Byte]) -> FixedArray[Byte]?,
) -> NodeReader {
  { caps, straight: true, read, }
}

///|
/// Isolated, synchronous draw at current layout, clipped to the node's box.
pub fn Scene::capture_node(
  self : Scene,
  id : StableId,
  reader? : NodeReader,
  scale~ : Float = 1,
) -> Result[PixelBuffer, CaptureError] {
  guard reader is Some(host) else { return Err(Unsupported) }
  guard self.layout_rect(id) is Some(r) && self.is_valid(self.root) else {
    return Err(Unmounted)
  }
  let mut index = id.idx
  while index != self.root.idx {
    index = self.parents[index]
    guard index >= 0 else { return Err(Unmounted) }
  }
  let w = snap_edge_px(r.w, scale)
  let h = snap_edge_px(r.h, scale)
  guard scale > 0 &&
    !scale.is_inf() &&
    w > 0 &&
    h > 0 &&
    w <= 8192 &&
    h <= 8192 &&
    w.to_int64() * h.to_int64() <= 16777216L else {
    return Err(InvalidSize)
  }
  // Share layout, shapes and resource ids, never the next frame's output tables.
  let old = self.cold.unwrap_or_else(SceneColdState::new)
  let source = old.ext.unwrap_or_else(SceneExtState::new)
  let ext = {
    ..source,
    candidate_rounds: FrameRounds::new(),
    candidate_blurs: [],
    strokes_next: None,
    drawn: Map([]),
  }
  let cold = { ..old, ext: Some(ext), }
  let copy = { ..self, cold: Some(cold), }
  let fid = self.frame_id()
  cold.begin_turns(fid, turn_scale(host.caps, scale))
  let enc = PacketEncoder::new(fid, w, h, scale, @nb.Color::transparent())
  let side = SidecarEncoder::new(fid, ext.resolved_icon_epoch)
  let base = try {
    copy.encode_node_ext(
      id.idx,
      -r.x.to_double(),
      -r.y.to_double(),
      Affine2D::identity(),
      1,
      cold.springs,
      ext,
      host.caps,
      scale,
      { x0: 0L, y0: 0L, x1: w.to_int64(), y1: h.to_int64(), },
      [],
      None,
      enc,
      side,
    )
    enc.finish()
  } catch {
    _ => return Err(EncodeFailed)
  }
  guard (host.read)(w, h, base, side.finish()) is Some(bytes) &&
    bytes.length() == w * h * 4 else {
    return Err(ReadFailed)
  }
  // Targets premultiply in linear light before sRGB encoding. PixelBuffer
  // stores premultiplied sRGB channels, with blue first.
  for i = 0; i < bytes.length(); i = i + 4 {
    let alpha = bytes[i + 3].to_int()
    let red = bytes[i]
    if alpha == 255 {
      bytes[i] = bytes[i + 2]
      bytes[i + 2] = red
    } else if alpha != 0 || host.straight {
      let channel = (c : Byte) => {
        if host.straight {
          return ((c.to_int() * alpha + 127) / 255).to_byte()
        }
        let linear = srgb_unit_to_linear(c.to_int().to_double() / 255) *
          255 /
          alpha.to_double()
        (linear_unit_to_srgb(linear.min(1)) * alpha.to_double() + 0.5)
        .to_int()
        .to_byte()
      }
      bytes[i] = channel(bytes[i + 2])
      bytes[i + 1] = channel(bytes[i + 1])
      bytes[i + 2] = channel(red)
    }
  }
  Ok(PixelBuffer::from_pixels(w, h, w * 4, bytes).unwrap())
}
