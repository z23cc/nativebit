///|
/// Result of one non-blocking `HostSession::step_window` call (`docs/phase4-spec.md` §1.1 & §2.1).
#derive(Eq, Debug)
pub(all) struct FrameDemand {
  needs_frame : Bool
  max_ack_serial : UInt64
  submitted : @engine.SubmitResult?
}

///|
/// Static-generic non-blocking single-window step driver (`docs/phase4-spec.md` §1.1 & §2.1).
/// Works identically for pull-loop desktop hosts (macOS/Windows) and push-callback hosts
/// (iOS `CADisplayLink` / Web `requestAnimationFrame`) with zero trait objects on the hot path.
pub fn[
  State,
  Msg,
  T : @engine.TextLayoutPort,
  P : @engine.IconPort,
  H : HostOutboundPort,
  C : ClipboardPort,
] step_window(
  rt : Runtime[State, Msg],
  window_id : UInt32,
  batch : DispatchBatch,
  now_ns : UInt64,
  shaper : T,
  icons : P,
  host : H,
  clipboard : C,
  on_command : (HostCommand) -> Unit,
  submit : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult,
  render_due~ : Bool = true,
) -> FrameDemand raise @engine.PacketError {
  let mut had_input = false
  for item in batch.items {
    match item {
      Events(wid, evs) =>
        if wid == window_id && !evs.is_empty() {
          rt.process_events_with_host(evs, now_ns, shaper, host, clipboard)
          had_input = true
        }
      Command(cmd) => on_command(cmd)
      AxAction(wid, act) =>
        if wid == window_id {
          if rt.apply_ax_action_with_host(act, host) {
            had_input = true
          }
        }
    }
  }
  let submitted = if render_due && (had_input || rt.needs_tick()) {
    rt.frame_with_host_ext([], now_ns, shaper, icons, host, clipboard, submit)
  } else {
    None
  }
  {
    needs_frame: rt.needs_tick(),
    max_ack_serial: batch.max_barrier_serial,
    submitted,
  }
}
