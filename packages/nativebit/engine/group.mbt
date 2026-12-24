///|
/// Composited once over the node's box, after painting its contents.
/// Fades run from transparent at the edge to opaque at the given distance in points.
#derive(Eq, Debug)
pub struct Group {
  opacity : Float
  left : Float
  top : Float
  right : Float
  bottom : Float
}

///|
pub fn Group::new(
  opacity~ : Float = 1,
  left_pt~ : Float = 0,
  top_pt~ : Float = 0,
  right_pt~ : Float = 0,
  bottom_pt~ : Float = 0,
) -> Group {
  {
    opacity: @nb.sanitize_float(opacity).clamp(min=0, max=1),
    left: max_f(0, @nb.sanitize_float(left_pt)),
    top: max_f(0, @nb.sanitize_float(top_pt)),
    right: max_f(0, @nb.sanitize_float(right_pt)),
    bottom: max_f(0, @nb.sanitize_float(bottom_pt)),
  }
}

///|
/// Keep the effect machinery out of apps which never bind a group.
priv struct Groups {
  nodes : Map[UInt64, Group]
  prune : (Scene) -> Bool
  open : (
    Scene,
    UInt64,
    PacketEncoder,
    SidecarEncoder,
    HostCapture?,
    PixelClip,
    Float,
    Float,
  ) -> PixelClip? raise PacketError
}

///|
pub fn Scene::set_group(self : Scene, id : StableId, group : Group) -> Bool {
  guard self.is_valid(id) else { return false }
  let ext = self.ensure_cold().ensure_ext()
  let groups = match ext.groups {
    Some(g) => g
    None => {
      let nodes : Map[UInt64, Group] = Map([])
      {
        nodes,
        prune: scene => {
          nodes.retain((pk, _) => scene.is_valid(unpack_stable_id(pk)))
          nodes.is_empty()
        },
        open: (s, pk, e, side, hosts, box, sx, sy) => {
          s.open_group(nodes, pk, e, side, hosts, box, sx, sy)
        },
      }
    }
  }
  let pk = pack_stable_id(id)
  if group == Group::new() {
    groups.nodes.remove(pk)
  } else {
    groups.nodes[pk] = group
  }
  ext.groups = if groups.nodes.is_empty() { None } else { Some(groups) }
  self.mark_slot_paint_dirty(id.idx)
  true
}

///|
fn Scene::open_group(
  self : Scene,
  nodes : Map[UInt64, Group],
  pk : UInt64,
  enc : PacketEncoder,
  side : SidecarEncoder,
  hosts : HostCapture?,
  box : PixelClip,
  sx : Float,
  sy : Float,
) -> PixelClip? raise PacketError {
  guard nodes.get(pk) is Some(g) && side.groups < 4 && !box.is_empty() else {
    return None
  }
  let vw = enc.viewport_w_px.to_int64()
  let vh = enc.viewport_h_px.to_int64()
  let clip : PixelClip = if enc.clip_depth > 0 {
    enc.clip_stack[enc.clip_depth - 1]
  } else {
    { x0: 0L, y0: 0L, x1: vw, y1: vh, }
  }
  let w_visible = clamp_i64(box.x1, clip.x0, clip.x1) -
    clamp_i64(box.x0, clip.x0, clip.x1)
  let h_visible = clamp_i64(box.y1, clip.y0, clip.y1) -
    clamp_i64(box.y0, clip.y0, clip.y1)
  let area = w_visible * h_visible
  guard area > 0 && side.group_area + area <= 2L * vw * vh else { return None }
  let slot = unpack_stable_id(pk).idx
  if hosts is Some(h) {
    for _, id in h.nodes {
      if self.slot_has_ancestor(id.idx, slot) {
        return None
      }
    }
  }
  // A group needs one more clip, even when the box already clips its children.
  if enc.clip_depth +
    self.clips_in(
      match self.ensure_cold().springs {
        Some(st) => st.candidate_local_xforms
        None => Map([])
      },
      slot,
    ) >=
    max_clip_depth {
    return None
  }
  let { x0, y0, x1, y1, } = box
  let x = Float::from_double(x0.to_double())
  let y = Float::from_double(y0.to_double())
  let w = Float::from_double((x1 - x0).to_double())
  let h = Float::from_double((y1 - y0).to_double())
  let fields : FixedArray[Float] = [
    x,
    y,
    w,
    h,
    min_f(w / 2, g.left * sx),
    min_f(h / 2, g.top * sy),
    min_f(w / 2, g.right * sx),
    min_f(h / 2, g.bottom * sy),
    g.opacity,
    0,
  ]
  guard valid_group(fields) else { return None }
  let inner = enc.push_clip_edges(x0, y0, x1, y1)
  side.groups += 1
  side.group_area += area
  side.req_caps = side.req_caps | host_cap_group
  side.entries.push(
    Group((enc.current_cmd_count() - 1).reinterpret_as_uint(), fields),
  )
  Some(inner)
}

///|
fn valid_group(p : FixedArray[Float]) -> Bool {
  for i in 0..<4 {
    if !(p[i] >= -16777216 &&
      p[i] <= 16777216 &&
      p[4 + i] >= 0 &&
      p[4 + i] <= p[2 + i % 2] / 2) {
      return false
    }
  }
  p[2] > 0 &&
  p[3] > 0 &&
  p[8] >= 0 &&
  p[8] <= 1 &&
  p[9].reinterpret_as_uint() == 0U
}
