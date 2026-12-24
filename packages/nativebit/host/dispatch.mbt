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
/// keeping `packages/nativebit/engine/events.mbt` frozen (0 B impact on `examples/web_preview.wasm`).
///
/// Mobile/Web layout-occlusion extensions (`SafeAreaInsetsChanged`, `KeyboardFrameChanged`)
/// strictly carry the monotonic `metrics_gen` shared with `ViewportChanged` & `drag_rects`.
#derive(Eq, Debug)
pub(all) enum HostCommand {
  AppQuitRequested(UInt64)
  MenuCommand(UInt32, UInt64, UInt32)
  DialogCompleted(UInt64, DialogResult)
  FilesDropped(UInt32, Float, Float, Array[String])
  TextDropped(UInt32, Float, Float, String)
  /// `(window_id, metrics_gen, top_pt, right_pt, bottom_pt, left_pt)`
  SafeAreaInsetsChanged(UInt32, UInt32, Float, Float, Float, Float)
  /// `(window_id, metrics_gen, x_pt, y_pt, w_pt, h_pt, anim_ms, visible)`
  KeyboardFrameChanged(UInt32, UInt32, Float, Float, Float, Float, UInt32, Bool)
  AppLifecycleChanged(AppLifecycleState)
  ToolbarAction(UInt32, UInt32)
}

///|
/// One ordered item drained from the app-level 64-bit sequenced dispatch ledger.
/// Shared by macOS, Windows, iOS and Web hosts.
#derive(Eq, Debug)
pub(all) enum DispatchItem {
  Events(UInt32, Array[@engine.HostEvent])
  Command(HostCommand)
  /// The window, the action and the revision of the AX tree its client held; `rev` `0` stands for
  /// the last one the window took.
  AxAction(UInt32, AxAction, rev~ : UInt32)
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
