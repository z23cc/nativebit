///|
fn Scene::refresh_hover_ext(self : Scene) -> Bool {
  if self.is_hover_suppressed() || !self.has_pointer_pos {
    return self.set_hovered(StableId::invalid())
  }
  let target = match
    self.hit_test_interactive_accepted_ext(
      self.last_pointer_x,
      self.last_pointer_y,
    ) {
    Some(e) =>
      if (e.control_flags & ctrl_disabled) != 0U {
        StableId::invalid()
      } else {
        e.id
      }
    None => StableId::invalid()
  }
  self.set_hovered(target)
}

///|
/// Runtime-only pointer dispatcher honoring rounded clip admission and value-copied captured
/// rounded-clip shapes across `Down` -> `Move` -> `Up` (even across intervening `Accepted` frames).
/// Unreachable from `examples/web_preview.wasm`.
pub fn Scene::apply_pointer_ext(
  self : Scene,
  seq_id : UInt32,
  phase : PointerPhase,
  x_pt : Float,
  y_pt : Float,
  preserve_focus~ : Bool = false,
) -> PointerOutcome {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  match phase {
    Down => {
      self.last_pointer_x = x
      self.last_pointer_y = y
      self.has_pointer_pos = true
      if !preserve_focus {
        match self.hit_test_focus_accepted_ext(x, y) {
          Hit(fe) =>
            if self.is_valid(fe.id) {
              let _ = self.set_focused(fe.id, false)
            }
          BlockedDisabled => ()
          Miss => {
            let _ = self.set_focused(StableId::invalid(), false)
          }
        }
      }
      match self.hit_test_click_accepted_ext(x, y) {
        BlockedDisabled => {
          self.clear_pointer_capture()
          self.clear_captured_rclip()
          let _ = self.set_hovered(StableId::invalid())
          NoOp
        }
        Hit(e) => {
          let prev_cap = self.captured_pointer
          self.captured_pointer = e.id
          self.captured_seq_id = seq_id
          self.captured_rect = e.rect
          self.captured_clip = e.clip
          self.captured_action_scope = e.action_scope
          self.captured_action_slot = e.action_slot
          self.captured_control_flags = e.control_flags
          self.captured_text_origin_x = e.text_origin_x
          self.captured_text_origin_y = e.text_origin_y
          self.captured_inner_clip = e.inner_clip
          self.pointer_in_captured = true
          self.snapshot_captured_rclip(e.id)
          let _ = self.sync_id_and_mark_paint(prev_cap)
          let _ = self.sync_id_and_mark_paint(e.id)
          let _ = self.refresh_hover_ext()
          if (e.control_flags & ctrl_text_input) != 0U {
            TextInputDown(
              e.id,
              x,
              y,
              e.text_origin_x,
              e.text_origin_y,
              e.inner_clip,
            )
          } else {
            Captured(e.id, e.action_scope, e.action_slot)
          }
        }
        Miss =>
          match self.hit_test_interactive_accepted_ext(x, y) {
            Some(se) if (se.control_flags & ctrl_disabled) == 0U &&
              (
                (se.control_flags & ctrl_text_input) != 0U ||
                se.has_style_deltas
              ) => {
              let prev_cap = self.captured_pointer
              self.captured_pointer = se.id
              self.captured_seq_id = seq_id
              self.captured_rect = se.rect
              self.captured_clip = se.clip
              self.captured_action_scope = -1
              self.captured_action_slot = -1
              self.captured_control_flags = se.control_flags
              self.captured_text_origin_x = se.text_origin_x
              self.captured_text_origin_y = se.text_origin_y
              self.captured_inner_clip = se.inner_clip
              self.pointer_in_captured = true
              self.snapshot_captured_rclip(se.id)
              let _ = self.sync_id_and_mark_paint(prev_cap)
              let _ = self.sync_id_and_mark_paint(se.id)
              let _ = self.refresh_hover_ext()
              if (se.control_flags & ctrl_text_input) != 0U {
                TextInputDown(
                  se.id,
                  x,
                  y,
                  se.text_origin_x,
                  se.text_origin_y,
                  se.inner_clip,
                )
              } else {
                NoOp
              }
            }
            _ => {
              self.clear_pointer_capture()
              self.clear_captured_rclip()
              self.captured_seq_id = seq_id
              let _ = self.refresh_hover_ext()
              NoOp
            }
          }
      }
    }
    Move => {
      self.last_pointer_x = x
      self.last_pointer_y = y
      self.has_pointer_pos = true
      if self.captured_pointer.is_present() {
        let inside = point_in_rect(x, y, self.captured_rect) &&
          point_in_rect(x, y, self.captured_clip) &&
          self.point_in_captured_rclip(x, y)
        if inside != self.pointer_in_captured {
          self.pointer_in_captured = inside
          let _ = self.sync_id_and_mark_paint(self.captured_pointer)
        }
        if (self.captured_control_flags & ctrl_text_input) != 0U {
          let _ = self.refresh_hover_ext()
          return TextInputDrag(
            self.captured_pointer,
            x,
            y,
            self.captured_text_origin_x,
            self.captured_text_origin_y,
            self.captured_inner_clip,
          )
        }
      }
      let _ = self.refresh_hover_ext()
      NoOp
    }
    Up => {
      self.last_pointer_x = x
      self.last_pointer_y = y
      self.has_pointer_pos = true
      if seq_id == 0U || seq_id != self.captured_seq_id {
        let _ = self.refresh_hover_ext()
        return NoOp
      }
      let cap = self.captured_pointer
      let cap_rect = self.captured_rect
      let cap_clip = self.captured_clip
      let cap_scope = self.captured_action_scope
      let cap_slot = self.captured_action_slot
      let cap_flags = self.captured_control_flags
      let cap_rclip_ok = self.point_in_captured_rclip(x, y)
      self.clear_pointer_capture()
      self.clear_captured_rclip()
      let _ = self.refresh_hover_ext()
      if (cap_flags & ctrl_text_input) != 0U {
        return NoOp
      }
      guard cap.is_present() && cap_slot >= 0 else { return NoOp }
      if self.is_valid(cap) &&
        (self.control_flags[cap.idx] & ctrl_disabled) != 0U {
        return NoOp
      }
      if point_in_rect(x, y, cap_rect) &&
        point_in_rect(x, y, cap_clip) &&
        cap_rclip_ok {
        ClickCompleted(cap, cap_scope, cap_slot)
      } else {
        NoOp
      }
    }
    Cancel =>
      if seq_id != 0U && seq_id == self.captured_seq_id {
        self.clear_pointer_capture()
        self.clear_captured_rclip()
        Cancelled
      } else {
        NoOp
      }
  }
}

///|
/// Runtime-only scroll dispatcher honoring rounded clip admission (`docs/phase2-p211-inspector-spec.md` §3.3).
/// Unreachable from `examples/web_preview.wasm`.
///
/// `target` scrolls in place of what is under the pointer: a gesture stays with what it began on.
/// The distances are the window's; what scrolls moves by as many of its own points as follow the
/// finger, so a list drawn at half its size by any transform scrolls twice as many.
pub fn Scene::apply_scroll_ext(
  self : Scene,
  now_ns : UInt64,
  phase : ScrollPhase,
  momentum_phase : MomentumPhase,
  precise : Bool,
  x_pt : Float,
  y_pt : Float,
  dx_pt : Float,
  dy_pt : Float,
  target? : StableId,
) -> Bool {
  if phase is Cancelled {
    self.precise_settle_slot = -1
    self.precise_settle_deadline_ns = 0UL
    self.os_momentum_active = false
    self.inertia_vx = 0.0
    self.inertia_vy = 0.0
    self.inertia_target = StableId::invalid()
    self.flush_other_scroll_settled(-1)
    let _ = self.refresh_hover_ext()
    return false
  }

  let hit_entry = match target {
    Some(id) => self.accepted_hits.iter().find_first(e => e.id == id)
    None => self.hit_test_entry_accepted_ext(x_pt, y_pt, false, true)
  }
  let (dx_pt, dy_pt) = match hit_entry {
    Some(e) => {
      let { sx, sy, .. } = e.map
      (dx_pt / Float::from_double(sx), dy_pt / Float::from_double(sy))
    }
    None => (dx_pt, dy_pt)
  }
  let hit_slot = match hit_entry {
    Some(e) => if self.is_valid(e.id) { e.id.idx } else { -1 }
    None => -1
  }

  let moved = match hit_entry {
    Some(e) =>
      if self.is_valid(e.id) {
        let m = self.scroll_slot_by(e.id.idx, dx_pt, dy_pt)
        if m {
          self.scroll_pending_scope[e.id.idx] = e.action_scope
          self.scroll_pending_slot[e.id.idx] = e.action_slot
        }
        m
      } else {
        false
      }
    None => false
  }

  let mut owner_slot = -1
  match momentum_phase {
    Began | Changed => {
      self.precise_settle_slot = -1
      self.precise_settle_deadline_ns = 0UL
      self.os_momentum_active = true
      self.inertia_vx = 0.0
      self.inertia_vy = 0.0
      self.inertia_target = StableId::invalid()
      owner_slot = if hit_slot >= 0 {
        hit_slot
      } else {
        self.last_scrolled_slot
      }
    }
    Ended => {
      self.precise_settle_slot = -1
      self.precise_settle_deadline_ns = 0UL
      self.os_momentum_active = false
      self.inertia_vx = 0.0
      self.inertia_vy = 0.0
      self.inertia_target = StableId::invalid()
      owner_slot = -1
    }
    None => {
      self.os_momentum_active = false
      if precise {
        self.inertia_vx = 0.0
        self.inertia_vy = 0.0
        self.inertia_target = StableId::invalid()
        if phase is Began || phase is Changed {
          self.precise_settle_slot = -1
          self.precise_settle_deadline_ns = 0UL
          owner_slot = hit_slot
        } else {
          let settle_slot = if hit_slot >= 0 {
            hit_slot
          } else {
            self.last_scrolled_slot
          }
          if settle_slot >= 0 &&
            settle_slot < self.scroll_pending_settle.length() &&
            self.scroll_pending_settle[settle_slot] {
            self.precise_settle_slot = settle_slot
            self.precise_settle_deadline_ns = now_ns + precise_settle_grace_ns
            owner_slot = settle_slot
          } else {
            self.precise_settle_slot = -1
            self.precise_settle_deadline_ns = 0UL
            owner_slot = -1
          }
        }
      } else {
        self.precise_settle_slot = -1
        self.precise_settle_deadline_ns = 0UL
        if moved && hit_slot >= 0 {
          let vx = @nb.sanitize_float(dx_pt) * (8.0 : Float)
          let vy = @nb.sanitize_float(dy_pt) * (8.0 : Float)
          if vx.abs() >= (0.5 : Float) || vy.abs() >= (0.5 : Float) {
            self.inertia_target = {
              idx: hit_slot,
              gen: self.slot_gen[hit_slot],
            }
            self.inertia_vx = vx
            self.inertia_vy = vy
            self.inertia_last_ns = now_ns
            owner_slot = hit_slot
          } else {
            self.inertia_vx = 0.0
            self.inertia_vy = 0.0
            self.inertia_target = StableId::invalid()
            owner_slot = -1
          }
        } else if self.has_active_scroll_inertia() {
          owner_slot = self.inertia_target.idx
        } else {
          owner_slot = -1
        }
      }
    }
  }

  self.flush_other_scroll_settled(owner_slot)
  let _ = self.refresh_hover_ext()
  moved
}

///|
/// Atomically cancel any active pointer capture (including captured rounded-clip snapshot)
/// and clear hover / hover-latch state before presenting a synchronous native context menu
/// (`docs/phase3-spec.md` §2.2.1). Returns the previously captured `seq_id` (or `0U`).
/// Cold Runtime-only helper — unreachable from `examples/web_preview` (0 B / 0 funcs).
pub fn Scene::cancel_active_pointer_and_hover(self : Scene) -> UInt32 {
  let prev_seq = self.captured_seq_id
  self.clear_pointer_capture()
  self.clear_captured_rclip()
  self.has_pointer_pos = false
  let _ = self.set_hovered(StableId::invalid())
  self.clear_hover_latch()
  prev_seq
}

///|
/// Absolute rect of the current pointer capture as hit-tested against the accepted frame
/// (zero when nothing is captured).
/// Cold Runtime-only helper — unreachable from `examples/web_preview` (0 B / 0 funcs).
pub fn Scene::captured_rect(self : Scene) -> @nb.Rect {
  if self.is_valid(self.captured_pointer) {
    self.captured_rect
  } else {
    @nb.Rect::zero()
  }
}
