///|
/// Completion result of a non-blocking native file dialog (`NSOpenPanel` / `NSSavePanel`),
/// delivered via the app-level sequenced dispatch ledger (`docs/phase3-spec.md` §2.1 & §2.2).
#derive(Eq, Debug)
pub(all) enum DialogResult {
  Selected(Array[String])
  Cancelled
  Failed(String)
}

///|
/// Out-of-band host commands serialized alongside `HostEvent` records through the app-level
/// 64-bit sequenced dispatch ledger (`docs/phase3-spec.md` §2.1), keeping `engine/events.mbt`
/// frozen (0 B impact on `examples/web_preview.wasm`).
#derive(Eq, Debug)
pub(all) enum HostCommand {
  AppQuitRequested(UInt64)
  MenuCommand(UInt32, UInt64, UInt32)
  DialogCompleted(UInt64, DialogResult)
  FilesDropped(UInt32, Float, Float, Array[String])
}
