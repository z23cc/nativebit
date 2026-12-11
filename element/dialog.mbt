///|
/// Non-blocking native file dialog specification, port trait, and deterministic test double
/// (`docs/phase3-spec.md` §2.2.2).
/// Strictly outside `engine/` so `examples/web_preview.wasm` stays +0 B / +0 funcs.
pub let dialog_spec_magic : UInt32 = 0x4E424447U // "NBDG"

///|
pub let dialog_spec_version : UInt32 = 1U

///|
#derive(Eq, Debug)
pub(all) enum FileDialogKind {
  OpenOne
  OpenMany
  Save
}

///|
pub fn FileDialogKind::to_wire_u32(self : FileDialogKind) -> UInt32 {
  match self {
    OpenOne => 1U
    OpenMany => 2U
    Save => 3U
  }
}

///|
#derive(Eq, Debug)
pub(all) struct FileDialogSpec {
  title : String
  prompt : String
  default_name : String
  default_dir : String
  allowed_extensions : Array[String]
  can_choose_directories : Bool
}

///|
pub fn FileDialogSpec::new(
  title~ : String = "",
  prompt~ : String = "",
  default_name~ : String = "",
  default_dir~ : String = "",
  allowed_extensions~ : Array[String] = [],
  can_choose_directories~ : Bool = false,
) -> FileDialogSpec {
  {
    title,
    prompt,
    default_name,
    default_dir,
    allowed_extensions,
    can_choose_directories,
  }
}

///|
fn push_len_prefixed_utf8(out : Array[Byte], s : String) -> Unit {
  let b = @utf8.encode(s)
  write_u32_le(out, b.length().reinterpret_as_uint())
  for i = 0; i < b.length(); i = i + 1 {
    out.push(b[i])
  }
}

///|
/// Encode `FileDialogSpec` into little-endian `NBDG` v1 binary wire format for `nb_host_dialog_begin`.
pub fn encode_file_dialog_spec(spec : FileDialogSpec) -> FixedArray[Byte] {
  let out : Array[Byte] = Array(capacity=64)
  write_u32_le(out, dialog_spec_magic)
  write_u32_le(out, dialog_spec_version)
  let flags : UInt32 = if spec.can_choose_directories { 1U } else { 0U }
  write_u32_le(out, flags)
  write_u32_le(out, spec.allowed_extensions.length().reinterpret_as_uint())
  push_len_prefixed_utf8(out, spec.title)
  push_len_prefixed_utf8(out, spec.prompt)
  push_len_prefixed_utf8(out, spec.default_name)
  push_len_prefixed_utf8(out, spec.default_dir)
  for ext in spec.allowed_extensions {
    push_len_prefixed_utf8(out, ext)
  }
  FixedArray::makei(out.length(), fn(i) { out[i] })
}

///|
/// Non-blocking file dialog host port (`docs/phase3-spec.md` §2.2.2).
/// Never runs modal nested loops; completions arrive asynchronously as `HostCommand::DialogCompleted`.
pub(open) trait DialogPort {
  fn begin_file_dialog(Self, UInt32, FileDialogKind, FileDialogSpec) -> Result[
    UInt64,
    String,
  ]
  fn cancel_file_dialog(Self, UInt64) -> Bool
}

///|
priv struct DetDialogEntry {
  window_id : UInt32
  kind : FileDialogKind
  spec : FileDialogSpec
  mut pending : Bool
  mut result : DialogResult?
}

///|
/// Pure MoonBit deterministic `DialogPort` matching macOS `NSOpenPanel`/`NSSavePanel` sheet
/// semantics 1:1 (single active sheet per window, global monotonic non-reused `request_id`,
/// window close cancels ONLY `Pending` requests and never overwrites finalized `Selected` results).
pub struct DeterministicDialogPort {
  priv mut next_req_id : UInt64
  priv mut req_id_exhausted : Bool
  priv entries : Map[UInt64, DetDialogEntry]
  priv active_by_window : Map[UInt32, UInt64]
  priv completed_queue : Array[HostCommand]
}

///|
pub fn DeterministicDialogPort::new() -> DeterministicDialogPort {
  {
    next_req_id: 1UL,
    req_id_exhausted: false,
    entries: Map([]),
    active_by_window: Map([]),
    completed_queue: [],
  }
}

///|
pub fn DeterministicDialogPort::active_request_for_window(
  self : DeterministicDialogPort,
  window_id : UInt32,
) -> UInt64? {
  self.active_by_window.get(window_id)
}

///|
pub fn DeterministicDialogPort::is_pending(
  self : DeterministicDialogPort,
  req_id : UInt64,
) -> Bool {
  match self.entries.get(req_id) {
    Some(e) => e.pending
    None => false
  }
}

///|
pub fn DeterministicDialogPort::spec_of(
  self : DeterministicDialogPort,
  req_id : UInt64,
) -> (FileDialogKind, FileDialogSpec)? {
  match self.entries.get(req_id) {
    Some(e) => Some((e.kind, e.spec))
    None => None
  }
}

///|
pub fn DeterministicDialogPort::result_of(
  self : DeterministicDialogPort,
  req_id : UInt64,
) -> DialogResult? {
  match self.entries.get(req_id) {
    Some(e) => e.result
    None => None
  }
}

///|
fn DeterministicDialogPort::finalize(
  self : DeterministicDialogPort,
  req_id : UInt64,
  res : DialogResult,
) -> Bool {
  match self.entries.get(req_id) {
    Some(e) => {
      if !e.pending {
        // Stale callback or post-finalization cancel: never overwrite terminal result!
        return false
      }
      e.pending = false
      e.result = Some(res)
      if self.active_by_window.get(e.window_id) == Some(req_id) {
        self.active_by_window.remove(e.window_id)
      }
      self.completed_queue.push(DialogCompleted(req_id, res))
      true
    }
    None => false
  }
}

///|
pub fn DeterministicDialogPort::complete_selected(
  self : DeterministicDialogPort,
  req_id : UInt64,
  paths : Array[String],
) -> Bool {
  self.finalize(req_id, Selected(paths.copy()))
}

///|
pub fn DeterministicDialogPort::complete_cancelled(
  self : DeterministicDialogPort,
  req_id : UInt64,
) -> Bool {
  self.finalize(req_id, Cancelled)
}

///|
pub fn DeterministicDialogPort::complete_failed(
  self : DeterministicDialogPort,
  req_id : UInt64,
  reason : String,
) -> Bool {
  self.finalize(req_id, Failed(reason))
}

///|
/// Simulate host-window closure: cancels ONLY a `Pending` sheet on `window_id`, never
/// overwriting an already-finalized `Selected` result.
pub fn DeterministicDialogPort::on_window_closed(
  self : DeterministicDialogPort,
  window_id : UInt32,
) -> Bool {
  match self.active_by_window.get(window_id) {
    Some(req_id) => self.finalize(req_id, Cancelled)
    None => false
  }
}

///|
pub fn DeterministicDialogPort::drain_commands(
  self : DeterministicDialogPort,
) -> Array[HostCommand] {
  let out = self.completed_queue.copy()
  self.completed_queue.clear()
  out
}

///|
pub fn DeterministicDialogPort::begin_file_dialog(
  self : DeterministicDialogPort,
  window_id : UInt32,
  kind : FileDialogKind,
  spec : FileDialogSpec,
) -> Result[UInt64, String] {
  if window_id == 0U {
    return Err("invalid_window_id")
  }
  if self.active_by_window.get(window_id) is Some(_) {
    return Err("dialog_busy")
  }
  if self.req_id_exhausted || self.next_req_id == 0UL {
    return Err("request_id_exhausted")
  }
  let req_id = self.next_req_id
  if req_id == 0xFFFF_FFFF_FFFF_FFFFUL {
    self.req_id_exhausted = true
  } else {
    self.next_req_id = req_id + 1UL
  }
  self.entries[req_id] = { window_id, kind, spec, pending: true, result: None, }
  self.active_by_window[window_id] = req_id
  Ok(req_id)
}

///|
pub fn DeterministicDialogPort::cancel_file_dialog(
  self : DeterministicDialogPort,
  req_id : UInt64,
) -> Bool {
  self.finalize(req_id, Cancelled)
}

///|
pub impl DialogPort for DeterministicDialogPort with fn begin_file_dialog(
  self,
  window_id,
  kind,
  spec,
) {
  DeterministicDialogPort::begin_file_dialog(self, window_id, kind, spec)
}

///|
pub impl DialogPort for DeterministicDialogPort with fn cancel_file_dialog(
  self,
  req_id,
) {
  DeterministicDialogPort::cancel_file_dialog(self, req_id)
}
