///|
/// Hot-restart / UI persistence hooks & deterministic restore state machine
/// (`docs/phase2-batch2-spec.md` §2.4). Keeps `App[State, Msg]` source-compatible (zero breaking changes).
pub(all) struct PersistHooks[State] {
  version : Int32
  persist : (State) -> String
  restore : (String, State) -> State?
}

///|
/// Outcome summary for `Runtime::restore_persist_slice` and `Runtime::last_restore_report`.
#derive(Eq, Debug)
pub(all) struct PersistRestoreReport {
  version_mismatch : Bool
  app_restored : Bool
  applied_scrolls : Int32
  pending_vl_scrolls : Int32
  expired_vl_scrolls : Int32
  missing_keys : Int32
  duplicate_keys : Int32
  focus_restored : Bool
  warnings : Array[String]
}

///|
pub fn PersistRestoreReport::empty() -> PersistRestoreReport {
  {
    version_mismatch: false,
    app_restored: false,
    applied_scrolls: 0,
    pending_vl_scrolls: 0,
    expired_vl_scrolls: 0,
    missing_keys: 0,
    duplicate_keys: 0,
    focus_restored: false,
    warnings: [],
  }
}

///|
priv struct PendingVlRestore {
  key : UInt64
  first_row : Int32
  offset_bits : UInt64
  row_h_bits : UInt64
  mut wait_frames : Int32
}

///|
priv struct PendingPersistRestore {
  plain_scrolls : Array[(UInt64, UInt64, UInt64)]
  vl_scrolls : Array[PendingVlRestore]
  mut focused_key : UInt64
  max_vl_wait_frames : Int32
  app_restored : Bool
  mut applied_scrolls : Int32
  mut expired_vl_scrolls : Int32
  mut missing_keys : Int32
  mut duplicate_keys : Int32
  mut focus_restored : Bool
  warnings : Array[String]
}

///|
fn PendingPersistRestore::to_report(
  self : PendingPersistRestore,
) -> PersistRestoreReport {
  {
    version_mismatch: false,
    app_restored: self.app_restored,
    applied_scrolls: self.applied_scrolls,
    pending_vl_scrolls: self.vl_scrolls.length(),
    expired_vl_scrolls: self.expired_vl_scrolls,
    missing_keys: self.missing_keys,
    duplicate_keys: self.duplicate_keys,
    focus_restored: self.focus_restored,
    warnings: self.warnings.copy(),
  }
}

///|
fn u64_to_hex(v : UInt64) -> String {
  let digits = "0123456789abcdef"
  let sb = StringBuilder()
  for i = 15; i >= 0; i = i - 1 {
    let nib = ((v >> (i * 4)) & 0xFUL).to_int()
    sb.write_char(digits.code_unit_at(nib).to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
fn parse_u64_hex(s : String) -> UInt64? {
  if s.length() == 0 || s.length() > 16 {
    return None
  }
  let mut acc = 0UL
  for i = 0; i < s.length(); i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    let d = if c >= 48 && c <= 57 {
      c - 48
    } else if c >= 97 && c <= 102 {
      c - 97 + 10
    } else if c >= 65 && c <= 70 {
      c - 65 + 10
    } else {
      return None
    }
    acc = (acc << 4) | d.to_uint64()
  }
  Some(acc)
}

///|
fn parse_i32_dec(s : String) -> Int32? {
  if s.length() == 0 {
    return None
  }
  let mut neg = false
  let mut start = 0
  if s.code_unit_at(0).to_int() == 45 {
    neg = true
    start = 1
    if s.length() == 1 {
      return None
    }
  }
  let mut acc : Int64 = 0L
  for i = start; i < s.length(); i = i + 1 {
    let c = s.code_unit_at(i).to_int()
    if c < 48 || c > 57 {
      return None
    }
    acc = acc * 10L + (c - 48).to_int64()
    if acc > 2147483648L {
      return None
    }
  }
  let signed = if neg { -acc } else { acc }
  if signed < -2147483648L || signed > 2147483647L {
    return None
  }
  Some(signed.to_int())
}

///|
fn escape_payload(s : String) -> String {
  let sb = StringBuilder()
  for i = 0; i < s.length(); i = i + 1 {
    let cu = s.code_unit_at(i).to_int()
    if cu == 92 {
      sb.write_string("\\\\")
    } else if cu == 10 {
      sb.write_string("\\n")
    } else if cu == 13 {
      sb.write_string("\\r")
    } else {
      sb.write_char(cu.unsafe_to_char())
    }
  }
  sb.to_string()
}

///|
fn unescape_payload(s : String) -> String? {
  let sb = StringBuilder()
  let mut i = 0
  while i < s.length() {
    let cu = s.code_unit_at(i).to_int()
    if cu == 92 {
      if i + 1 >= s.length() {
        return None
      }
      let nx = s.code_unit_at(i + 1).to_int()
      if nx == 92 {
        sb.write_char('\\')
      } else if nx == 110 {
        sb.write_char('\n')
      } else if nx == 114 {
        sb.write_char('\r')
      } else {
        return None
      }
      i = i + 2
    } else {
      sb.write_char(cu.unsafe_to_char())
      i = i + 1
    }
  }
  Some(sb.to_string())
}

///|
fn split_lines_lf(s : String) -> Array[String] {
  let out : Array[String] = []
  let mut start = 0
  for i = 0; i < s.length(); i = i + 1 {
    if s.code_unit_at(i).to_int() == 10 {
      out.push(s.unsafe_substring(start~, end=i))
      start = i + 1
    }
  }
  if start <= s.length() {
    out.push(s.unsafe_substring(start~, end=s.length()))
  }
  out
}

///|
fn split_spaces(s : String) -> Array[String] {
  let out : Array[String] = []
  let mut start = 0
  for i = 0; i < s.length(); i = i + 1 {
    if s.code_unit_at(i).to_int() == 32 {
      if i > start {
        out.push(s.unsafe_substring(start~, end=i))
      }
      start = i + 1
    }
  }
  if start < s.length() {
    out.push(s.unsafe_substring(start~, end=s.length()))
  }
  out
}

///|
/// Serialize `(app_version, app_payload, UiPersistSlice)` using lossless IEEE-754 hex bit patterns.
pub fn encode_persist_bundle(
  app_version : Int32,
  app_payload : String,
  ui_slice : @engine.UiPersistSlice,
) -> String {
  let sb = StringBuilder()
  sb.write_string("NBPS 1 ")
  sb.write_string(app_version.to_string())
  sb.write_char(' ')
  sb.write_string(ui_slice.version.to_string())
  sb.write_char(' ')
  sb.write_string(u64_to_hex(ui_slice.focused_key))
  sb.write_char(' ')
  sb.write_string(ui_slice.scrolls.length().to_string())
  sb.write_char('\n')
  for anchor in ui_slice.scrolls {
    match anchor {
      PlainScroll(key, sx_bits, sy_bits) => {
        sb.write_string("P ")
        sb.write_string(u64_to_hex(key))
        sb.write_char(' ')
        sb.write_string(u64_to_hex(sx_bits))
        sb.write_char(' ')
        sb.write_string(u64_to_hex(sy_bits))
        sb.write_char('\n')
      }
      VirtualListAnchor(key, first_row, off_bits, row_h_bits) => {
        sb.write_string("V ")
        sb.write_string(u64_to_hex(key))
        sb.write_char(' ')
        sb.write_string(first_row.to_string())
        sb.write_char(' ')
        sb.write_string(u64_to_hex(off_bits))
        sb.write_char(' ')
        sb.write_string(u64_to_hex(row_h_bits))
        sb.write_char('\n')
      }
    }
  }
  sb.write_string("A ")
  sb.write_string(escape_payload(app_payload))
  sb.to_string()
}

///|
/// Decode a serialized persist bundle; returns `None` on format or version mismatch.
pub fn decode_persist_bundle(
  text : String,
) -> (Int32, String, @engine.UiPersistSlice)? {
  let lines = split_lines_lf(text)
  if lines.length() < 2 {
    return None
  }
  let hdr = split_spaces(lines[0])
  if hdr.length() != 6 || hdr[0] != "NBPS" {
    return None
  }
  let bundle_ver = match parse_i32_dec(hdr[1]) {
    Some(v) => v
    None => return None
  }
  if bundle_ver != 1 {
    return None
  }
  let app_ver = match parse_i32_dec(hdr[2]) {
    Some(v) => v
    None => return None
  }
  let ui_ver = match parse_i32_dec(hdr[3]) {
    Some(v) => v
    None => return None
  }
  if ui_ver != @engine.ui_persist_slice_version {
    return None
  }
  let focused_key = match parse_u64_hex(hdr[4]) {
    Some(k) => k
    None => return None
  }
  let scroll_count = match parse_i32_dec(hdr[5]) {
    Some(n) if n >= 0 => n
    _ => return None
  }
  if lines.length() != scroll_count + 2 {
    return None
  }
  let scrolls : Array[@engine.ScrollAnchor] = []
  for i = 0; i < scroll_count; i = i + 1 {
    let parts = split_spaces(lines[1 + i])
    if parts.is_empty() {
      return None
    }
    if parts[0] == "P" {
      if parts.length() != 4 {
        return None
      }
      match
        (
          parse_u64_hex(parts[1]),
          parse_u64_hex(parts[2]),
          parse_u64_hex(parts[3]),
        ) {
        (Some(k), Some(sx), Some(sy)) => scrolls.push(PlainScroll(k, sx, sy))
        _ => return None
      }
    } else if parts[0] == "V" {
      if parts.length() != 5 {
        return None
      }
      match
        (
          parse_u64_hex(parts[1]),
          parse_i32_dec(parts[2]),
          parse_u64_hex(parts[3]),
          parse_u64_hex(parts[4]),
        ) {
        (Some(k), Some(fr), Some(off), Some(rh)) =>
          scrolls.push(VirtualListAnchor(k, fr, off, rh))
        _ => return None
      }
    } else {
      return None
    }
  }
  let app_line = lines[scroll_count + 1]
  if app_line.length() < 2 ||
    app_line.code_unit_at(0).to_int() != 65 ||
    app_line.code_unit_at(1).to_int() != 32 {
    return None
  }
  let app_raw = app_line.unsafe_substring(start=2, end=app_line.length())
  let app_payload = match unescape_payload(app_raw) {
    Some(s) => s
    None => return None
  }
  Some((app_ver, app_payload, { version: ui_ver, focused_key, scrolls, }))
}

///|
/// Register optional application-level persistence hooks on `Runtime` without changing `App`.
pub fn[State, Msg] Runtime::set_persist_hooks(
  self : Runtime[State, Msg],
  hooks : PersistHooks[State],
) -> Unit {
  self.persist_hooks = Some(hooks)
}

///|
/// Export a lossless serialized bundle containing application state (if hooks registered)
/// and pure scalar `UiPersistSlice` (keyed focus + plain Double scrolls + VL row anchors).
pub fn[State, Msg] Runtime::export_persist_slice(
  self : Runtime[State, Msg],
) -> String {
  let (app_ver, app_payload) = match self.persist_hooks {
    Some(h) => (h.version, (h.persist)(self.state))
    None => (0, "")
  }
  let ui_slice = self.scene.export_ui_slice()
  // P3.3b: Export variable-height VirtualList anchors with `row_h_bits == 0UL` sentinel.
  for vl_id in self.scene.collect_var_vl_ids() {
    if self.get_var_vl_action(vl_id) is Some(vact) {
      let k = vact.list_key
      if k != 0UL && !self.scene.is_key_duplicated(k) {
        if self.var_vl_states.get(k) is Some(vst) {
          let sy = match self.scene.scroll_offset_d(vl_id) {
            Some((_, s)) => s
            None => 0.0
          }
          let (fr, off) = @engine.encode_vl_anchor_var(sy, vst.index)
          ui_slice.scrolls.push(
            VirtualListAnchor(k, fr, off.reinterpret_as_uint64(), 0UL),
          )
        }
      }
    }
  }
  encode_persist_bundle(app_ver, app_payload, ui_slice)
}

///|
/// Restore a serialized persist bundle:
/// - Drops immediately on format or version mismatch (`version_mismatch: true`).
/// - Applies application state via `PersistHooks::restore` (marking `DIRTY_VIEW`).
/// - Schedules UI scroll/VL/focus restoration to run post-layout in Step 3.5a (before Step 3.5b
///   VL convergence), holding VL row anchors for up to `max_vl_wait_frames` rendered frames until
///   `total_rows > 0 && rect.h > 0` so async data loads never clamp offsets to 0.
pub fn[State, Msg] Runtime::restore_persist_slice(
  self : Runtime[State, Msg],
  serialized : String,
  max_vl_wait_frames~ : Int32 = 120,
) -> PersistRestoreReport {
  let (app_ver, app_payload, ui_slice) = match
    decode_persist_bundle(serialized) {
    Some(t) => t
    None => {
      let rep = { ..PersistRestoreReport::empty(), version_mismatch: true, }
      self.pending_persist = None
      self.last_restore_report = Some(rep)
      return rep
    }
  }
  let mut app_restored = false
  match self.persist_hooks {
    Some(h) => {
      if app_ver != h.version {
        let rep = { ..PersistRestoreReport::empty(), version_mismatch: true, }
        self.pending_persist = None
        self.last_restore_report = Some(rep)
        return rep
      }
      match (h.restore)(app_payload, self.state) {
        Some(next_state) => {
          self.state = next_state
          self.scene.mark_dirty(@engine.dirty_view)
          app_restored = true
        }
        None => {
          let rep = { ..PersistRestoreReport::empty(), version_mismatch: true, }
          self.pending_persist = None
          self.last_restore_report = Some(rep)
          return rep
        }
      }
    }
    None => ()
  }
  let plain_scrolls : Array[(UInt64, UInt64, UInt64)] = []
  let vl_scrolls : Array[PendingVlRestore] = []
  for anchor in ui_slice.scrolls {
    match anchor {
      PlainScroll(k, sx, sy) => plain_scrolls.push((k, sx, sy))
      VirtualListAnchor(k, fr, off, rh) =>
        vl_scrolls.push({
          key: k,
          first_row: fr,
          offset_bits: off,
          row_h_bits: rh,
          wait_frames: 0,
        })
    }
  }
  let safe_max_wait = if max_vl_wait_frames > 0 {
    max_vl_wait_frames
  } else {
    1
  }
  let pending : PendingPersistRestore = {
    plain_scrolls,
    vl_scrolls,
    focused_key: ui_slice.focused_key,
    max_vl_wait_frames: safe_max_wait,
    app_restored,
    applied_scrolls: 0,
    expired_vl_scrolls: 0,
    missing_keys: 0,
    duplicate_keys: 0,
    focus_restored: false,
    warnings: [],
  }
  let rep = pending.to_report()
  self.pending_persist = Some(pending)
  self.last_restore_report = Some(rep)
  self.scene.mark_dirty(@engine.dirty_scroll | @engine.dirty_paint)
  rep
}

///|
/// Inspect the latest persist restoration progress (including applied, pending, expired VL,
/// missing/duplicate keys, and focus status).
pub fn[State, Msg] Runtime::last_restore_report(
  self : Runtime[State, Msg],
) -> PersistRestoreReport? {
  self.last_restore_report
}

///|
/// Execute pending UI persist restoration right AFTER `layout` and BEFORE Step 3.5b VL convergence.
fn[State, Msg, H : HostOutboundPort] Runtime::step_pending_persist_restore(
  self : Runtime[State, Msg],
  work_map : Map[UInt64, @engine.TextEditState],
  host : H,
) -> Unit {
  let pending = match self.pending_persist {
    Some(p) => p
    None => return
  }

  // 1. Apply plain Double scrolls immediately (missing/duplicate keys skipped & counted).
  if !pending.plain_scrolls.is_empty() {
    for item in pending.plain_scrolls {
      let (k, sx_bits, sy_bits) = item
      if self.scene.is_key_duplicated(k) {
        pending.duplicate_keys = pending.duplicate_keys + 1
        pending.warnings.push("duplicate scroll key skipped: " + u64_to_hex(k))
      } else {
        let tid = self.scene.find_unique_by_key(k)
        if tid.is_present() {
          let _ = self.scene.apply_scroll_request(
            tid,
            sx_bits.reinterpret_as_double(),
            sy_bits.reinterpret_as_double(),
          )
          pending.applied_scrolls = pending.applied_scrolls + 1
        } else {
          pending.missing_keys = pending.missing_keys + 1
        }
      }
    }
    pending.plain_scrolls.clear()
  }

  // 2. Apply ready VirtualList row anchors; hold pending ones until total_rows > 0 && rect.h > 0
  //    (up to max_vl_wait_frames rendered frames) so async loads never clamp scroll to 0.
  if !pending.vl_scrolls.is_empty() {
    let still_pending : Array[PendingVlRestore] = []
    for vl in pending.vl_scrolls {
      if self.scene.is_key_duplicated(vl.key) {
        pending.duplicate_keys = pending.duplicate_keys + 1
        pending.warnings.push("duplicate VL key skipped: " + u64_to_hex(vl.key))
        continue
      }
      let tid = self.scene.find_unique_by_key(vl.key)
      if vl.row_h_bits == 0UL {
        // Variable-height VirtualList anchor (`row_h_bits == 0UL` sentinel).
        if self.scene.var_vl_restore_ready(tid) &&
          self.var_vl_states.get(vl.key) is Some(vst) &&
          vst.index.len() > 0 {
          let sy = @engine.decode_vl_anchor_var(
            vl.first_row,
            vl.offset_bits,
            vst.index,
          )
          let row = vl.first_row.clamp(min=0, max=vst.index.len() - 1)
          let raw_off = vl.offset_bits.reinterpret_as_double()
          let safe_off = if raw_off.is_nan() ||
            raw_off.is_inf() ||
            raw_off < 0.0 {
            0.0
          } else {
            raw_off
          }
          // Explicit restore takes precedence over automatic BottomAnchor pinning throughout convergence;
          // compute_var_vl_target_sy clamps `safe_off` against the post-measurement `row_h_pt(row)`.
          vst.pinned_bottom = false
          vst.frame_anchor = Some(RestoreRow(row, safe_off))
          let _ = self.scene.apply_scroll_request(tid, 0.0, sy)
          pending.applied_scrolls = pending.applied_scrolls + 1
        } else if self.scene.virtual_list_restore_ready(tid) is Some(_) {
          pending.warnings.push(
            "VL restore kind mismatch (var anchor on fixed list): " +
            u64_to_hex(vl.key),
          )
        } else {
          vl.wait_frames = vl.wait_frames + 1
          if vl.wait_frames >= pending.max_vl_wait_frames {
            pending.expired_vl_scrolls = pending.expired_vl_scrolls + 1
            pending.warnings.push(
              "VL restore expired waiting for data: " + u64_to_hex(vl.key),
            )
          } else {
            still_pending.push(vl)
          }
        }
      } else {
        // Fixed-height VirtualList anchor (`row_h_bits != 0UL`).
        match self.scene.virtual_list_restore_ready(tid) {
          Some(cur_h) => {
            let sy = @engine.decode_vl_anchor(
              vl.first_row,
              vl.offset_bits,
              vl.row_h_bits,
              cur_h,
            )
            let _ = self.scene.apply_scroll_request(tid, 0.0, sy)
            pending.applied_scrolls = pending.applied_scrolls + 1
          }
          None =>
            if self.scene.var_vl_restore_ready(tid) {
              pending.warnings.push(
                "VL restore kind mismatch (fixed anchor on var list): " +
                u64_to_hex(vl.key),
              )
            } else {
              vl.wait_frames = vl.wait_frames + 1
              if vl.wait_frames >= pending.max_vl_wait_frames {
                pending.expired_vl_scrolls = pending.expired_vl_scrolls + 1
                pending.warnings.push(
                  "VL restore expired waiting for data: " + u64_to_hex(vl.key),
                )
              } else {
                still_pending.push(vl)
              }
            }
        }
      }
    }
    pending.vl_scrolls.clear()
    for vl in still_pending {
      pending.vl_scrolls.push(vl)
    }
  }

  // 3. One-shot keyed focus restoration (honoring visibility, Trap, inert_floor & Exiting).
  if pending.focused_key != 0UL {
    let fk = pending.focused_key
    pending.focused_key = 0UL
    if self.scene.is_key_duplicated(fk) {
      pending.duplicate_keys = pending.duplicate_keys + 1
      pending.warnings.push("duplicate focus key skipped: " + u64_to_hex(fk))
    } else {
      let fid = self.scene.find_unique_by_key(fk)
      if !fid.is_present() {
        pending.missing_keys = pending.missing_keys + 1
      } else if self.scene.try_restore_focus(
          fid,
          self.viewport_w_pt,
          self.viewport_h_pt,
        ) {
        pending.focus_restored = true
        self.sync_ime_owner_change(work_map, host)
        self.publish_ime_model_channel(host)
        self.sync_cursor(host)
      }
    }
  }

  self.last_restore_report = Some(pending.to_report())
  if pending.plain_scrolls.is_empty() &&
    pending.vl_scrolls.is_empty() &&
    pending.focused_key == 0UL {
    self.pending_persist = None
  }
}
