///|
priv struct VisualStyle {
  ink : InkStyle?
  curve : Float
}

///|
fn Scene::change_visual(
  self : Scene,
  id : StableId,
  update : (VisualStyle) -> VisualStyle,
) -> Bool {
  let ext = self.ensure_cold().ensure_ext()
  let items = ext.visual.unwrap_or(Map([]))
  let key = pack_stable_id(id)
  let style = update(items.get(key).unwrap_or({ ink: None, curve: 0, }))
  if style.ink is None && style.curve == 0 {
    items.remove(key)
  } else {
    items[key] = style
  }
  ext.visual = if items.is_empty() { None } else { Some(items) }
  self.mark_slot_paint_dirty(id.idx)
  true
}

///|
/// Smoothing in [0,1] for the box and its rounded clip. Zero keeps circular corners.
pub fn Scene::set_corner_smoothing(
  self : Scene,
  id : StableId,
  amount : Float,
) -> Bool {
  guard self.is_valid(id) else { return false }
  let s = @nb.sanitize_float(amount).clamp(min=0, max=1)
  self.change_visual(id, v => { ..v, curve: s, })
}

///|
fn SidecarEncoder::bend(self : SidecarEncoder, i : Int32, s : Float) -> Unit {
  if self.visual.length() < 32768 {
    self.req_caps = self.req_caps | host_cap_visual
    self.visual.append([
      i.reinterpret_as_uint(),
      2U,
      0U,
      0U,
      0U,
      s.reinterpret_as_uint(),
      0U,
      0U,
    ])
  }
}

///|
fn PacketEncoder::begin_curve(self : PacketEncoder, s : Float) -> Int32 {
  if s > 0 {
    self.flush_quad_range()
  }
  self.cmds.length()
}

///|
fn PacketEncoder::end_curve(
  self : PacketEncoder,
  side : SidecarEncoder,
  i : Int32,
  s : Float,
) -> Unit {
  if s > 0 {
    self.flush_quad_range()
    for j in i..<self.cmds.length() {
      if self.cmds[j] is DrawQuadRange(_, _) {
        side.bend(j, s)
      }
    }
  }
}
