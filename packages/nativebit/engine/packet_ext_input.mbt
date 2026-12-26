///|
/// Runtime-only pointer dispatcher. What a press captured stays as the frame of the press showed it
/// from `Down` to `Up`, even across `Accepted` frames.
/// Without `hover` the event says nothing of where the pointer rests: a press captures and hovers
/// nothing that a move did not.
/// Unreachable from `examples/web_preview.wasm`.
pub fn Scene::apply_pointer_ext(
  self : Scene,
  seq_id : UInt32,
  phase : PointerPhase,
  x_pt : Float,
  y_pt : Float,
  preserve_focus~ : Bool = false,
  hover~ : Bool = true,
) -> PointerOutcome {
  self.route_pointer(seq_id, phase, x_pt, y_pt, preserve_focus, hover)
}

///|
/// Runtime-only scroll dispatcher honoring rounded clip admission (`docs/phase2-p211-inspector-spec.md` §3.3).
/// Unreachable from `examples/web_preview.wasm`.
///
/// `target` scrolls, or nothing does, in place of what is under the pointer: a gesture stays with
/// what it began on.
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
    self.settle_scroll(now_ns, phase, Ended, precise, false, 0.0, 0.0)
    let _ = self.refresh_hover()
    return false
  }

  let slot = match target {
    Some(id) => if self.is_valid(id) { id.idx } else { -1 }
    None => self.wheel_target(x_pt, y_pt, dx_pt, dy_pt)
  }
  let shown = if slot >= 0 {
    self.accepted_node({ idx: slot, gen: self.slot_gen[slot], })
  } else {
    None
  }
  let (dx_pt, dy_pt) = match shown {
    Some({ map, .. }) => {
      let (sx, sy) = map.scale()
      (dx_pt / Float::from_double(sx), dy_pt / Float::from_double(sy))
    }
    None => (dx_pt, dy_pt)
  }
  let moved = self.scroll_by_wheel(slot, dx_pt, dy_pt)
  self.settle_scroll(
    now_ns, phase, momentum_phase, precise, moved, dx_pt, dy_pt,
  )
  let _ = self.refresh_hover()
  moved
}

///|
/// Takes the focus away for a press at a window point where nothing takes focus. What is disabled
/// there, or a layer around the point, keeps it. Returns whether the focus went.
/// Cold Runtime-only helper — unreachable from `examples/web_preview` (0 B / 0 funcs).
pub fn Scene::blur_at(self : Scene, x_pt : Float, y_pt : Float) -> Bool {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  guard self.focused_node.is_present() && self.down_target(x, y, true) is Miss else {
    return false
  }
  self.set_focused(StableId::invalid(), false) |> ignore
  true
}

///|
/// Drop a stale focus without blurring a different control chosen in the meantime.
pub fn Scene::blur_if_focused(self : Scene, id : StableId) -> Unit {
  if id.is_present() && self.focused_node == id {
    self.set_focused(StableId::invalid(), false) |> ignore
  }
}

///|
/// The focus stays and stops being drawn as the keyboard's.
/// Cold Runtime-only helper — unreachable from `examples/web_preview` (0 B / 0 funcs).
pub fn Scene::hide_focus_ring(self : Scene) -> Unit {
  if self.focus_visible {
    self.focus_visible = false
    self.mark_dirty(dirty_paint)
    self.sync_id_and_mark_paint(self.focused_node) |> ignore
  }
}

///|
/// Atomically cancel any active pointer capture and clear hover / hover-latch state before presenting a synchronous native context menu
/// (`docs/phase3-spec.md` §2.2.1). Returns the previously captured `seq_id` (or `0U`).
/// Cold Runtime-only helper — unreachable from `examples/web_preview` (0 B / 0 funcs).
pub fn Scene::cancel_active_pointer_and_hover(self : Scene) -> UInt32 {
  let prev_seq = self.captured_seq_id
  self.clear_pointer_capture()
  self.has_pointer_pos = false
  let _ = self.set_hovered(StableId::invalid())
  self.clear_hover_latch()
  prev_seq
}

///|
/// The upright box in the window around what the press in progress captured, as the frame of the press
/// showed it (zero when nothing is captured).
/// Cold Runtime-only helper — unreachable from `examples/web_preview` (0 B / 0 funcs).
pub fn Scene::captured_rect(self : Scene) -> @nb.Rect {
  if self.is_valid(self.captured_pointer) && self.captured_hit is Some(e) {
    e.shown().window_rect()
  } else {
    @nb.Rect::zero()
  }
}
