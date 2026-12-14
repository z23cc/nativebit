///|
/// Controlled exit lifecycle for an overlay layer (`docs/phase2-batch2-spec.md` §2.3).
/// `Exiting` layers remain painted (for P2.10 exit animations) but are immediately stripped
/// from `inert_floor`, `accepted_hits`, `accepted_keymap`, focus traversal, and `audit()` #5.
#derive(Eq, Debug)
pub(all) enum OverlayPhase {
  Open
  Exiting
}

///|
/// Reason passed to an overlay layer's `on_dismiss` callback.
#derive(Eq, Debug)
pub(all) enum DismissReason {
  Cancel
  OutsideClick
  AnchorLost
}

///|
/// Declarative descriptor for a single layer in `layer_stack(main, layers)`.
pub(all) struct OverlayEntry[Msg] {
  id : UInt64
  phase : OverlayPhase
  modal : Bool
  topmost : Bool
  dismiss_on_outside : Bool
  autofocus : Bool
  restore_focus : Bool
  logical_parent_id : UInt64
  anchor_key : UInt64
  placement : @engine.Placement
  gap_pt : Float
  margin_pt : Float
  drag_dx : Float
  drag_dy : Float
  on_dismiss : ((DismissReason) -> Msg)?
  on_exit_done : Msg?
  content : Element[Msg]
}

///|
/// Ergonomic constructor for `OverlayEntry[Msg]` with safe defaults.
pub fn[Msg] overlay_entry(
  id : UInt64,
  content : Element[Msg],
  phase~ : OverlayPhase = Open,
  modal~ : Bool = false,
  topmost~ : Bool = false,
  dismiss_on_outside~ : Bool = false,
  autofocus~ : Bool = false,
  restore_focus~ : Bool = false,
  logical_parent_id~ : UInt64 = 0UL,
  anchor_key~ : UInt64 = 0UL,
  placement~ : @engine.Placement = Center,
  gap_pt~ : Float = 4.0,
  margin_pt~ : Float = 8.0,
  drag_dx~ : Float = 0.0,
  drag_dy~ : Float = 0.0,
  on_dismiss? : (DismissReason) -> Msg,
  on_exit_done? : Msg,
) -> OverlayEntry[Msg] {
  content.seal()
  {
    id,
    phase,
    modal,
    topmost,
    dismiss_on_outside,
    autofocus,
    restore_focus,
    logical_parent_id,
    anchor_key,
    placement,
    gap_pt,
    margin_pt,
    drag_dx,
    drag_dy,
    on_dismiss,
    on_exit_done,
    content,
  }
}

///|
/// Permanent ordered overlay stack root (`docs/phase2-batch2-spec.md` §2.3):
/// - Stack root stays mounted across overlay open/close so child 0 (`main`) preserves
///   its exact `StableId`, IME session, focus, scroll offsets, and root layout sizing.
/// - `topmost` layers are stably grouped at the tail while preserving logical order.
/// - `Exiting` layers stay painted yet strip trap/autofocus/dismissible/inert participation.
pub fn[Msg] layer_stack(
  main : Element[Msg],
  layers : Array[OverlayEntry[Msg]],
) -> Element[Msg] {
  main.seal()
  let kids : Array[Element[Msg]] = [main]
  // Propagate effective topmost from logical ancestors (`logical_parent_id` or `anchor_key`
  // pointing to another overlay layer) so child submenus never sort below a topmost parent,
  // and stably emit parent-before-child within each partition.
  let n = layers.length()
  let ids : Array[UInt64] = Array(capacity=n)
  let eff_topmost : Array[Bool] = Array(capacity=n)
  for idx = 0; idx < n; idx = idx + 1 {
    let e = layers[idx]
    let safe_id = if e.id != 0UL {
      e.id
    } else {
      hash_key_str("overlay-layer-\{idx}")
    }
    ids.push(safe_id)
    eff_topmost.push(e.topmost)
  }
  for iter = 0; iter < n; iter = iter + 1 {
    let mut changed = false
    for i = 0; i < n; i = i + 1 {
      if !eff_topmost[i] {
        let lp = layers[i].logical_parent_id
        let ak = layers[i].anchor_key
        for p = 0; p < n; p = p + 1 {
          if p != i &&
            eff_topmost[p] &&
            ((lp != 0UL && ids[p] == lp) || (ak != 0UL && ids[p] == ak)) {
            eff_topmost[i] = true
            changed = true
            break
          }
        }
      }
    }
    if !changed {
      break
    }
  }
  let ordered : Array[OverlayEntry[Msg]] = []
  let ordered_topmost : Array[Bool] = []
  for group_top in [false, true] {
    let group_idxs : Array[Int32] = []
    for i = 0; i < n; i = i + 1 {
      if eff_topmost[i] == group_top {
        group_idxs.push(i)
      }
    }
    let emitted = FixedArray::make(group_idxs.length(), false)
    let mut remaining = group_idxs.length()
    while remaining > 0 {
      let mut picked = -1
      for gi = 0; gi < group_idxs.length(); gi = gi + 1 {
        if emitted[gi] {
          continue
        }
        let orig_i = group_idxs[gi]
        let lp = layers[orig_i].logical_parent_id
        let ak = layers[orig_i].anchor_key
        let mut blocked = false
        for gj = 0; gj < group_idxs.length(); gj = gj + 1 {
          if gj != gi && !emitted[gj] {
            let pid = ids[group_idxs[gj]]
            if (lp != 0UL && pid == lp) || (ak != 0UL && pid == ak) {
              blocked = true
              break
            }
          }
        }
        if !blocked {
          picked = gi
          break
        }
      }
      if picked < 0 {
        // Cycle fallback: pick first remaining in stable input order
        for gi = 0; gi < group_idxs.length(); gi = gi + 1 {
          if !emitted[gi] {
            picked = gi
            break
          }
        }
      }
      emitted[picked] = true
      remaining = remaining - 1
      let orig_i = group_idxs[picked]
      ordered.push(layers[orig_i])
      ordered_topmost.push(eff_topmost[orig_i])
    }
  }
  for idx = 0; idx < ordered.length(); idx = idx + 1 {
    let entry = ordered[idx]
    let safe_id = if entry.id != 0UL {
      entry.id
    } else {
      hash_key_str("overlay-layer-\{idx}")
    }
    let mut lflags = @engine.layer_flag_layer
    if entry.modal {
      lflags = lflags | @engine.layer_flag_modal
    }
    if ordered_topmost[idx] {
      lflags = lflags | @engine.layer_flag_topmost
    }
    if entry.dismiss_on_outside {
      lflags = lflags | @engine.layer_flag_dismiss_outside
    }
    let is_exiting = entry.phase is Exiting
    if is_exiting {
      lflags = lflags | @engine.layer_flag_exiting
    }
    let mut scope_flags = 0U
    if !is_exiting {
      if entry.modal {
        scope_flags = scope_flags | @engine.scope_trap
      }
      if entry.autofocus {
        scope_flags = scope_flags | @engine.scope_autofocus
      }
      if entry.restore_focus {
        scope_flags = scope_flags | @engine.scope_restore
      }
      if entry.on_dismiss is Some(_) {
        scope_flags = scope_flags | @engine.scope_dismissible
      }
    }
    let act_opt : ActionEntry[Msg]? = if is_exiting {
      match entry.on_exit_done {
        Some(_) =>
          Some({
            ..ActionEntry::empty(),
            overlay_exit_done: entry.on_exit_done,
          })
        None => None
      }
    } else if entry.on_dismiss is Some(_) {
      Some({ ..ActionEntry::empty(), overlay_dismiss: entry.on_dismiss, })
    } else {
      None
    }
    let anchor : @engine.AnchorSpec = {
      anchor_key: entry.anchor_key,
      placement: entry.placement,
      gap_pt: entry.gap_pt,
      margin_pt: entry.margin_pt,
      drag_dx: entry.drag_dx,
      drag_dy: entry.drag_dy,
    }
    let wrapper : Element[Msg] = {
      kind: Box([entry.content]),
      is_frozen: true,
      key: safe_id,
      layout: @engine.LayoutStyle::default(),
      paint: None,
      // A dismissible layer owns its whole surface, including blank margins.
      // Passive overlays (tooltips, status) must still allow pointer input below.
      control_flags: if entry.on_dismiss is Some(_) {
        @engine.ctrl_pointer_barrier
      } else {
        @engine.ctrl_none
      },
      state_deltas: [],
      action: act_opt,
      text_child_index: -1,
      reveal_selection: None,
      vl_meta: None,
      focus_scope_flags: scope_flags,
      focus_group_mode: @engine.focus_group_none,
      keymap_bindings: [],
      is_layer_stack_root: false,
      overlay_meta: Some((lflags, entry.logical_parent_id, anchor)),
      transform: None,
      transform_deltas: [],
      springs: [],
      icon_source: None,
      icon_tint: @nb.Color::transparent(),
      surface_spec: None,
      ax_role_flags: 0U,
      ax_label: "",
      ax_extra: None,
    }
    kids.push(wrapper)
  }
  {
    kind: Box(kids),
    is_frozen: false,
    key: hash_key_str("__nb_layer_stack_root__"),
    layout: @engine.LayoutStyle::default(),
    paint: None,
    control_flags: @engine.ctrl_none,
    state_deltas: [],
    action: None,
    text_child_index: -1,
    reveal_selection: None,
    vl_meta: None,
    focus_scope_flags: 0U,
    focus_group_mode: @engine.focus_group_none,
    keymap_bindings: [],
    is_layer_stack_root: true,
    overlay_meta: None,
    transform: None,
    transform_deltas: [],
    springs: [],
    icon_source: None,
    icon_tint: @nb.Color::transparent(),
    surface_spec: None,
    ax_role_flags: 0U,
    ax_label: "",
    ax_extra: None,
  }
}
