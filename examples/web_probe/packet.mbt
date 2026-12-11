///|
let runtime : @element.Runtime[@wb_app.WorkbenchState, @wb_app.WorkbenchMsg] = @element.Runtime::new(
  @wb_app.workbench_app(),
  @wb_app.WorkbenchState::initial(w_px=1200, h_px=800, scale=1.0),
  1200.0,
  800.0,
  1.0,
)

///|
let shaper : @engine.DeterministicMetricsShaper = @engine.DeterministicMetricsShaper::new()

///|
priv struct PacketSlot {
  mut bytes : FixedArray[Byte]
}

///|
let last_packet : PacketSlot = { bytes: [], }

///|
fn accepted_packet() -> FixedArray[Byte] {
  last_packet.bytes
}

///|
#export_name("probe_scroll")
pub fn probe_scroll(frame : Int32) -> Int32 {
  let offset = frame.to_double() * 2000.0 + 0.25
  runtime.request_scroll(@wb_app.wb_vl_key, 0.0, offset)
  let result = runtime.frame(
    [],
    (frame.to_uint64() + 1UL) * 16_666_667UL,
    shaper,
    packet => {
      last_packet.bytes = packet
      Accepted
    },
  ) catch {
    _ => abort("probe NBFP encoding failed")
  }
  guard result is Some(Accepted) else {
    abort("expected a fresh Accepted frame")
  }
  let list = runtime.scene().find_unique_by_key(@wb_app.wb_vl_key)
  guard runtime.scene().scroll_offset_d(list) is Some((_, y)) else {
    abort("missing VirtualList scroll offset")
  }
  guard y == offset else { abort("VirtualList did not scroll") }
  runtime.state().total_rows
}
