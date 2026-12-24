///|
/// Degrees about the node center, in X/Y/Z order. Positive depth is toward the eye.
#derive(Eq, Debug)
pub(all) struct Pose {
  x : Double
  y : Double
  z : Double
  depth : Double
  show_back : Bool
}

///|
priv struct Camera {
  x : Double
  y : Double
  distance : Double
}

///|
priv struct DepthFrame {
  cameras : Map[Int32, Camera]
  order : Map[Int32, Array[Int32]]
  planes : Map[Int32, Turn?]
}

///|
#derive(Eq, Debug)
priv struct Plane {
  outer : Turn?
  h : Array[Double]
  box : @nb.Rect
}

///|
fn Plane::project(self : Plane, x : Double, y : Double) -> (Double, Double) {
  let h = self.h
  let u = (x - self.box.x.to_double()) / self.box.w.to_double()
  let v = (y - self.box.y.to_double()) / self.box.h.to_double()
  let d = h[6] * u + h[7] * v + h[8]
  ((h[0] * u + h[1] * v + h[2]) / d, (h[3] * u + h[4] * v + h[5]) / d)
}

///|
fn Plane::unproject(self : Plane, x : Double, y : Double) -> (Double, Double) {
  let h = self.h
  let (a, b, c) = (h[0] - x * h[6], h[1] - x * h[7], x * h[8] - h[2])
  let (d, e, f) = (h[3] - y * h[6], h[4] - y * h[7], y * h[8] - h[5])
  let det = a * e - b * d
  let r = self.box
  (
    r.x.to_double() + r.w.to_double() * (c * e - b * f) / det,
    r.y.to_double() + r.h.to_double() * (a * f - d * c) / det,
  )
}

///|
fn Pose::plane(self : Pose, cam : Camera, box : @nb.Rect) -> Plane? {
  let (sx, cx) = sine_cosine(self.x)
  let (sy, cy) = sine_cosine(self.y)
  let (sz, cz) = sine_cosine(self.z)
  let (w, h) = (box.w.to_double(), box.h.to_double())
  let x = box.x.to_double() + w / 2 - cam.x
  let y = box.y.to_double() + h / 2 - cam.y
  let a = cy * cz * w
  let b = (sy * sx * cz - cx * sz) * h
  let c = cy * sz * w
  let d = (sy * sx * sz + cx * cz) * h
  let u = sy * w / cam.distance
  let v = -cy * sx * h / cam.distance
  let t = 1.0 - self.depth / cam.distance - (u + v) / 2
  let det = (a * d - b * c) * (1.0 - self.depth / cam.distance) +
    x * (c * v - d * u) +
    y * (b * u - a * v)
  guard det.abs() > 0.000001 * w * h &&
    (self.show_back || det > 0) &&
    t + u.min(0) + v.min(0) > 0.0001 else {
    return None
  }
  Some({
    box,
    outer: None,
    h: [
      a + cam.x * u,
      b + cam.x * v,
      x - (a + b) / 2 + cam.x * t,
      c + cam.y * u,
      d + cam.y * v,
      y - (c + d) / 2 + cam.y * t,
      u,
      v,
      t,
    ],
  })
}

///|
fn Plane::append(self : Plane, program : Array[UInt32], scale : Double) -> Unit {
  for i in 0..<2 {
    program.push(0)
    program.push((5 + i).reinterpret_as_uint())
    for j in 0..<6 {
      let k = i * 6 + j
      let v = if k < 6 {
        self.h[k] * scale
      } else if k < 9 {
        self.h[k]
      } else {
        0.0
      }
      program.push(Float::from_double(v).reinterpret_as_uint())
    }
  }
}

///|
fn Scene::depth_order(
  self : Scene,
  slot : Int32,
  cam : Camera,
  groups : Groups,
) -> Unit {
  let turns = self.ensure_cold().turns
  let frame = turns.depth.unwrap_or_else(() => {
    cameras: Map([]),
    planes: Map([]),
    order: Map([]),
  })
  turns.depth = Some(frame)
  frame.cameras[slot] = cam
  let ids = self.measure_cache[slot].order.unwrap_or_else(() => {
    let rows = []
    let mut c = self.first_child[slot]
    while c >= 0 {
      rows.push(c)
      c = self.next_sibling[c]
    }
    rows
  })
  if ids.is_empty() {
    return
  }
  let ranked = ids.mapi((i, k) => {
    let z = groups.poses.get(self.slot_pack(k)).map_or(0.0, p => p.depth)
    (z, i, k)
  })
  ranked.sort()
  frame.order[slot] = ranked.map(r => r.2)
}

///|
/// Set a positive camera distance in points. Zero restores flat children.
pub fn Scene::set_perspective(
  self : Scene,
  id : StableId,
  distance : Double,
) -> Bool {
  guard self.is_valid(id) && distance >= 0 && distance <= 1000000 else {
    return false
  }
  let g = self.ensure_groups()
  let key = pack_stable_id(id)
  if distance == 0 {
    g.lenses.remove(key)
  } else {
    g.lenses[key] = (s, slot, x, y, groups) => {
      s.depth_order(slot, { x, y, distance, }, groups)
    }
  }
  self.mark_slot_paint_dirty(id.idx)
  true
}

///|
pub fn Scene::set_pose(self : Scene, id : StableId, pose : Pose?) -> Bool {
  guard self.is_valid(id) else { return false }
  if pose is Some(p) && ![p.x, p.y, p.z, p.depth].all(x => x.abs() <= 1000000) {
    return false
  }
  let g = self.ensure_groups()
  let key = pack_stable_id(id)
  if g.poses.get(key) == pose {
    return true
  }
  if pose is Some(p) {
    g.poses[key] = p
  } else {
    g.poses.remove(key)
  }
  self.ensure_cold().ensure_springs() |> ignore
  self.mark_slot_paint_dirty(id.idx)
  true
}
