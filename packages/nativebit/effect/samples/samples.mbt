///|
/// An effect and the block it is drawn with, `side` pixels wide and high.
pub struct Sample {
  name : String
  effect : @effect.Effect
  block : FixedArray[Float]
}

///|
/// Pixels along each side of a sample.
pub let side : Int32 = 32

///|
/// The seeds of the random programs. Those left out blow the error a host may make in `sin` up to
/// more than the 2 levels of `Sample::fault`. The test on the CPU finds such a one.
let seeds : Array[UInt32] = [
  for seed in 1U..<45U if !(seed is (27 | 33 | 40 | 42)) => seed
]

///|
/// The samples of one seed: every operation at numbers where it has none in mathematics, the noise,
/// and random programs.
pub fn samples() -> Array[Sample] {
  let list = [
    sample("division by 0", p => {
      let zero = p.uv().x.floor()
      let small = (p.uv().x - 0.5) * 1.0e-12
      grey3(p.uv().y / zero, zero / zero, p.uv().y / small * 1.0e-13 + 0.5)
    }),
    sample("roots, logarithms and powers below 0", p => {
      let v = p.uv().x - 0.5
      grey3(v.sqrt(), v.ln() / -80.0, v.pow(0.5) + v.pow(-1.0) * 1.0e-12)
    }),
    sample("numbers that grow", p => {
      let mut big = p.uv().x + 2.0
      for _ in 0..<12 {
        big = big * big
      }
      let e = (p.uv().y * 200.0).exp()
      grey3(big / big, big - big + 0.25, (e - e * e) / (e * e))
    }),
    sample("angles", p => {
      let v = p.uv() - @effect.V2::new(0.5, 0.5)
      let zero = v.x.floor() * 0.0
      let round = v.y.atan2(v.x) / 6.4 + 0.5
      grey3(round, zero.atan2(zero) + 0.5, zero.atan2(v.x) / 4.0)
    }),
    sample("waves far out", p => {
      let far = (p.uv().x + p.uv().y) * 900.0
      grey3(far.sin() * 0.5 + 0.5, (-far).cos() * 0.5 + 0.5, far.fract())
    }),
    sample("steps and choices", p => {
      let { x, y, } = p.uv()
      let inside = x.below(y).min(y.below(0.8))
      grey3(inside.pick(x, y), (x * 8.0).floor() / 8.0, (x - 0.5).abs())
    }),
    sample("hash", p => {
      let at = p.uv().scale(16.0)
      grey3(
        at.x.hash(at.y),
        (at.x - 8.0).hash(at.y * -1.0),
        (at.x * 1.0e12).hash(at.y),
      )
    }),
    sample("noise", p => {
      let at = p.uv().scale(5.0) + @effect.V2::new(p.time(), -3.0)
      let clouds = at.clouds(3)
      grey3(at.noise(), clouds, clouds.smoothstep(0.4, 0.6))
    }),
    sample(
      "inputs",
      p => {
        let size = p.size()
        let (number, place, color) = (p.number(), p.place(), p.color())
        grey3(
          number * size.x / size.y / p.scale(),
          (p.uv() - place).length(),
          color.b * color.a,
        )
      },
      inputs=[
        Number(0.8),
        Place(0.25, 0.75),
        Color(@nb.Color::rgba(10, 60, 220, 180)),
      ],
    ),
  ]
  for seed in seeds {
    list.push(random(seed))
  }
  list
}

///|
fn sample(
  name : String,
  color : (@effect.Point) -> @effect.V4,
  inputs~ : Array[@effect.EffectInput] = [],
) -> Sample {
  let effect = @effect.Effect::new(color)
  { name, effect, block: effect.block(side, side, 2.5, 2.0, inputs), }
}

///|
/// Opaque: what comes back from a browser's canvas has gone through premultiplied pixels.
fn grey3(r : @effect.F, g : @effect.F, b : @effect.F) -> @effect.V4 {
  @effect.V4::rgb(r, g, b)
}

///|
/// A program with a chain of eight random operations for each channel. Each takes the answer before
/// it and new numbers that change across the picture: on old ones alone most chains end flat. An
/// answer stays within 40 of 0, or the wave of a huge number would hang on its last bit.
fn random(seed : UInt32) -> Sample {
  let mut state = seed * 0x9E3779B9U
  let roll = (n : Int32) => {
    state = state ^ (state << 13)
    state = state ^ (state >> 17)
    state = state ^ (state << 5)
    (state % n.reinterpret_as_uint()).reinterpret_as_int()
  }
  sample(
    "random \{seed}",
    p => {
      let { x, y, } = p.uv()
      let had : Array[@effect.F] = [p.number(), p.time(), 0.0]
      let some = () => (roll(81) - 40).to_double() / 10.0
      let fresh = () => {
        let v = x * some() + y * some() + some()
        if roll(4) == 0 {
          v + had[roll(had.length())]
        } else {
          v
        }
      }
      let channel = () => {
        let mut v = fresh()
        for _ in 0..<8 {
          let (a, b, c) = if roll(3) == 0 {
            (fresh(), v, fresh())
          } else {
            (v, fresh(), v)
          }
          let next = match roll(20) {
            0 | 1 => a + b
            2 => a - b
            3 | 4 => a * b
            5 | 6 => a / b
            7 => a.min(b)
            8 => a.max(b)
            9 => a.floor() + b
            10 => a.fract()
            11 => a.abs()
            12 => a.sqrt() - b.sqrt()
            13 => a.sin() + b.cos()
            14 => a.exp()
            15 => a.ln()
            16 => a.pow(b)
            17 => a.atan2(b)
            18 => a.below(b).pick(c, b)
            _ => a.smoothstep(b, c) + a.hash(b)
          }
          v = next.clamp(-40.0, 40.0)
          had.push(v)
        }
        (v * 0.37).sin() * 0.5 + 0.5
      }
      let red = channel()
      let green = channel()
      grey3(red, green, channel())
    },
    inputs=[Number(roll(2000).to_double() / 100.0 - 10.0)],
  )
}

///|
/// What is wrong with the picture of a host, straight RGBA8, beside the one of the CPU. `None` when
/// no channel is off by more than 2, but for 1 pixel of 100 that sits on the edge of an operation
/// (`Effect::edge`).
pub fn Sample::fault(self : Sample, pixels : FixedArray[Byte]) -> String? {
  let want = self.effect.pixels(self.block)
  guard pixels.length() == want.length() else {
    return Some("\{self.name}: \{pixels.length()} bytes")
  }
  let edges : Map[String, Int32] = Map([])
  let mut loose = 0
  for i in 0..<(side * side) {
    for c in (4 * i)..<(4 * i + 4) {
      if (pixels[c].to_int() - want[c].to_int()).abs() > 2 {
        guard self.effect.edge(self.block, i) is Some(edge) else {
          return Some(
            "\{self.name}: byte \{c} is \{pixels[c].to_int()}, not \{want[c].to_int()}",
          )
        }
        edges[edge] = edges.get_or_default(edge, 0) + 1
        loose += 1
        break
      }
    }
  }
  if loose * 100 > side * side {
    let edges = [ for edge, n in edges => "\{n} of \{edge}" ].join(", ")
    Some("\{self.name}: too many pixels sit on an edge: \{edges}")
  } else {
    None
  }
}
