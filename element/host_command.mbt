///|
/// Completion result of a non-blocking native file dialog (`NSOpenPanel` / `NSSavePanel` /
/// Windows `IFileDialog`), delivered via the app-level sequenced dispatch ledger
/// (`docs/phase3-spec.md` §2.1 & §2.2, `docs/phase4-spec.md` §1.3).
#derive(Eq, Debug)
pub(all) enum DialogResult {
  Selected(Array[String])
  Cancelled
  Failed(String)
}

///|
/// Cross-platform app lifecycle state delivered over `HostCommand` (0 B impact on `web_preview.wasm`).
#derive(Eq, Debug)
pub(all) enum AppLifecycleState {
  Active
  Inactive
  Background
  MemoryPressure
}

///|
/// Out-of-band host commands serialized alongside `HostEvent` records through the app-level
/// 64-bit sequenced dispatch ledger (`docs/phase3-spec.md` §2.1, `docs/phase4-spec.md` §2.1),
/// keeping `engine/events.mbt` frozen (0 B impact on `examples/web_preview.wasm`).
///
/// Mobile/Web layout-occlusion extensions (`SafeAreaInsetsChanged`, `KeyboardFrameChanged`)
/// strictly carry the monotonic `metrics_gen` shared with `ViewportChanged` & `drag_rects`.
#derive(Eq, Debug)
pub(all) enum HostCommand {
  AppQuitRequested(UInt64)
  MenuCommand(UInt32, UInt64, UInt32)
  DialogCompleted(UInt64, DialogResult)
  FilesDropped(UInt32, Float, Float, Array[String])
  /// `(window_id, metrics_gen, top_pt, right_pt, bottom_pt, left_pt)`
  SafeAreaInsetsChanged(UInt32, UInt32, Float, Float, Float, Float)
  /// `(window_id, metrics_gen, x_pt, y_pt, w_pt, h_pt, anim_ms, visible)`
  KeyboardFrameChanged(UInt32, UInt32, Float, Float, Float, Float, UInt32, Bool)
  AppLifecycleChanged(AppLifecycleState)
  ToolbarAction(UInt32, UInt32)
}

///|
/// One ordered item drained from the app-level 64-bit sequenced dispatch ledger.
/// Defined in pure `element` so all OS hosts (macOS, Windows, iOS, Web) share one type.
#derive(Eq, Debug)
pub(all) enum DispatchItem {
  Events(UInt32, Array[@engine.HostEvent])
  Command(HostCommand)
  AxAction(UInt32, AxAction)
}

///|
/// Ordered cross-channel dispatch batch returned by platform pumps or constructed by push callbacks.
/// Callers MUST process all `items` in order, sync IME models across focus boundaries, and
/// acknowledge `max_barrier_serial` strictly outside synchronous OS callback stacks.
#derive(Eq, Debug)
pub(all) struct DispatchBatch {
  items : Array[DispatchItem]
  max_barrier_serial : UInt64
}

///|
/// Result of one non-blocking `HostSession::step_window` call (`docs/phase4-spec.md` §1.1 & §2.1).
#derive(Eq, Debug)
pub(all) struct FrameDemand {
  needs_frame : Bool
  max_ack_serial : UInt64
  submitted : @engine.SubmitResult?
}

///|
/// Group 2: Host shell & input capability bits (`docs/phase4-spec.md` §1.3),
/// kept strictly separate from `NBEX` render capability bits (`@engine.host_cap_*`).
pub let shell_cap_none : UInt32 = 0U

///|
pub let shell_cap_multi_window : UInt32 = 1U

///|
pub let shell_cap_native_menubar : UInt32 = 2U

///|
pub let shell_cap_aux_panel : UInt32 = 4U

///|
pub let shell_cap_system_file_dialog : UInt32 = 8U

///|
pub let shell_cap_hover_pointer : UInt32 = 16U

///|
pub let shell_cap_touch_direct : UInt32 = 32U

///|
pub let shell_cap_soft_keyboard : UInt32 = 64U

///|
pub let shell_cap_safe_area_insets : UInt32 = 128U

///|
pub let shell_cap_sf_symbols : UInt32 = 256U

///|
pub let shell_cap_sync_clipboard : UInt32 = 512U

///|
pub let shell_cap_reliable_ax_detection : UInt32 = 1024U

///|
/// Host accepts `NBAX` v2 packets (checkable roles); see `check_nbax_v2`.
pub let shell_cap_nbax_v2 : UInt32 = 2048U

///|
/// Host supports NBAX v3 tabs, list options and explicit expand/collapse.
pub let shell_cap_nbax_v3 : UInt32 = 4096U

///|
/// Host supports NBAX v4 tooltips, polite status announcements and modal dialogs.
pub let shell_cap_nbax_v4 : UInt32 = 8192U

///|
/// Host supports NBAX v5 invalid controls and their error message nodes.
pub let shell_cap_nbax_v5 : UInt32 = 16384U

///|
/// Default desktop macOS shell capability mask (`0x071FU`).
pub let shell_cap_macos_default : UInt32 = shell_cap_multi_window |
  shell_cap_native_menubar |
  shell_cap_aux_panel |
  shell_cap_system_file_dialog |
  shell_cap_hover_pointer |
  shell_cap_sf_symbols |
  shell_cap_sync_clipboard |
  shell_cap_reliable_ax_detection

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
