///|
let shaper : @engine.DeterministicMetricsShaper = @engine.DeterministicMetricsShaper::new()

///|
/// The real workbench, mounted on a 1200 x 800 window.
fn probe_workbench() -> @wb_app.Workbench {
  let wb = @wb_app.Workbench::load(
    platform="web-probe",
    width=1200.0,
    height=800.0,
  ) catch {
    _ => abort("probe workbench load failed")
  }
  if wb.host().state() is Loaded && wb.host().mount() != 0 {
    abort("probe workbench mount failed")
  }
  // A scroll lands after the list's first layout: lay it out once so every probe frame does.
  wb.host().flush_ext(shaper, viewport_w=1200.0, viewport_h=800.0, scale=1.0)
  |> ignore
  wb
}

///|
let workbench : @wb_app.Workbench = probe_workbench()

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
  let d = workbench.driver()
  workbench.work().scroll_to(d.root_scope(), @wb_app.wb_vl_key, offset, _ => ())
  |> ignore
  d.set_frame_time_ns((frame.to_uint64() + 1UL) * 16_666_667UL)
  let result = workbench
    .host()
    .flush_ext(
      shaper,
      submit=packet => {
        last_packet.bytes = packet
        Accepted
      },
      viewport_w=1200.0,
      viewport_h=800.0,
      scale=1.0,
    )
  guard result is Frame(_, Some(Accepted)) else {
    abort("expected a fresh Accepted frame")
  }
  let list = d.scene().find_unique_by_key(@wb_app.wb_vl_key)
  guard d.scene().scroll_offset_d(list) is Some((_, y)) else {
    abort("missing VirtualList scroll offset")
  }
  guard y == offset else { abort("VirtualList did not scroll") }
  workbench.total_rows()
}
