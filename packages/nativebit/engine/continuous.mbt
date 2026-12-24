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
fn SidecarEncoder::visual_param(
  self : SidecarEncoder,
  i : Int32,
  s : Float,
  kind? : UInt32,
) -> Unit {
  let a = self.visual
  let n = a.length()
  guard n < 32768 else { return }
  self.req_caps = self.req_caps | host_cap_visual
  // Smoothing is emitted after a node's quads, so it can precede their tone record.
  let before = kind is None &&
    n >= 8 &&
    a[n - 7] == 9U &&
    a[n - 8] >= i.reinterpret_as_uint()
  let op = if kind is None { 2U } else { 9U }
  let cmd = i.reinterpret_as_uint()
  let tag = kind.unwrap_or(0U)
  a.append([cmd, op, tag, 0U, 0U, s.reinterpret_as_uint(), 0U, 0U])
  if before {
    for j in n..<(n + 8) {
      a.swap(j, j - 8)
    }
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
        side.visual_param(j, s)
      }
    }
  }
}

///|
#derive(Eq)
pub(all) enum Tone {
  Raw
  Reinhard
  Aces
}

///|
pub fn Scene::set_tone(
  self : Scene,
  id : StableId,
  ev : Float,
  curve : Tone,
) -> Bool {
  guard self.is_valid(id) && ev.is_finite() && ev.abs() <= 24 else {
    return false
  }
  guard !(self.kinds[id.idx] is Text) else { return false }
  let k = match curve {
    Raw => 0U
    Reinhard => 1U
    Aces => 2U
  }
  let ink : InkStyle? = if ev == 0 && k == 0U {
    None
  } else {
    Some({
      clip: (c, _) => c,
      emit: (_, side, _, ord, _) => side.visual_param(ord, ev, kind=k),
    })
  }
  self.change_visual(id, v => { ..v, ink, })
}
