///|
priv struct InkStyle {
  clip : (PixelClip, Float) -> PixelClip
  emit : (PacketEncoder, SidecarEncoder, ShapedParagraph, Int32, Float) -> Unit
}

///|
/// First shadow on top. Ordered, disjoint UTF-16 runs replace the default list.
/// An empty run list of shadows clears its range. Inset and spread are box-only.
pub fn Scene::set_text_shadows(
  self : Scene,
  id : StableId,
  shadows : Array[Shadow],
  runs~ : Array[(TextRun, Array[Shadow])] = [],
) -> Bool {
  guard self.is_valid(id) && self.kinds[id.idx] is Text else { return false }
  let ext = self.ensure_cold().ensure_ext()
  let items = ext.ink.unwrap_or(Map([]))
  let layers = []
  let mut reach = 0.0F
  let add = (a : Int32, b : Int32, s : Array[Shadow]) => {
    if b > a {
      for j in 0..<s.length().min(4) {
        let v = s[j]
        let dx = @nb.sanitize_float(v.offset_x_pt)
        let dy = @nb.sanitize_float(v.offset_y_pt)
        let sigma = max_f(0, @nb.sanitize_float(v.blur_pt))
        reach = max_f(reach, max_f(dx.abs(), dy.abs()) + 4 * sigma)
        layers.push(
          (
            a.reinterpret_as_uint(),
            b.reinterpret_as_uint(),
            v.color.to_uint(),
            sigma,
            dx,
            dy,
          ),
        )
      }
    }
  }
  let mut i = 0
  for (r, s) in runs {
    guard r.start >= i && r.end > r.start else { return false }
    add(i, r.start, shadows)
    add(r.start, r.end, s)
    i = r.end
  }
  add(i, 2147483647, shadows)
  let key = pack_stable_id(id)
  if layers.is_empty() {
    items.remove(key)
  } else {
    items[key] = {
      clip: (c, k) => {
        let d = min_f(16800, reach * k).ceil().to_int64() + 2L
        { x0: c.x0 - d, x1: c.x1 + d, y0: c.y0 - d, y1: c.y1 + d, }
      },
      emit: (enc, side, sp, first, k) => {
        for ci in first..<enc.cmds.length() {
          guard enc.cmds[ci] is DrawShape(_, li, _, _, _, _, _, _) else {
            continue
          }
          let line = sp.lines[li.reinterpret_as_int()]
          let start = line.utf16_start.reinterpret_as_uint()
          let end = start + line.utf16_len.reinterpret_as_uint()
          for (a, b, c, s, x, y) in layers {
            if a >= end || side.visual.length() >= 32768 {
              break
            }
            if b <= start {
              continue
            }
            side.req_caps = side.req_caps | host_cap_visual
            side.visual.append([
              ci.reinterpret_as_uint(),
              1U,
              a,
              b,
              c,
              min_f(100, s * k).reinterpret_as_uint(),
              (x * k).clamp(min=-16384, max=16384).reinterpret_as_uint(),
              (y * k).clamp(min=-16384, max=16384).reinterpret_as_uint(),
            ])
          }
        }
      },
    }
  }
  ext.ink = if items.is_empty() { None } else { Some(items) }
  self.mark_slot_paint_dirty(id.idx)
  true
}
