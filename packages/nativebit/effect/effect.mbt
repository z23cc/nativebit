///|
/// Pictures an app writes as the colour of one point. `Effect::new` runs the function once and
/// keeps the arithmetic it did, which a host's GPU then does for every pixel
/// (`SceneDriver::bind_effect`).
///
/// MoonBit's own `if`, `for` and functions run in that one call: a loop is written out, and only
/// `F::pick` decides per pixel. So every program ends, and its cost is known before it runs. A
/// signal read in there is read once; what changes comes in as an input.

///|
/// What an effect knows of the point it colours. Read it inside `Effect::new` only.
struct Point {
  trace : Trace
  uv : V2
}

///|
/// What the numbers of a block are held within.
let max_side : Double = 16384.0

///|
let max_seconds : Double = 86400.0

///|
let min_scale : Double = 0.01

///|
let max_scale : Double = 64.0

///|
let max_input : Double = 1.0e6

///|
fn input(at : Int32) -> F {
  node(Input, F(at.to_double()))
}

///|
/// The point in the box: (0, 0) at its top left corner, (1, 1) at the bottom right one.
pub fn Point::uv(self : Point) -> V2 {
  self.uv
}

///|
/// The size of the box in points.
pub fn Point::size(_ : Point) -> V2 {
  let scale = input(3)
  { x: input(0) / scale, y: input(1) / scale, }
}

///|
/// Pixels per point.
pub fn Point::scale(_ : Point) -> F {
  input(3)
}

///|
/// Seconds the effect has been in view; after a day it starts over. An effect that reads it is
/// drawn again and again.
pub fn Point::time(self : Point) -> F {
  self.trace.moves = true
  input(2)
}

///|
/// What `EffectInput` holds.
#derive(Eq)
priv enum InputKind {
  Number
  Place
  Color
}

///|
fn InputKind::name(self : InputKind) -> String {
  match self {
    Number => "Number"
    Place => "Place"
    Color => "Color"
  }
}

///|
/// Where the block has the next input.
fn Point::next(self : Point, kind : InputKind) -> Int32 {
  let kinds = self.trace.inputs
  if kinds.length() < max_effect_inputs {
    kinds.push(kind)
  } else {
    wrong("more than \{max_effect_inputs} inputs") |> ignore
  }
  4 * kinds.length()
}

///|
/// The next value the app gives (`EffectInput`), in the order they are asked for here. Within a
/// million of 0.
pub fn Point::number(self : Point) -> F {
  input(self.next(Number))
}

///|
pub fn Point::place(self : Point) -> V2 {
  let at = self.next(Place)
  { x: input(at), y: input(at + 1), }
}

///|
pub fn Point::color(self : Point) -> V4 {
  let at = self.next(Color)
  let part = (i : Int32) => input(at + i).clamp(0.0, 1.0)
  { r: part(0), g: part(1), b: part(2), a: part(3), }
}

///|
/// A value an app gives an effect. A new one draws the effect again and compiles nothing.
#derive(Eq, Debug)
pub(all) enum EffectInput {
  Number(Double)
  Place(Double, Double)
  Color(@nb.Color)
}

///|
/// A program for the GPU. Make it once, beside the function that shows it: it holds no device and
/// every box and window may share it.
struct Effect {
  ops : Array[Op]
  base : Double
  out : V4
  pictures : Int32
  moves : Bool
  inputs : Array[InputKind]
  error : String?
  source : String
}

///|
/// Runs `color` once for the arithmetic of a point. When that cannot be kept, `error` says why and
/// the effect draws nothing.
pub fn Effect::new(color : (Point) -> V4) -> Effect {
  let trace : Trace = {
    base: next_serial.val,
    ops: [],
    inputs: [],
    samples: 0,
    pictures: 0,
    moves: false,
    wrong: None,
  }
  let outer = tracing.val
  tracing.val = Some(trace)
  let { r, g, b, a, } = color({
    trace,
    uv: { x: node(Input, -1.0), y: node(Input, -2.0), },
  })
  let out = {
    r: trace.take(r),
    g: trace.take(g),
    b: trace.take(b),
    a: trace.take(a),
  }
  tracing.val = outer
  next_serial.val += trace.ops.length().to_double()
  let effect = {
    ops: trace.ops,
    base: trace.base,
    out,
    pictures: trace.pictures,
    moves: trace.moves,
    inputs: trace.inputs,
    error: trace.wrong,
    source: "",
  }
  { ..effect, source: if trace.wrong is None { effect.print() } else { "" }, }
}

///|
/// Why the effect draws nothing, `None` when it does.
pub fn Effect::error(self : Effect) -> String? {
  self.error
}

///|
/// Whether it reads the time.
pub fn Effect::moves(self : Effect) -> Bool {
  self.moves
}

///|
/// How many operations one point takes.
pub fn Effect::ops(self : Effect) -> Int32 {
  self.ops.length()
}

///|
/// `float4 shade(float x, float y)` over the floats `i`, in what MSL, HLSL and GLSL ES 3.00 have in
/// common. A host puts its own few lines around it.
pub fn Effect::source(self : Effect) -> String {
  self.source
}

///|
/// What is wrong with `inputs` for this effect: it reads others, or another number of them.
pub fn Effect::misfit(self : Effect, inputs : Array[EffectInput]) -> String? {
  if inputs.length() != self.inputs.length() {
    return Some(
      "the effect reads \{self.inputs.length()} inputs and got \{inputs.length()}",
    )
  }
  for i, given in inputs {
    let given : InputKind = match given {
      Number(_) => Number
      Place(_, _) => Place
      Color(_) => Color
    }
    if given != self.inputs[i] {
      return Some(
        "input \{i + 1} is a \{given.name()}, the effect reads a \{self.inputs[i].name()}",
      )
    }
  }
  None
}

///|
/// The numbers a host hands the program: the size in pixels, the time, pixels per point, then four
/// for each input. NaN is 0, and one that is missing.
pub fn Effect::block(
  self : Effect,
  width_px : Int32,
  height_px : Int32,
  time_s : Double,
  scale : Double,
  inputs : Array[EffectInput],
) -> FixedArray[Float] {
  let within = (v : Double, low : Double, high : Double) => {
    Float::from_double(plain(v).0.clamp(min=low, max=high))
  }
  let block = FixedArray::make(4 + 4 * self.inputs.length(), (0.0 : Float))
  block[0] = within(width_px.to_double(), 1.0, max_side)
  block[1] = within(height_px.to_double(), 1.0, max_side)
  block[2] = within(time_s, 0.0, max_seconds)
  block[3] = within(scale, min_scale, max_scale)
  for i in 0..<self.inputs.length().min(inputs.length()) {
    let values = match inputs[i] {
      Number(v) => [v]
      Place(x, y) => [x, y]
      Color(c) => {
        let c = V4::of(c)
        [c.r.0, c.g.0, c.b.0, c.a.0]
      }
    }
    for k, v in values {
      block[4 + 4 * i + k] = within(v, -max_input, max_input)
    }
  }
  block
}
