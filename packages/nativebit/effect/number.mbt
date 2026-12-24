///|
/// Numbers of an effect (`Effect::new`) and what can be done with them.
///
/// Every operation answers a finite number for finite ones, on every host. GPUs disagree about what
/// infinity and NaN do, so there are none: where MoonBit would answer one, a rule here says what
/// comes out instead (`docs/effects.md`), and `node` keeps sums and products from growing into one.
///
/// For that `node` works out the range of every answer, and only a number that may get out of hand
/// is clamped. To clamp every sum and product instead takes no ranges and twice as long: noise of
/// 2,000 operations at 1600x1000 went from 0.8 to 1.7 ms on an M5 Max with Metal and from 0.7 to
/// 1.6 ms in Chromium, its compilation from 100 to 195 ms and from 147 to 286 ms.

///|
/// A number of an effect: a plain one, or one the GPU works out for each point. Literals are
/// numbers of either kind, to the right of an operator: `x * 2.0`.
///
/// Held as a `Double` so that literals work. One beyond every `Float` is the place of an
/// operation: `node_unit` times its serial number.
pub(all) struct F(Double)

///|
let node_unit : Double = 0x4C70_0000_0000_0000UL.reinterpret_as_double()

///|
/// No number gets beyond this: twice over it still fits a `Float`.
let far : Double = 1.0e18

///|
/// Where a number that could get beyond `far` is held.
let hold : Double = 1.0e12

///|
/// Two pi as the hosts have it, one over it, and pi.
let turn : Double = 6.2831854820251465

///|
priv enum Code {
  Add
  Sub
  Mul
  Div
  /// Division by a number that may be 0.
  Quot
  Min
  Max
  Floor
  Fract
  Abs
  Sqrt
  Sin
  Cos
  Exp
  Log
  Atan2
  Below
  Pick
  Hash
  Sample(PictureInput, Int32)
  Input
}

///|
/// One operation on up to three numbers, and the range of its answer. An `Input` reads float `a` of
/// the host's block, or the point: -1 is x and -2 is y.
priv struct Op {
  code : Code
  a : F
  b : F
  c : F
  low : Double
  high : Double
}

///|
/// The most operations one point may take.
pub let max_effect_ops : Int32 = 2048

///|
/// How many inputs an effect may read, four floats each.
pub let max_effect_inputs : Int32 = 15

///|
priv struct Trace {
  /// The serial number of its first operation: a number kept from another effect is not in here.
  base : Double
  ops : Array[Op]
  inputs : Array[InputKind]
  mut samples : Int32
  mut pictures : Int32
  mut moves : Bool
  mut wrong : String?
}

///|
let tracing : Ref[Trace?] = Ref(None)

///|
let next_serial : Ref[Double] = Ref(1.0)

///|
fn wrong(why : String) -> F {
  if tracing.val is Some(t) && t.wrong is None {
    t.wrong = Some(why)
  }
  0.0
}

///|
/// A plain number the hosts agree on: not NaN, not beyond `far`, and 0 below the smallest `Float`
/// that is not subnormal, which GPUs take for 0.
fn plain(v : Double) -> F {
  if v.is_nan() || v.abs() < 1.2e-38 {
    0.0
  } else {
    v.clamp(min=-far, max=far)
  }
}

///|
fn F::is_node(self : F) -> Bool {
  self.0 >= node_unit
}

///|
/// Which operation after `base` a node is.
fn F::place(self : F, base : Double) -> Int32 {
  (self.0 / node_unit - base).to_int()
}

///|
/// `v` where the running effect may use it.
fn Trace::take(self : Trace, v : F) -> F {
  if !v.is_node() {
    return plain(v.0)
  }
  let at = v.0 / node_unit - self.base
  if at >= 0.0 && at < self.ops.length().to_double() {
    v
  } else {
    wrong("a number from outside the effect")
  }
}

///|
/// The least and the most `v` can be.
fn Trace::range(self : Trace, v : F) -> (Double, Double) {
  if v.is_node() {
    let op = self.ops[v.place(self.base)]
    (op.low, op.high)
  } else {
    let held = Float::from_double(v.0).to_double()
    (held, held)
  }
}

///|
fn range_of(v : F) -> (Double, Double) {
  if tracing.val is Some(t) {
    t.range(t.take(v))
  } else {
    (v.0, v.0)
  }
}

///|
fn node(code : Code, a : F, b~ : F = 0.0, c~ : F = 0.0) -> F {
  if !a.is_node() && !b.is_node() {
    // Plain numbers stay plain, so that helpers may work with them outside of an effect. The
    // functions are left to the GPU: they would link a kilobyte of MoonBit's own.
    match code {
      Add => return plain(a.0 + b.0)
      Sub => return plain(a.0 - b.0)
      Mul => return plain(a.0 * b.0)
      Div => return plain(a.0 / b.0)
      _ => ()
    }
  }
  guard tracing.val is Some(t) else { return 0.0 }
  let (a, b, c) = (t.take(a), t.take(b), t.take(c))
  let (al, ah) = t.range(a)
  let (bl, bh) = t.range(b)
  // With room for what a host rounds: a difference that is 0 at least may come out just below.
  let between = (low : Double, high : Double) => {
    let room = (low.abs() + high.abs()) * 1.0e-6
    (low - room, high + room)
  }
  let corners = (p : Double, q : Double, r : Double, s : Double) => {
    between(p.min(q).min(r).min(s), p.max(q).max(r).max(s))
  }
  let (low, high) = match code {
    Add => between(al + bl, ah + bh)
    Sub => between(al - bh, ah - bl)
    Mul => corners(al * bl, al * bh, ah * bl, ah * bh)
    Div => corners(al / bl, al / bh, ah / bl, ah / bh)
    Quot => (-hold, hold)
    Min => (al.min(bl), ah.min(bh))
    Max => (al.max(bl), ah.max(bh))
    Floor => (al.floor(), ah.floor())
    Abs => (0.0, al.abs().max(ah.abs()))
    Sqrt => (0.0, ah.max(1.0) * 1.000001)
    Sin | Cos => between(-1.0, 1.0)
    // The callers bound what these get.
    Exp => (0.0, if ah <= 0.0 { 1.00001 } else { hold })
    Log => (-70.0, 42.0)
    Atan2 => (-3.2, 3.2)
    Fract | Below | Hash | Sample(_, _) => (0.0, 1.0)
    Pick => {
      let (cl, ch) = t.range(c)
      (bl.min(cl), bh.max(ch))
    }
    Input =>
      match a.0.to_int() {
        -1 | -2 | -3 => (0.0, 1.0)
        0 | 1 => (1.0, max_side)
        2 => (0.0, max_seconds)
        3 => (min_scale, max_scale)
        _ => (-max_input, max_input)
      }
  }
  t.push({ code, a, b, c, low, high, })
}

///|
fn Trace::push(self : Trace, op : Op) -> F {
  guard self.ops.length() < max_effect_ops else {
    return wrong("more than \{max_effect_ops} operations")
  }
  self.ops.push(op)
  let v : F = (self.base + (self.ops.length() - 1).to_double()) * node_unit
  // `clamp` is a `Max` that still reaches as high, and a `Min`.
  if (op.high > far || op.low < -far) && !(op.code is (Min | Max)) {
    v.clamp(-hold, hold)
  } else {
    v
  }
}

///|
pub impl Add for F with fn add(a, b) {
  node(Add, a, b~)
}

///|
pub impl Sub for F with fn sub(a, b) {
  node(Sub, a, b~)
}

///|
pub impl Mul for F with fn mul(a, b) {
  node(Mul, a, b~)
}

///|
/// 0 where `b` is within 1e-12 of 0.
pub impl Div for F with fn div(a, b) {
  let (low, high) = range_of(b)
  if low >= 1.0e-12 || high <= -1.0e-12 {
    node(Div, a, b~)
  } else if low == high {
    0.0
  } else {
    node(Quot, a, b~)
  }
}

///|
pub impl Neg for F with fn neg(a) {
  node(Sub, 0.0, b=a)
}

///|
pub fn F::min(self : F, other : F) -> F {
  node(Min, self, b=other)
}

///|
pub fn F::max(self : F, other : F) -> F {
  node(Max, self, b=other)
}

///|
pub fn F::floor(self : F) -> F {
  node(Floor, self)
}

///|
/// What is left above `floor`.
pub fn F::fract(self : F) -> F {
  node(Fract, self)
}

///|
pub fn F::abs(self : F) -> F {
  node(Abs, self)
}

///|
/// This, or the bound where it may get beyond it.
fn F::at_least(self : F, low : Double) -> F {
  if range_of(self).0 >= low {
    self
  } else {
    self.max(low)
  }
}

///|
/// 0 for a number below 0.
pub fn F::sqrt(self : F) -> F {
  node(Sqrt, self.at_least(0.0))
}

///|
/// An angle small enough for every host to be exact about.
fn F::one_turn(self : F) -> F {
  let (low, high) = range_of(self)
  if low >= -30.0 && high <= 30.0 {
    self
  } else {
    (self * (1.0 / turn)).fract() * turn
  }
}

///|
/// Of an angle in radians.
pub fn F::sin(self : F) -> F {
  node(Sin, self.one_turn())
}

///|
pub fn F::cos(self : F) -> F {
  node(Cos, self.one_turn())
}

///|
/// No more than that of 27, which is about 5e11.
pub fn F::exp(self : F) -> F {
  node(Exp, if range_of(self).1 <= 27.0 { self } else { self.min(27.0) })
}

///|
/// The natural logarithm, of 1e-30 for a number below it.
pub fn F::ln(self : F) -> F {
  node(Log, self.at_least(1.0e-30))
}

///|
/// A number below 1e-30, and so every one below 0, counts as 1e-30.
pub fn F::pow(self : F, power : F) -> F {
  (self.ln() * power).exp()
}

///|
/// The angle of the point `(x, self)`, 0 for that of `(0, 0)`.
pub fn F::atan2(self : F, x : F) -> F {
  node(Atan2, self, b=x)
}

///|
/// 1 where this is less than `other`, else 0. `min` and `max` of two answers are and and or.
pub fn F::below(self : F, other : F) -> F {
  node(Below, self, b=other)
}

///|
/// `yes` where this is not 0, else `no`. The GPU works out both.
pub fn F::pick(self : F, yes : F, no : F) -> F {
  node(Pick, self, b=yes, c=no)
}

///|
/// A number from 0 up to 1 for the whole numbers below this and `other`, the same on every host.
/// Neighbours have nothing to do with each other.
pub fn F::hash(self : F, other : F) -> F {
  node(Hash, self, b=other)
}

///|
pub fn F::clamp(self : F, low : F, high : F) -> F {
  self.max(low).min(high)
}

///|
/// This at 0 and `other` at 1.
pub fn F::mix(self : F, other : F, t : F) -> F {
  self + (other - self) * t
}

///|
/// 0 below `low`, 1 above `high` and a smooth step between them.
pub fn F::smoothstep(self : F, low : F, high : F) -> F {
  let t = ((self - low) / (high - low)).clamp(0.0, 1.0)
  t * t * (F(3.0) - t * 2.0)
}
