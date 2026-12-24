///|
/// P2.10 Closed-Form Analytic Springs & Presentation-Layer 2D Affine Transforms
/// (`docs/phase2-p210-spring-spec.md` v3).
///
/// Hard invariants:
/// - Zero closures, zero trait objects, zero user generics (RC rules R1/R2/R3).
/// - Completely isolated inside `ArenaColdData` / `SceneColdState` and Runtime-only entry points
///   so `examples/web_preview` dead-code-eliminates the spring pipeline (0-byte delta).
/// - `Scene.resolved_paints` stays pure logical; presented spring overrides live in sparse
///   `SpringState.candidate_paints`.
/// - All text consumers operate in `M(text_anchor) + 1.0x glyph-local` space matching NBFP v1.
#derive(Eq, Debug)
pub(all) struct SpringConfig {
  stiffness : Double
  damping : Double
  mass : Double
  eps_pos : Double
  eps_vel : Double
}

///|
pub fn SpringConfig::snappy() -> SpringConfig {
  { stiffness: 420.0, damping: 34.0, mass: 1.0, eps_pos: 0.0, eps_vel: 0.0, }
}

///|
pub fn SpringConfig::gentle() -> SpringConfig {
  { stiffness: 180.0, damping: 24.0, mass: 1.0, eps_pos: 0.0, eps_vel: 0.0, }
}

///|
pub fn SpringConfig::bouncy() -> SpringConfig {
  { stiffness: 320.0, damping: 20.0, mass: 1.0, eps_pos: 0.0, eps_vel: 0.0, }
}

///|
pub fn SpringConfig::critical(stiffness : Double) -> SpringConfig {
  let k = if stiffness.is_nan() || stiffness.is_inf() || stiffness <= 0.0 {
    300.0
  } else {
    clamp_double(stiffness, 0.01, 1_000_000.0)
  }
  {
    stiffness: k,
    damping: 2.0 * k.sqrt(),
    mass: 1.0,
    eps_pos: 0.0,
    eps_vel: 0.0,
  }
}

///|
fn clamp_double(v : Double, lo : Double, hi : Double) -> Double {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
fn is_finite_double(v : Double) -> Bool {
  !v.is_nan() && !v.is_inf()
}

///|
/// Sanitize spring parameters into finite, strictly positive, guaranteed-settling bounds
/// (`stiffness in [1e-2, 1e6]`, `mass in [1e-2, 1e4]`, damping ratio `zeta >= 0.05`, `c <= 1e6`).
pub fn SpringConfig::sanitize(self : SpringConfig) -> SpringConfig {
  let k_raw = if is_finite_double(self.stiffness) && self.stiffness > 0.0 {
    self.stiffness
  } else {
    300.0
  }
  let m_raw = if is_finite_double(self.mass) && self.mass > 0.0 {
    self.mass
  } else {
    1.0
  }
  let c_raw = if is_finite_double(self.damping) && self.damping > 0.0 {
    self.damping
  } else {
    30.0
  }
  let k = clamp_double(k_raw, 0.01, 1_000_000.0)
  let m = clamp_double(m_raw, 0.01, 10_000.0)
  // Minimum damping ratio zeta >= 0.05 guarantees finite-time UI settling (`0.1 * sqrt(k*m) <= 1e4`).
  let c_min = 0.1 * (k * m).sqrt()
  let c = clamp_double(c_raw, c_min, 1_000_000.0)
  let eps_pos = if is_finite_double(self.eps_pos) && self.eps_pos > 0.0 {
    self.eps_pos
  } else {
    0.0
  }
  let eps_vel = if is_finite_double(self.eps_vel) && self.eps_vel > 0.0 {
    self.eps_vel
  } else {
    0.0
  }
  { stiffness: k, damping: c, mass: m, eps_pos, eps_vel, }
}

///|
#derive(Eq, Debug)
pub(all) enum SpringProp {
  Bg
  BorderColor
  TextColor
  OutlineColor
  ShadowColor
  Opacity
  ShadowBlur
  ShadowOffsetX
  ShadowOffsetY
  OutlineWidth
  OutlineOffset
  TranslateX
  TranslateY
  ScaleX
  ScaleY
  Rotate
  Skew
}

///|
fn spring_prop_tag(prop : SpringProp) -> Int32 {
  match prop {
    Bg => 0
    BorderColor => 1
    TextColor => 2
    OutlineColor => 3
    ShadowColor => 4
    Opacity => 5
    ShadowBlur => 6
    ShadowOffsetX => 7
    ShadowOffsetY => 8
    OutlineWidth => 9
    OutlineOffset => 10
    TranslateX => 11
    TranslateY => 12
    ScaleX => 13
    ScaleY => 14
    Rotate => 15
    Skew => 16
  }
}

///|
fn spring_prop_is_color(prop : SpringProp) -> Bool {
  match prop {
    Bg | BorderColor | TextColor | OutlineColor | ShadowColor => true
    _ => false
  }
}

///|
fn spring_prop_is_transform(prop : SpringProp) -> Bool {
  match prop {
    TranslateX | TranslateY | ScaleX | ScaleY | Rotate | Skew => true
    _ => false
  }
}

///|
fn spring_prop_default_eps(prop : SpringProp) -> (Double, Double) {
  match prop {
    Bg | BorderColor | TextColor | OutlineColor | ShadowColor | Opacity =>
      (0.001, 0.01)
    ScaleX | ScaleY => (0.0005, 0.005)
    // A hundredth of a degree moves the end of a line of 1,000 pt by a sixth of a point.
    Rotate | Skew => (0.01, 0.1)
    TranslateX
    | TranslateY
    | ShadowBlur
    | ShadowOffsetX
    | ShadowOffsetY
    | OutlineWidth
    | OutlineOffset => (0.05, 0.5)
  }
}

///|
fn spring_effective_eps(
  prop : SpringProp,
  cfg : SpringConfig,
) -> (Double, Double) {
  let (def_p, def_v) = spring_prop_default_eps(prop)
  let ep = if is_finite_double(cfg.eps_pos) && cfg.eps_pos > 0.0 {
    cfg.eps_pos
  } else {
    def_p
  }
  let ev = if is_finite_double(cfg.eps_vel) && cfg.eps_vel > 0.0 {
    cfg.eps_vel
  } else {
    def_v
  }
  (ep, ev)
}

///|
#derive(Eq, Debug)
pub(all) enum SpringInitial {
  None
  Scalar(Double)
  Color(@nb.Color)
}

///|
#derive(Eq, Debug)
pub(all) struct SpringSpec {
  prop : SpringProp
  config : SpringConfig
  initial : SpringInitial
}

///|
pub fn SpringSpec::new(
  prop : SpringProp,
  config : SpringConfig,
  initial~ : SpringInitial = None,
) -> SpringSpec {
  { prop, config: config.sanitize(), initial, }
}

///|
/// Pure presentation-layer 2D transform. About the pivot it scales, then skews and rotates, and moves
/// last: the order of CSS. The node keeps its place in the layout.
/// Stored strictly in cold metadata (`ArenaColdData` / `SceneColdState`), never in hot `PaintStyle`.
///
/// `rotate` is in degrees clockwise. `skew` leans the top to the left by up to 80 degrees, as `skewX`
/// does. Both need a host with `host_cap_turn` and are left out for any other, in the picture
/// and for the pointer. `max_turn_depth` nodes inside each other can have them.
///
/// Glyphs keep their own size, which suits a button that dips when pressed. With `zooms_text` they
/// are drawn as much larger as the rest: a zoomed page. Text is still laid out once, at its own size.
#derive(Eq, Debug)
pub(all) struct TransformStyle {
  translate_x_pt : Float
  translate_y_pt : Float
  scale_x : Float
  scale_y : Float
  pivot_x : Float
  pivot_y : Float
  rotate : Float
  skew : Float
  zooms_text : Bool
}

///|
pub fn TransformStyle::default() -> TransformStyle {
  {
    translate_x_pt: 0.0,
    translate_y_pt: 0.0,
    scale_x: 1.0,
    scale_y: 1.0,
    pivot_x: 0.5,
    pivot_y: 0.5,
    rotate: 0.0,
    skew: 0.0,
    zooms_text: false,
  }
}

///|
/// The smallest scale one node's transform can have.
pub let min_node_scale : Double = 0.001

///|
fn sanitize_local_scale_f(v : Float) -> Float {
  let clean = @nb.sanitize_float(v)
  if clean < 0.001 {
    0.001
  } else {
    clean
  }
}

///|
fn sanitize_local_scale_d(v : Double) -> Double {
  if !is_finite_double(v) || v < min_node_scale {
    min_node_scale
  } else {
    v
  }
}

///|
fn sanitize_pivot_f(v : Float) -> Float {
  let clean = @nb.sanitize_float(v)
  if clean < 0.0 {
    0.0
  } else if clean > 1.0 {
    1.0
  } else {
    clean
  }
}

///|
pub fn TransformStyle::sanitize(self : TransformStyle) -> TransformStyle {
  {
    translate_x_pt: canonical_float(self.translate_x_pt),
    translate_y_pt: canonical_float(self.translate_y_pt),
    scale_x: sanitize_local_scale_f(self.scale_x),
    scale_y: sanitize_local_scale_f(self.scale_y),
    pivot_x: sanitize_pivot_f(self.pivot_x),
    pivot_y: sanitize_pivot_f(self.pivot_y),
    rotate: canonical_float(self.rotate),
    skew: sanitize_skew_f(self.skew),
    zooms_text: self.zooms_text,
  }
}

///|
fn sanitize_skew_f(degrees : Float) -> Float {
  canonical_float(degrees).clamp(min=-80.0, max=80.0)
}

///|
pub fn TransformStyle::is_identity(self : TransformStyle) -> Bool {
  self.translate_x_pt == 0.0 &&
  self.translate_y_pt == 0.0 &&
  self.scale_x == 1.0 &&
  self.scale_y == 1.0 &&
  self.rotate == 0.0 &&
  self.skew == 0.0
}

///|
/// Whether a node with this transform and these `deltas` is as one without. A zoom never is, not
/// even at 1: springs start from it, and what it holds can be moved into view.
fn TransformStyle::is_absent(
  self : TransformStyle,
  deltas : Array[TransformDelta],
) -> Bool {
  self.is_identity() && !self.zooms_text && deltas.is_empty()
}

///|
let xform_patch_tx : UInt32 = 1U

///|
let xform_patch_ty : UInt32 = 2U

///|
let xform_patch_sx : UInt32 = 4U

///|
let xform_patch_sy : UInt32 = 8U

///|
let xform_patch_rotate : UInt32 = 16U

///|
let xform_patch_skew : UInt32 = 32U

///|
/// State-reactive transform patch (excludes `pivot` to prevent mid-scale pivot jumps).
#derive(Eq, Debug)
pub(all) struct TransformPatch {
  fields : UInt32
  translate_x_pt : Float
  translate_y_pt : Float
  scale_x : Float
  scale_y : Float
  rotate : Float
  skew : Float
}

///|
pub fn TransformPatch::new() -> TransformPatch {
  {
    fields: 0U,
    translate_x_pt: 0.0,
    translate_y_pt: 0.0,
    scale_x: 1.0,
    scale_y: 1.0,
    rotate: 0.0,
    skew: 0.0,
  }
}

///|
pub fn transform_patch() -> TransformPatch {
  TransformPatch::new()
}

///|
pub fn TransformPatch::translate(
  self : TransformPatch,
  dx_pt : Float,
  dy_pt : Float,
) -> TransformPatch {
  {
    ..self,
    fields: self.fields | xform_patch_tx | xform_patch_ty,
    translate_x_pt: canonical_float(dx_pt),
    translate_y_pt: canonical_float(dy_pt),
  }
}

///|
pub fn TransformPatch::scale(
  self : TransformPatch,
  sx : Float,
  sy : Float,
) -> TransformPatch {
  {
    ..self,
    fields: self.fields | xform_patch_sx | xform_patch_sy,
    scale_x: sanitize_local_scale_f(sx),
    scale_y: sanitize_local_scale_f(sy),
  }
}

///|
pub fn TransformPatch::scale_uniform(
  self : TransformPatch,
  s : Float,
) -> TransformPatch {
  self.scale(s, s)
}

///|
pub fn TransformPatch::rotate(
  self : TransformPatch,
  degrees : Float,
) -> TransformPatch {
  {
    ..self,
    fields: self.fields | xform_patch_rotate,
    rotate: canonical_float(degrees),
  }
}

///|
pub fn TransformPatch::skew(
  self : TransformPatch,
  degrees : Float,
) -> TransformPatch {
  {
    ..self,
    fields: self.fields | xform_patch_skew,
    skew: sanitize_skew_f(degrees),
  }
}

///|
#derive(Eq, Debug)
pub(all) struct TransformDelta {
  mask : StateMask
  patch : TransformPatch
}

///|
fn resolve_transform_style(
  base : TransformStyle,
  deltas : Array[TransformDelta],
  state_mask : UInt32,
) -> TransformStyle {
  let clean_base = base.sanitize()
  let mut tx = clean_base.translate_x_pt
  let mut ty = clean_base.translate_y_pt
  let mut sx = clean_base.scale_x
  let mut sy = clean_base.scale_y
  let mut rotate = clean_base.rotate
  let mut skew = clean_base.skew
  for d in deltas {
    if (state_mask & d.mask.0) == d.mask.0 {
      let f = d.patch.fields
      if (f & xform_patch_tx) != 0U {
        tx = canonical_float(d.patch.translate_x_pt)
      }
      if (f & xform_patch_ty) != 0U {
        ty = canonical_float(d.patch.translate_y_pt)
      }
      if (f & xform_patch_sx) != 0U {
        sx = sanitize_local_scale_f(d.patch.scale_x)
      }
      if (f & xform_patch_sy) != 0U {
        sy = sanitize_local_scale_f(d.patch.scale_y)
      }
      if (f & xform_patch_rotate) != 0U {
        rotate = canonical_float(d.patch.rotate)
      }
      if (f & xform_patch_skew) != 0U {
        skew = sanitize_skew_f(d.patch.skew)
      }
    }
  }
  {
    ..clean_base,
    translate_x_pt: tx,
    translate_y_pt: ty,
    scale_x: sx,
    scale_y: sy,
    rotate,
    skew,
  }
}

///|
/// Axis-aligned 2D affine transform mapping layout `pt` coordinates into presented `pt` coordinates,
/// or into those of the turned group it is in (`turn.mbt`).
/// `sx` and `sy` are strictly positive and finite (local floor `>= 0.001` applies per node;
/// nested compositions remain strictly positive finite). `text` is how much larger than laid out
/// glyphs are drawn: the product of the scales around them that zoom text.
#derive(Eq, Debug)
pub(all) struct Affine2D {
  tx : Double
  ty : Double
  sx : Double
  sy : Double
  text : Double
}

///|
pub fn Affine2D::identity() -> Affine2D {
  { tx: 0.0, ty: 0.0, sx: 1.0, sy: 1.0, text: 1.0, }
}

///|
/// What everything without a transform around it is mapped by.
let laid_out : Affine2D = Affine2D::identity()

///|
pub fn Affine2D::is_identity(self : Affine2D) -> Bool {
  self.tx == 0.0 &&
  self.ty == 0.0 &&
  self.sx == 1.0 &&
  self.sy == 1.0 &&
  self.text == 1.0
}

///|
pub fn Affine2D::map_point(
  self : Affine2D,
  x : Double,
  y : Double,
) -> (Double, Double) {
  (self.tx + self.sx * x, self.ty + self.sy * y)
}

///|
pub fn Affine2D::map_rect_d(
  self : Affine2D,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> (Double, Double, Double, Double) {
  let x0 = self.tx + self.sx * x
  let y0 = self.ty + self.sy * y
  let x1 = self.tx + self.sx * (x + w)
  let y1 = self.ty + self.sy * (y + h)
  (
    x0,
    y0,
    if x1 > x0 {
      x1 - x0
    } else {
      0.0
    },
    if y1 > y0 {
      y1 - y0
    } else {
      0.0
    },
  )
}

///|
pub fn Affine2D::map_rect(self : Affine2D, r : @nb.Rect) -> @nb.Rect {
  let (x, y, w, h) = self.map_rect_d(
    r.x.to_double(),
    r.y.to_double(),
    r.w.to_double(),
    r.h.to_double(),
  )
  @nb.Rect::new(
    Float::from_double(x),
    Float::from_double(y),
    Float::from_double(w),
    Float::from_double(h),
  )
}

///|
/// Compose parent accumulated transform `parent` with a node's local transform `local_xf`
/// around its layout-space pivot `(ox + piv_x * w, oy + piv_y * h)`.
pub fn compose_node_affine(
  parent : Affine2D,
  ox : Double,
  oy : Double,
  w : Double,
  h : Double,
  local_xf : TransformStyle,
) -> Affine2D {
  if local_xf.is_identity() {
    return parent
  }
  let lsx = sanitize_local_scale_d(local_xf.scale_x.to_double())
  let lsy = sanitize_local_scale_d(local_xf.scale_y.to_double())
  let dx = sanitize_double(local_xf.translate_x_pt.to_double())
  let dy = sanitize_double(local_xf.translate_y_pt.to_double())
  let px = ox + sanitize_pivot_f(local_xf.pivot_x).to_double() * w
  let py = oy + sanitize_pivot_f(local_xf.pivot_y).to_double() * h
  let ltx = px + dx - lsx * px
  let lty = py + dy - lsy * py
  let msx = parent.sx * lsx
  let msy = parent.sy * lsy
  let mtx = parent.tx + parent.sx * ltx
  let mty = parent.ty + parent.sy * lty
  if is_finite_double(msx) &&
    is_finite_double(msy) &&
    is_finite_double(mtx) &&
    is_finite_double(mty) &&
    msx > 0.0 &&
    msy > 0.0 {
    let text = if local_xf.zooms_text {
      parent.text * lsx.min(lsy)
    } else {
      parent.text
    }
    { tx: mtx, ty: mty, sx: msx, sy: msy, text, }
  } else {
    parent
  }
}

///|
/// Exact discriminant-signed closed-form spring ODE evaluation (`docs/phase2-p210-spring-spec.md` §2.3).
/// Returns `(x(t), v(t))` in pure `Double` with zero dt integration and zero branch dead-band.
pub fn spring_eval_scalar(
  x0 : Double,
  v0 : Double,
  target : Double,
  config : SpringConfig,
  dt_ns : UInt64,
) -> (Double, Double) {
  if !is_finite_double(x0) || !is_finite_double(v0) || !is_finite_double(target) {
    let safe_t = if is_finite_double(target) { target } else { 0.0 }
    return (safe_t, 0.0)
  }
  if dt_ns == 0UL {
    return (x0, v0)
  }
  let cfg = config.sanitize()
  let t = dt_ns.to_double() * 1.0e-9
  let d0 = x0 - target
  let w0_sq = cfg.stiffness / cfg.mass
  let gamma = cfg.damping / (2.0 * cfg.mass)
  let disc = gamma * gamma - w0_sq

  let (d_t, v_t) = if disc < 0.0 {
    // Underdamped: smooth cos / sinc evaluation down to disc -> 0-.
    let gt = gamma * t
    if gt > 700.0 {
      (0.0, 0.0)
    } else {
      let wd = (-disc).sqrt()
      let u = wd * t
      let (s, c) = sin_cos(u)
      let sinc = if u.abs() < 1.0e-4 {
        let u2 = u * u
        1.0 - u2 / 6.0 + u2 * u2 / 120.0
      } else {
        s / u
      }
      let s_term = t * sinc
      let e = @math.exp(-gt)
      let d_val = e * (d0 * c + (v0 + gamma * d0) * s_term)
      let v_val = e * (v0 * c - (gamma * v0 + w0_sq * d0) * s_term)
      (d_val, v_val)
    }
  } else if disc == 0.0 {
    // Exact repeated root (critical damping).
    let gt = gamma * t
    if gt > 700.0 {
      (0.0, 0.0)
    } else {
      let e = @math.exp(-gt)
      let d_val = e * (d0 + (v0 + gamma * d0) * t)
      let v_val = e * (v0 - (gamma * v0 + w0_sq * d0) * t)
      (d_val, v_val)
    }
  } else {
    // Overdamped: cancellation-free rationalized slow root + @math.expm1.
    let s = disc.sqrt()
    let r2 = -(gamma + s)
    let r1 = -w0_sq / (gamma + s)
    let nr1_t = -r1 * t
    if nr1_t > 700.0 {
      (0.0, 0.0)
    } else {
      let e1 = @math.exp(r1 * t)
      let two_s = 2.0 * s
      let u = two_s * t
      if u > 700.0 {
        // Fast mode completely decayed (E = 1/(2s)); use exact 2s + r2 = r1 to eliminate velocity cancellation.
        let d_val = e1 * (d0 + (v0 - r1 * d0) / two_s)
        let v_val = e1 * ((r1 * v0 - w0_sq * d0) / two_s)
        (d_val, v_val)
      } else {
        let e_factor = if u < 1.0e-7 {
          t * (1.0 - 0.5 * u + u * u / 6.0)
        } else {
          -@math.expm1(-u) / two_s
        }
        let d_val = e1 * (d0 + (v0 - r1 * d0) * e_factor)
        let v_val = e1 * (v0 + (r2 * v0 - w0_sq * d0) * e_factor)
        (d_val, v_val)
      }
    }
  }
  let x_out = target + d_t
  if is_finite_double(x_out) && is_finite_double(v_t) {
    (x_out, v_t)
  } else {
    (target, 0.0)
  }
}

///|
/// Sine and cosine for the phase of a spring, with fdlibm's kernels. `@math` reduces angles of any
/// size and that code is 4 KB in every app. Here the reduction is exact up to 2^20 quarter turns,
/// about 260,000 swings; past that the phase drifts, the result stays within the unit circle.
fn sin_cos(u : Double) -> (Double, Double) {
  let k = (u * 0.6366197723675814).round()
  let r = u - k * 1.57079632673412561417 - k * 6.07710050650619224932e-11
  // Only a phase beyond any precision leaves the quarter.
  let r = clamp_double(r, -0.79, 0.79)
  let z = r * r
  let s = r +
    r *
    z *
    (
      -1.66666666666666324348e-01 +
      z *
      (
        8.33333333332248946124e-03 +
        z *
        (
          -1.98412698298579493134e-04 +
          z *
          (
            2.75573137070700676789e-06 +
            z * (-2.50507602534068634195e-08 + z * 1.58969099521155010221e-10)
          )
        )
      )
    )
  let c = 1.0 -
    0.5 * z +
    z *
    z *
    (
      4.16666666666666019037e-02 +
      z *
      (
        -1.38888888888741095749e-03 +
        z *
        (
          2.48015872894767294178e-05 +
          z *
          (
            -2.75573143513906633035e-07 +
            z * (2.08757232129817482790e-09 + z * -1.13596475577881948265e-11)
          )
        )
      )
    )
  match (k - 4.0 * (k / 4.0).floor()).to_int() {
    0 => (s, c)
    1 => (c, -s)
    2 => (-s, -c)
    _ => (-c, s)
  }
}

///|
fn srgb_unit_to_linear(u : Double) -> Double {
  let c = clamp_double(u, 0.0, 1.0)
  if c <= 0.04045 {
    c / 12.92
  } else {
    // `exp` is linked for springs already; `pow` would add 2 KB to every app.
    @math.exp(2.4 * @math.ln((c + 0.055) / 1.055))
  }
}

///|
fn linear_unit_to_srgb(l : Double) -> Double {
  let c = clamp_double(l, 0.0, 1.0)
  if c <= 0.0031308 {
    c * 12.92
  } else {
    1.055 * @math.exp(@math.ln(c) / 2.4) - 0.055
  }
}

///|
fn color_to_linear_premul(c : @nb.Color) -> (Double, Double, Double, Double) {
  let a = c.a().to_double() / 255.0
  let r = srgb_unit_to_linear(c.r().to_double() / 255.0) * a
  let g = srgb_unit_to_linear(c.g().to_double() / 255.0) * a
  let b = srgb_unit_to_linear(c.b().to_double() / 255.0) * a
  (r, g, b, a)
}

///|
fn double_unit_to_u8(u : Double) -> Int32 {
  let scaled = (clamp_double(u, 0.0, 1.0) * 255.0).round().to_int()
  scaled.clamp(min=0, max=255)
}

///|
/// Decode intermediate linear premultiplied `(r_pm, g_pm, b_pm, a)` back into sRGB `@nb.Color`.
/// Divides by raw positive `a` BEFORE clamping output alpha so `a > 1.0` overshoot preserves hue.
fn linear_premul_to_color(
  r_pm : Double,
  g_pm : Double,
  b_pm : Double,
  a_raw : Double,
) -> @nb.Color {
  if !is_finite_double(a_raw) || a_raw <= 1.0e-6 {
    return @nb.Color::transparent()
  }
  let r_lin = clamp_double(r_pm / a_raw, 0.0, 1.0)
  let g_lin = clamp_double(g_pm / a_raw, 0.0, 1.0)
  let b_lin = clamp_double(b_pm / a_raw, 0.0, 1.0)
  let r_u8 = double_unit_to_u8(linear_unit_to_srgb(r_lin))
  let g_u8 = double_unit_to_u8(linear_unit_to_srgb(g_lin))
  let b_u8 = double_unit_to_u8(linear_unit_to_srgb(b_lin))
  let a_u8 = double_unit_to_u8(clamp_double(a_raw, 0.0, 1.0))
  @nb.Color::rgba(r_u8, g_u8, b_u8, a_u8)
}

///|
priv struct ArenaSpringData {
  transform_base : Map[Int32, TransformStyle]
  transform_deltas : Map[Int32, Array[TransformDelta]]
  spring_start : Map[Int32, Int32]
  spring_len : Map[Int32, Int32]
  spring_specs : Array[SpringSpec]
}

///|
fn ArenaColdData::ensure_spring_data(self : ArenaColdData) -> ArenaSpringData {
  match self.spring_data {
    Some(sd) => sd
    None => {
      let sd : ArenaSpringData = {
        transform_base: Map([]),
        transform_deltas: Map([]),
        spring_start: Map([]),
        spring_len: Map([]),
        spring_specs: [],
      }
      self.spring_data = Some(sd)
      sd
    }
  }
}

///|
/// Attach a cold presentation `TransformStyle` and state `TransformDelta`s to a node in `FrameArena`.
/// Never touches hot `FrameArena` arrays or `PaintStyle`.
pub fn FrameArena::set_transform(
  self : FrameArena,
  node_idx : Int32,
  style : TransformStyle,
  deltas : Array[TransformDelta],
) -> Unit {
  if node_idx < 0 || node_idx >= self.kinds.length() {
    return
  }
  let clean_style = style.sanitize()
  if clean_style.is_absent(deltas) {
    return
  }
  let sd = self.ensure_cold().ensure_spring_data()
  sd.transform_base[node_idx] = clean_style
  if !deltas.is_empty() {
    let copied : Array[TransformDelta] = Array(capacity=deltas.length())
    for d in deltas {
      copied.push(d)
    }
    sd.transform_deltas[node_idx] = copied
  }
}

///|
/// Attach cold `SpringSpec` declarations to a node in `FrameArena` (last-wins deduplication per prop).
pub fn FrameArena::set_springs(
  self : FrameArena,
  node_idx : Int32,
  specs : Array[SpringSpec],
) -> Unit {
  if node_idx < 0 || node_idx >= self.kinds.length() || specs.is_empty() {
    return
  }
  // Last-wins deduplication per SpringProp
  let dedup : Array[SpringSpec] = []
  for i = 0; i < specs.length(); i = i + 1 {
    let s = specs[i]
    let tag = spring_prop_tag(s.prop)
    let mut replaced = false
    for j = 0; j < dedup.length(); j = j + 1 {
      if spring_prop_tag(dedup[j].prop) == tag {
        dedup[j] = {
          prop: s.prop,
          config: s.config.sanitize(),
          initial: s.initial,
        }
        replaced = true
        break
      }
    }
    if !replaced {
      dedup.push({
        prop: s.prop,
        config: s.config.sanitize(),
        initial: s.initial,
      })
    }
  }
  let sd = self.ensure_cold().ensure_spring_data()
  let start = sd.spring_specs.length()
  for s in dedup {
    sd.spring_specs.push(s)
  }
  sd.spring_start[node_idx] = start
  sd.spring_len[node_idx] = dedup.length()
}
