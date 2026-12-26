///|
priv enum SpringPhase {
  Running
  TerminalAwaitingAccept
}

///|
priv struct SpringChannel {
  id : StableId
  prop : SpringProp
  mut config : SpringConfig
  is_color : Bool
  // Flat 20-element Double buffer:
  // [0..4)=x0, [4..8)=v0, [8..12)=target, [12..16)=cur_x, [16..20)=cur_v
  buf : FixedArray[Double]
  mut initial_color : @nb.Color
  mut target_color : @nb.Color
  mut t0_ns : UInt64
  mut phase : SpringPhase
}

///|
priv struct SpringState {
  last_seen_gen : Array[UInt32]
  exit_done_dispatched : Map[UInt64, Bool]
  mut hover_latched_owner : StableId
  mut hover_latched_region : AcceptedHitEntry?
  mut hover_latched_logical_rect : @nb.Rect?
  base_xforms : Map[UInt64, TransformStyle]
  xform_deltas : Map[UInt64, Array[TransformDelta]]
  // Keep the transform map lookup out of hosts that never install spring state.
  has_state_transform : (StableId) -> Bool
  specs : Map[UInt64, Array[SpringSpec]]
  prev_logical_paint : Map[UInt64, PaintProps]
  prev_logical_xform : Map[UInt64, TransformStyle]
  channels : Array[SpringChannel]
  channel_index : Map[(UInt64, Int32), Int32]
  candidate_paints : Map[UInt64, PaintProps]
  candidate_local_xforms : Map[UInt64, TransformStyle]
  mut accepted_local_xforms : Map[UInt64, TransformStyle]
  mut accepted_extra : Map[UInt64, ShownNode]
  mut accepted_animating_xform_ids : Map[UInt64, Bool]
  submitted_terminal_keys : Array[(UInt64, Int32)]
}

///|
fn SpringState::new() -> SpringState {
  let deltas : Map[UInt64, Array[TransformDelta]] = Map([])
  {
    last_seen_gen: [],
    exit_done_dispatched: Map([]),
    hover_latched_owner: StableId::invalid(),
    hover_latched_region: None,
    hover_latched_logical_rect: None,
    base_xforms: Map([]),
    xform_deltas: deltas,
    has_state_transform: id => deltas.contains(pack_stable_id(id)),
    specs: Map([]),
    prev_logical_paint: Map([]),
    prev_logical_xform: Map([]),
    channels: [],
    channel_index: Map([]),
    candidate_paints: Map([]),
    candidate_local_xforms: Map([]),
    accepted_local_xforms: Map([]),
    accepted_extra: Map([]),
    accepted_animating_xform_ids: Map([]),
    submitted_terminal_keys: [],
  }
}

///|
fn SceneColdState::ensure_springs(self : SceneColdState) -> SpringState {
  match self.springs {
    Some(s) => s
    None => {
      let s = SpringState::new()
      self.springs = Some(s)
      s
    }
  }
}

///|
fn SpringState::remove_channel_by_key(
  self : SpringState,
  key : (UInt64, Int32),
) -> Unit {
  match self.channel_index.get(key) {
    Some(idx) => {
      let last_idx = self.channels.length() - 1
      self.channel_index.remove(key)
      if idx != last_idx {
        let moved = self.channels[last_idx]
        self.channels[idx] = moved
        let moved_key = (pack_stable_id(moved.id), spring_prop_tag(moved.prop))
        self.channel_index[moved_key] = idx
      }
      let _ = self.channels.pop()
    }
    None => ()
  }
}

///|
fn SpringState::prune_dead_channels(self : SpringState, scene : Scene) -> Unit {
  let mut i = 0
  while i < self.channels.length() {
    let ch = self.channels[i]
    if !scene.is_valid(ch.id) {
      let key = (pack_stable_id(ch.id), spring_prop_tag(ch.prop))
      self.remove_channel_by_key(key)
    } else {
      i = i + 1
    }
  }
}

///|
fn unpack_stable_id(pk : UInt64) -> StableId {
  let idx = (pk & 0xFFFFFFFFUL).to_uint().reinterpret_as_int()
  let gen = (pk >> 32).to_uint()
  { idx, gen, }
}

///|
/// Runtime-only post-reconcile spring/transform synchronization (never reachable from `web_preview.wasm`).
/// - Always sweeps `exit_done_dispatched` (even when 0 springs exist, preventing zero-spring leaks).
/// - Clears stale latched hover owner if destroyed/inert/disabled.
/// - Copies per-node cold transforms and spring specs from `ArenaSpringData` into `SpringState`.
pub fn Scene::sync_springs_after_reconcile(
  self : Scene,
  arena : FrameArena,
) -> Unit {
  let sd_opt = match arena.cold {
    Some(ac) => ac.spring_data
    None => None
  }
  let has_arena_data = match sd_opt {
    Some(sd) =>
      !sd.transform_base.is_empty() ||
      !sd.transform_deltas.is_empty() ||
      !sd.spring_start.is_empty()
    None => false
  }
  if !has_arena_data {
    match self.cold {
      Some(scold) =>
        match scold.springs {
          Some(st) => {
            self.sweep_spring_reconcile_invariants(st)
            st.base_xforms.clear()
            st.xform_deltas.clear()
            st.specs.clear()
            st.prune_dead_channels(self)
          }
          None => ()
        }
      None => ()
    }
    self.sync_ext_after_reconcile(arena)
    return
  }

  let st = self.ensure_cold().ensure_springs()
  self.sweep_spring_reconcile_invariants(st)
  st.base_xforms.clear()
  st.xform_deltas.clear()
  st.specs.clear()

  if arena.root >= 0 && self.is_valid(self.root) {
    match sd_opt {
      Some(sd) =>
        self.sync_springs_walk(arena, sd, st, arena.root, self.root.idx)
      None => ()
    }
  }
  st.prune_dead_channels(self)
  self.sync_ext_after_reconcile(arena)
}

///|
/// Convenience helper for callers/tests running reconcile + P2.10 spring sync together.
pub fn Scene::reconcile_with_springs(self : Scene, arena : FrameArena) -> Unit {
  self.reconcile(arena)
  self.sync_springs_after_reconcile(arena)
}

///|
fn Scene::sweep_spring_reconcile_invariants(
  self : Scene,
  st : SpringState,
) -> Unit {
  // 1. Always sweep `exit_done_dispatched` for dead or non-Exiting layers.
  let stale_exits : Array[UInt64] = []
  for pk, _ in st.exit_done_dispatched {
    let id = unpack_stable_id(pk)
    if !self.is_valid(id) {
      stale_exits.push(pk)
    } else {
      let li = self.layer_index_of(id)
      if li <= 0 || !self.is_layer_idx_exiting(li) {
        stale_exits.push(pk)
      }
    }
  }
  for pk in stale_exits {
    st.exit_done_dispatched.remove(pk)
  }

  // 2. Clear stale latched hover owner if destroyed or disabled/inert.
  if st.hover_latched_owner.is_present() &&
    (
      !self.is_valid(st.hover_latched_owner) ||
      !self.is_node_interactive_in_stack(st.hover_latched_owner) ||
      (self.control_flags[st.hover_latched_owner.idx] & ctrl_disabled) != 0U
    ) {
    st.clear_hover_latch()
  }
}

///|
fn Scene::sync_springs_walk(
  self : Scene,
  arena : FrameArena,
  sd : ArenaSpringData,
  st : SpringState,
  arena_idx : Int32,
  slot : Int32,
) -> Unit {
  let id : StableId = { idx: slot, gen: self.slot_gen[slot], }
  let pk = pack_stable_id(id)
  if sd.transform_base.get(arena_idx) is Some(xf) {
    st.base_xforms[pk] = xf
  }
  if sd.transform_deltas.get(arena_idx) is Some(ds) {
    st.xform_deltas[pk] = ds
  }
  if sd.spring_start.get(arena_idx) is Some(start) &&
    sd.spring_len.get(arena_idx) is Some(len) &&
    len > 0 {
    let arr : Array[SpringSpec] = Array(capacity=len)
    for i = 0; i < len; i = i + 1 {
      arr.push(sd.spring_specs[start + i])
    }
    st.specs[pk] = arr
  }
  let mut ac_child = arena.first_child[arena_idx]
  let mut sc_child = self.first_child[slot]
  while ac_child >= 0 && sc_child >= 0 {
    self.sync_springs_walk(arena, sd, st, ac_child, sc_child)
    ac_child = arena.next_sibling[ac_child]
    sc_child = self.next_sibling[sc_child]
  }
}

///|
fn Scene::refresh_last_seen_gen(self : Scene, st : SpringState) -> Unit {
  let n = self.alive.length()
  while st.last_seen_gen.length() < n {
    st.last_seen_gen.push(0U)
  }
  for s = 0; s < n; s = s + 1 {
    if self.alive[s] {
      st.last_seen_gen[s] = self.slot_gen[s]
    } else {
      st.last_seen_gen[s] = 0U
    }
  }
}

///|
fn Scene::is_newly_mounted_slot(
  self : Scene,
  st : SpringState,
  slot : Int32,
) -> Bool {
  slot >= st.last_seen_gen.length() ||
  st.last_seen_gen[slot] != self.slot_gen[slot]
}

///|
/// Compute the true logical `PaintProps` for `slot`, resolving unpatched `TextColor` to
/// `self.text_styles[slot].color` so TextColor springs start/end at the real text color.
fn Scene::effective_logical_paint(self : Scene, slot : Int32) -> PaintProps {
  let rp = self.resolved_paints[slot]
  if (self.kinds[slot] is Text || self.slot_has_icon(slot)) &&
    !rp.has_text_color {
    { ..rp, text_color: self.text_styles[slot].color, }
  } else {
    rp
  }
}

///|
fn Scene::effective_logical_xform(
  self : Scene,
  st : SpringState,
  slot : Int32,
  pk : UInt64,
) -> TransformStyle {
  let base = match st.base_xforms.get(pk) {
    Some(xf) => xf
    None => TransformStyle::default()
  }
  match st.xform_deltas.get(pk) {
    Some(deltas) => {
      let mask = if slot >= 0 && slot < self.alive.length() && self.alive[slot] {
        self.compute_slot_state_mask({ idx: slot, gen: self.slot_gen[slot], })
      } else {
        state_none
      }
      resolve_transform_style(base, deltas, mask)
    }
    None => base.sanitize()
  }
}

///|
fn extract_scalar_prop(
  prop : SpringProp,
  paint : PaintProps,
  xform : TransformStyle,
) -> Double {
  match prop {
    Opacity => paint.opacity.to_double()
    ShadowBlur => paint.first_shadow().blur_pt.to_double()
    ShadowOffsetX => paint.first_shadow().offset_x_pt.to_double()
    ShadowOffsetY => paint.first_shadow().offset_y_pt.to_double()
    OutlineWidth => paint.outline_width_pt.to_double()
    OutlineOffset => paint.outline_offset_pt.to_double()
    TranslateX => xform.translate_x_pt.to_double()
    TranslateY => xform.translate_y_pt.to_double()
    ScaleX => xform.scale_x.to_double()
    ScaleY => xform.scale_y.to_double()
    Rotate => xform.rotate.to_double()
    Skew => xform.skew.to_double()
    _ => 0.0
  }
}

///|
fn extract_color_prop(prop : SpringProp, paint : PaintProps) -> @nb.Color {
  match prop {
    Bg => paint.bg
    BorderColor => paint.border_color
    TextColor => paint.text_color
    OutlineColor => paint.outline_color
    ShadowColor => paint.first_shadow().color
    _ => @nb.Color::transparent()
  }
}

///|
fn make_scalar_channel(
  id : StableId,
  prop : SpringProp,
  config : SpringConfig,
  x0 : Double,
  v0 : Double,
  target : Double,
  t0_ns : UInt64,
) -> SpringChannel {
  let buf = FixedArray::make(20, 0.0)
  buf[0] = x0
  buf[4] = v0
  buf[8] = target
  buf[12] = x0
  buf[16] = v0
  {
    id,
    prop,
    config,
    is_color: false,
    buf,
    initial_color: @nb.Color::transparent(),
    target_color: @nb.Color::transparent(),
    t0_ns,
    phase: Running,
  }
}

///|
fn make_color_channel(
  id : StableId,
  prop : SpringProp,
  config : SpringConfig,
  init_c : @nb.Color,
  target_c : @nb.Color,
  t0_ns : UInt64,
) -> SpringChannel {
  let (r0, g0, b0, a0) = color_to_linear_premul(init_c)
  let (rt, gt, bt, at) = color_to_linear_premul(target_c)
  let buf = FixedArray::make(20, 0.0)
  buf[0] = r0
  buf[1] = g0
  buf[2] = b0
  buf[3] = a0
  buf[8] = rt
  buf[9] = gt
  buf[10] = bt
  buf[11] = at
  buf[12] = r0
  buf[13] = g0
  buf[14] = b0
  buf[15] = a0
  {
    id,
    prop,
    config,
    is_color: true,
    buf,
    initial_color: init_c,
    target_color: target_c,
    t0_ns,
    phase: Running,
  }
}

///|
fn sample_channel_raw(ch : SpringChannel, now_ns : UInt64) -> Unit {
  if ch.phase is TerminalAwaitingAccept {
    let comps = if ch.is_color { 4 } else { 1 }
    for i = 0; i < comps; i = i + 1 {
      ch.buf[12 + i] = ch.buf[8 + i]
      ch.buf[16 + i] = 0.0
    }
    return
  }
  let dt_ns = if now_ns >= ch.t0_ns { now_ns - ch.t0_ns } else { 0UL }
  let comps = if ch.is_color { 4 } else { 1 }
  for i = 0; i < comps; i = i + 1 {
    let (x, v) = spring_eval_scalar(
      ch.buf[i],
      ch.buf[4 + i],
      ch.buf[8 + i],
      ch.config,
      dt_ns,
    )
    ch.buf[12 + i] = x
    ch.buf[16 + i] = v
  }
}

///|
fn channel_within_eps(ch : SpringChannel) -> Bool {
  let (ep, ev) = spring_effective_eps(ch.prop, ch.config)
  let comps = if ch.is_color { 4 } else { 1 }
  for i = 0; i < comps; i = i + 1 {
    if (ch.buf[12 + i] - ch.buf[8 + i]).abs() > ep || ch.buf[16 + i].abs() > ev {
      return false
    }
  }
  true
}

///|
/// Synchronize logical targets for all spring-enabled nodes at `now_ns` (step 2 of §5.1).
/// Runs BEFORE the occlusion gate so delivered messages while hidden anchor cleanly, and
/// unconditionally refreshes `last_seen_gen` across all live slots even when `springs == None`.
pub fn Scene::sync_spring_targets(self : Scene, now_ns : UInt64) -> Unit {
  let st = self.ensure_cold().ensure_springs()
  if st.specs.is_empty() && st.channels.is_empty() {
    // Clear stale logical baselines so re-adding a removed spec later starts from current effective state.
    if !st.prev_logical_paint.is_empty() {
      st.prev_logical_paint.clear()
      st.prev_logical_xform.clear()
    }
    self.refresh_last_seen_gen(st)
    return
  }
  // 1. Remove dead channels and channels whose SpringSpec was removed.
  st.prune_dead_channels(self)
  let mut ci = 0
  while ci < st.channels.length() {
    let ch = st.channels[ci]
    let pk = pack_stable_id(ch.id)
    let tag = spring_prop_tag(ch.prop)
    let mut still_declared = false
    if st.specs.get(pk) is Some(arr) {
      for s in arr {
        if spring_prop_tag(s.prop) == tag {
          still_declared = true
          break
        }
      }
    }
    if !still_declared {
      st.remove_channel_by_key((pk, tag))
    } else {
      ci = ci + 1
    }
  }

  // Prune stale prev_logical entries for dead or un-springed nodes.
  let dead_prev : Array[UInt64] = []
  for pk, _ in st.prev_logical_paint {
    if !st.specs.contains(pk) || !self.is_valid(unpack_stable_id(pk)) {
      dead_prev.push(pk)
    }
  }
  for pk in dead_prev {
    st.prev_logical_paint.remove(pk)
    st.prev_logical_xform.remove(pk)
  }

  // 2. Compare logical targets per declared (node, prop) and start / retarget / re-anchor channels.
  for pk, spec_list in st.specs {
    let id = unpack_stable_id(pk)
    if !self.is_valid(id) {
      continue
    }
    let slot = id.idx
    let cur_paint = self.effective_logical_paint(slot)
    let cur_xform = self.effective_logical_xform(st, slot, pk)
    let newly_mounted = self.is_newly_mounted_slot(st, slot)
    let prev_paint_opt = st.prev_logical_paint.get(pk)
    let prev_xform_opt = st.prev_logical_xform.get(pk)

    for spec in spec_list {
      let cfg = spec.config.sanitize()
      let tag = spring_prop_tag(spec.prop)
      let key = (pk, tag)
      let is_color = spring_prop_is_color(spec.prop)
      let (ep, _) = spring_effective_eps(spec.prop, cfg)

      if is_color {
        let new_c = extract_color_prop(spec.prop, cur_paint)
        match st.channel_index.get(key) {
          Some(idx) => {
            let ch = st.channels[idx]
            if ch.target_color != new_c {
              // Retarget:
              // - TerminalAwaitingAccept -> seed strictly from exact snapped old target (v=0) and
              //   preserve old packed target_color (including hidden RGB at alpha=0).
              // - Running -> C1-continuous sample at now_ns and refresh packed initial_color.
              let (rt, gt, bt, at) = color_to_linear_premul(new_c)
              if ch.phase is TerminalAwaitingAccept {
                for j = 0; j < 4; j = j + 1 {
                  ch.buf[j] = ch.buf[8 + j]
                  ch.buf[4 + j] = 0.0
                }
                ch.initial_color = ch.target_color
              } else {
                sample_channel_raw(ch, now_ns)
                for j = 0; j < 4; j = j + 1 {
                  ch.buf[j] = ch.buf[12 + j]
                  ch.buf[4 + j] = ch.buf[16 + j]
                }
                ch.initial_color = linear_premul_to_color(
                  ch.buf[0],
                  ch.buf[1],
                  ch.buf[2],
                  ch.buf[3],
                )
              }
              ch.buf[8] = rt
              ch.buf[9] = gt
              ch.buf[10] = bt
              ch.buf[11] = at
              ch.target_color = new_c
              ch.config = cfg
              ch.t0_ns = now_ns
              ch.phase = Running
            } else if ch.config != cfg && ch.phase is Running {
              // Config-only update on a moving channel: sample & re-anchor cleanly, refreshing initial_color.
              sample_channel_raw(ch, now_ns)
              for j = 0; j < 4; j = j + 1 {
                ch.buf[j] = ch.buf[12 + j]
                ch.buf[4 + j] = ch.buf[16 + j]
              }
              ch.initial_color = linear_premul_to_color(
                ch.buf[0],
                ch.buf[1],
                ch.buf[2],
                ch.buf[3],
              )
              ch.config = cfg
              ch.t0_ns = now_ns
            }
          }
          None =>
            if newly_mounted {
              match spec.initial {
                Color(init_c) if init_c != new_c => {
                  let ch = make_color_channel(
                    id,
                    spec.prop,
                    cfg,
                    init_c,
                    new_c,
                    now_ns,
                  )
                  if !channel_within_eps(ch) {
                    st.channel_index[key] = st.channels.length()
                    st.channels.push(ch)
                  }
                }
                _ => ()
              }
            } else if prev_paint_opt is Some(pp) {
              let old_c = extract_color_prop(spec.prop, pp)
              if old_c != new_c {
                let ch = make_color_channel(
                  id,
                  spec.prop,
                  cfg,
                  old_c,
                  new_c,
                  now_ns,
                )
                if !channel_within_eps(ch) {
                  st.channel_index[key] = st.channels.length()
                  st.channels.push(ch)
                }
              }
            }
        }
      } else {
        let new_val = extract_scalar_prop(spec.prop, cur_paint, cur_xform)
        match st.channel_index.get(key) {
          Some(idx) => {
            let ch = st.channels[idx]
            if ch.buf[8] != new_val {
              if ch.phase is TerminalAwaitingAccept {
                ch.buf[0] = ch.buf[8]
                ch.buf[4] = 0.0
              } else {
                sample_channel_raw(ch, now_ns)
                ch.buf[0] = ch.buf[12]
                ch.buf[4] = ch.buf[16]
              }
              ch.buf[8] = new_val
              ch.config = cfg
              ch.t0_ns = now_ns
              ch.phase = Running
            } else if ch.config != cfg && ch.phase is Running {
              sample_channel_raw(ch, now_ns)
              ch.buf[0] = ch.buf[12]
              ch.buf[4] = ch.buf[16]
              ch.config = cfg
              ch.t0_ns = now_ns
            }
          }
          None =>
            if newly_mounted {
              match spec.initial {
                Scalar(raw_init) if is_finite_double(raw_init) => {
                  let init_val = match spec.prop {
                    ScaleX | ScaleY => sanitize_local_scale_d(raw_init)
                    _ => raw_init
                  }
                  if (init_val - new_val).abs() > ep {
                    let ch = make_scalar_channel(
                      id,
                      spec.prop,
                      cfg,
                      init_val,
                      0.0,
                      new_val,
                      now_ns,
                    )
                    st.channel_index[key] = st.channels.length()
                    st.channels.push(ch)
                  }
                }
                _ => ()
              }
            } else if prev_paint_opt is Some(pp) && prev_xform_opt is Some(px) {
              let old_val = extract_scalar_prop(spec.prop, pp, px)
              if old_val != new_val && (old_val - new_val).abs() > ep {
                let ch = make_scalar_channel(
                  id,
                  spec.prop,
                  cfg,
                  old_val,
                  0.0,
                  new_val,
                  now_ns,
                )
                st.channel_index[key] = st.channels.length()
                st.channels.push(ch)
              }
            }
        }
      }
    }

    st.prev_logical_paint[pk] = cur_paint
    st.prev_logical_xform[pk] = cur_xform
  }
  self.refresh_last_seen_gen(st)
}

///|
pub fn Scene::has_active_springs(self : Scene) -> Bool {
  match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(st) => !st.channels.is_empty()
        None => false
      }
    None => false
  }
}

///|
pub fn Scene::active_spring_count(self : Scene) -> Int32 {
  match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(st) => st.channels.length()
        None => 0
      }
    None => 0
  }
}
