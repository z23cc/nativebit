///|
pub(all) enum StepPosition {
  JumpStart
  JumpEnd
  JumpBoth
  JumpNone
}

///|
pub(all) enum Ease {
  Linear
  In
  Out
  InOut
  Bezier(Double, Double, Double, Double)
  Steps(Int32, StepPosition)
}

///|
pub(all) enum Curve {
  Spring(SpringConfig)
  Timed(Int32, Ease)
}

///|
priv enum Travel {
  Toward(Curve)
  Coast
  Frames(Array[(Int32, Double, Ease)], UInt64, Bool)
}

///|
struct MotionTrack {
  x : Double
  v : Double
  target : Double
  travel : Travel
}

///|
/// A timed transition takes its slope from the easing. Springs and coasts inherit velocity.
pub fn MotionTrack::to(
  x : Double,
  v : Double,
  target : Double,
  curve : Curve,
) -> MotionTrack? {
  guard x.is_finite() &&
    v.is_finite() &&
    target.is_finite() &&
    (target - x).is_finite() else {
    return None
  }
  let travel = match curve {
    Spring(c) => Toward(Spring(c.sanitize()))
    Timed(ms, ease) => {
      guard ms >= 0 && ease.valid() else { return None }
      Toward(curve)
    }
  }
  Some({ x, v, target, travel, })
}

///|
/// Coast from inside the interval. Integrating v exp(-5t) gives a total travel of v/5.
pub fn MotionTrack::coast(
  x : Double,
  v : Double,
  lo : Double,
  hi : Double,
) -> MotionTrack? {
  guard lo.is_finite() && hi.is_finite() && x >= lo && x <= hi && v.is_finite() else {
    return None
  }
  Some({ x, v, target: (x + v / 5).clamp(min=lo, max=hi), travel: Coast, })
}

///|
fn cubic(t : Double, a : Double, b : Double) -> (Double, Double) {
  let u = 1.0 - t
  (
    3 * u * u * t * a + 3 * u * t * t * b + t * t * t,
    3 * (u * u * a + 2 * t * u * (b - a) + t * t * (1 - b)),
  )
}

///|
fn Ease::at(self : Ease, t : Double) -> (Double, Double) {
  match self {
    Steps(count, position) => {
      let n = count.to_double()
      let step = (t * n).floor()
      // Division can put an exact boundary just below its integer (29/100).
      let i = if (step + 1) / n <= t { step + 1 } else { step }
      let u = match position {
        JumpStart => (i + 1) / n
        JumpEnd => i / n
        JumpBoth => (i + 1) / (n + 1)
        JumpNone => i / (n - 1)
      }
      (u.min(1), 0)
    }
    Linear => (t, 1)
    In => (t * t, 2 * t)
    Out => (t * (2 - t), 2 - 2 * t)
    InOut =>
      if t < 0.5 {
        (2 * t * t, 4 * t)
      } else {
        (1 - 2 * (1 - t) * (1 - t), 4 * (1 - t))
      }
    Bezier(a, b, c, d) => {
      let mut lo = 0.0
      let mut hi = 1.0
      for _ in 0..<32 {
        let mid = (lo + hi) / 2
        if cubic(mid, a, c).0 < t {
          lo = mid
        } else {
          hi = mid
        }
      }
      let u = if t == 0 { 0.0 } else { (lo + hi) / 2 }
      let dx = cubic(u, a, c).1
      let (y, dy) = cubic(u, b, d)
      (
        y,
        if dx > 0 {
          dy / dx
        } else if t == 0 && b == 0 && c > 0 {
          d / c
        } else {
          0
        },
      )
    }
  }
}

///|
/// Position, units per second and whether this sample is final. Pass the maximum elapsed time to settle immediately.
pub fn MotionTrack::sample(
  self : MotionTrack,
  elapsed_ns : UInt64,
) -> (Double, Double, Bool) {
  let end = (self.target, 0.0, true)
  if elapsed_ns == 0xffff_ffff_ffff_ffffUL {
    return end
  }
  let (x, v) = match self.travel {
    Frames(stops, plays, alternate) => {
      let duration = stops[stops.length() - 1].0.to_uint64() * 1_000_000UL
      let pass = elapsed_ns / duration
      if plays != 0UL && pass >= plays {
        return end
      }
      let reverse = alternate && pass % 2UL == 1UL
      let t = elapsed_ns % duration
      sample_frames(
        self.x,
        stops,
        if reverse {
          duration - t
        } else {
          t
        },
        reverse,
      )
    }
    Toward(Spring(c)) => {
      if elapsed_ns >= 30_000_000_000UL {
        return end
      }
      let (x, v) = spring_eval_scalar(
        self.x,
        self.v,
        self.target,
        c,
        elapsed_ns,
      )
      let (p, s) = spring_effective_eps(Opacity, c)
      if (x - self.target).abs() <= p && v.abs() <= s {
        return end
      }
      (x, v)
    }
    Toward(Timed(ms, ease)) => {
      let ns = ms.to_uint64() * 1_000_000UL
      if elapsed_ns >= ns {
        return end
      }
      let (u, slope) = ease.at(elapsed_ns.to_double() / ns.to_double())
      let dx = self.target - self.x
      (self.x + dx * u, dx * slope * 1000 / ms.to_double())
    }
    Coast => {
      let f = @math.exp(-5.0 * elapsed_ns.to_double() / 1_000_000_000.0)
      let v = self.v * f
      let x = self.x + self.v * (1 - f) / 5
      if v.abs() < 0.01 ||
        (if v > 0 { x >= self.target } else { x <= self.target }) {
        return end
      }
      (x, v)
    }
  }
  if x.is_finite() && v.is_finite() {
    (x, v, false)
  } else {
    end
  }
}

///|
/// Overlay one scalar on this frame's candidates after evaluate_springs_and_xforms.
pub fn Scene::apply_motion_scalar(
  self : Scene,
  id : StableId,
  prop : SpringProp,
  x : Double,
) -> Unit {
  guard self.is_valid(id) &&
    !spring_prop_is_color(prop) &&
    Float::from_double(x).is_finite() else {
    return
  }
  let st = self.ensure_cold().ensure_springs()
  let k = pack_stable_id(id)
  if spring_prop_is_transform(prop) {
    let base = match st.candidate_local_xforms.get(k) {
      Some(t) => t
      None => {
        // An earlier binding can already have reduced the transform to identity.
        let xf = self.effective_logical_xform(st, id.idx, k)
        {
          ..TransformStyle::default(),
          pivot_x: xf.pivot_x,
          pivot_y: xf.pivot_y,
          zooms_text: xf.zooms_text,
        }
      }
    }
    let next = apply_xform_prop_value(base, prop, x)
    if next.is_identity() {
      st.candidate_local_xforms.remove(k)
    } else {
      st.candidate_local_xforms[k] = next
    }
  } else {
    self.apply_motion_paint(id, prop, x, @nb.Color::transparent())
  }
}

///|
fn Scene::apply_motion_paint(
  self : Scene,
  id : StableId,
  prop : SpringProp,
  x : Double,
  color : @nb.Color,
) -> Unit {
  let st = self.ensure_cold().ensure_springs()
  let p = self.candidate_paint_for(Some(st), id.idx)
  let next = apply_paint_prop_value(p, prop, x, color, false)
  if next != p {
    self.grow_cull_reach(paint_reach_pt(next))
    st.candidate_paints[pack_stable_id(id)] = next
  }
}

///|
/// Do not postpone the last frame of a fixed-duration track to the next tick.
pub fn MotionTrack::next_delay_ns(
  self : MotionTrack,
  elapsed : UInt64,
  interval : UInt64,
) -> UInt64 {
  let end = match self.travel {
    Toward(Timed(ms, _)) => ms.to_uint64() * 1_000_000UL
    Frames(stops, plays, _) if plays > 0UL => {
      let pass = stops[stops.length() - 1].0.to_uint64() * 1_000_000UL
      if plays > 0xffff_ffff_ffff_ffffUL / pass {
        return interval
      }
      pass * plays
    }
    _ => return interval
  }
  (end - elapsed.min(end)).min(interval)
}
