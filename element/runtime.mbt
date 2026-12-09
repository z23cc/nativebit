///|
/// Single-pipeline M1.1 UI runtime tying `App[State, Msg]` to `@engine.FrameArena`
/// and `@engine.Scene` (`docs/phase1-spec.md` §2.4).
pub struct Runtime[State, Msg] {
  priv app : App[State, Msg]
  priv mut state : State
  priv arena : @engine.FrameArena
  priv scene : @engine.Scene
  // `pending_actions` matches the latest lowered Scene; `accepted_actions` matches
  // the last `Accepted` hit-test snapshot and is promoted ONLY on `SubmitResult::Accepted`.
  priv mut pending_actions : ActionTable[Msg]
  priv mut accepted_actions : ActionTable[Msg]
  priv mut captured_msg : Msg?
  priv mut viewport_w_pt : Float
  priv mut viewport_h_pt : Float
  priv mut scale_factor : Float
  priv clear_color : @nb.Color
  priv mut occluded : Bool
  priv mut view_runs : Int32
  priv mut layout_runs : Int32
  priv mut encode_runs : Int32
}

///|
pub fn[State, Msg] Runtime::new(
  app : App[State, Msg],
  initial_state : State,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
  scale_factor : Float,
  clear_color~ : @nb.Color = @nb.Color::rgb(16, 18, 24),
) -> Runtime[State, Msg] {
  let clean_scale = @nb.sanitize_float(scale_factor)
  {
    app,
    state: initial_state,
    arena: @engine.FrameArena::new(),
    scene: @engine.Scene::new(),
    pending_actions: { entries: [], },
    accepted_actions: { entries: [], },
    captured_msg: None,
    viewport_w_pt: @nb.sanitize_float(viewport_w_pt),
    viewport_h_pt: @nb.sanitize_float(viewport_h_pt),
    scale_factor: if clean_scale > 0.0 {
      clean_scale
    } else {
      1.0
    },
    clear_color,
    occluded: false,
    view_runs: 0,
    layout_runs: 0,
    encode_runs: 0,
  }
}

///|
pub fn[State, Msg] Runtime::state(self : Runtime[State, Msg]) -> State {
  self.state
}

///|
pub fn[State, Msg] Runtime::scene(self : Runtime[State, Msg]) -> @engine.Scene {
  self.scene
}

///|
pub fn[State, Msg] Runtime::is_occluded(self : Runtime[State, Msg]) -> Bool {
  self.occluded
}

///|
pub fn[State, Msg] Runtime::needs_tick(self : Runtime[State, Msg]) -> Bool {
  !self.occluded &&
  (
    self.scene.has_active_scroll_inertia() ||
    self.scene.has_pending_scroll_settle() ||
    self.scene.dirty_flags() != 0U
  )
}

///|
/// Pipeline execution counters `(view_runs, layout_runs, encode_runs)` for testing & profiling.
pub fn[State, Msg] Runtime::stats(
  self : Runtime[State, Msg],
) -> (Int32, Int32, Int32) {
  (self.view_runs, self.layout_runs, self.encode_runs)
}

///|
pub fn[State, Msg] Runtime::set_viewport(
  self : Runtime[State, Msg],
  w_pt : Float,
  h_pt : Float,
  scale : Float,
) -> Bool {
  let nw = @nb.sanitize_float(w_pt)
  let nh = @nb.sanitize_float(h_pt)
  let ns_raw = @nb.sanitize_float(scale)
  let ns : Float = if ns_raw > 0.0 { ns_raw } else { self.scale_factor }
  let pt_changed = nw != self.viewport_w_pt || nh != self.viewport_h_pt
  let scale_changed = ns != self.scale_factor
  self.viewport_w_pt = nw
  self.viewport_h_pt = nh
  self.scale_factor = ns
  if pt_changed {
    self.scene.mark_dirty(@engine.dirty_layout | @engine.dirty_paint)
  } else if scale_changed {
    self.scene.mark_dirty(@engine.dirty_paint)
  }
  pt_changed
}

///|
/// Dispatch an external application message (e.g. from background async streams)
/// into `update` and mark `DIRTY_VIEW` (cascading `DIRTY_LAYOUT | DIRTY_PAINT`).
pub fn[State, Msg] Runtime::dispatch_msg(
  self : Runtime[State, Msg],
  msg : Msg,
) -> Unit {
  self.state = (self.app.update)(self.state, msg)
  self.scene.mark_dirty(@engine.dirty_view)
}

///|
/// Execute one pass of the single M1.1 frame pipeline (`docs/phase1-spec.md` §2.4):
/// `apply -> view/lower/reconcile -> layout -> encode -> submit`.
/// Returns `None` on idle/occluded frames (0 GPU submissions).
pub fn[State, Msg, T : @engine.TextLayoutPort] Runtime::frame(
  self : Runtime[State, Msg],
  events : Array[@engine.HostEvent],
  now_ns : UInt64,
  shaper : T,
  submit : (FixedArray[Byte]) -> @engine.SubmitResult,
) -> @engine.SubmitResult? raise @engine.PacketError {
  // 1. Apply events using the frozen last-Accepted hit snapshot and accepted_actions
  for i = 0; i < events.length(); i = i + 1 {
    match events[i] {
      Pointer(_, _, seq_id, phase, button, _, x_pt, y_pt) =>
        // M1.1 on_click semantics bind strictly to Primary button; Secondary/Aux must neither
        // trigger on_click nor clobber an active Primary capture.
        if button is Primary {
          match self.scene.apply_pointer(seq_id, phase, x_pt, y_pt) {
            Captured(_, scope, slot) =>
              self.captured_msg = self.accepted_actions.dispatch_click(
                scope, slot,
              )
            ClickCompleted(_, _, _) => {
              let msg_opt = self.captured_msg
              self.captured_msg = None
              match msg_opt {
                Some(msg) => self.dispatch_msg(msg)
                None => ()
              }
            }
            Cancelled => self.captured_msg = None
            NoOp =>
              if phase is Down || phase is Up {
                if !self.scene.captured_pointer().is_present() {
                  self.captured_msg = None
                }
              }
          }
        }
      Scroll(_, ev_ns, phase, momentum, precise, _, x_pt, y_pt, dx_pt, dy_pt) => {
        let _ = self.scene.apply_scroll(
          ev_ns, phase, momentum, precise, x_pt, y_pt, dx_pt, dy_pt,
        )
      }
      Key(_, _, keycode, modifiers, phase, composing_before, unmod_chars, _) => {
        let _ = self.scene.apply_key(
          keycode, modifiers, phase, composing_before, unmod_chars,
        )
      }
      Signal(_, _, sig) => {
        match sig {
          WindowOccluded => self.occluded = true
          WindowExposed => {
            self.occluded = false
            self.scene.mark_dirty(@engine.dirty_paint)
          }
          ViewportChanged(w_px, h_px, scale) => {
            let s : Float = if scale > 0.0 { scale } else { 1.0 }
            let _ = self.set_viewport(
              Float::from_int(w_px) / s,
              Float::from_int(h_px) / s,
              s,
            )
          }
          AppearanceChanged(_) | CloseRequested => ()
        }
        match (self.app.on_host)(sig) {
          Some(msg) => self.dispatch_msg(msg)
          None => ()
        }
      }
    }
  }

  // Advance engine-side discrete scroll inertia (never runs under OS native momentum)
  let _ = self.scene.tick_scroll_inertia(now_ns)

  // Dispatch any M1.2 on_scroll_settled callbacks settled by OS momentum end or engine inertia stop
  let settled = self.scene.take_scroll_settled()
  for i = 0; i < settled.length(); i = i + 1 {
    let (_, scope, slot, sx, sy) = settled[i]
    match self.accepted_actions.dispatch_scroll_settled(scope, slot, sx, sy) {
      Some(msg) => self.dispatch_msg(msg)
      None => ()
    }
  }

  // 2. View -> lower -> reconcile (only if DIRTY_VIEW)
  if (self.scene.dirty_flags() & @engine.dirty_view) != 0U {
    let root = self.app.render(self.state)
    self.pending_actions = lower(root, self.arena)
    self.scene.reconcile(self.arena)
    self.scene.clear_dirty(@engine.dirty_view)
    self.view_runs = self.view_runs + 1
  }

  // Sync shared host font_epoch BEFORE deciding whether layout is needed:
  // if another window triggered a shared font-table reset, a paint-only wake (e.g. WindowExposed)
  // MUST invalidate stale shapes and re-layout instead of submitting dead old-epoch shape_ids.
  if shaper.font_epoch() != self.scene.font_epoch() {
    self.scene.on_submit_result(
      NeedReshape,
      self.viewport_w_pt,
      self.viewport_h_pt,
    )
  }

  // 3. Layout (only if DIRTY_LAYOUT)
  if (self.scene.dirty_flags() & @engine.dirty_layout) != 0U {
    self.scene.layout(self.viewport_w_pt, self.viewport_h_pt, shaper)
    self.scene.clear_dirty(@engine.dirty_layout)
    self.layout_runs = self.layout_runs + 1
  }

  // 4. Encode -> submit (only if DIRTY_PAINT || DIRTY_SCROLL and not occluded)
  if self.occluded {
    return None
  }
  let dirty = self.scene.dirty_flags()
  if (dirty & (@engine.dirty_paint | @engine.dirty_scroll)) == 0U {
    return None
  }
  let pkt = self.scene.encode(
    self.viewport_w_pt,
    self.viewport_h_pt,
    self.scale_factor,
    self.clear_color,
  )
  self.encode_runs = self.encode_runs + 1
  let res = submit(pkt)
  if res is Accepted {
    self.accepted_actions = self.pending_actions
  }
  self.scene.on_submit_result(res, self.viewport_w_pt, self.viewport_h_pt)
  Some(res)
}

///|
/// Apply refreshed window metrics after `SubmitResult::NeedFull` (called by host loop).
pub fn[State, Msg] Runtime::apply_need_full_metrics(
  self : Runtime[State, Msg],
  new_w_pt : Float,
  new_h_pt : Float,
  new_scale : Float,
) -> Unit {
  let pt_changed = self.set_viewport(new_w_pt, new_h_pt, new_scale)
  self.scene.on_submit_result(
    NeedFull,
    self.viewport_w_pt,
    self.viewport_h_pt,
    pt_size_changed=pt_changed,
  )
}
