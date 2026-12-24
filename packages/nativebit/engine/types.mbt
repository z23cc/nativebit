///|
/// Generational identity indexing retained `Scene` slots (R3: integer IDs only).
#derive(Eq, Debug)
pub(all) struct StableId {
  idx : Int32
  gen : UInt32
}

///|
pub fn StableId::invalid() -> StableId {
  { idx: -1, gen: 0U, }
}

///|
/// Structural non-null check only; use `Scene::is_valid(id)` to check generational liveness.
pub fn StableId::is_present(self : StableId) -> Bool {
  self.idx >= 0 && self.gen != 0U
}

///|
/// Logical point (`pt`) or percentage dimension (`element`/`engine` always operate in `pt`).
#derive(Eq, Debug)
pub(all) enum Dim {
  Auto
  Pt(Float)
  Pct(Float)
}

///|
#derive(Eq, Debug)
pub(all) enum FlexDirection {
  Row
  Column
}

///|
#derive(Eq, Debug)
pub(all) enum AlignItems {
  Start
  Center
  End
  Stretch
  Baseline
}

///|
#derive(Eq, Debug)
pub(all) enum AlignSelf {
  Auto
  Start
  Center
  End
  Stretch
}

///|
#derive(Eq, Debug)
pub(all) enum JustifyContent {
  Start
  Center
  End
  SpaceBetween
  SpaceAround
  SpaceEvenly
}

///|
#derive(Eq, Debug)
pub(all) enum Overflow {
  Visible
  Clip
}

///|
fn dim_kind_bits(d : Dim) -> UInt32 {
  match d {
    Auto => 0U
    Pt(_) => 1U
    Pct(_) => 2U
  }
}

///|
fn dim_value(d : Dim) -> Float {
  match d {
    Auto => 0.0
    Pt(v) => v
    Pct(v) => v
  }
}

///|
fn decode_dim(kinds : UInt32, shift : Int32, val : Float) -> Dim {
  match (kinds >> shift) & 3U {
    1U => Pt(val)
    2U => Pct(val)
    _ => Auto
  }
}

///|
fn pack_dim_kind(kinds : UInt32, shift : Int32, d : Dim) -> UInt32 {
  let mask = 3U << shift
  (kinds & mask.lnot()) | (dim_kind_bits(d) << shift)
}

///|
/// Immutable layout style (grid track arrays are copied on construction,
/// zero shared mutable aliasing between `Element`, `FrameArena`, and `Scene`).
/// `border_width` (in logical `pt`) lives exclusively here as the single source of truth.
#derive(Eq, Debug)
pub(all) struct LayoutStyle {
  dim_kinds : UInt32
  w_val : Float
  h_val : Float
  min_w_val : Float
  min_h_val : Float
  max_w_val : Float
  max_h_val : Float
  flex_grow : Float
  flex_shrink : Float
  gap : Float
  border_width : Float
  pad_t : Float
  pad_r : Float
  pad_b : Float
  pad_l : Float
  margin_t : Float
  margin_r : Float
  margin_b : Float
  margin_l : Float
  direction : FlexDirection
  /// Track sizing for grid containers. The spans apply to children of a grid.
  grid : GridStyle
  column_span : Int32
  row_span : Int32
  /// Wrap children onto successive lines in Row. Ignored in Column.
  flex_wrap : Bool
  align_items : AlignItems
  align_self : AlignSelf
  justify_content : JustifyContent
  overflow : Overflow
}

///|
pub fn LayoutStyle::default() -> LayoutStyle {
  {
    dim_kinds: 0U,
    w_val: 0.0,
    h_val: 0.0,
    min_w_val: 0.0,
    min_h_val: 0.0,
    max_w_val: 0.0,
    max_h_val: 0.0,
    flex_grow: 0.0,
    flex_shrink: 1.0,
    gap: 0.0,
    border_width: 0.0,
    pad_t: 0.0,
    pad_r: 0.0,
    pad_b: 0.0,
    pad_l: 0.0,
    margin_t: 0.0,
    margin_r: 0.0,
    margin_b: 0.0,
    margin_l: 0.0,
    direction: Column,
    grid: plain_grid,
    column_span: 1,
    row_span: 1,
    flex_wrap: false,
    align_items: Stretch,
    align_self: Auto,
    justify_content: Start,
    overflow: Visible,
  }
}

///|
pub fn LayoutStyle::w(self : LayoutStyle) -> Dim {
  decode_dim(self.dim_kinds, 0, self.w_val)
}

///|
pub fn LayoutStyle::with_w(self : LayoutStyle, d : Dim) -> LayoutStyle {
  {
    ..self,
    dim_kinds: pack_dim_kind(self.dim_kinds, 0, d),
    w_val: dim_value(d),
  }
}

///|
pub fn LayoutStyle::h(self : LayoutStyle) -> Dim {
  decode_dim(self.dim_kinds, 2, self.h_val)
}

///|
pub fn LayoutStyle::with_h(self : LayoutStyle, d : Dim) -> LayoutStyle {
  {
    ..self,
    dim_kinds: pack_dim_kind(self.dim_kinds, 2, d),
    h_val: dim_value(d),
  }
}

///|
pub fn LayoutStyle::min_w(self : LayoutStyle) -> Dim {
  decode_dim(self.dim_kinds, 4, self.min_w_val)
}

///|
pub fn LayoutStyle::with_min_w(self : LayoutStyle, d : Dim) -> LayoutStyle {
  {
    ..self,
    dim_kinds: pack_dim_kind(self.dim_kinds, 4, d),
    min_w_val: dim_value(d),
  }
}

///|
pub fn LayoutStyle::min_h(self : LayoutStyle) -> Dim {
  decode_dim(self.dim_kinds, 6, self.min_h_val)
}

///|
pub fn LayoutStyle::with_min_h(self : LayoutStyle, d : Dim) -> LayoutStyle {
  {
    ..self,
    dim_kinds: pack_dim_kind(self.dim_kinds, 6, d),
    min_h_val: dim_value(d),
  }
}

///|
pub fn LayoutStyle::max_w(self : LayoutStyle) -> Dim {
  decode_dim(self.dim_kinds, 8, self.max_w_val)
}

///|
pub fn LayoutStyle::with_max_w(self : LayoutStyle, d : Dim) -> LayoutStyle {
  {
    ..self,
    dim_kinds: pack_dim_kind(self.dim_kinds, 8, d),
    max_w_val: dim_value(d),
  }
}

///|
pub fn LayoutStyle::max_h(self : LayoutStyle) -> Dim {
  decode_dim(self.dim_kinds, 10, self.max_h_val)
}

///|
pub fn LayoutStyle::with_max_h(self : LayoutStyle, d : Dim) -> LayoutStyle {
  {
    ..self,
    dim_kinds: pack_dim_kind(self.dim_kinds, 10, d),
    max_h_val: dim_value(d),
  }
}

///|
/// Immutable M1.1 minimal paint properties in logical `pt`
/// (no `outline_*`; those belong to M1.2 `PaintPatch` / resolved `PaintProps`).
#derive(Eq, Debug)
pub(all) struct PaintStyle {
  bg : @nb.Color
  border_color : @nb.Color
  radius : @nb.Corners
  shadows : ReadOnlyArray[Shadow]
  opacity : Float
  /// A gradient or lines over `bg`, `BoxFill::none()` by default.
  fill : BoxFill
  /// Above 0, the box shows what lies behind it blurred, with `backdrop_tint` over it, instead of
  /// `bg`. It is the standard deviation, the number CSS gives `blur()`. Give the box an opaque
  /// `bg` that reads the same: it shows wherever there is no blur, which is a host without
  /// `host_cap_backdrop_blur`, a system set to less transparency, a window without a surface host,
  /// a box past the limits `BlurCost` counts, and one the host lacks the memory for. A box with a
  /// `fill`, a surface or a picture shows that and no blur.
  backdrop_blur_pt : Float
  backdrop_tint : @nb.Color
}

///|
pub fn PaintStyle::default() -> PaintStyle {
  {
    bg: @nb.Color::transparent(),
    border_color: @nb.Color::transparent(),
    radius: @nb.Corners::zero(),
    shadows: [],
    opacity: 1.0,
    fill: BoxFill::none(),
    backdrop_blur_pt: 0.0,
    backdrop_tint: @nb.Color::transparent(),
  }
}

///|
#derive(Eq, Debug)
pub(all) struct TextStyle {
  font_size_pt : Float
  color : @nb.Color
  wrap : Bool
  /// Weight, slant, family, alignment, line height and truncation: see `TextStyle::with_format`.
  format : TextFormat
}

///|
/// Do the two differ in more than their text color?
fn TextStyle::lays_out_unlike(self : TextStyle, other : TextStyle) -> Bool {
  !(self.font_size_pt == other.font_size_pt &&
  self.wrap == other.wrap &&
  self.format == other.format)
}

///|
/// Shared, because reconcile takes one for every box.
let default_text_style : TextStyle = {
  font_size_pt: 14.0,
  color: @nb.Color::rgb(255, 255, 255),
  wrap: true,
  format: {
    bits: 0U,
    line_height: 0.0,
    letter_spacing: 0,
    runs: None,
    ops: None,
  },
}

///|
pub fn TextStyle::default() -> TextStyle {
  default_text_style
}

///|
/// Pure-value color/width configuration for `TextOverlay` painting (zero closures, R1/R2/R3).
#derive(Eq, Debug)
pub(all) struct TextOverlayStyle {
  selection_bg : @nb.Color
  caret_color : @nb.Color
  underline_unselected : @nb.Color
  underline_selected : @nb.Color
  caret_w_pt : Float
}

///|
pub fn TextOverlayStyle::default() -> TextOverlayStyle {
  {
    selection_bg: @nb.Color::rgba(59, 130, 246, 85),
    caret_color: @nb.Color::rgb(56, 189, 248),
    underline_unselected: @nb.Color::rgba(148, 163, 184, 220),
    underline_selected: @nb.Color::rgb(56, 189, 248),
    caret_w_pt: 1.5,
  }
}

///|
/// Single overlay rectangle in text-local logical `pt` relative to the text origin.
#derive(Eq, Debug)
pub(all) struct OverlayQuad {
  rect : @nb.Rect
  color : @nb.Color
}

///|
/// Pure-data per-Text-slot overlay encoded in NBFP v1 paint order:
/// background -> `selection_rects` -> `DrawShape` -> `marked_underlines` -> `caret_rect`.
#derive(Eq, Debug)
pub(all) struct TextOverlay {
  shape_id : UInt32
  font_epoch : UInt32
  selection_rects : Array[OverlayQuad]
  marked_underlines : Array[OverlayQuad]
  caret_rect : @nb.Rect?
  caret_color : @nb.Color
}

///|
/// Viewport-space caret geometry published strictly on `SubmitResult::Accepted` (single source of truth).
#derive(Eq, Debug)
pub(all) struct CaretGeometry {
  caret_utf16 : Int32
  rect_pt : @nb.Rect
  visible : Bool
}

///|
#derive(Eq, Debug)
pub(all) enum NodeKindTag {
  Box
  Text
}

///|
/// Relative layout geometry in logical `pt` (never caches expanded absolute coordinates).
#derive(Eq, Debug)
pub(all) struct LayoutRect {
  x : Float
  y : Float
  w : Float
  h : Float
  content_w : Float
  content_h : Float
}

///|
pub fn LayoutRect::zero() -> LayoutRect {
  { x: 0.0, y: 0.0, w: 0.0, h: 0.0, content_w: 0.0, content_h: 0.0, }
}

///|
/// Filter all NaN / Inf components to `0.0` at the layout output boundary.
pub fn LayoutRect::sanitize(self : LayoutRect) -> LayoutRect {
  {
    x: @nb.sanitize_float(self.x),
    y: @nb.sanitize_float(self.y),
    w: @nb.sanitize_float(self.w),
    h: @nb.sanitize_float(self.h),
    content_w: @nb.sanitize_float(self.content_w),
    content_h: @nb.sanitize_float(self.content_h),
  }
}

///|
#derive(Eq, Debug)
pub(all) enum SubmitResult {
  Accepted
  Retry
  NeedFull
  NeedReshape
  UnsupportedFeature
  NeedIconRefresh
}

///|
#derive(Eq, Debug)
pub(all) enum HostSignal {
  AppearanceChanged(Bool)
  CloseRequested
  WindowOccluded
  WindowExposed
  ViewportChanged(Int32, Int32, Float)
  WindowFocusChanged(Bool)
  /// The window's content origin in screen logical points, from the host.
  /// Not sent on the Web, where windows have no screen place.
  WindowMoved(Float, Float)
}

///|
pub let dirty_view : UInt32 = 1U

///|
pub let dirty_layout : UInt32 = 2U

///|
pub let dirty_paint : UInt32 = 4U

///|
pub let dirty_scroll : UInt32 = 8U

///|
/// Set whenever anything frozen inside `AcceptedHitEntry` may have changed: geometry,
/// scroll, structure, `action_*`, `control_flags`, style-delta presence, `overflow`,
/// `border_width`, `text_slot` or the Overlay stack. `publish_accepted_snapshot` rebuilds
/// `accepted_hits` only when this bit (or a viewport change) demands it, and clears it on
/// publish. A `Retry` frame never publishes, so the bit survives until the next `Accepted`.
pub let dirty_hit : UInt32 = 16U
