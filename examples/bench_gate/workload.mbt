///|
using @shared {
  type Workload,
  type BenchInput,
  viewport_w,
  viewport_h,
  scale,
  clear_color,
  list_key,
  root_key,
  field_key,
  editor_text_key,
  log_key,
  field_color,
  list_rows,
  list_row_h,
  list_row_gap,
  grid_rows,
  grid_columns,
  cell_width,
  cell_height,
  list_row_inner_layout,
  list_label,
  grid_row_key,
  cell_key,
  list_label_key,
  workload_row_inner_key,
  workload_log_label_key,
  summarize_frame,
  packet_digest,
  packet_parity_digests,
}

///|
priv struct BenchFixture {
  scene : @engine.Scene
  step : (BenchInput, UInt64) -> @engine.SubmitResult? raise @engine.PacketError
  dispose : () -> Unit
  ime : () -> BenchIme?
}
