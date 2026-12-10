///|
/// Pure deterministic window computation for fixed-row-height `VirtualList`
/// (`docs/phase2-spec.md` §3.1/§3.2):
/// Returns `(first_row, end_row_exclusive)` covering bucket `bucket` of size `stride` rows
/// plus `overscan` rows on both sides, clamped to `[0, total_rows]`.
pub fn virtual_list_window(
  bucket : Int32,
  total_rows : Int32,
  row_h_pt : Double,
  viewport_h_pt : Double,
  overscan~ : Int32 = 8,
  stride~ : Int32 = 4,
) -> (Int32, Int32) {
  let safe_total = if total_rows > 0 { total_rows } else { 0 }
  if safe_total == 0 {
    return (0, 0)
  }
  let safe_stride = if stride > 0 { stride } else { 1 }
  let safe_overscan = if overscan >= 0 { overscan } else { 0 }
  let safe_bucket = if bucket > 0 { bucket } else { 0 }
  let vis_rows = if row_h_pt > 0.0 && viewport_h_pt > 0.0 {
    (viewport_h_pt / row_h_pt).ceil().to_int()
  } else {
    0
  }
  let base = safe_bucket * safe_stride
  let raw_first = base - safe_overscan
  let first = if raw_first < 0 {
    0
  } else if raw_first > safe_total {
    safe_total
  } else {
    raw_first
  }
  let raw_end = base + safe_stride + vis_rows + safe_overscan
  let end = if raw_end < first {
    first
  } else if raw_end > safe_total {
    safe_total
  } else {
    raw_end
  }
  (first, end)
}

///|
/// Deterministic non-zero namespaced key for a VirtualList row `(list_key, row_idx)`.
/// Prevents key collisions across multiple VirtualLists on the same `Scene` (V7).
pub fn virtual_list_row_key(list_key : UInt64, row_idx : Int32) -> UInt64 {
  let mut h = (list_key ^ 0x9E3779B97F4A7C15UL) +
    (row_idx.reinterpret_as_uint().to_uint64() + 1UL) * 0xBF58476D1CE4E5B9UL
  h = (h ^ (h >> 30)) * 0xBF58476D1CE4E5B9UL
  h = (h ^ (h >> 27)) * 0x94D049BB133111EBUL
  h = h ^ (h >> 31)
  if h == 0UL {
    1UL
  } else {
    h
  }
}

///|
/// Zero-spacer fixed-row-height `VirtualList` builder (`docs/phase2-spec.md` §3).
/// Enforces the strict M1/M2 geometry contract (`padding=0`, `border=0`, `Column`, `Start`,
/// `gap=0`, `Clip`, single Tab stop, exact `row_h` single-node rows, non-focusable rows).
/// Put outer borders or padding on an enclosing `div()`.
/// Contract for `on_bucket`: MUST only update the derived window/bucket state; MUST NOT
/// synchronously mutate `total_rows`, container height, or call `request_scroll`.
pub fn[Msg] virtual_list(
  list_key : UInt64,
  total_rows : Int32,
  row_h_pt : Double,
  viewport_h_pt : Double,
  bucket : Int32,
  on_bucket : (Int32) -> Msg,
  render_row : (Int32) -> Element[Msg],
  overscan~ : Int32 = 8,
  stride~ : Int32 = 4,
  active_row~ : Int32 = -1,
  on_active? : (Int32) -> Msg,
  on_activate? : (Int32) -> Msg,
) -> Element[Msg] {
  let safe_row_h = if row_h_pt.is_nan() || row_h_pt.is_inf() || row_h_pt <= 0.0 {
    20.0
  } else {
    row_h_pt
  }
  let safe_stride = if stride > 0 { stride } else { 1 }
  let safe_total = if total_rows > 0 { total_rows } else { 0 }
  let safe_bucket = if bucket > 0 { bucket } else { 0 }
  let safe_key = if list_key == 0UL {
    hash_key_str("virtual-list-default")
  } else {
    list_key
  }
  let safe_vh_d = if viewport_h_pt.is_nan() ||
    viewport_h_pt.is_inf() ||
    viewport_h_pt < 0.0 {
    0.0
  } else {
    viewport_h_pt
  }
  let safe_vh_f = Float::from_double(safe_vh_d)
  let (first_row, end_row) = virtual_list_window(
    safe_bucket,
    safe_total,
    safe_row_h,
    safe_vh_d,
    overscan~,
    stride=safe_stride,
  )
  let row_h_f = Float::from_double(safe_row_h)
  let kids : Array[Element[Msg]] = Array(capacity=end_row - first_row)
  for row = first_row; row < end_row; row = row + 1 {
    let r = render_row(row)
    r.assert_unsealed()
    // Enforce exact fixed row pitch (M2) and non-focusable row rule (V6)
    r.layout = r.layout
      .with_h(Pt(row_h_f))
      .with_min_h(Pt(row_h_f))
      .with_max_h(Pt(row_h_f))
    r.layout = {
      ..r.layout,
      flex_shrink: 0.0,
      margin_l: 0.0,
      margin_r: 0.0,
      margin_t: 0.0,
      margin_b: 0.0,
    }
    r.control_flags = r.control_flags & @engine.ctrl_focusable.lnot()
    r.key = virtual_list_row_key(safe_key, row)
    r.seal()
    kids.push(r)
  }
  let bucket_h = safe_stride.to_double() * safe_row_h
  let ad_opt : ActiveDescendantAction[Msg]? = match on_active {
    Some(handler) =>
      Some({
        target_key: 0UL,
        active_row,
        total_rows: safe_total,
        row_h: safe_row_h,
        on_active: handler,
        on_activate,
      })
    None => None
  }
  let base_layout = @engine.LayoutStyle::default()
    .with_h(Pt(safe_vh_f))
    .with_min_h(Pt(safe_vh_f))
    .with_max_h(Pt(safe_vh_f))
  let layout : @engine.LayoutStyle = {
    ..base_layout,
    direction: Column,
    align_items: Stretch,
    justify_content: Start,
    overflow: Clip,
    flex_grow: 0.0,
    flex_shrink: 0.0,
    gap: 0.0,
    pad_l: 0.0,
    pad_r: 0.0,
    pad_t: 0.0,
    pad_b: 0.0,
    border_width: 0.0,
  }
  {
    kind: Box(kids),
    is_frozen: false,
    key: safe_key,
    layout,
    paint: None,
    control_flags: @engine.ctrl_focusable | @engine.ctrl_virtual_list,
    state_deltas: [],
    action: Some({
      ..ActionEntry::empty(),
      scroll_bucket: Some(on_bucket),
      active_descendant: ad_opt,
    }),
    text_child_index: -1,
    vl_meta: Some(
      (safe_row_h, safe_total, first_row, bucket_h, safe_bucket, safe_vh_f),
    ),
    focus_scope_flags: 0U,
    focus_group_mode: @engine.focus_group_none,
    keymap_bindings: [],
    is_layer_stack_root: false,
    overlay_meta: None,
    transform: None,
    transform_deltas: [],
    springs: [],
    icon_source: None,
    icon_tint: @nb.Color::transparent(),
  }
}
