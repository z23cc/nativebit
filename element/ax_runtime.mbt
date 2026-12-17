///|
/// Wave 3 · P3.5 Runtime accessibility materialization, idle zero-submit activation,
/// host-baseline value tracking, and double-verified action dispatch (`docs/phase3-spec.md` §4.1).

///|
/// Enable or disable eager `Accepted`-boundary `AxSnapshot` capture.
/// Enabling from `false -> true` or disabling clears `last_published_ax_values` so the
/// next publication always emits a complete host baseline (never `Unchanged` against an empty cache).
pub fn[State, Msg] Runtime::set_ax_capture(
  self : Runtime[State, Msg],
  enabled : Bool,
) -> Unit {
  if !enabled {
    self.ax_capture = false
    self.last_accepted_ax_snapshot = None
    self.accepted_ax_bindings.clear()
    self.last_published_ax_values.clear()
  } else if !self.ax_capture {
    self.ax_capture = true
    self.last_published_ax_values.clear()
  }
}

///|
pub fn[State, Msg] Runtime::is_ax_capture(self : Runtime[State, Msg]) -> Bool {
  self.ax_capture
}

///|
fn unpack_stable_key(pk : UInt64) -> @engine.StableId {
  {
    idx: (pk & 0xFFFF_FFFFUL).to_uint().reinterpret_as_int(),
    gen: ((pk >> 32) & 0xFFFF_FFFFUL).to_uint(),
  }
}

///|
/// Cheap O(1) zero-allocation freshness token `(accepted_frame_id, focused_pk, is_stale)`
/// for throttling `NBAX` pushes to `<= 10 Hz` while pushing focus changes immediately.
pub fn[State, Msg] Runtime::ax_snapshot_token(
  self : Runtime[State, Msg],
) -> (UInt32, UInt64, Bool) {
  let fid = self.scene.focused_id()
  let fpk = if fid.is_present() { stable_key(fid) } else { 0UL }
  (
    self.scene.accepted_frame_id(),
    fpk,
    self.scene.is_mutated_since_accept() || self.last_submit_rejected,
  )
}

///|
/// Materialize or return the frozen `AxSnapshot` for the last `Accepted` frame:
/// - Cache hit with matching `accepted_frame_id`: returns a defensive clone.
/// - Cache miss on a clean idle window (`accepted_frame_id > 0 && !mutated && !last_submit_rejected`):
///   materializes read-only with ZERO extra frame submission!
/// - Pre-first-frame or dirty/rejected (`Retry`) cache miss: returns `None` so caller never
///   publishes candidate geometry.
pub fn[State, Msg] Runtime::capture_ax_snapshot(
  self : Runtime[State, Msg],
) -> AxSnapshot? {
  if self.disposed {
    return None
  }
  let acc_fid = self.scene.accepted_frame_id()
  let is_stale = self.scene.is_mutated_since_accept() ||
    self.last_submit_rejected
  match self.last_accepted_ax_snapshot {
    Some(snap) if snap.frame_id == acc_fid && acc_fid > 0U =>
      return Some(snap.clone())
    _ => ()
  }
  if acc_fid > 0U && !is_stale {
    let (snap, binds) = self.build_ax_snapshot_with_bindings()
    if self.ax_capture {
      self.last_accepted_ax_snapshot = Some(snap)
      self.accepted_ax_bindings = binds
      return Some(snap.clone())
    }
    return Some(snap)
  }
  None
}

///|
fn[State, Msg] Runtime::ax_is_focusable(
  self : Runtime[State, Msg],
  pk : UInt64,
) -> Bool {
  self.accepted_ax_bindings.get(pk) is Some((_, _, flags)) &&
  (flags & @engine.ctrl_focusable) != 0U
}

///|
/// Declared through `Element::ax_invalid`, read from the accepted AX metadata.
fn[State, Msg] Runtime::ax_is_invalid(
  self : Runtime[State, Msg],
  pk : UInt64,
) -> Bool {
  self.accepted_ax_by_pk.get(pk) is Some(data) && data.meta.is_invalid()
}

///|
/// The v5 INVALID bit comes from accepted AX metadata, outside AxSnapshotNode.
/// Hosts deduplicating snapshots must also compare these IDs in snapshot order.
pub fn[State, Msg] Runtime::ax_invalid_ids(
  self : Runtime[State, Msg],
  snap : AxSnapshot,
) -> Array[UInt64] {
  let ids = []
  for node in snap.nodes {
    if @host_protocol.ax_role_allows_invalid(node.role.to_u32()) &&
      self.ax_is_invalid(node.packed_id) {
      ids.push(node.packed_id)
    }
  }
  ids
}

///|
/// The v2/v3 FOCUSABLE bit comes from accepted bindings, outside AxSnapshotNode.
/// Hosts deduplicating snapshots must also compare these IDs in snapshot order.
pub fn[State, Msg] Runtime::ax_focusable_ids(
  self : Runtime[State, Msg],
  snap : AxSnapshot,
) -> Array[UInt64] {
  let ids = []
  for node in snap.nodes {
    if node.enabled &&
      @host_protocol.ax_can_report_focus(node.role.to_u32()) &&
      self.ax_is_focusable(node.packed_id) {
      ids.push(node.packed_id)
    }
  }
  ids
}

///|
/// Encode `snap` into frozen 72B `NBAX` records against the last successfully published host
/// value baseline (`last_published_ax_values`). Does NOT update the baseline until the host
/// confirms publication via `commit_ax_publish_success`. Enable a newer format only after
/// checking the corresponding host capability. The highest enabled version wins.
pub fn[State, Msg] Runtime::encode_next_ax_packet(
  self : Runtime[State, Msg],
  snap : AxSnapshot,
  nbax_v2~ : Bool = false,
  nbax_v3~ : Bool = false,
  nbax_v4~ : Bool = false,
  nbax_v5~ : Bool = false,
) -> AxEncodedPacket {
  let next_rev = (self.ax_rev_counter + 1U) & nbax_rev_mask
  self.ax_rev_counter = if next_rev == 0U { 1U } else { next_rev }
  let is_focusable = fn(pk : UInt64) { self.ax_is_focusable(pk) }
  if nbax_v5 {
    encode_nbax_v5(
      snap,
      self.ax_rev_counter,
      self.last_published_ax_values,
      is_focusable~,
      is_invalid=pk => self.ax_is_invalid(pk),
    )
  } else if nbax_v4 {
    encode_nbax_v4(
      snap,
      self.ax_rev_counter,
      self.last_published_ax_values,
      is_focusable~,
    )
  } else if nbax_v3 {
    encode_nbax_v3(
      snap,
      self.ax_rev_counter,
      self.last_published_ax_values,
      is_focusable~,
    )
  } else if nbax_v2 {
    encode_nbax_v2(
      snap,
      self.ax_rev_counter,
      self.last_published_ax_values,
      is_focusable~,
    )
  } else {
    encode_nbax_v1(snap, self.ax_rev_counter, self.last_published_ax_values)
  }
}

///|
/// Atomically commit the published host value baseline strictly after `publish_ax_snapshot` succeeds.
pub fn[State, Msg] Runtime::commit_ax_publish_success(
  self : Runtime[State, Msg],
  next_published_values : Map[UInt64, String],
) -> Unit {
  self.last_published_ax_values = next_published_values
}

///|
/// Clear the published host value baseline (call on publish failure, 30s deactivation, or reset)
/// so the next `NBAX` snapshot never emits `Unchanged` against an absent host cache entry.
pub fn[State, Msg] Runtime::reset_ax_publish_baseline(
  self : Runtime[State, Msg],
) -> Unit {
  self.last_published_ax_values.clear()
}

///|
fn ax_append_label_piece(acc : String, piece : String) -> String {
  if piece.length() == 0 || acc.length() >= nbax_max_label_cu {
    return acc
  }
  let joined = if acc.length() == 0 { piece } else { acc + " " + piece }
  let (clamped, _) = ax_truncate_utf16(joined, nbax_max_label_cu)
  clamped
}

///|
/// Pure read-only materialization of `AxSnapshot` + frozen `packed_id -> (action_scope, action_slot, control_flags)`
/// bindings at the `Accepted` boundary (`docs/phase3-spec.md` §4.1.1 & §4.1.4).
fn[State, Msg] Runtime::build_ax_snapshot_with_bindings(
  self : Runtime[State, Msg],
) -> (AxSnapshot, Map[UInt64, (Int32, Int32, UInt32)]) {
  let raw = self.scene.collect_ax_scene_nodes()
  let m = raw.length()
  let acc_fid = self.scene.accepted_frame_id()
  let bindings : Map[UInt64, (Int32, Int32, UInt32)] = Map([])
  if m == 0 {
    return (
      { frame_id: acc_fid, focused_idx: -1, nodes: [], tree_truncated: false, },
      bindings,
    )
  }
  let fid = self.scene.focused_id()
  let focused_pk = if fid.is_present() { stable_key(fid) } else { 0UL }

  let hidden = FixedArray::make(m, false)
  let pks = FixedArray::make(m, 0UL)
  let vl_row_idx = FixedArray::make(m, -1)
  let vl_row_cnt = FixedArray::make(m, 0)
  let vl_child_ord = FixedArray::make(m, 0)

  // Pass 1: compute packed IDs, hidden/exiting/inert/editable-text suppression, and VL row indices.
  for i = 0; i < m; i = i + 1 {
    let nd = raw[i]
    let pk = stable_key(nd.id)
    pks[i] = pk
    let p = nd.parent_idx
    let mut is_hid = nd.exiting || nd.inert
    if !is_hid && p >= 0 && p < i {
      if hidden[p] {
        is_hid = true
      } else if (raw[p].control_flags & @engine.ctrl_text_input) != 0U &&
        (nd.control_flags & @engine.ctrl_editable_text) != 0U {
        // Suppress internal ctrl_editable_text child of ctrl_text_input (§4.1.1).
        is_hid = true
      }
    }
    if !is_hid {
      match self.accepted_ax_by_pk.get(pk) {
        Some(data) if data.meta.is_hidden() => is_hid = true
        _ => ()
      }
    }
    hidden[i] = is_hid
    // Always advance `vl_child_ord` for EVERY direct child of a VirtualList (including `.ax_hidden()`
    // rows) so subsequent materialized rows preserve exact absolute `row_index`!
    if p >= 0 &&
      p < i &&
      (raw[p].control_flags & @engine.ctrl_virtual_list) != 0U {
      let ord = vl_child_ord[p]
      vl_child_ord[p] = ord + 1
      if !is_hid {
        vl_row_idx[i] = raw[p].vl_first_row + ord
        vl_row_cnt[i] = raw[p].vl_total_rows
      }
    }
  }

  // Pass 2: mark focused ancestor chain (zero-area focused nodes are always retained).
  let is_focused_anc = FixedArray::make(m, false)
  let mut focused_raw = -1
  if focused_pk != 0UL {
    for i = 0; i < m; i = i + 1 {
      if !hidden[i] && pks[i] == focused_pk {
        focused_raw = i
        break
      }
    }
  }
  if focused_raw >= 0 {
    let mut cur = focused_raw
    let mut steps = 0
    while cur >= 0 && cur < m && steps < m {
      is_focused_anc[cur] = true
      let p = raw[cur].parent_idx
      if p >= cur {
        break
      }
      cur = p
      steps = steps + 1
    }
  }

  // Pass 3: collect descendant text for controls whose label comes from content.
  let desc_text = FixedArray::make(m, "")
  for i = m - 1; i >= 0; i = i - 1 {
    if hidden[i] {
      continue
    }
    let self_txt = match self.accepted_ax_by_pk.get(pks[i]) {
      Some(data) if data.meta.label.length() > 0 => data.meta.label
      _ => if raw[i].kind is Text { raw[i].text } else { desc_text[i] }
    }
    let p = raw[i].parent_idx
    if p >= 0 && p < i && !hidden[p] && self_txt.length() > 0 {
      // Prepend because we walk children right-to-left (preserve left-to-right reading order).
      if desc_text[p].length() == 0 {
        let (clamped, _) = ax_truncate_utf16(self_txt, nbax_max_label_cu)
        desc_text[p] = clamped
      } else {
        desc_text[p] = ax_append_label_piece(self_txt, desc_text[p])
      }
    }
  }

  // Pass 4: export semantic nodes in DFS order, flattening pure non-semantic layout wrappers.
  let export_idx_of = FixedArray::make(m, -1)
  let nodes : Array[AxSnapshotNode] = []
  let mut exported_focused_idx = -1
  // Wire relations are local to this exported tree, never raw scene indices.
  let owners : Map[UInt64, Int32] = Map([])

  for i = 0; i < m; i = i + 1 {
    if hidden[i] {
      continue
    }
    let nd = raw[i]
    let pk = pks[i]
    let p = nd.parent_idx
    let parent_export_idx = if p >= 0 && p < i { export_idx_of[p] } else { -1 }

    let meta_opt = self.accepted_ax_by_pk.get(pk)
    let explicit_role : AxRole = match meta_opt {
      Some(data) => data.meta.role()
      None => None
    }
    let explicit_label = match meta_opt {
      Some(data) => data.meta.label
      None => ""
    }
    let is_disabled = (nd.control_flags & @engine.ctrl_disabled) != 0U
    let enabled = !is_disabled
    let is_focused = pk == focused_pk && focused_pk != 0UL
    let has_click = self.accepted_actions.dispatch_click(
        nd.action_scope,
        nd.action_slot,
      )
      is Some(_)
    let ti_opt = self.accepted_actions.get_text_input(
      nd.action_scope,
      nd.action_slot,
    )
    let is_ti = (nd.control_flags & @engine.ctrl_text_input) != 0U
    let is_focusable = (nd.control_flags & @engine.ctrl_focusable) != 0U
    let is_vl = (nd.control_flags & @engine.ctrl_virtual_list) != 0U
    let is_vl_row = vl_row_idx[i] >= 0
    let is_root = p < 0

    let inferred_role : AxRole? = if !(explicit_role is None) {
      Some(explicit_role)
    } else if is_ti {
      match ti_opt {
        Some(act) if act.multiline => Some(TextArea)
        _ => Some(TextField)
      }
    } else if is_vl {
      Some(List)
    } else if is_vl_row {
      Some(Row)
    } else if nd.kind is Text {
      Some(StaticText)
    } else if has_click || is_focusable {
      Some(Button)
    } else if is_root || explicit_label.length() > 0 {
      Some(Group)
    } else {
      None
    }

    match inferred_role {
      None =>
        // Transparent wrapper: attach exported children directly to our nearest exported ancestor.
        export_idx_of[i] = parent_export_idx
      Some(role) => {
        let r = nd.presented_rect
        let has_area = r.w > 0.0 && r.h > 0.0
        let keep_zero_area = is_focused ||
          is_focused_anc[i] ||
          is_root ||
          !(explicit_role is None) ||
          explicit_label.length() > 0
        if !has_area && !keep_zero_area {
          export_idx_of[i] = parent_export_idx
          continue
        }
        let raw_label = if explicit_label.length() > 0 {
          explicit_label
        } else if role is StaticText {
          nd.text
        } else if role is ErrorMessage ||
          role is Button ||
          role is MenuItem ||
          role is Row ||
          role is Tab(_) ||
          role is ListOption(_, _) ||
          role.checked() is Some(_) {
          if nd.kind is Text {
            nd.text
          } else {
            desc_text[i]
          }
        } else {
          ""
        }
        let (label, _) = ax_truncate_utf16(raw_label, nbax_max_label_cu)
        let (value, sel_start, sel_len, settable) = match ti_opt {
          Some(act) => {
            let st = act.value.normalized()
            let ss = if st.anchor <= st.focus { st.anchor } else { st.focus }
            let se = if st.anchor <= st.focus { st.focus } else { st.anchor }
            let sl = se - ss
            (st.text, ss, sl, enabled)
          }
          None =>
            match meta_opt {
              Some(data) if role is ComboBox(_) => (data.value, 0, 0, false)
              _ => ("", 0, 0, false)
            }
        }
        let pressable = enabled && has_click
        if (role is Tab(true) || role is ComboBox(true)) &&
          meta_opt is Some(data) &&
          data.key != 0UL {
          owners[data.key] = if owners.contains(data.key) {
            -1
          } else {
            nodes.length()
          }
        }
        let (row_index, row_count) = if role is Tooltip || role is ErrorMessage {
          // An inferred button or text node may have no explicit AxData. An error message owns
          // only a control that can be invalid and is currently marked invalid.
          let errors_only = role is ErrorMessage
          let owner = match meta_opt {
            Some(data) if data.owner_key != 0UL => {
              let id = self.scene.find_unique_by_key(data.owner_key)
              let pk = stable_key(id)
              nodes
              .search_by(n => {
                n.packed_id == pk &&
                (if errors_only {
                  @host_protocol.ax_role_allows_invalid(n.role.to_u32()) &&
                  self.ax_is_invalid(pk)
                } else {
                  n.role.to_u32() <= ax_role_max_v3
                })
              })
              .unwrap_or(-1)
            }
            _ => -1
          }
          (owner, 0)
        } else if role is TabPanel || role is ListBox {
          let idx = match meta_opt {
            Some(data) => owners.get(data.owner_key).unwrap_or(-1)
            None => -1
          }
          if idx >= 0 &&
            (
              (role is TabPanel && nodes[idx].role is Tab(true)) ||
              (role is ListBox && nodes[idx].role is ComboBox(true))
            ) {
            (idx, 0)
          } else {
            (-1, 0)
          }
        } else if is_vl {
          (-1, nd.vl_total_rows)
        } else if is_vl_row {
          (vl_row_idx[i], vl_row_cnt[i])
        } else {
          (-1, 0)
        }
        let my_idx = nodes.length()
        export_idx_of[i] = my_idx
        if is_focused {
          exported_focused_idx = my_idx
        }
        bindings[pk] = (nd.action_scope, nd.action_slot, nd.control_flags)
        nodes.push({
          packed_id: pk,
          parent_idx: parent_export_idx,
          role,
          rect: r,
          label,
          value,
          sel_start,
          sel_len,
          enabled,
          focused: is_focused,
          pressable,
          settable,
          row_index,
          row_count,
        })
      }
    }
  }

  let snap : AxSnapshot = {
    frame_id: acc_fid,
    focused_idx: exported_focused_idx,
    nodes,
    tree_truncated: false,
  }
  (truncate_ax_snapshot_nodes(snap), bindings)
}

///|
/// Double-verified accessibility action dispatch (`docs/phase3-spec.md` §4.1.4):
/// 1) Target `packed_id` MUST exist in the last exported `AxSnapshot` AND frozen `accepted_ax_bindings`
///    (never using live post-reconcile `action_slot` to index old `accepted_actions`!).
/// 2) Target `StableId` MUST still be alive, enabled, non-`Exiting`, `>= accepted_inert_floor`,
///    and role/capability-compatible in live `Scene`.
/// 3) Immediately reconciles controlled updates and synchronizes outbound IME owner/model + cursor
///    through `host` BEFORE the caller acknowledges the dispatch ledger focus barrier.
pub fn[State, Msg, H : HostOutboundPort] Runtime::apply_ax_action_with_host(
  self : Runtime[State, Msg],
  action : AxAction,
  host : H,
) -> Bool {
  if self.disposed {
    return false
  }
  let snap = match self.last_accepted_ax_snapshot {
    Some(s) => s
    None => return false
  }
  let target_pk = match action {
    Press(pk) | Expand(pk) | Collapse(pk) => pk
    Focus(pk) => pk
    SetValue(pk, _) => pk
  }
  if target_pk == 0UL {
    return false
  }
  // Check 1: verify target & capability flags in the exported AxSnapshot AND frozen accepted binding.
  let mut exported_opt : AxSnapshotNode? = None
  for nd in snap.nodes {
    if nd.packed_id == target_pk {
      exported_opt = Some(nd)
      break
    }
  }
  let exported = match exported_opt {
    Some(nd) => nd
    None => return false
  }
  if !exported.enabled {
    return false
  }
  match action {
    Press(_) => if !exported.pressable { return false }
    Expand(_) | Collapse(_) =>
      if !exported.pressable || !(exported.role is ComboBox(_)) {
        return false
      }
    SetValue(_, _) => if !exported.settable { return false }
    Focus(_) => ()
  }
  let (acc_scope, acc_slot, acc_flags) = match
    self.accepted_ax_bindings.get(target_pk) {
    Some(b) => b
    None => return false
  }

  // Check 2: verify live Scene state (alive, non-disabled, non-Exiting, non-inert, non-ax-hidden
  // including inherited ancestor `.ax_hidden()`, and live capability).
  let id = unpack_stable_key(target_pk)
  let (live_ok, live_flags, live_scope, live_slot) = self.scene.ax_live_node_check(
    id,
  )
  if !live_ok || (live_flags & @engine.ctrl_disabled) != 0U {
    return false
  }
  if self.scene.ax_live_is_hidden(id, fn(pk) {
      match self.pending_ax_by_pk.get(pk) {
        Some(data) => data.meta.is_hidden()
        None => false
      }
    }) {
    return false
  }
  let work_map = self.work_map
  let list_active_work = self.list_active_work
  work_map.clear()
  list_active_work.clear()

  match action {
    Press(_) | Expand(_) | Collapse(_) => {
      guard self.pending_actions.dispatch_click(live_scope, live_slot)
        is Some(live_msg) else {
        return false
      }
      // A second AX request can arrive before the next publish. Match the live
      // role and target state instead of replaying the old toggle callback.
      let current = match self.pending_ax_by_pk.get(target_pk) {
        Some(data) => data.meta.role()
        None => AxRole::None
      }
      if (
          current.to_u32() > ax_role_max_v2 ||
          exported.role.to_u32() > ax_role_max_v2
        ) &&
        current.to_u32() != exported.role.to_u32() {
        return false
      }
      if current is ComboBox(open) {
        if (action is Expand(_) && open) || (action is Collapse(_) && !open) {
          return true
        }
        if !open &&
          (live_flags & @engine.ctrl_focusable) != 0U &&
          !self.scene.ax_set_focused(id) {
          return false
        }
      }
      let click = if current is ComboBox(_) {
        Some(live_msg)
      } else {
        self.accepted_actions.dispatch_click(acc_scope, acc_slot)
      }
      match click {
        Some(msg) => {
          self.dispatch_msg(msg)
          self.drive_commands()
          if self.disposed {
            return true
          }
          self.reconcile_and_check_ime(
            work_map,
            list_active_work,
            host,
            opener=id,
          )
          self.sync_ime_owner_change(work_map, host)
          self.publish_ime_model_channel(host)
          self.sync_cursor(host)
          true
        }
        None => false
      }
    }
    Focus(_) =>
      if (live_flags & @engine.ctrl_focusable) != 0U {
        if !self.scene.ax_set_focused(id) {
          return false
        }
        self.sync_ime_owner_change(work_map, host)
        self.reconcile_and_check_ime(work_map, list_active_work, host)
        self.publish_ime_model_channel(host)
        self.sync_cursor(host)
        true
      } else {
        false
      }
    SetValue(_, new_val) => {
      if (live_flags & @engine.ctrl_text_input) == 0U ||
        (acc_flags & @engine.ctrl_text_input) == 0U {
        return false
      }
      let live_act = match
        self.pending_actions.get_text_input(live_scope, live_slot) {
        Some(a) => a
        None => return false
      }
      match self.accepted_actions.get_text_input(acc_scope, acc_slot) {
        Some(act) => {
          // Read the current live controlled value by stable ID (so consecutive SetValues or
          // post-accept edits are never lost), while retaining frozen accepted callback identity.
          let prev = live_act.value.normalized()
          let had_marked_on_owner = id == self.ime_owner && prev.has_marked()
          let prev_session = self.ime_session_id
          let end_cu = new_val.length()
          let proposed : @engine.TextEditState = {
            ..@engine.TextEditState::new(text=new_val),
            anchor: end_cu,
            focus: end_cu,
          }
          // Preserve `ime_base` through `commit_text_edit` so composition discard emits ONE
          // `AxSetValue` delta from the pre-composition baseline to `next`.
          let next_state = self.commit_text_edit(
            id,
            act,
            prev,
            proposed,
            false,
            work_map,
            op_kind=Some(AxSetValue),
          )
          if had_marked_on_owner && !next_state.has_marked() {
            host.discard_ime(prev_session)
            self.ime_session_id = prev_session + 1U
            self.ime_base = None
            self.last_synced_model = None
            self.last_synced_geom = None
          }
          self.drive_commands()
          if self.disposed {
            return true
          }
          self.reconcile_and_check_ime(work_map, list_active_work, host)
          self.sync_ime_owner_change(work_map, host)
          self.publish_ime_model_channel(host)
          self.sync_cursor(host)
          true
        }
        None => false
      }
    }
  }
}

///|
/// Convenience wrapper for headless tests using `NoopHostOutbound`.
pub fn[State, Msg] Runtime::apply_ax_action(
  self : Runtime[State, Msg],
  action : AxAction,
) -> Bool {
  self.apply_ax_action_with_host(action, NoopHostOutbound::new())
}
