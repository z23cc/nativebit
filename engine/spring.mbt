///|
/// P2.10 Closed-Form Analytic Springs & Presentation-Layer 2D Affine Transforms
/// (`docs/phase2-p210-spring-spec.md` v3).
///
/// Hard invariants:
/// - Zero closures, zero trait objects, zero user generics (RC rules R1/R2/R3).
/// - Completely isolated inside `ArenaColdData` / `SceneColdState` and Runtime-only entry points
///   so `examples/web_preview.wasm` dead-code-eliminates this entire file (0-byte delta).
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
    TranslateX | TranslateY | ScaleX | ScaleY => true
    _ => false
  }
}

///|
fn spring_prop_default_eps(prop : SpringProp) -> (Double, Double) {
  match prop {
    Bg | BorderColor | TextColor | OutlineColor | ShadowColor | Opacity =>
      (0.001, 0.01)
    ScaleX | ScaleY => (0.0005, 0.005)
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
/// Pure presentation-layer 2D axis-aligned transform (translation + scale around pivot, no rotation).
/// Stored strictly in cold metadata (`ArenaColdData` / `SceneColdState`), never in hot `PaintStyle`.
#derive(Eq, Debug)
pub(all) struct TransformStyle {
  translate_x_pt : Float
  translate_y_pt : Float
  scale_x : Float
  scale_y : Float
  pivot_x : Float
  pivot_y : Float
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
  }
}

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
  if !is_finite_double(v) || v < 0.001 {
    0.001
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
  }
}

///|
pub fn TransformStyle::is_identity(self : TransformStyle) -> Bool {
  self.translate_x_pt == 0.0 &&
  self.translate_y_pt == 0.0 &&
  self.scale_x == 1.0 &&
  self.scale_y == 1.0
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
/// State-reactive transform patch (excludes `pivot` to prevent mid-scale pivot jumps).
#derive(Eq, Debug)
pub(all) struct TransformPatch {
  fields : UInt32
  translate_x_pt : Float
  translate_y_pt : Float
  scale_x : Float
  scale_y : Float
}

///|
pub fn TransformPatch::new() -> TransformPatch {
  {
    fields: 0U,
    translate_x_pt: 0.0,
    translate_y_pt: 0.0,
    scale_x: 1.0,
    scale_y: 1.0,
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
    }
  }
  {
    translate_x_pt: tx,
    translate_y_pt: ty,
    scale_x: sx,
    scale_y: sy,
    pivot_x: clean_base.pivot_x,
    pivot_y: clean_base.pivot_y,
  }
}

///|
/// Axis-aligned 2D affine transform mapping layout `pt` coordinates into presented `pt` coordinates.
/// `sx` and `sy` are strictly positive and finite (local floor `>= 0.001` applies per node;
/// nested compositions remain strictly positive finite).
#derive(Eq, Debug)
pub(all) struct Affine2D {
  tx : Double
  ty : Double
  sx : Double
  sy : Double
}

///|
pub fn Affine2D::identity() -> Affine2D {
  { tx: 0.0, ty: 0.0, sx: 1.0, sy: 1.0, }
}

///|
pub fn Affine2D::is_identity(self : Affine2D) -> Bool {
  self.tx == 0.0 && self.ty == 0.0 && self.sx == 1.0 && self.sy == 1.0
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
    { tx: mtx, ty: mty, sx: msx, sy: msy, }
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
      let sinc = if u.abs() < 1.0e-4 {
        let u2 = u * u
        1.0 - u2 / 6.0 + u2 * u2 / 120.0
      } else {
        @math.sin(u) / u
      }
      let c = @math.cos(u)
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
fn srgb_unit_to_linear(u : Double) -> Double {
  let c = clamp_double(u, 0.0, 1.0)
  if c <= 0.04045 {
    c / 12.92
  } else {
    @math.pow((c + 0.055) / 1.055, 2.4)
  }
}

///|
fn linear_unit_to_srgb(l : Double) -> Double {
  let c = clamp_double(l, 0.0, 1.0)
  if c <= 0.0031308 {
    c * 12.92
  } else {
    1.055 * @math.pow(c, 1.0 / 2.4) - 0.055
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
  if clean_style.is_identity() && deltas.is_empty() {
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

///|
priv enum SpringPhase {
  Running
  TerminalAwaitingAccept
}

///|
priv struct SpringChannel {
  id : StableId
  prop : SpringProp
  mut config : SpringConfig
  is_color : Bool
  // Flat 20-element Double buffer:
  // [0..4)=x0, [4..8)=v0, [8..12)=target, [12..16)=cur_x, [16..20)=cur_v
  buf : FixedArray[Double]
  mut initial_color : @nb.Color
  mut target_color : @nb.Color
  mut t0_ns : UInt64
  mut phase : SpringPhase
}

///|
priv struct SpringState {
  last_seen_gen : Array[UInt32]
  exit_done_dispatched : Map[UInt64, Bool]
  mut hover_latched_owner : StableId
  mut hover_latched_region : @nb.Rect?
  mut hover_latched_logical_rect : @nb.Rect?
  base_xforms : Map[UInt64, TransformStyle]
  xform_deltas : Map[UInt64, Array[TransformDelta]]
  specs : Map[UInt64, Array[SpringSpec]]
  prev_logical_paint : Map[UInt64, PaintProps]
  prev_logical_xform : Map[UInt64, TransformStyle]
  channels : Array[SpringChannel]
  channel_index : Map[(UInt64, Int32), Int32]
  candidate_paints : Map[UInt64, PaintProps]
  candidate_local_xforms : Map[UInt64, TransformStyle]
  accepted_local_xforms : Map[UInt64, TransformStyle]
  accepted_extra_presented_rects : Map[UInt64, @nb.Rect]
  accepted_animating_xform_ids : Map[UInt64, Bool]
  submitted_terminal_keys : Array[(UInt64, Int32)]
}

///|
fn SpringState::new() -> SpringState {
  {
    last_seen_gen: [],
    exit_done_dispatched: Map([]),
    hover_latched_owner: StableId::invalid(),
    hover_latched_region: None,
    hover_latched_logical_rect: None,
    base_xforms: Map([]),
    xform_deltas: Map([]),
    specs: Map([]),
    prev_logical_paint: Map([]),
    prev_logical_xform: Map([]),
    channels: [],
    channel_index: Map([]),
    candidate_paints: Map([]),
    candidate_local_xforms: Map([]),
    accepted_local_xforms: Map([]),
    accepted_extra_presented_rects: Map([]),
    accepted_animating_xform_ids: Map([]),
    submitted_terminal_keys: [],
  }
}

///|
fn SceneColdState::ensure_springs(self : SceneColdState) -> SpringState {
  match self.springs {
    Some(s) => s
    None => {
      let s = SpringState::new()
      self.springs = Some(s)
      s
    }
  }
}

///|
fn SpringState::remove_channel_by_key(
  self : SpringState,
  key : (UInt64, Int32),
) -> Unit {
  match self.channel_index.get(key) {
    Some(idx) => {
      let last_idx = self.channels.length() - 1
      self.channel_index.remove(key)
      if idx != last_idx {
        let moved = self.channels[last_idx]
        self.channels[idx] = moved
        let moved_key = (pack_stable_id(moved.id), spring_prop_tag(moved.prop))
        self.channel_index[moved_key] = idx
      }
      let _ = self.channels.pop()
    }
    None => ()
  }
}

///|
fn SpringState::prune_dead_channels(self : SpringState, scene : Scene) -> Unit {
  let mut i = 0
  while i < self.channels.length() {
    let ch = self.channels[i]
    if !scene.is_valid(ch.id) {
      let key = (pack_stable_id(ch.id), spring_prop_tag(ch.prop))
      self.remove_channel_by_key(key)
    } else {
      i = i + 1
    }
  }
}

///|
fn unpack_stable_id(pk : UInt64) -> StableId {
  let idx = (pk & 0xFFFFFFFFUL).to_uint().reinterpret_as_int()
  let gen = (pk >> 32).to_uint()
  { idx, gen, }
}

///|
/// Runtime-only post-reconcile spring/transform synchronization (never reachable from `web_preview.wasm`).
/// - Always sweeps `exit_done_dispatched` (even when 0 springs exist, preventing zero-spring leaks).
/// - Clears stale latched hover owner if destroyed/inert/disabled.
/// - Copies per-node cold transforms and spring specs from `ArenaSpringData` into `SpringState`.
pub fn Scene::sync_springs_after_reconcile(
  self : Scene,
  arena : FrameArena,
) -> Unit {
  let sd_opt = match arena.cold {
    Some(ac) => ac.spring_data
    None => None
  }
  let has_arena_data = match sd_opt {
    Some(sd) =>
      !sd.transform_base.is_empty() ||
      !sd.transform_deltas.is_empty() ||
      !sd.spring_start.is_empty()
    None => false
  }
  if !has_arena_data {
    match self.cold {
      Some(scold) =>
        match scold.springs {
          Some(st) => {
            self.sweep_spring_reconcile_invariants(st)
            st.base_xforms.clear()
            st.xform_deltas.clear()
            st.specs.clear()
            st.prune_dead_channels(self)
          }
          None => ()
        }
      None => ()
    }
    self.sync_ext_after_reconcile(arena)
    return
  }

  let st = self.ensure_cold().ensure_springs()
  self.sweep_spring_reconcile_invariants(st)
  st.base_xforms.clear()
  st.xform_deltas.clear()
  st.specs.clear()

  if arena.root >= 0 && self.is_valid(self.root) {
    match sd_opt {
      Some(sd) =>
        self.sync_springs_walk(arena, sd, st, arena.root, self.root.idx)
      None => ()
    }
  }
  st.prune_dead_channels(self)
  self.sync_ext_after_reconcile(arena)
}

///|
/// Convenience helper for callers/tests running reconcile + P2.10 spring sync together.
pub fn Scene::reconcile_with_springs(self : Scene, arena : FrameArena) -> Unit {
  self.reconcile(arena)
  self.sync_springs_after_reconcile(arena)
}

///|
fn Scene::sweep_spring_reconcile_invariants(
  self : Scene,
  st : SpringState,
) -> Unit {
  // 1. Always sweep `exit_done_dispatched` for dead or non-Exiting layers.
  let stale_exits : Array[UInt64] = []
  for pk, _ in st.exit_done_dispatched {
    let id = unpack_stable_id(pk)
    if !self.is_valid(id) {
      stale_exits.push(pk)
    } else {
      let li = self.layer_index_of(id)
      if li <= 0 || !self.is_layer_idx_exiting(li) {
        stale_exits.push(pk)
      }
    }
  }
  for pk in stale_exits {
    st.exit_done_dispatched.remove(pk)
  }

  // 2. Clear stale latched hover owner if destroyed or disabled/inert.
  if st.hover_latched_owner.is_present() &&
    (
      !self.is_valid(st.hover_latched_owner) ||
      !self.is_node_interactive_in_stack(st.hover_latched_owner) ||
      (self.control_flags[st.hover_latched_owner.idx] & ctrl_disabled) != 0U
    ) {
    self.clear_hover_latch_state(st)
  }
}

///|
fn Scene::sync_springs_walk(
  self : Scene,
  arena : FrameArena,
  sd : ArenaSpringData,
  st : SpringState,
  arena_idx : Int32,
  slot : Int32,
) -> Unit {
  let id : StableId = { idx: slot, gen: self.slot_gen[slot], }
  let pk = pack_stable_id(id)
  if sd.transform_base.get(arena_idx) is Some(xf) {
    st.base_xforms[pk] = xf
  }
  if sd.transform_deltas.get(arena_idx) is Some(ds) {
    st.xform_deltas[pk] = ds
  }
  if sd.spring_start.get(arena_idx) is Some(start) &&
    sd.spring_len.get(arena_idx) is Some(len) &&
    len > 0 {
    let arr : Array[SpringSpec] = Array(capacity=len)
    for i = 0; i < len; i = i + 1 {
      arr.push(sd.spring_specs[start + i])
    }
    st.specs[pk] = arr
  }
  let mut ac_child = arena.first_child[arena_idx]
  let mut sc_child = self.first_child[slot]
  while ac_child >= 0 && sc_child >= 0 {
    self.sync_springs_walk(arena, sd, st, ac_child, sc_child)
    ac_child = arena.next_sibling[ac_child]
    sc_child = self.next_sibling[sc_child]
  }
}

///|
fn Scene::refresh_last_seen_gen(self : Scene, st : SpringState) -> Unit {
  let n = self.alive.length()
  while st.last_seen_gen.length() < n {
    st.last_seen_gen.push(0U)
  }
  for s = 0; s < n; s = s + 1 {
    if self.alive[s] {
      st.last_seen_gen[s] = self.slot_gen[s]
    } else {
      st.last_seen_gen[s] = 0U
    }
  }
}

///|
fn Scene::is_newly_mounted_slot(
  self : Scene,
  st : SpringState,
  slot : Int32,
) -> Bool {
  slot >= st.last_seen_gen.length() ||
  st.last_seen_gen[slot] != self.slot_gen[slot]
}

///|
/// Compute the true logical `PaintProps` for `slot`, resolving unpatched `TextColor` to
/// `self.text_styles[slot].color` so TextColor springs start/end at the real text color.
fn Scene::effective_logical_paint(self : Scene, slot : Int32) -> PaintProps {
  let rp = self.resolved_paints[slot]
  if (self.kinds[slot] is Text || self.slot_has_icon(slot)) &&
    !rp.has_text_color {
    { ..rp, text_color: self.text_styles[slot].color, }
  } else {
    rp
  }
}

///|
fn Scene::effective_logical_xform(
  self : Scene,
  st : SpringState,
  slot : Int32,
  pk : UInt64,
) -> TransformStyle {
  let base = match st.base_xforms.get(pk) {
    Some(xf) => xf
    None => TransformStyle::default()
  }
  match st.xform_deltas.get(pk) {
    Some(deltas) =>
      resolve_transform_style(base, deltas, self.compute_slot_state_mask(slot))
    None => base.sanitize()
  }
}

///|
fn extract_scalar_prop(
  prop : SpringProp,
  paint : PaintProps,
  xform : TransformStyle,
) -> Double {
  match prop {
    Opacity => paint.opacity.to_double()
    ShadowBlur => paint.shadow_blur_pt.to_double()
    ShadowOffsetX => paint.shadow_offset_x_pt.to_double()
    ShadowOffsetY => paint.shadow_offset_y_pt.to_double()
    OutlineWidth => paint.outline_width_pt.to_double()
    OutlineOffset => paint.outline_offset_pt.to_double()
    TranslateX => xform.translate_x_pt.to_double()
    TranslateY => xform.translate_y_pt.to_double()
    ScaleX => xform.scale_x.to_double()
    ScaleY => xform.scale_y.to_double()
    _ => 0.0
  }
}

///|
fn extract_color_prop(prop : SpringProp, paint : PaintProps) -> @nb.Color {
  match prop {
    Bg => paint.bg
    BorderColor => paint.border_color
    TextColor => paint.text_color
    OutlineColor => paint.outline_color
    ShadowColor => paint.shadow_color
    _ => @nb.Color::transparent()
  }
}

///|
fn make_scalar_channel(
  id : StableId,
  prop : SpringProp,
  config : SpringConfig,
  x0 : Double,
  v0 : Double,
  target : Double,
  t0_ns : UInt64,
) -> SpringChannel {
  let buf = FixedArray::make(20, 0.0)
  buf[0] = x0
  buf[4] = v0
  buf[8] = target
  buf[12] = x0
  buf[16] = v0
  {
    id,
    prop,
    config,
    is_color: false,
    buf,
    initial_color: @nb.Color::transparent(),
    target_color: @nb.Color::transparent(),
    t0_ns,
    phase: Running,
  }
}

///|
fn make_color_channel(
  id : StableId,
  prop : SpringProp,
  config : SpringConfig,
  init_c : @nb.Color,
  target_c : @nb.Color,
  t0_ns : UInt64,
) -> SpringChannel {
  let (r0, g0, b0, a0) = color_to_linear_premul(init_c)
  let (rt, gt, bt, at) = color_to_linear_premul(target_c)
  let buf = FixedArray::make(20, 0.0)
  buf[0] = r0
  buf[1] = g0
  buf[2] = b0
  buf[3] = a0
  buf[8] = rt
  buf[9] = gt
  buf[10] = bt
  buf[11] = at
  buf[12] = r0
  buf[13] = g0
  buf[14] = b0
  buf[15] = a0
  {
    id,
    prop,
    config,
    is_color: true,
    buf,
    initial_color: init_c,
    target_color: target_c,
    t0_ns,
    phase: Running,
  }
}

///|
fn sample_channel_raw(ch : SpringChannel, now_ns : UInt64) -> Unit {
  if ch.phase is TerminalAwaitingAccept {
    let comps = if ch.is_color { 4 } else { 1 }
    for i = 0; i < comps; i = i + 1 {
      ch.buf[12 + i] = ch.buf[8 + i]
      ch.buf[16 + i] = 0.0
    }
    return
  }
  let dt_ns = if now_ns >= ch.t0_ns { now_ns - ch.t0_ns } else { 0UL }
  let comps = if ch.is_color { 4 } else { 1 }
  for i = 0; i < comps; i = i + 1 {
    let (x, v) = spring_eval_scalar(
      ch.buf[i],
      ch.buf[4 + i],
      ch.buf[8 + i],
      ch.config,
      dt_ns,
    )
    ch.buf[12 + i] = x
    ch.buf[16 + i] = v
  }
}

///|
fn channel_within_eps(ch : SpringChannel) -> Bool {
  let (ep, ev) = spring_effective_eps(ch.prop, ch.config)
  let comps = if ch.is_color { 4 } else { 1 }
  for i = 0; i < comps; i = i + 1 {
    if (ch.buf[12 + i] - ch.buf[8 + i]).abs() > ep || ch.buf[16 + i].abs() > ev {
      return false
    }
  }
  true
}

///|
/// Synchronize logical targets for all spring-enabled nodes at `now_ns` (step 2 of §5.1).
/// Runs BEFORE the occlusion gate so delivered messages while hidden anchor cleanly, and
/// unconditionally refreshes `last_seen_gen` across all live slots even when `springs == None`.
pub fn Scene::sync_spring_targets(self : Scene, now_ns : UInt64) -> Unit {
  let st = self.ensure_cold().ensure_springs()
  if st.specs.is_empty() && st.channels.is_empty() {
    // Clear stale logical baselines so re-adding a removed spec later starts from current effective state.
    if !st.prev_logical_paint.is_empty() {
      st.prev_logical_paint.clear()
      st.prev_logical_xform.clear()
    }
    self.refresh_last_seen_gen(st)
    return
  }
  // 1. Remove dead channels and channels whose SpringSpec was removed.
  st.prune_dead_channels(self)
  let mut ci = 0
  while ci < st.channels.length() {
    let ch = st.channels[ci]
    let pk = pack_stable_id(ch.id)
    let tag = spring_prop_tag(ch.prop)
    let mut still_declared = false
    if st.specs.get(pk) is Some(arr) {
      for s in arr {
        if spring_prop_tag(s.prop) == tag {
          still_declared = true
          break
        }
      }
    }
    if !still_declared {
      st.remove_channel_by_key((pk, tag))
    } else {
      ci = ci + 1
    }
  }

  // Prune stale prev_logical entries for dead or un-springed nodes.
  let dead_prev : Array[UInt64] = []
  for pk, _ in st.prev_logical_paint {
    if !st.specs.contains(pk) || !self.is_valid(unpack_stable_id(pk)) {
      dead_prev.push(pk)
    }
  }
  for pk in dead_prev {
    st.prev_logical_paint.remove(pk)
    st.prev_logical_xform.remove(pk)
  }

  // 2. Compare logical targets per declared (node, prop) and start / retarget / re-anchor channels.
  for pk, spec_list in st.specs {
    let id = unpack_stable_id(pk)
    if !self.is_valid(id) {
      continue
    }
    let slot = id.idx
    let cur_paint = self.effective_logical_paint(slot)
    let cur_xform = self.effective_logical_xform(st, slot, pk)
    let newly_mounted = self.is_newly_mounted_slot(st, slot)
    let prev_paint_opt = st.prev_logical_paint.get(pk)
    let prev_xform_opt = st.prev_logical_xform.get(pk)

    for spec in spec_list {
      let cfg = spec.config.sanitize()
      let tag = spring_prop_tag(spec.prop)
      let key = (pk, tag)
      let is_color = spring_prop_is_color(spec.prop)
      let (ep, _) = spring_effective_eps(spec.prop, cfg)

      if is_color {
        let new_c = extract_color_prop(spec.prop, cur_paint)
        match st.channel_index.get(key) {
          Some(idx) => {
            let ch = st.channels[idx]
            if ch.target_color != new_c {
              // Retarget:
              // - TerminalAwaitingAccept -> seed strictly from exact snapped old target (v=0) and
              //   preserve old packed target_color (including hidden RGB at alpha=0).
              // - Running -> C1-continuous sample at now_ns and refresh packed initial_color.
              let (rt, gt, bt, at) = color_to_linear_premul(new_c)
              if ch.phase is TerminalAwaitingAccept {
                for j = 0; j < 4; j = j + 1 {
                  ch.buf[j] = ch.buf[8 + j]
                  ch.buf[4 + j] = 0.0
                }
                ch.initial_color = ch.target_color
              } else {
                sample_channel_raw(ch, now_ns)
                for j = 0; j < 4; j = j + 1 {
                  ch.buf[j] = ch.buf[12 + j]
                  ch.buf[4 + j] = ch.buf[16 + j]
                }
                ch.initial_color = linear_premul_to_color(
                  ch.buf[0],
                  ch.buf[1],
                  ch.buf[2],
                  ch.buf[3],
                )
              }
              ch.buf[8] = rt
              ch.buf[9] = gt
              ch.buf[10] = bt
              ch.buf[11] = at
              ch.target_color = new_c
              ch.config = cfg
              ch.t0_ns = now_ns
              ch.phase = Running
            } else if ch.config != cfg && ch.phase is Running {
              // Config-only update on a moving channel: sample & re-anchor cleanly, refreshing initial_color.
              sample_channel_raw(ch, now_ns)
              for j = 0; j < 4; j = j + 1 {
                ch.buf[j] = ch.buf[12 + j]
                ch.buf[4 + j] = ch.buf[16 + j]
              }
              ch.initial_color = linear_premul_to_color(
                ch.buf[0],
                ch.buf[1],
                ch.buf[2],
                ch.buf[3],
              )
              ch.config = cfg
              ch.t0_ns = now_ns
            }
          }
          None =>
            if newly_mounted {
              match spec.initial {
                Color(init_c) if init_c != new_c => {
                  let ch = make_color_channel(
                    id,
                    spec.prop,
                    cfg,
                    init_c,
                    new_c,
                    now_ns,
                  )
                  if !channel_within_eps(ch) {
                    st.channel_index[key] = st.channels.length()
                    st.channels.push(ch)
                  }
                }
                _ => ()
              }
            } else if prev_paint_opt is Some(pp) {
              let old_c = extract_color_prop(spec.prop, pp)
              if old_c != new_c {
                let ch = make_color_channel(
                  id,
                  spec.prop,
                  cfg,
                  old_c,
                  new_c,
                  now_ns,
                )
                if !channel_within_eps(ch) {
                  st.channel_index[key] = st.channels.length()
                  st.channels.push(ch)
                }
              }
            }
        }
      } else {
        let new_val = extract_scalar_prop(spec.prop, cur_paint, cur_xform)
        match st.channel_index.get(key) {
          Some(idx) => {
            let ch = st.channels[idx]
            if ch.buf[8] != new_val {
              if ch.phase is TerminalAwaitingAccept {
                ch.buf[0] = ch.buf[8]
                ch.buf[4] = 0.0
              } else {
                sample_channel_raw(ch, now_ns)
                ch.buf[0] = ch.buf[12]
                ch.buf[4] = ch.buf[16]
              }
              ch.buf[8] = new_val
              ch.config = cfg
              ch.t0_ns = now_ns
              ch.phase = Running
            } else if ch.config != cfg && ch.phase is Running {
              sample_channel_raw(ch, now_ns)
              ch.buf[0] = ch.buf[12]
              ch.buf[4] = ch.buf[16]
              ch.config = cfg
              ch.t0_ns = now_ns
            }
          }
          None =>
            if newly_mounted {
              match spec.initial {
                Scalar(raw_init) if is_finite_double(raw_init) => {
                  let init_val = match spec.prop {
                    ScaleX | ScaleY => sanitize_local_scale_d(raw_init)
                    _ => raw_init
                  }
                  if (init_val - new_val).abs() > ep {
                    let ch = make_scalar_channel(
                      id,
                      spec.prop,
                      cfg,
                      init_val,
                      0.0,
                      new_val,
                      now_ns,
                    )
                    st.channel_index[key] = st.channels.length()
                    st.channels.push(ch)
                  }
                }
                _ => ()
              }
            } else if prev_paint_opt is Some(pp) && prev_xform_opt is Some(px) {
              let old_val = extract_scalar_prop(spec.prop, pp, px)
              if old_val != new_val && (old_val - new_val).abs() > ep {
                let ch = make_scalar_channel(
                  id,
                  spec.prop,
                  cfg,
                  old_val,
                  0.0,
                  new_val,
                  now_ns,
                )
                st.channel_index[key] = st.channels.length()
                st.channels.push(ch)
              }
            }
        }
      }
    }

    st.prev_logical_paint[pk] = cur_paint
    st.prev_logical_xform[pk] = cur_xform
  }
  self.refresh_last_seen_gen(st)
}

///|
pub fn Scene::has_active_springs(self : Scene) -> Bool {
  match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(st) => !st.channels.is_empty()
        None => false
      }
    None => false
  }
}

///|
pub fn Scene::active_spring_count(self : Scene) -> Int32 {
  match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(st) => st.channels.length()
        None => 0
      }
    None => 0
  }
}

///|
fn apply_paint_prop_value(
  base : PaintProps,
  prop : SpringProp,
  scalar_val : Double,
  color_val : @nb.Color,
  is_terminal : Bool,
) -> PaintProps {
  let f = Float::from_double(scalar_val)
  match prop {
    Bg =>
      {
        ..base,
        has_quad: if is_terminal {
          base.has_quad
        } else {
          true
        },
        bg: color_val,
      }
    BorderColor =>
      {
        ..base,
        has_quad: if is_terminal {
          base.has_quad
        } else {
          true
        },
        border_color: color_val,
      }
    TextColor =>
      {
        ..base,
        has_text_color: if is_terminal {
          base.has_text_color
        } else {
          true
        },
        text_color: color_val,
      }
    OutlineColor => { ..base, outline_color: color_val, }
    ShadowColor =>
      {
        ..base,
        has_quad: if is_terminal {
          base.has_quad
        } else {
          true
        },
        shadow_color: color_val,
      }
    Opacity =>
      {
        ..base,
        opacity: Float::from_double(clamp_double(scalar_val, 0.0, 1.0)),
      }
    ShadowBlur =>
      {
        ..base,
        has_quad: if is_terminal {
          base.has_quad
        } else {
          true
        },
        shadow_blur_pt: max_f(0.0, f),
      }
    ShadowOffsetX =>
      {
        ..base,
        has_quad: if is_terminal {
          base.has_quad
        } else {
          true
        },
        shadow_offset_x_pt: f,
      }
    ShadowOffsetY =>
      {
        ..base,
        has_quad: if is_terminal {
          base.has_quad
        } else {
          true
        },
        shadow_offset_y_pt: f,
      }
    OutlineWidth => { ..base, outline_width_pt: max_f(0.0, f), }
    OutlineOffset => { ..base, outline_offset_pt: f, }
    _ => base
  }
}

///|
fn apply_xform_prop_value(
  base : TransformStyle,
  prop : SpringProp,
  scalar_val : Double,
) -> TransformStyle {
  match prop {
    TranslateX => { ..base, translate_x_pt: Float::from_double(scalar_val), }
    TranslateY => { ..base, translate_y_pt: Float::from_double(scalar_val), }
    ScaleX =>
      {
        ..base,
        scale_x: Float::from_double(sanitize_local_scale_d(scalar_val)),
      }
    ScaleY =>
      {
        ..base,
        scale_y: Float::from_double(sanitize_local_scale_d(scalar_val)),
      }
    _ => base
  }
}

///|
/// Evaluate all active springs and build sparse candidate paint & local-transform overrides
/// for the current frame at `now_ns` (step 4 of §5.1).
/// Marks `dirty_paint` whenever any `Running` or `TerminalAwaitingAccept` channel exists.
pub fn Scene::evaluate_springs_and_xforms(
  self : Scene,
  now_ns : UInt64,
) -> Bool {
  let st = match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(s) => s
        None => return false
      }
    None => return false
  }
  st.candidate_paints.clear()
  st.candidate_local_xforms.clear()
  st.submitted_terminal_keys.clear()

  // 1. Populate static / state-delta non-identity transforms first (supports `.translate` without `.spring`).
  for pk, _ in st.base_xforms {
    let id = unpack_stable_id(pk)
    if self.is_valid(id) {
      let xf = self.effective_logical_xform(st, id.idx, pk)
      if !xf.is_identity() {
        st.candidate_local_xforms[pk] = xf
      }
    }
  }
  for pk, _ in st.xform_deltas {
    if !st.base_xforms.contains(pk) {
      let id = unpack_stable_id(pk)
      if self.is_valid(id) {
        let xf = self.effective_logical_xform(st, id.idx, pk)
        if !xf.is_identity() {
          st.candidate_local_xforms[pk] = xf
        }
      }
    }
  }

  // 2. Evaluate all Running and TerminalAwaitingAccept channels.
  let has_channels = !st.channels.is_empty()
  for ch in st.channels {
    if !self.is_valid(ch.id) {
      continue
    }
    let pk = pack_stable_id(ch.id)
    let tag = spring_prop_tag(ch.prop)
    let dt_ns = if now_ns >= ch.t0_ns { now_ns - ch.t0_ns } else { 0UL }
    let hard_timeout = dt_ns >= 30_000_000_000UL

    let mut is_terminal = ch.phase is TerminalAwaitingAccept
    if !is_terminal {
      if hard_timeout {
        ch.phase = TerminalAwaitingAccept
        is_terminal = true
        let comps = if ch.is_color { 4 } else { 1 }
        for j = 0; j < comps; j = j + 1 {
          ch.buf[12 + j] = ch.buf[8 + j]
          ch.buf[16 + j] = 0.0
        }
      } else {
        sample_channel_raw(ch, now_ns)
        if channel_within_eps(ch) {
          ch.phase = TerminalAwaitingAccept
          is_terminal = true
          let comps = if ch.is_color { 4 } else { 1 }
          for j = 0; j < comps; j = j + 1 {
            ch.buf[12 + j] = ch.buf[8 + j]
            ch.buf[16 + j] = 0.0
          }
        }
      }
    } else {
      sample_channel_raw(ch, now_ns)
    }

    if is_terminal {
      st.submitted_terminal_keys.push((pk, tag))
    }

    if spring_prop_is_transform(ch.prop) {
      let cur_xf = match st.candidate_local_xforms.get(pk) {
        Some(xf) => xf
        None => self.effective_logical_xform(st, ch.id.idx, pk)
      }
      let val = if is_terminal { ch.buf[8] } else { ch.buf[12] }
      // Always retain interim transform (even if temporarily identity) so subsequent channels
      // on the same node accumulate onto it instead of reloading the logical target!
      st.candidate_local_xforms[pk] = apply_xform_prop_value(
        cur_xf,
        ch.prop,
        val,
      )
    } else {
      let cur_p = match st.candidate_paints.get(pk) {
        Some(p) => p
        None => self.resolved_paints[ch.id.idx]
      }
      let out_c = if ch.is_color {
        if is_terminal {
          ch.target_color
        } else if dt_ns == 0UL {
          ch.initial_color
        } else {
          linear_premul_to_color(ch.buf[12], ch.buf[13], ch.buf[14], ch.buf[15])
        }
      } else {
        @nb.Color::transparent()
      }
      let out_s = if is_terminal { ch.buf[8] } else { ch.buf[12] }
      st.candidate_paints[pk] = apply_paint_prop_value(
        cur_p,
        ch.prop,
        out_s,
        out_c,
        is_terminal,
      )
    }
  }

  // Prune any nodes whose final accumulated candidate transform settled to exact identity.
  let ident_pks : Array[UInt64] = []
  for pk, xf in st.candidate_local_xforms {
    if xf.is_identity() {
      ident_pks.push(pk)
    }
  }
  for pk in ident_pks {
    st.candidate_local_xforms.remove(pk)
  }

  if has_channels {
    self.mark_dirty(dirty_paint)
  }
  has_channels
}

///|
fn Scene::has_any_container_sub_opacity(self : Scene) -> Bool {
  for s = 0; s < self.alive.length(); s = s + 1 {
    if self.alive[s] &&
      self.first_child[s] >= 0 &&
      self.resolved_paints[s].opacity < 1.0 {
      return true
    }
  }
  false
}

///|
/// Returns true iff this frame must use `Scene::encode_presented` instead of fast `Scene::encode`.
pub fn Scene::needs_presented_encode(self : Scene) -> Bool {
  match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(st) =>
          if !st.candidate_paints.is_empty() ||
            !st.candidate_local_xforms.is_empty() {
            return true
          }
        None => ()
      }
    None => ()
  }
  self.has_any_container_sub_opacity()
}

///|
fn Scene::candidate_paint_for(
  self : Scene,
  st_opt : SpringState?,
  slot : Int32,
) -> PaintProps {
  match st_opt {
    Some(st) => {
      let pk = pack_stable_id({ idx: slot, gen: self.slot_gen[slot], })
      match st.candidate_paints.get(pk) {
        Some(p) => p
        None => self.resolved_paints[slot]
      }
    }
    None => self.resolved_paints[slot]
  }
}

///|
fn Scene::local_xform_from(
  self : Scene,
  xforms : Map[UInt64, TransformStyle]?,
  slot : Int32,
) -> TransformStyle? {
  match xforms {
    Some(m) => m.get(pack_stable_id({ idx: slot, gen: self.slot_gen[slot], }))
    None => None
  }
}

///|
/// Presentation-aware NBFP v1 encoder (`docs/phase2-p210-spring-spec.md` §4.2):
/// - Carries untransformed layout origin `(parent_layout_x, parent_layout_y)`, composed `Affine2D`,
///   and hierarchical `parent_opacity` separately down the tree.
/// - Transforms quads, focus outlines, and clips via `M`; keeps `DrawShape` and `TextOverlay` in
///   `M(text_anchor) + 1.0x glyph-local` space matching NBFP v1 Metal rasterization.
pub fn Scene::encode_presented(
  self : Scene,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
  scale_factor : Float,
  clear_color : @nb.Color,
) -> FixedArray[Byte] raise PacketError {
  let clean_scale = @nb.sanitize_float(scale_factor)
  let scale : Float = if clean_scale > 0.0 { clean_scale } else { 1.0 }
  let vw_px = snap_edge_px(max_f(0.0, @nb.sanitize_float(viewport_w_pt)), scale)
  let vh_px = snap_edge_px(max_f(0.0, @nb.sanitize_float(viewport_h_pt)), scale)
  let vw_i64 = vw_px.to_int64()
  let vh_i64 = vh_px.to_int64()
  let fid = self.next_frame_id()
  let enc = PacketEncoder::new(fid, vw_px, vh_px, scale, clear_color)
  let st_opt = match self.cold {
    Some(scold) => scold.springs
    None => None
  }
  if self.is_valid(self.root) {
    self.encode_node_presented(
      self.root.idx,
      0.0,
      0.0,
      Affine2D::identity(),
      1.0,
      st_opt,
      scale,
      vw_i64,
      vh_i64,
      0L,
      0L,
      vw_i64,
      vh_i64,
      enc,
    )
  }
  enc.finish()
}

///|
fn Scene::encode_node_presented(
  self : Scene,
  slot : Int32,
  parent_layout_x : Double,
  parent_layout_y : Double,
  parent_m : Affine2D,
  parent_opacity : Float,
  st_opt : SpringState?,
  scale : Float,
  vw_px : Int64,
  vh_px : Int64,
  clip_x0 : Int64,
  clip_y0 : Int64,
  clip_x1 : Int64,
  clip_y1 : Int64,
  enc : PacketEncoder,
) -> Unit raise PacketError {
  let r = self.rects[slot]
  let abs_x = parent_layout_x + r.x.to_double()
  let abs_y = parent_layout_y + r.y.to_double()
  let w_d = r.w.to_double()
  let h_d = r.h.to_double()
  let xforms_opt = match st_opt {
    Some(st) => Some(st.candidate_local_xforms)
    None => None
  }
  let m = match self.local_xform_from(xforms_opt, slot) {
    Some(lxf) => compose_node_affine(parent_m, abs_x, abs_y, w_d, h_d, lxf)
    None => parent_m
  }

  let rp = self.candidate_paint_for(st_opt, slot)
  let own_op = @nb.sanitize_float(rp.opacity).clamp(min=0.0, max=1.0)
  let eff_opacity : Float = (parent_opacity * own_op).clamp(min=0.0, max=1.0)
  if eff_opacity <= 0.0 {
    return
  }

  let scale_d = scale.to_double()
  let st = self.layouts[slot]
  let bw_pt = max_f(0.0, @nb.sanitize_float(st.border_width))
  let bw_d = bw_pt.to_double()
  let min_ms_f = Float::from_double(if m.sx <= m.sy { m.sx } else { m.sy })
  let msx_f = Float::from_double(m.sx)
  let msy_f = Float::from_double(m.sy)

  let (px0_pt, py0_pt, pw_pt, ph_pt) = m.map_rect_d(abs_x, abs_y, w_d, h_d)
  let px0 = snap_edge_px_i64_d(px0_pt, scale_d)
  let py0 = snap_edge_px_i64_d(py0_pt, scale_d)
  let px1 = snap_edge_px_i64_d(px0_pt + pw_pt, scale_d)
  let py1 = snap_edge_px_i64_d(py0_pt + ph_pt, scale_d)
  let pw = if px1 > px0 { px1 - px0 } else { 0L }
  let ph = if py1 > py0 { py1 - py0 } else { 0L }

  if rp.has_quad {
    let quad : NbQuad = {
      x: Float::from_double(px0.to_double()),
      y: Float::from_double(py0.to_double()),
      w: Float::from_double(pw.to_double()),
      h: Float::from_double(ph.to_double()),
      r_tl: rp.radius.tl * min_ms_f * scale,
      r_tr: rp.radius.tr * min_ms_f * scale,
      r_br: rp.radius.br * min_ms_f * scale,
      r_bl: rp.radius.bl * min_ms_f * scale,
      fill: rp.bg,
      border: rp.border_color,
      border_width: bw_pt * min_ms_f * scale,
      shadow_blur: rp.shadow_blur_pt * min_ms_f * scale,
      shadow: rp.shadow_color,
      shadow_offset_y: rp.shadow_offset_y_pt * msy_f * scale,
      shadow_offset_x: rp.shadow_offset_x_pt * msx_f * scale,
    }
    let scaled = sanitize_quad(quad, eff_opacity)
    if scaled.w > 0.0 && scaled.h > 0.0 && !quad_is_fully_transparent(scaled) {
      let (qx0, qy0, qx1, qy1) = quad_paint_extents_px_d(scaled)
      if rect_intersects_clip_i64(
          qx0, qy0, qx1, qy1, clip_x0, clip_y0, clip_x1, clip_y1,
        ) {
        enc.push_quad(quad, eff_opacity)
      }
    }
  }

  let ow_pt = max_f(0.0, @nb.sanitize_float(rp.outline_width_pt))
  if ow_pt > 0.0 && rp.outline_color.a() > 0 && r.w > 0.0 && r.h > 0.0 {
    let ooff_pt = @nb.sanitize_float(rp.outline_offset_pt)
    let expand_pt = ooff_pt + ow_pt
    let expand_d = expand_pt.to_double()
    let (ox0_pt, oy0_pt, ow_pt_m, oh_pt_m) = m.map_rect_d(
      abs_x - expand_d,
      abs_y - expand_d,
      w_d + expand_d * 2.0,
      h_d + expand_d * 2.0,
    )
    let ox0 = snap_edge_px_i64_d(ox0_pt, scale_d)
    let oy0 = snap_edge_px_i64_d(oy0_pt, scale_d)
    let ox1 = snap_edge_px_i64_d(ox0_pt + ow_pt_m, scale_d)
    let oy1 = snap_edge_px_i64_d(oy0_pt + oh_pt_m, scale_d)
    let ow_px = if ox1 > ox0 { ox1 - ox0 } else { 0L }
    let oh_px = if oy1 > oy0 { oy1 - oy0 } else { 0L }
    let expand_px = max_f(0.0, expand_pt * min_ms_f * scale)
    let or_tl = if rp.radius.tl > 0.0 {
      rp.radius.tl * min_ms_f * scale + expand_px
    } else {
      0.0
    }
    let or_tr = if rp.radius.tr > 0.0 {
      rp.radius.tr * min_ms_f * scale + expand_px
    } else {
      0.0
    }
    let or_br = if rp.radius.br > 0.0 {
      rp.radius.br * min_ms_f * scale + expand_px
    } else {
      0.0
    }
    let or_bl = if rp.radius.bl > 0.0 {
      rp.radius.bl * min_ms_f * scale + expand_px
    } else {
      0.0
    }
    let oquad : NbQuad = {
      x: Float::from_double(ox0.to_double()),
      y: Float::from_double(oy0.to_double()),
      w: Float::from_double(ow_px.to_double()),
      h: Float::from_double(oh_px.to_double()),
      r_tl: or_tl,
      r_tr: or_tr,
      r_br: or_br,
      r_bl: or_bl,
      fill: @nb.Color::transparent(),
      border: rp.outline_color,
      border_width: ow_pt * min_ms_f * scale,
      shadow_blur: 0.0,
      shadow: @nb.Color::transparent(),
      shadow_offset_y: 0.0,
      shadow_offset_x: 0.0,
    }
    let oscaled = sanitize_quad(oquad, eff_opacity)
    if oscaled.w > 0.0 && oscaled.h > 0.0 && !quad_is_fully_transparent(oscaled) {
      let (qx0, qy0, qx1, qy1) = quad_paint_extents_px_d(oscaled)
      if rect_intersects_clip_i64(
          qx0, qy0, qx1, qy1, clip_x0, clip_y0, clip_x1, clip_y1,
        ) {
        enc.push_quad(oquad, eff_opacity)
      }
    }
  }

  let (sx, sy) = self.effective_scroll(slot)
  let clipped = st.overflow is Clip
  let mut child_cx0 = clip_x0
  let mut child_cy0 = clip_y0
  let mut child_cx1 = clip_x1
  let mut child_cy1 = clip_y1
  if clipped {
    let (icx_pt, icy_pt, icw_pt, ich_pt) = m.map_rect_d(
      abs_x + bw_d,
      abs_y + bw_d,
      max_d(0.0, w_d - bw_d * 2.0),
      max_d(0.0, h_d - bw_d * 2.0),
    )
    let raw_cx0 = snap_edge_px_i64_d(icx_pt, scale_d)
    let raw_cy0 = snap_edge_px_i64_d(icy_pt, scale_d)
    let raw_cx1 = snap_edge_px_i64_d(icx_pt + icw_pt, scale_d)
    let raw_cy1 = snap_edge_px_i64_d(icy_pt + ich_pt, scale_d)
    push_clamped_clip_i64(enc, raw_cx0, raw_cy0, raw_cx1, raw_cy1, vw_px, vh_px)
    let clamped_x0 = clamp_i64(raw_cx0, 0L, vw_px)
    let clamped_y0 = clamp_i64(raw_cy0, 0L, vh_px)
    let clamped_x1 = clamp_i64(raw_cx1, 0L, vw_px)
    let clamped_y1 = clamp_i64(raw_cy1, 0L, vh_px)
    if clamped_x0 > child_cx0 {
      child_cx0 = clamped_x0
    }
    if clamped_y0 > child_cy0 {
      child_cy0 = clamped_y0
    }
    if clamped_x1 < child_cx1 {
      child_cx1 = clamped_x1
    }
    if clamped_y1 < child_cy1 {
      child_cy1 = clamped_y1
    }
    if child_cx1 <= child_cx0 || child_cy1 <= child_cy0 {
      enc.pop_clip()
      return
    }
  }

  if self.kinds[slot] is Text {
    match self.shaped[slot] {
      Some(sp) =>
        if sp.font_epoch == self.font_epoch {
          let pad_l = max_f(0.0, @nb.sanitize_float(st.pad_l)).to_double() +
            bw_d
          let pad_t = max_f(0.0, @nb.sanitize_float(st.pad_t)).to_double() +
            bw_d
          // Transform ONLY the text anchor via M; keep glyph-local offsets at 1.0x (NBFP v1 contract).
          let (tx_pt, ty_pt) = m.map_point(
            abs_x + pad_l - sx,
            abs_y + pad_t - sy,
          )
          let tx_px_d = snap_edge_px_i64_d(tx_pt, scale_d).to_double()
          let ty_px_d = snap_edge_px_i64_d(ty_pt, scale_d).to_double()
          let tx_px = Float::from_double(tx_px_d)
          let ty_px = Float::from_double(ty_px_d)
          let color = if rp.has_text_color {
            rp.text_color
          } else {
            self.text_styles[slot].color
          }
          let valid_ov : TextOverlay? = match self.text_overlays.get(slot) {
            Some(ov) if ov.shape_id == sp.shape_id &&
              ov.font_epoch == sp.font_epoch => Some(ov)
            _ => None
          }
          match valid_ov {
            Some(ov) =>
              for sq in ov.selection_rects {
                push_overlay_quad(
                  enc,
                  tx_px_d,
                  ty_px_d,
                  sq.rect,
                  scale_d,
                  sq.color,
                  eff_opacity,
                  1L,
                  1L,
                  child_cx0,
                  child_cy0,
                  child_cx1,
                  child_cy1,
                )
              }
            None => ()
          }
          for li = 0; li < sp.lines.length(); li = li + 1 {
            let ln = sp.lines[li]
            let has_ink = ln.ink_right_pt > ln.ink_left_pt &&
              ln.ink_bottom_pt > ln.ink_top_pt
            let visible = if has_ink {
              let baseline_y_px = (ty_px_d +
              ln.baseline_y_pt.to_double() * scale_d).round()
              let gutter = 2.0
              let l_left = tx_px_d +
                ln.ink_left_pt.to_double() * scale_d -
                gutter
              let l_right = tx_px_d +
                ln.ink_right_pt.to_double() * scale_d +
                gutter
              let l_top = baseline_y_px +
                ln.ink_top_pt.to_double() * scale_d -
                gutter
              let l_bot = baseline_y_px +
                ln.ink_bottom_pt.to_double() * scale_d +
                gutter
              rect_intersects_clip_i64(
                l_left, l_top, l_right, l_bot, child_cx0, child_cy0, child_cx1, child_cy1,
              )
            } else {
              ln.utf16_len > 0 && child_cx1 > child_cx0 && child_cy1 > child_cy0
            }
            if visible {
              enc.push_shape(
                sp.shape_id,
                li.reinterpret_as_uint(),
                1U,
                tx_px,
                ty_px,
                color,
                eff_opacity,
              )
            }
          }
          match valid_ov {
            Some(ov) => {
              for uq in ov.marked_underlines {
                push_overlay_quad(
                  enc,
                  tx_px_d,
                  ty_px_d,
                  uq.rect,
                  scale_d,
                  uq.color,
                  eff_opacity,
                  1L,
                  1L,
                  child_cx0,
                  child_cy0,
                  child_cx1,
                  child_cy1,
                )
              }
              match ov.caret_rect {
                Some(cr) =>
                  push_overlay_quad(
                    enc,
                    tx_px_d,
                    ty_px_d,
                    cr,
                    scale_d,
                    ov.caret_color,
                    eff_opacity,
                    1L,
                    1L,
                    child_cx0,
                    child_cy0,
                    child_cx1,
                    child_cy1,
                  )
                None => ()
              }
            }
            None => ()
          }
        }
      None => ()
    }
  }

  let (child_ox, child_oy) = self.child_origin_d(slot, abs_x, abs_y)
  let mut c = self.first_child[slot]
  while c >= 0 {
    self.encode_node_presented(
      c, child_ox, child_oy, m, eff_opacity, st_opt, scale, vw_px, vh_px, child_cx0,
      child_cy0, child_cx1, child_cy1, enc,
    )
    c = self.next_sibling[c]
  }

  if clipped {
    enc.pop_clip()
  }
}

///|
/// Compute composed `Affine2D`, layout origin `(abs_x, abs_y)`, and presented ancestor clip
/// for `slot` by walking its ancestor chain top-down using `xforms`.
fn Scene::compose_chain_for_slot(
  self : Scene,
  slot : Int32,
  xforms : Map[UInt64, TransformStyle]?,
  vp : @nb.Rect,
) -> (Double, Double, Affine2D, @nb.Rect) {
  let chain : Array[Int32] = []
  let mut cur = slot
  let mut steps = 0
  let limit = self.alive.length()
  while cur >= 0 && cur < limit && self.alive[cur] && steps < limit {
    chain.push(cur)
    cur = self.parents[cur]
    steps = steps + 1
  }
  let mut parent_ox = 0.0
  let mut parent_oy = 0.0
  let mut m = Affine2D::identity()
  let mut clip = vp
  let mut idx = chain.length() - 1
  while idx >= 0 {
    let s = chain[idx]
    let r = self.rects[s]
    let ox = parent_ox + r.x.to_double()
    let oy = parent_oy + r.y.to_double()
    let w_d = r.w.to_double()
    let h_d = r.h.to_double()
    m = match self.local_xform_from(xforms, s) {
      Some(lxf) => compose_node_affine(m, ox, oy, w_d, h_d, lxf)
      None => m
    }
    if idx == 0 {
      return (ox, oy, m, clip)
    }
    let st = self.layouts[s]
    if st.overflow is Clip {
      let bw = max_f(0.0, @nb.sanitize_float(st.border_width)).to_double()
      let (cx, cy, cw, ch) = m.map_rect_d(
        ox + bw,
        oy + bw,
        max_d(0.0, w_d - bw * 2.0),
        max_d(0.0, h_d - bw * 2.0),
      )
      let inner = @nb.Rect::new(
        Float::from_double(cx),
        Float::from_double(cy),
        Float::from_double(cw),
        Float::from_double(ch),
      )
      clip = match clip.intersect(inner) {
        Some(ic) => ic
        None => @nb.Rect::zero()
      }
    }
    let (next_ox, next_oy) = self.child_origin_d(s, ox, oy)
    parent_ox = next_ox
    parent_oy = next_oy
    idx = idx - 1
  }
  (0.0, 0.0, Affine2D::identity(), @nb.Rect::zero())
}

///|
/// Pure read-only post-transform of `CaretGeometry` after all mutating phases & `evaluate_springs_and_xforms`
/// (`docs/phase2-p210-spring-spec.md` §5.1 step 6): computes `M(text_anchor) + local_caret.origin`
/// with `1.0x` caret width/height and presented ancestor clip visibility.
pub fn Scene::materialize_presented_caret(
  self : Scene,
  outer_id : StableId,
  base_geom : CaretGeometry?,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> CaretGeometry? {
  let base_cg = match base_geom {
    Some(cg) => cg
    None => return None
  }
  if !self.is_valid(outer_id) {
    return None
  }
  let ts_id = self.text_slot_of(outer_id)
  if !self.is_valid(ts_id) {
    return None
  }
  let text_slot = ts_id.idx
  let ov = match self.text_overlays.get(text_slot) {
    Some(o) => o
    None => return None
  }
  match self.shaped[text_slot] {
    Some(sp) if sp.shape_id == ov.shape_id && sp.font_epoch == self.font_epoch =>
      ()
    _ => return None
  }
  let local_caret = match ov.caret_rect {
    Some(lc) => lc
    None => return None
  }
  let xforms_opt : Map[UInt64, TransformStyle]? = match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(st) =>
          if st.candidate_local_xforms.is_empty() {
            Option::None
          } else {
            Some(st.candidate_local_xforms)
          }
        Option::None => Option::None
      }
    Option::None => Option::None
  }
  let vp = @nb.Rect::new(
    0.0,
    0.0,
    max_f(0.0, @nb.sanitize_float(viewport_w_pt)),
    max_f(0.0, @nb.sanitize_float(viewport_h_pt)),
  )
  let (ox, oy, m, anc_clip) = self.compose_chain_for_slot(
    text_slot, xforms_opt, vp,
  )
  let tst = self.layouts[text_slot]
  let tbw = max_f(0.0, @nb.sanitize_float(tst.border_width)).to_double()
  let tpad_l = max_f(0.0, @nb.sanitize_float(tst.pad_l)).to_double() + tbw
  let tpad_t = max_f(0.0, @nb.sanitize_float(tst.pad_t)).to_double() + tbw
  let (tsx, tsy) = self.effective_scroll(text_slot)
  let (anchor_x, anchor_y) = m.map_point(ox + tpad_l - tsx, oy + tpad_t - tsy)
  // Intersect with text slot's own Clip if present
  let clip = if tst.overflow is Clip {
    let tr = self.rects[text_slot]
    let (cx, cy, cw, ch) = m.map_rect_d(
      ox + tbw,
      oy + tbw,
      max_d(0.0, tr.w.to_double() - tbw * 2.0),
      max_d(0.0, tr.h.to_double() - tbw * 2.0),
    )
    match
      anc_clip.intersect(
        @nb.Rect::new(
          Float::from_double(cx),
          Float::from_double(cy),
          Float::from_double(cw),
          Float::from_double(ch),
        ),
      ) {
      Some(ic) => ic
      None => @nb.Rect::zero()
    }
  } else {
    anc_clip
  }
  let vp_caret = @nb.Rect::new(
    Float::from_double(anchor_x + local_caret.x.to_double()),
    Float::from_double(anchor_y + local_caret.y.to_double()),
    local_caret.w,
    local_caret.h,
  )
  let visible = vp_caret.intersect(clip) is Some(_)
  Some({ caret_utf16: base_cg.caret_utf16, rect_pt: vp_caret, visible, })
}

///|
fn Scene::commit_springs_accepted(self : Scene) -> Unit {
  let st = match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(s) => s
        None => return
      }
    None => return
  }
  // Unconditionally promote candidate_local_xforms -> accepted_local_xforms (clears stale on empty).
  st.accepted_local_xforms.clear()
  for pk, xf in st.candidate_local_xforms {
    st.accepted_local_xforms[pk] = xf
  }
  // Retire ONLY channels that were TerminalAwaitingAccept in this accepted candidate submission.
  for key in st.submitted_terminal_keys {
    if st.channel_index.get(key) is Some(idx) {
      if st.channels[idx].phase is TerminalAwaitingAccept {
        st.remove_channel_by_key(key)
      }
    }
  }
  st.submitted_terminal_keys.clear()
  // Rebuild accepted_animating_xform_ids from remaining unconverged Running transform channels.
  st.accepted_animating_xform_ids.clear()
  for ch in st.channels {
    if ch.phase is Running &&
      spring_prop_is_transform(ch.prop) &&
      self.is_valid(ch.id) {
      st.accepted_animating_xform_ids[pack_stable_id(ch.id)] = true
    }
  }
}

///|
fn Scene::discard_springs_submitted(self : Scene) -> Unit {
  match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(st) => st.submitted_terminal_keys.clear()
        None => ()
      }
    None => ()
  }
}

///|
fn Scene::has_xform_deltas_for(
  self : Scene,
  st_opt : SpringState?,
  slot : Int32,
) -> Bool {
  match st_opt {
    Some(st) => {
      let pk = pack_stable_id({ idx: slot, gen: self.slot_gen[slot], })
      match st.xform_deltas.get(pk) {
        Some(ds) => !ds.is_empty()
        None => false
      }
    }
    None => false
  }
}

///|
fn Scene::publish_node_snapshot_presented(
  self : Scene,
  slot : Int32,
  parent_layout_x : Double,
  parent_layout_y : Double,
  parent_m : Affine2D,
  clip : @nb.Rect,
  st_opt : SpringState?,
) -> Unit {
  if clip.is_empty() {
    return
  }
  let r = self.rects[slot]
  let abs_x_d = parent_layout_x + r.x.to_double()
  let abs_y_d = parent_layout_y + r.y.to_double()
  let w_d = r.w.to_double()
  let h_d = r.h.to_double()
  let xforms_opt = match st_opt {
    Some(st) => Some(st.accepted_local_xforms)
    None => None
  }
  let m = match self.local_xform_from(xforms_opt, slot) {
    Some(lxf) => compose_node_affine(parent_m, abs_x_d, abs_y_d, w_d, h_d, lxf)
    None => parent_m
  }
  let (px, py, pw, ph) = m.map_rect_d(abs_x_d, abs_y_d, w_d, h_d)
  let node_rect = @nb.Rect::new(
    Float::from_double(px),
    Float::from_double(py),
    Float::from_double(pw),
    Float::from_double(ph),
  )
  let st = self.layouts[slot]
  let flags = self.control_flags[slot]
  let has_action = self.action_slot[slot] >= 0 &&
    (flags & ctrl_scroll_only) == 0U
  let (max_sx, max_sy) = self.max_scroll_d(slot)
  let scrollable = st.overflow is Clip && (max_sx > 0.0 || max_sy > 0.0)
  let bw_d = max_f(0.0, @nb.sanitize_float(st.border_width)).to_double()
  let child_clip = if st.overflow is Clip {
    let mut used_frozen = false
    let mut frozen_c = @nb.Rect::zero()
    if (flags & ctrl_clip_rounded) != 0U {
      let pk = pack_stable_id({ idx: slot, gen: self.slot_gen[slot], })
      match self.accepted_rclip_child_scissor_for(pk) {
        Some(sc) => {
          frozen_c = sc
          used_frozen = true
        }
        None => ()
      }
    }
    if used_frozen {
      frozen_c
    } else {
      let (ix, iy, iw, ih) = m.map_rect_d(
        abs_x_d + bw_d,
        abs_y_d + bw_d,
        max_d(0.0, w_d - bw_d * 2.0),
        max_d(0.0, h_d - bw_d * 2.0),
      )
      let inner = @nb.Rect::new(
        Float::from_double(ix),
        Float::from_double(iy),
        Float::from_double(iw),
        Float::from_double(ih),
      )
      match clip.intersect(inner) {
        Some(c) => c
        None => @nb.Rect::zero()
      }
    }
  } else {
    clip
  }
  let (child_ox, child_oy) = self.child_origin_d(slot, abs_x_d, abs_y_d)
  let mut text_ox = node_rect.x
  let mut text_oy = node_rect.y
  if (flags & ctrl_text_input) != 0U {
    let ts = self.text_slot[slot]
    if ts >= 0 && ts < self.alive.length() && self.alive[ts] {
      let tr = self.rects[ts]
      let tst = self.layouts[ts]
      let t_abs_x = child_ox + tr.x.to_double()
      let t_abs_y = child_oy + tr.y.to_double()
      let tm = match self.local_xform_from(xforms_opt, ts) {
        Some(tlxf) =>
          compose_node_affine(
            m,
            t_abs_x,
            t_abs_y,
            tr.w.to_double(),
            tr.h.to_double(),
            tlxf,
          )
        None => m
      }
      let tbw = max_f(0.0, @nb.sanitize_float(tst.border_width)).to_double()
      let tpad_l = max_f(0.0, @nb.sanitize_float(tst.pad_l)).to_double() + tbw
      let tpad_t = max_f(0.0, @nb.sanitize_float(tst.pad_t)).to_double() + tbw
      let (tsx, tsy) = self.effective_scroll(ts)
      let (ax, ay) = tm.map_point(
        t_abs_x + tpad_l - tsx,
        t_abs_y + tpad_t - tsy,
      )
      text_ox = Float::from_double(ax)
      text_oy = Float::from_double(ay)
    } else {
      let pad_l = max_f(0.0, @nb.sanitize_float(st.pad_l)).to_double() + bw_d
      let pad_t = max_f(0.0, @nb.sanitize_float(st.pad_t)).to_double() + bw_d
      let (ax, ay) = m.map_point(child_ox + pad_l, child_oy + pad_t)
      text_ox = Float::from_double(ax)
      text_oy = Float::from_double(ay)
    }
  }
  self.accepted_hits.push({
    id: { idx: slot, gen: self.slot_gen[slot], },
    rect: node_rect,
    clip,
    has_action,
    action_scope: self.action_scope[slot],
    action_slot: self.action_slot[slot],
    scrollable,
    control_flags: flags,
    has_style_deltas: self.style_ids[slot] >= 0 ||
    self.has_xform_deltas_for(st_opt, slot),
    text_origin_x: text_ox,
    text_origin_y: text_oy,
    inner_clip: child_clip,
  })
  if child_clip.is_empty() {
    return
  }
  let mut c = self.first_child[slot]
  while c >= 0 {
    self.publish_node_snapshot_presented(
      c, child_ox, child_oy, m, child_clip, st_opt,
    )
    c = self.next_sibling[c]
  }
}

///|
fn Scene::freeze_extra_presented_rect(
  self : Scene,
  st : SpringState,
  id : StableId,
  vp : @nb.Rect,
) -> @nb.Rect? {
  if !self.is_valid(id) {
    return None
  }
  let pk = pack_stable_id(id)
  if st.accepted_extra_presented_rects.get(pk) is Some(r) {
    return Some(r)
  }
  let (ox, oy, m, _) = self.compose_chain_for_slot(
    id.idx,
    Some(st.accepted_local_xforms),
    vp,
  )
  let lr = self.rects[id.idx]
  let (px, py, pw, ph) = m.map_rect_d(
    ox,
    oy,
    lr.w.to_double(),
    lr.h.to_double(),
  )
  let pr = @nb.Rect::new(
    Float::from_double(px),
    Float::from_double(py),
    Float::from_double(pw),
    Float::from_double(ph),
  )
  st.accepted_extra_presented_rects[pk] = pr
  Some(pr)
}

///|
/// Single-pass `on_submit_result` for `element::Runtime` (`docs/phase2-p210-spring-spec.md` §5.1 step 8):
/// - On `Accepted`: commits springs, publishes final layer-filtered & transformed `accepted_hits` /
///   `accepted_layers` / `accepted_extra_presented_rects` ONCE, then calls `refresh_hover_presented` ONCE.
/// - On `Retry` / `NeedFull` / `NeedReshape`: preserves `TerminalAwaitingAccept`, `t0_ns`, and
///   `accepted_local_xforms`, delegating dirty/reshape handling cleanly.
pub fn Scene::on_submit_result_presented(
  self : Scene,
  res : SubmitResult,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
  pt_size_changed~ : Bool = false,
) -> Unit {
  if !(res is Accepted) {
    self.discard_springs_submitted()
    self.discard_ext_candidates()
    self.on_submit_result(res, viewport_w_pt, viewport_h_pt, pt_size_changed~)
    return
  }
  self.clear_dirty(dirty_paint | dirty_scroll)
  self.commit_springs_accepted()
  self.commit_ext_accepted()

  let vw = max_f(0.0, @nb.sanitize_float(viewport_w_pt))
  let vh = max_f(0.0, @nb.sanitize_float(viewport_h_pt))
  let vp = @nb.Rect::new(0.0, 0.0, vw, vh)
  self.accepted_hits.clear()
  self.accepted_frame_id = self.frame_id
  self.accepted_viewport_w_pt = vw
  self.accepted_viewport_h_pt = vh
  self.mutated_since_accept = false
  for i = 0; i < self.scroll_pending_settle.length(); i = i + 1 {
    if self.scroll_pending_settle[i] {
      if self.alive[i] {
        self.scroll_pending_scope[i] = self.action_scope[i]
        self.scroll_pending_slot[i] = self.action_slot[i]
      } else {
        self.scroll_pending_settle[i] = false
        self.scroll_pending_scope[i] = -1
        self.scroll_pending_slot[i] = -1
      }
    }
  }

  let scold = self.ensure_cold()
  let st_opt = scold.springs
  match st_opt {
    Some(st) => st.accepted_extra_presented_rects.clear()
    None => ()
  }
  if scold.has_layer_stack && self.is_valid(self.root) {
    scold.accepted_layers.clear()
    scold.accepted_inert_floor = scold.inert_floor
    let xforms_opt = match st_opt {
      Some(st) => Some(st.accepted_local_xforms)
      None => None
    }
    for li = 0; li < scold.layers.length(); li = li + 1 {
      let layer = scold.layers[li]
      if !self.is_valid(layer.id) {
        continue
      }
      let exiting = (layer.flags & layer_flag_exiting) != 0U
      let r = self.rects[layer.id.idx]
      let lrect = @nb.Rect::new(r.x, r.y, r.w, r.h)
      let hit_start = self.accepted_hits.length()
      if li >= scold.inert_floor && !exiting {
        self.publish_node_snapshot_presented(
          layer.id.idx,
          0.0,
          0.0,
          Affine2D::identity(),
          vp,
          st_opt,
        )
      }
      let hit_end = self.accepted_hits.length()
      let (clipped_regions, clipped_region_ids) = self.collect_layer_clipped_regions(
        layer.id.idx,
        hit_start,
        hit_end,
      )
      let anchor_id = if layer.has_anchor_rect && layer.anchor.anchor_key != 0UL {
        self.find_unique_by_key(layer.anchor.anchor_key)
      } else {
        StableId::invalid()
      }
      let (anc_log_r, has_anc_log) = self.clipped_logical_anchor_rect(layer, vp)
      let mut anchor_pres = @nb.Rect::zero()
      let mut has_anchor_pres = false
      if layer.has_anchor_rect && layer.anchor.anchor_key != 0UL {
        let aid = self.find_unique_by_key(layer.anchor.anchor_key)
        if self.is_valid(aid) {
          match st_opt {
            Some(st) => {
              let _ = self.freeze_extra_presented_rect(st, aid, vp)
              let (aox, aoy, am, a_anc_clip) = self.compose_chain_for_slot(
                aid.idx,
                Some(st.accepted_local_xforms),
                vp,
              )
              let alr = self.rects[aid.idx]
              let (apx, apy, apw, aph) = am.map_rect_d(
                aox,
                aoy,
                alr.w.to_double(),
                alr.h.to_double(),
              )
              let ap_raw = @nb.Rect::new(
                Float::from_double(apx),
                Float::from_double(apy),
                Float::from_double(apw),
                Float::from_double(aph),
              )
              match ap_raw.intersect(a_anc_clip) {
                Some(cr) if cr.w > 0.0 && cr.h > 0.0 => {
                  anchor_pres = cr
                  has_anchor_pres = true
                }
                _ => ()
              }
            }
            None => ()
          }
        }
      }
      // Also freeze ancestor-clipped presented rect of layer wrapper itself (for empty-hit fallback)
      let layer_pres_raw = match xforms_opt {
        Some(_) => {
          let (ox, oy, m, _) = self.compose_chain_for_slot(
            layer.id.idx,
            xforms_opt,
            vp,
          )
          let (px, py, pw, ph) = m.map_rect_d(
            ox,
            oy,
            r.w.to_double(),
            r.h.to_double(),
          )
          @nb.Rect::new(
            Float::from_double(px),
            Float::from_double(py),
            Float::from_double(pw),
            Float::from_double(ph),
          )
        }
        None => lrect
      }
      let layer_pres = match layer_pres_raw.intersect(vp) {
        Some(cr) => cr
        None => @nb.Rect::zero()
      }
      scold.accepted_layers.push({
        id: layer.id,
        layer_idx: li,
        flags: layer.flags,
        logical_parent_layer: layer.logical_parent_layer,
        rect: layer_pres,
        anchor_id,
        anchor_rect: anc_log_r,
        has_anchor_rect: has_anc_log,
        anchor_presented_rect: anchor_pres,
        has_anchor_presented: has_anchor_pres,
        clipped_regions,
        clipped_region_ids,
        action_scope: layer.action_scope,
        action_slot: layer.action_slot,
      })
    }
  } else if self.is_valid(self.root) {
    self.publish_node_snapshot_presented(
      self.root.idx,
      0.0,
      0.0,
      Affine2D::identity(),
      vp,
      st_opt,
    )
  }

  // Freeze focused_node presented rect even if clipped outside viewport (for audit #4 & presented_rect).
  if self.focused_node.is_present() {
    match st_opt {
      Some(st) => {
        let _ = self.freeze_extra_presented_rect(st, self.focused_node, vp)
      }
      None => ()
    }
  }

  let _ = self.refresh_hover_presented()
}

///|
fn Scene::find_accepted_hit_clipped(
  self : Scene,
  id : StableId,
) -> (Int32, @nb.Rect)? {
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    if e.id == id {
      match e.rect.intersect(e.clip) {
        Some(cr) if cr.w > 0.0 && cr.h > 0.0 => return Some((i, cr))
        _ => return None
      }
    }
  }
  None
}

///|
fn Scene::higher_hit_occludes(
  self : Scene,
  owner : StableId,
  owner_hit_idx : Int32,
  x_pt : Float,
  y_pt : Float,
) -> Bool {
  let mut i = self.accepted_hits.length() - 1
  while i > owner_hit_idx {
    let e = self.accepted_hits[i]
    if e.id != owner && self.hit_admits_ext(e, x_pt, y_pt) {
      let flags = e.control_flags
      let is_scroll_only = (flags & ctrl_scroll_only) != 0U
      let is_interactive = !is_scroll_only &&
        (e.has_action || (flags & ctrl_focusable) != 0U || e.has_style_deltas)
      if is_interactive {
        return true
      }
    }
    i = i - 1
  }
  false
}

///|
/// True iff `slot` or any of its ancestors has a `Hover`-sensitive `TransformDelta` or an
/// active transform spring (either in candidate channels or last-accepted animating set).
/// Scopes hover admission latching strictly to self-induced transform motion so normal
/// non-transform apps follow layout shifts identically to HEAD.
fn Scene::is_slot_or_ancestor_hover_xform_driven(
  self : Scene,
  st : SpringState,
  slot : Int32,
) -> Bool {
  if st.xform_deltas.is_empty() &&
    st.accepted_animating_xform_ids.is_empty() &&
    st.channels.is_empty() {
    return false
  }
  let mut cur = slot
  let mut steps = 0
  let limit = self.alive.length()
  while cur >= 0 && cur < limit && self.alive[cur] && steps < limit {
    let pk = pack_stable_id({ idx: cur, gen: self.slot_gen[cur], })
    if st.accepted_animating_xform_ids.contains(pk) {
      return true
    }
    if st.xform_deltas.get(pk) is Some(deltas) {
      for d in deltas {
        if (d.mask.0 & state_hover) != 0U {
          return true
        }
      }
    }
    for ch in st.channels {
      if spring_prop_is_transform(ch.prop) && pack_stable_id(ch.id) == pk {
        return true
      }
    }
    cur = self.parents[cur]
    steps = steps + 1
  }
  false
}

///|
/// Exact DFS pre-order / layer paint-order comparator: returns `true` iff `candidate` is
/// painted strictly AFTER `owner` (works even when `owner` was self-clipped out of `accepted_hits`).
fn Scene::is_slot_painted_after(
  self : Scene,
  candidate : Int32,
  owner : Int32,
) -> Bool {
  if candidate < 0 || owner < 0 || candidate == owner {
    return false
  }
  if self.has_layer_stack() {
    let cli = self.layer_index_of({
      idx: candidate,
      gen: self.slot_gen[candidate],
    })
    let oli = self.layer_index_of({ idx: owner, gen: self.slot_gen[owner], })
    if cli != oli {
      return cli > oli
    }
  }
  let limit = self.alive.length()
  let path_c : Array[Int32] = []
  let mut cur = candidate
  let mut steps = 0
  while cur >= 0 && cur < limit && steps < limit {
    path_c.push(cur)
    cur = self.parents[cur]
    steps = steps + 1
  }
  let path_o : Array[Int32] = []
  cur = owner
  steps = 0
  while cur >= 0 && cur < limit && steps < limit {
    path_o.push(cur)
    cur = self.parents[cur]
    steps = steps + 1
  }
  let mut ic = path_c.length() - 1
  let mut io = path_o.length() - 1
  while ic >= 0 && io >= 0 && path_c[ic] == path_o[io] {
    ic = ic - 1
    io = io - 1
  }
  if io < 0 && ic >= 0 {
    return true
  }
  if ic < 0 {
    return false
  }
  let target_c = path_c[ic]
  let mut sib = self.next_sibling[path_o[io]]
  let mut guard_n = 0
  while sib >= 0 && sib < limit && guard_n < limit {
    if sib == target_c {
      return true
    }
    sib = self.next_sibling[sib]
    guard_n = guard_n + 1
  }
  false
}

///|
/// Check whether any interactive hit painted strictly higher than `owner` covers `(x_pt, y_pt)`.
/// Works both when `owner` is present in `accepted_hits` and when `owner` was self-clipped out.
fn Scene::any_higher_interactive_hit_at(
  self : Scene,
  owner : StableId,
  x_pt : Float,
  y_pt : Float,
) -> Bool {
  match self.find_accepted_hit_clipped(owner) {
    Some((oi, _)) => self.higher_hit_occludes(owner, oi, x_pt, y_pt)
    None => {
      let mut i = self.accepted_hits.length() - 1
      while i >= 0 {
        let e = self.accepted_hits[i]
        if e.id != owner && self.hit_admits_ext(e, x_pt, y_pt) {
          let flags = e.control_flags
          let is_scroll_only = (flags & ctrl_scroll_only) != 0U
          let is_interactive = !is_scroll_only &&
            (
              e.has_action ||
              (flags & ctrl_focusable) != 0U ||
              e.has_style_deltas
            )
          if is_interactive &&
            self.is_valid(e.id) &&
            self.is_slot_painted_after(e.id.idx, owner.idx) {
            return true
          }
        }
        i = i - 1
      }
      false
    }
  }
}

///|
fn Scene::clear_hover_latch_state(self : Scene, st : SpringState) -> Unit {
  st.hover_latched_owner = StableId::invalid()
  st.hover_latched_region = None
  st.hover_latched_logical_rect = None
  self.clear_hover_latched_rclip()
}

///|
/// Clear the latched hover admission region (called on scroll, cancel, or inerting).
pub fn Scene::clear_hover_latch(self : Scene) -> Unit {
  match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(st) => self.clear_hover_latch_state(st)
        None => self.clear_hover_latched_rclip()
      }
    None => ()
  }
}

///|
/// Runtime-only event-path hover latch hook called immediately after `Scene::apply_pointer` /
/// `Scene::apply_pointer_ext` (before any reconcile or `sync_spring_targets`), scoped strictly
/// to hover-transform-driven owners. Never reachable from `examples/web_preview.wasm`.
pub fn Scene::sync_hover_latch_after_pointer(
  self : Scene,
  phase : PointerPhase,
  x_pt : Float,
  y_pt : Float,
  prev_hovered : StableId,
) -> Unit {
  let st = match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(s) => s
        None => return
      }
    None => return
  }
  if phase is Cancel {
    self.clear_hover_latch_state(st)
    return
  }
  let cur_hovered = self.hovered_node
  if st.hover_latched_owner.is_present() &&
    st.hover_latched_owner == prev_hovered &&
    cur_hovered != prev_hovered &&
    !self.is_in_hovered_chain(prev_hovered) &&
    self.is_valid(prev_hovered) &&
    self.is_node_interactive_in_stack(prev_hovered) &&
    (self.control_flags[prev_hovered.idx] & ctrl_disabled) == 0U &&
    self.is_slot_or_ancestor_hover_xform_driven(st, prev_hovered.idx) &&
    st.hover_latched_logical_rect == self.abs_rect(prev_hovered) {
    let in_latched = match st.hover_latched_region {
      Some(latched_r) =>
        rect_contains_pt(latched_r, x_pt, y_pt) &&
        self.point_in_hover_latched_rclip(x_pt, y_pt)
      None => false
    }
    let in_current = match self.find_accepted_hit_clipped(prev_hovered) {
      Some((_, cur_r)) =>
        rect_contains_pt(cur_r, x_pt, y_pt) &&
        self.point_in_rclip_for_id(prev_hovered, x_pt, y_pt)
      None => false
    }
    if (in_latched || in_current) &&
      !self.any_higher_interactive_hit_at(prev_hovered, x_pt, y_pt) {
      let _ = self.set_hovered(prev_hovered)
      return
    }
  }
  if cur_hovered.is_present() &&
    self.is_valid(cur_hovered) &&
    self.is_slot_or_ancestor_hover_xform_driven(st, cur_hovered.idx) {
    if cur_hovered != st.hover_latched_owner {
      match self.find_accepted_hit_clipped(cur_hovered) {
        Some((_, cr)) => {
          st.hover_latched_owner = cur_hovered
          st.hover_latched_region = Some(cr)
          st.hover_latched_logical_rect = self.abs_rect(cur_hovered)
          self.snapshot_hover_latched_rclip(cur_hovered)
        }
        None => self.clear_hover_latch_state(st)
      }
    }
  } else {
    self.clear_hover_latch_state(st)
  }
}

///|
/// Runtime-only post-Accepted hover refresh honoring the latched admission region strictly
/// for hover-transform-driven owners whose untransformed logical rect has not shifted.
pub fn Scene::refresh_hover_presented(self : Scene) -> Bool {
  let st_opt = match self.cold {
    Some(scold) => scold.springs
    None => None
  }
  if self.is_hover_suppressed() || !self.has_pointer_pos {
    match st_opt {
      Some(st) => self.clear_hover_latch_state(st)
      None => self.clear_hover_latched_rclip()
    }
    return self.set_hovered(StableId::invalid())
  }
  let st = match st_opt {
    Some(s) => s
    None => return self.refresh_hover_ext()
  }
  if st.hover_latched_owner.is_present() &&
    st.hover_latched_owner == self.hovered_node &&
    self.is_valid(self.hovered_node) &&
    self.is_node_interactive_in_stack(self.hovered_node) &&
    (self.control_flags[self.hovered_node.idx] & ctrl_disabled) == 0U &&
    self.is_slot_or_ancestor_hover_xform_driven(st, self.hovered_node.idx) &&
    st.hover_latched_logical_rect == self.abs_rect(self.hovered_node) {
    let in_latched = match st.hover_latched_region {
      Some(latched_r) =>
        rect_contains_pt(latched_r, self.last_pointer_x, self.last_pointer_y) &&
        self.point_in_hover_latched_rclip(
          self.last_pointer_x,
          self.last_pointer_y,
        )
      None => false
    }
    let in_current = match self.find_accepted_hit_clipped(self.hovered_node) {
      Some((_, cur_r)) =>
        rect_contains_pt(cur_r, self.last_pointer_x, self.last_pointer_y) &&
        self.point_in_rclip_for_id(
          self.hovered_node,
          self.last_pointer_x,
          self.last_pointer_y,
        )
      None => false
    }
    if (in_latched || in_current) &&
      !self.any_higher_interactive_hit_at(
        self.hovered_node,
        self.last_pointer_x,
        self.last_pointer_y,
      ) {
      return false
    }
  }
  let changed = self.refresh_hover_ext()
  if self.hovered_node.is_present() &&
    self.is_valid(self.hovered_node) &&
    self.is_slot_or_ancestor_hover_xform_driven(st, self.hovered_node.idx) {
    if self.hovered_node != st.hover_latched_owner ||
      st.hover_latched_logical_rect != self.abs_rect(self.hovered_node) {
      match self.find_accepted_hit_clipped(self.hovered_node) {
        Some((_, cr)) => {
          st.hover_latched_owner = self.hovered_node
          st.hover_latched_region = Some(cr)
          st.hover_latched_logical_rect = self.abs_rect(self.hovered_node)
          self.snapshot_hover_latched_rclip(self.hovered_node)
        }
        None => self.clear_hover_latch_state(st)
      }
    }
  } else {
    self.clear_hover_latch_state(st)
  }
  changed
}

///|
/// Read-only query returning the frozen `Accepted` presented rectangle for `id`.
/// Strictly reads frozen `accepted_hits` / `accepted_extra_presented_rects` (never live `rects` or
/// scroll, so a same-generation rejected relayout / `Retry` can never leak candidate geometry).
pub fn Scene::presented_rect(self : Scene, id : StableId) -> @nb.Rect? {
  if !id.is_present() {
    return None
  }
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    if self.accepted_hits[i].id == id {
      return Some(self.accepted_hits[i].rect)
    }
  }
  match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(st) => st.accepted_extra_presented_rects.get(pack_stable_id(id))
        None => None
      }
    None => None
  }
}

///|
/// True iff `slot` or any of its ancestors had an active unconverged transform spring in the
/// last `Accepted` frame (used by `audit_scene` Check #2 overlap & Check #4 focus Warn exemptions).
fn Scene::is_slot_or_ancestor_animating_xform(
  self : Scene,
  slot : Int32,
) -> Bool {
  let ids = match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(st) if !st.accepted_animating_xform_ids.is_empty() =>
          st.accepted_animating_xform_ids
        _ => return false
      }
    None => return false
  }
  let mut cur = slot
  let mut steps = 0
  let limit = self.alive.length()
  while cur >= 0 && cur < limit && self.alive[cur] && steps < limit {
    let pk = pack_stable_id({ idx: cur, gen: self.slot_gen[cur], })
    if ids.contains(pk) {
      return true
    }
    cur = self.parents[cur]
    steps = steps + 1
  }
  false
}

///|
/// Collect all live `Exiting` accepted layers whose physical subtree has 0 remaining
/// `Running` or `TerminalAwaitingAccept` spring channels and has not yet dispatched `on_exit_done`.
/// `element::Runtime` iterates these in stable order, skipping any whose `on_exit_done` is `None`,
/// and marks + dispatches at most ONE `Some(msg)` per `Accepted` frame.
pub fn Scene::completed_exit_layers(
  self : Scene,
) -> Array[(StableId, Int32, Int32)] {
  let out : Array[(StableId, Int32, Int32)] = []
  let scold = match self.cold {
    Some(c) if c.has_layer_stack => c
    _ => return out
  }
  for al in scold.accepted_layers {
    if (al.flags & layer_flag_exiting) == 0U || !self.is_valid(al.id) {
      continue
    }
    let pk = pack_stable_id(al.id)
    let already_dispatched = match scold.springs {
      Some(st) => st.exit_done_dispatched.contains(pk)
      None => false
    }
    if already_dispatched {
      continue
    }
    let mut has_active_in_subtree = false
    match scold.springs {
      Some(st) =>
        for ch in st.channels {
          if self.is_valid(ch.id) &&
            self.is_slot_in_subtree(ch.id.idx, al.id.idx) {
            has_active_in_subtree = true
            break
          }
        }
      None => ()
    }
    if !has_active_in_subtree {
      out.push((al.id, al.action_scope, al.action_slot))
    }
  }
  out
}

///|
pub fn Scene::mark_exit_done_dispatched(self : Scene, id : StableId) -> Unit {
  if id.is_present() {
    let st = self.ensure_cold().ensure_springs()
    st.exit_done_dispatched[pack_stable_id(id)] = true
  }
}

///|
/// Diagnostic counter for tests verifying zero-spring `exit_done_dispatched` leak freedom.
pub fn Scene::exit_done_dispatched_count(self : Scene) -> Int32 {
  match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(st) => st.exit_done_dispatched.length()
        None => 0
      }
    None => 0
  }
}
