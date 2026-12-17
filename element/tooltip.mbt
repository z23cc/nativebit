///|
fn[Msg] tooltip_anchor(layer : Element[Msg]) -> UInt64 {
  guard layer.overlay_meta is Some((_, _, anchor)) &&
    anchor.anchor_key != 0UL &&
    layer.kind is Box([content]) &&
    (content.ax_role_flags & 0xFFFFU) == @host_protocol.ax_role_tooltip else {
    return 0UL
  }
  anchor.anchor_key
}

///|
/// Escape is latched to the anchor until both hover and focus leave it.
fn[State, Msg] Runtime::sync_tooltip(self : Runtime[State, Msg]) -> Bool {
  if self.tooltip_keys.is_empty() {
    return false
  }
  let mut visible = 0UL
  let mut retained = 0
  if self.window_focused {
    for key in self.tooltip_keys {
      let id = self.scene.find_unique_by_key(key)
      if !self.scene.is_valid(id) ||
        !self.scene.is_node_interactive_in_stack(id) ||
        (self.scene.control_flags_of(id) & @engine.ctrl_disabled) != 0U {
        continue
      }
      let hovered = self.scene
        .node_state_mask(id)
        .contains(@engine.StateMask::hover())
      if hovered || self.scene.focused_id() == id {
        if self.tooltip_suppressed.search(key) is Some(i) {
          if i >= retained {
            self.tooltip_suppressed[i] = self.tooltip_suppressed[retained]
            self.tooltip_suppressed[retained] = key
            retained += 1
          }
        } else if hovered || visible == 0UL {
          visible = key
        }
      }
    }
  }
  while self.tooltip_suppressed.length() > retained {
    ignore(self.tooltip_suppressed.pop())
  }
  if visible == self.tooltip_visible {
    return false
  }
  self.tooltip_visible = visible
  self.scene.mark_dirty(@engine.dirty_view)
  true
}

///|
/// Keep dormant declarations out of layout, hit testing and accessibility together.
fn[State, Msg] Runtime::filter_tooltips(
  self : Runtime[State, Msg],
  root : Element[Msg],
) -> Element[Msg] {
  self.tooltip_keys.clear()
  if root.is_layer_stack_root && root.kind is Box(layers) {
    for layer in layers {
      let key = tooltip_anchor(layer)
      if key != 0UL {
        self.tooltip_keys.push(key)
      }
    }
    if !self.tooltip_keys.is_empty() {
      ignore(self.sync_tooltip())
      let mut shown = false
      let kept = layers.filter(layer => {
        let key = tooltip_anchor(layer)
        if key == 0UL {
          true
        } else if key == self.tooltip_visible && !shown {
          shown = true
          true
        } else {
          false
        }
      })
      return { ..root, kind: Box(kept), }
    }
  }
  self.tooltip_visible = 0UL
  self.tooltip_suppressed.clear()
  root
}
