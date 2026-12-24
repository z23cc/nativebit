///|
/// A box that shows what lies behind it, blurred: `PaintStyle::backdrop_blur_pt`.
///
/// The `NBEX` v1 entry, 48 bytes like every other:
///
/// ```text
/// entry    kind = 5, cmd_ordinal -> DRAW_QUAD_RANGE(first, 1) of a quad with w > 0 and h > 0
///   p0     sigma (f32), the standard deviation in physical px, above 0 and at most 128
///   p1..p4 source: x, y, w, h in whole physical px, inside the viewport
///   p5     step (1, 2, 4, 8 or 16) | opacity << 16
///   p6     tint, straight RGBA8
///   p7 p8  key, low word first
///   p9     0
/// ```
///
/// - The body of the quad shows the packet up to `cmd_ordinal`, blurred with a Gaussian of `sigma`,
///   the tint over it, and all of it at `opacity`. The border and the shadow of the quad are drawn
///   as ever, and its fill is what a packet read without the sidecar shows.
/// - A host reads nothing outside the source rectangle. It averages the source to texels of `step`
///   by `step` pixels, each the mean of the pixels it covers, blurs those and stretches them back.
///   Past the edges of the source the outermost texel repeats, before the blur and after it. `x`
///   and `y` are multiples of `step`, so a panel that moves does not shimmer. `sigma <= 8 * step`
///   bounds the kernel, and `2 * sigma >= step` above a step of 1 leaves it something to do.
/// - The clear colour of the packet is opaque: a window that shows through has no ground to blur.
/// - The averages are taken over the sRGB values, not over light. A browser's canvas can only do
///   that, CSS does it too, and dark text behind a light panel keeps its weight that way.
/// - Two entries with the same key, sigma, source and step show the same pixels, in one packet or
///   in two that follow each other in one window, so the host keeps the last result.
/// - At most 4 entries and two viewport areas of source in a packet. An entry that breaks a rule is
///   `UnsupportedFeature`, for the reason `box_fill_wire.mbt` gives.
pub let host_cap_backdrop_blur : UInt32 = 64U

///|
pub let ext_kind_backdrop_blur : UInt32 = 5U

///|
pub let max_backdrop_blurs : Int32 = 4

///|
let max_backdrop_sigma_px : Float = 128.0

///|
let max_backdrop_step : Int32 = 16

///|
/// What a `SidecarEntry::BackdropBlur` says.
#derive(Eq, Debug)
pub(all) struct BackdropBlur {
  sigma_px : Float
  x : Int32
  y : Int32
  w : Int32
  h : Int32
  step : Int32
  opacity_u16 : UInt32
  tint : @nb.Color
  key : UInt64
}

///|
/// What the blurred boxes of the last accepted frame cost.
///
/// `drawn` were blurred for it, from `source_px` pixels; `reused` showed the blur of the frame
/// before, because nothing behind them changed. `refused` showed `bg`: they were over the limits of
/// a packet, four boxes and two window areas of source, over a host view, or in a window that is not
/// cleared to an opaque colour.
#derive(Eq, Debug)
pub(all) struct BlurCost {
  drawn : Int32
  reused : Int32
  refused : Int32
  source_px : Int64
}

///|
fn BlurCost::none() -> BlurCost {
  { drawn: 0, reused: 0, refused: 0, source_px: 0L, }
}

///|
/// Whether the box asks for a blur. One with a fill draws the fill.
fn PaintStyle::blurs(self : PaintStyle) -> Bool {
  self.backdrop_blur_pt > 0.0 && self.fill.is_none()
}

///|
/// What the blurred boxes of the last accepted frame cost.
pub fn Scene::blur_cost(self : Scene) -> BlurCost {
  if self.cold is Some({ ext: Some(ext), .. }) {
    ext.accepted_blur_cost
  } else {
    BlurCost::none()
  }
}

///|
/// Whether any live node asks for a blur, in view or not.
pub fn Scene::has_backdrop_blur(self : Scene) -> Bool {
  self.blur_count > 0
}

///|
fn BackdropBlur::is_valid(self : BackdropBlur, vw : Int32, vh : Int32) -> Bool {
  // Checked first: the sums below cannot overflow then.
  self.x >= 0 &&
  self.y >= 0 &&
  self.w > 0 &&
  self.h > 0 &&
  self.w <= vw &&
  self.h <= vh &&
  self.x <= vw - self.w &&
  self.y <= vh - self.h &&
  self.step > 0 &&
  self.step <= max_backdrop_step &&
  (self.step & (self.step - 1)) == 0 &&
  self.x % self.step == 0 &&
  self.y % self.step == 0 &&
  self.sigma_px > 0.0 &&
  self.sigma_px <= max_backdrop_sigma_px &&
  self.sigma_px <= Float::from_int(8 * self.step) &&
  // Averaging and stretching blur by themselves, up to half a texel.
  (self.step == 1 || self.sigma_px * 2.0 >= Float::from_int(self.step))
}

///|
/// The pixels a host reads.
fn BackdropBlur::area(self : BackdropBlur) -> Int64 {
  self.w.to_int64() * self.h.to_int64()
}

///|
/// Whether both blur the same pixels the same way. The tint and the opacity come after the blur.
fn BackdropBlur::same_pixels(self : BackdropBlur, other : BackdropBlur) -> Bool {
  self.key == other.key &&
  self.sigma_px == other.sigma_px &&
  self.x == other.x &&
  self.y == other.y &&
  self.w == other.w &&
  self.h == other.h &&
  self.step == other.step
}

///|
/// The blur of the part of `q` inside `clip`; `None` when none of it is.
fn BackdropBlur::behind(
  q : NbQuad,
  clip : PixelClip,
  sigma_px : Float,
  tint : @nb.Color,
  opacity : Float,
  vw : Int32,
  vh : Int32,
) -> BackdropBlur? {
  let sigma_px = min_f(sigma_px, max_backdrop_sigma_px)
  let x0 = max_d(q.x.to_double(), clip.x0.to_double())
  let y0 = max_d(q.y.to_double(), clip.y0.to_double())
  let x1 = (q.x.to_double() + q.w.to_double()).min(clip.x1.to_double())
  let y1 = (q.y.to_double() + q.h.to_double()).min(clip.y1.to_double())
  guard x1 > x0 && y1 > y0 else { return None }
  let mut step = 1
  while step < max_backdrop_step && sigma_px > Float::from_int(4 * step) {
    step = step * 2
  }
  let reach = (3.0 * sigma_px.to_double()).ceil()
  let span = (from : Double, to : Double, size : Int32) => {
    let lo = (from - reach)
      .floor()
      .clamp(min=0.0, max=size.to_double())
      .to_int() /
      step *
      step
    let hi = (to + reach).ceil().clamp(min=0.0, max=size.to_double()).to_int()
    let over = (hi - lo) % step
    let hi = if over == 0 { hi } else { hi + step - over }
    (lo, (if hi < size { hi } else { size }) - lo)
  }
  let (x, w) = span(x0, x1, vw)
  let (y, h) = span(y0, y1, vh)
  let blur : BackdropBlur = {
    sigma_px,
    x,
    y,
    w,
    h,
    step,
    opacity_u16: (opacity * 65535.0).round().to_int().reinterpret_as_uint(),
    tint,
    key: 0UL,
  }
  if blur.is_valid(vw, vh) {
    Some(blur)
  } else {
    None
  }
}

///|
/// Draws the box `quad` of `slot` over the blur of what the packet holds so far, as one isolated
/// quad and one sidecar entry. `false` when it asks for none, or the host or the limits of a
/// packet leave none, and the caller draws the flat quad.
///
/// A host view behind the box leaves none either: the window has a hole there and cannot read what
/// the view shows. The same goes for a window that is not cleared to an opaque colour.
fn[H : HostPass] Scene::push_blurred_quad(
  self : Scene,
  slot : Int32,
  quad : NbQuad,
  unit_px : Float,
  opacity : Float,
  clip : PixelClip,
  ext : SceneExtState,
  caps : UInt32,
  enc : PacketEncoder,
  pass : H,
) -> Bool {
  guard (caps & host_cap_backdrop_blur) != 0U &&
    self.blur_count > 0 &&
    self.paints[slot] is Some(paint) &&
    paint.blurs() else {
    return false
  }
  let sigma_px = @nb.sanitize_float(paint.backdrop_blur_pt * unit_px)
  let scaled = sanitize_quad(quad, opacity)
  guard sigma_px > 0.0 &&
    scaled.w > 0.0 &&
    scaled.h > 0.0 &&
    BackdropBlur::behind(
      scaled,
      clip,
      sigma_px,
      paint.backdrop_tint,
      opacity,
      enc.viewport_w_px,
      enc.viewport_h_px,
    )
    is Some(blur) else {
    // Only the shadow can be in view, and that is the same with and without a blur.
    return false
  }
  let most = 2L * enc.viewport_w_px.to_int64() * enc.viewport_h_px.to_int64()
  let area = ext.candidate_blur_px + blur.area()
  guard ext.candidate_blurs.length() < max_backdrop_blurs &&
    area <= most &&
    enc.clear_color.a() == 255 &&
    !pass.has_view_in(blur) else {
    let cost = ext.candidate_blur_cost
    ext.candidate_blur_cost = { ..cost, refused: cost.refused + 1, }
    return false
  }
  ext.candidate_blur_px = area
  ext.candidate_blurs.push(blur)
  let sidecar = pass.sidecar()
  sidecar.req_caps = sidecar.req_caps | host_cap_backdrop_blur
  let ord = enc.push_isolated_quad(scaled).reinterpret_as_uint()
  sidecar.entries.push(BackdropBlur(ord, blur))
  true
}

///|
/// Two 32-bit hashes of the same words side by side: 64-bit products are slow in JavaScript.
priv struct BackdropHash {
  mut a : UInt32
  mut b : UInt32
}

///|
fn BackdropHash::word(self : BackdropHash, w : UInt32) -> Unit {
  let turn = (v : UInt32, n : Int32) => (v << n) | (v >> (32 - n))
  self.a = turn(self.a ^ (turn(w * 0xCC9E2D51U, 15) * 0x1B873593U), 13) * 5U +
    0xE6546B64U
  self.b = turn(self.b ^ (turn(w * 0x239B961BU, 16) * 0xAB0E9789U), 19) * 5U +
    0x561CCD1BU
}

///|
fn BackdropHash::words(
  self : BackdropHash,
  bytes : FixedArray[Byte],
  from : Int32,
  to : Int32,
) -> Unit {
  for off = from; off < to; off = off + 4 {
    self.word(pkt_read_u32_le(bytes, off))
  }
}

///|
/// Writes the key of every blur into the finished sidecar: a hash of all that decides the pixels
/// behind it. That is the surface it is drawn on, every command, quad and entry before it, and the
/// revision of every surface these show. The frame's number is left out, and so is the box itself:
/// one that fades or changes its tint keeps its blur. A blur below another counts with its tint.
/// A surface of unknown revision counts as new in every frame.
///
/// Within an epoch a shape or icon id names one content and is never given out again, so the ids
/// and the two epochs stand for the glyphs.
fn SceneExtState::seal_blurs(
  self : SceneExtState,
  base : FixedArray[Byte],
  side : FixedArray[Byte],
  entries : Array[SidecarEntry],
  font_epoch : UInt32,
  surface_revs : Map[UInt64, UInt64],
) -> Unit {
  let hash : BackdropHash = { a: 0U, b: 0U, }
  hash.words(base, 12, 28)
  hash.words(side, 16, 20)
  hash.word(font_epoch)
  let quads_at = pkt_read_i32_le(base, 40)
  let stops_at = sidecar_header_bytes + entries.length() * sidecar_entry_bytes
  let mut cmd = 0
  let mut quad = 0
  let mut stop = 0
  let mut n = 0
  let cost = self.candidate_blur_cost
  let mut drawn = 0
  let mut source_px = 0L
  for i, entry in entries {
    let off = sidecar_header_bytes + i * sidecar_entry_bytes
    if entry is BackdropBlur(ord, blur) {
      let ord = ord.reinterpret_as_int()
      let first = pkt_read_i32_le(
        base,
        frame_header_bytes + ord * cmd_stride_bytes + 4,
      )
      hash.words(
        base,
        frame_header_bytes + cmd * cmd_stride_bytes,
        frame_header_bytes + ord * cmd_stride_bytes,
      )
      hash.words(
        base,
        quads_at + quad * quad_stride_bytes,
        quads_at + first * quad_stride_bytes,
      )
      cmd = ord
      quad = first
      side.unsafe_write_uint32_le(off + 36, hash.a)
      side.unsafe_write_uint32_le(off + 40, hash.b)
      let keyed = {
        ..blur,
        key: (hash.b.to_uint64() << 32) | hash.a.to_uint64(),
      }
      let known = self.accepted_blurs.iter().any(b => b.same_pixels(keyed)) ||
        self.candidate_blurs.iter().take(n).any(b => b.same_pixels(keyed))
      if !known {
        drawn += 1
        source_px += blur.area()
      }
      self.candidate_blurs[n] = keyed
      n += 1
    }
    hash.words(side, off, off + sidecar_entry_bytes)
    // No wildcard: an entry with slots in the table left out here would shift those after it.
    let slots = match entry {
      FillQuad(_, _, stops) | FillBorder(_, _, stops) | FillText(_, _, stops) =>
        stops.length()
      Strokes(_, _, run) => run.count * stroke_slots
      PictureQuad(_, id, gen, _, _, _) | SurfaceQuad(_, id, gen, _, _) => {
        let rev = surface_revs
          .get({ id, gen, }.pack())
          .unwrap_or(pkt_read_u32_le(base, 8).to_uint64() | (1UL << 63))
        hash.word(rev.to_uint())
        hash.word((rev >> 32).to_uint())
        0
      }
      RoundedClip(_, _, _, _, _, _, _, _, _)
      | IconQuad(_, _, _, _)
      | Group(_, _)
      | ShadowLayer(_, _, _)
      | BackdropBlur(_, _)
      | Turn(_, _) => 0
    }
    hash.words(
      side,
      stops_at + stop * sidecar_stop_bytes,
      stops_at + (stop + slots) * sidecar_stop_bytes,
    )
    stop += slots
  }
  self.candidate_blur_cost = { ..cost, drawn, reused: n - drawn, source_px, }
}

///|
fn SceneExtState::reset_candidate_blurs(self : SceneExtState) -> Unit {
  self.candidate_blurs.clear()
  self.candidate_blur_px = 0L
  self.candidate_blur_cost = BlurCost::none()
}

///|
/// The packet of the candidates is on screen, and the host keeps their blurs and no other. With no
/// candidates it was one without a blur.
fn SceneExtState::commit_blurs(self : SceneExtState) -> Unit {
  self.accepted_blurs.clear()
  self.accepted_blurs.append(self.candidate_blurs)
  self.accepted_blur_cost = self.candidate_blur_cost
  self.reset_candidate_blurs()
}

///|
fn write_blur_entry(
  buf : FixedArray[Byte],
  off : Int32,
  blur : BackdropBlur,
) -> Unit {
  buf.unsafe_write_uint32_le(off + 8, blur.sigma_px.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(off + 12, blur.x.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(off + 16, blur.y.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(off + 20, blur.w.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(off + 24, blur.h.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(
    off + 28,
    blur.step.reinterpret_as_uint() | (blur.opacity_u16 << 16),
  )
  buf.unsafe_write_uint32_le(off + 32, blur.tint.to_uint())
  buf.unsafe_write_uint32_le(off + 36, blur.key.to_uint())
  buf.unsafe_write_uint32_le(off + 40, (blur.key >> 32).to_uint())
}

///|
/// Reads what `write_blur_entry` wrote; `None` when it breaks a rule of one entry.
fn read_blur_entry(
  bytes : FixedArray[Byte],
  off : Int32,
  vw : Int32,
  vh : Int32,
) -> BackdropBlur? {
  let word = (i : Int32) => pkt_read_u32_le(bytes, off + 8 + 4 * i)
  let blur : BackdropBlur = {
    sigma_px: Float::reinterpret_from_uint(word(0)),
    x: word(1).reinterpret_as_int(),
    y: word(2).reinterpret_as_int(),
    w: word(3).reinterpret_as_int(),
    h: word(4).reinterpret_as_int(),
    step: (word(5) & 0xFFFFU).reinterpret_as_int(),
    opacity_u16: word(5) >> 16,
    tint: @nb.Color(word(6)),
    key: (word(8).to_uint64() << 32) | word(7).to_uint64(),
  }
  if blur.is_valid(vw, vh) && word(9) == 0U {
    Some(blur)
  } else {
    None
  }
}

///|
/// Opens the group around the flat box with the blur as attributes, as for a fill.
fn write_blur_svg_group(blur : BackdropBlur, buf : StringBuilder) -> Unit {
  buf.write_string("<g data-backdrop-blur-bits=\"")
  write_u32_hex8(blur.sigma_px.reinterpret_as_uint(), buf)
  buf.write_string(
    "\" data-source=\"\{blur.x},\{blur.y},\{blur.w},\{blur.h}\" data-step=\"\{blur.step}\" data-opacity=\"\{blur.opacity_u16}\" data-tint=\"",
  )
  write_color_hex(blur.tint, buf)
  buf.write_string("\">")
}
