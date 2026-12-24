///|
/// The one pixel of an effect that answers three numbers from 0 to 1.
fn pixel(
  color : (@effect.Point) -> (@effect.F, @effect.F, @effect.F),
  inputs~ : Array[@effect.EffectInput] = [],
  time_s~ : Double = 0.0,
) -> (Int32, Int32, Int32) raise {
  let e = @effect.Effect::new(p => {
    let (r, g, b) = color(p)
    @effect.V4::rgb(r, g, b)
  })
  assert_eq(e.error(), None)
  let p = e.pixels(e.block(1, 1, time_s, 1.0, inputs))
  (p[0].to_int(), p[1].to_int(), p[2].to_int())
}

///|
test "a program is printed once per shared number" {
  let e = @effect.Effect::new(p => {
    let d = (p.uv() - @effect.V2::new(0.5, 0.5)).length()
    @effect.V4::rgb(d, d / p.uv().x, @effect.F(1.0) - d * 1.0e-30)
  })
  assert_eq(e.error(), None)
  assert_false(e.moves())
  let source = e.source()
  let body = source[source.find("float4 shade").unwrap():].to_owned()
  inspect(
    body,
    content=(
      #|float4 shade(SHADE_INPUTS float x, float y) {
      #|float v2 = x - (0.5);
      #|float v3 = y - (0.5);
      #|float v4 = v2 * v2;
      #|float v5 = v3 * v3;
      #|float v6 = v4 + v5;
      #|float v7 = max(v6, (0.0));
      #|float v8 = sqrt(v7);
      #|float v9 = quot(v8, x);
      #|float v10 = v8 * (1e-30);
      #|float v11 = (1.0) - v10;
      #|return float4(v8, v9, v11, (1.0));
      #|}
      #|
    ),
  )
}

///|
test "numbers without an answer in mathematics have one here" {
  // A pixel is at 0.5; `zero` is worked out by the GPU, not by MoonBit.
  let zero = (p : @effect.Point) => p.uv().x.floor()
  assert_eq(
    pixel(p => (p.uv().x / zero(p), zero(p) / zero(p), p.uv().x / 0.0)),
    (0, 0, 0),
  )
  assert_eq(
    pixel(p => {
      let below = zero(p) - 1.0
      (below.sqrt(), below.pow(0.5), below.ln() / -138.0)
    }),
    (0, 0, 128),
  )
  assert_eq(
    pixel(p => (zero(p).atan2(zero(p)), zero(p).pow(0.0), zero(p).ln() + 70.0)),
    (0, 255, 235),
  )
  // Growth ends at a million million, where a number less itself is still 0.
  assert_eq(
    pixel(p => {
      let mut big = p.uv().x + 9.0
      for _ in 0..<40 {
        big = big * big
      }
      (big * 0.5e-12, big - big, (big * 1.0e9).exp() * 0.0 + 0.2)
    }),
    (128, 0, 51),
  )
  let nan = 0.0 / 0.0
  assert_eq(
    pixel(p => (@effect.F(nan) + p.uv().x, p.uv().x * nan, p.uv().x - 1.0e40)),
    (128, 0, 0),
  )
  let endless = @effect.Effect::new(p => {
    @effect.V4::rgb(p.uv().x.min(1.0 / 0.0), 0.0, 0.0)
  })
  assert_eq(endless.error(), Some("a number from outside the effect"))
}

///|
test "inputs of a block are numbers a program can take" {
  let nan = 0.0 / 0.0
  let read = (p : @effect.Point) => {
    let at = p.place()
    (p.number() / 1.0e6, at.x + 0.2, at.y * -1.0e-6)
  }
  assert_eq(
    pixel(read, inputs=[Place(nan, -1.0 / 0.0), Number(1.0e300)]),
    (255, 51, 255),
  )
  assert_eq(pixel(read), (0, 51, 0))
  // A day in view, and no more.
  assert_eq(
    pixel(p => (p.time() / 86400.0, 0.0, 0.0), time_s=1.0e9),
    (255, 0, 0),
  )
}

///|
test "an effect says which inputs it wants" {
  let e = @effect.Effect::new(p => p.color().with_alpha(p.number()))
  let red = @nb.Color::rgb(255, 0, 0)
  assert_eq(e.misfit([Color(red), Number(0.5)]), None)
  assert_eq(e.misfit([Color(red)]), Some("the effect reads 2 inputs and got 1"))
  assert_eq(
    e.misfit([Color(red), Place(0.0, 1.0)]),
    Some("input 2 is a Place, the effect reads a Number"),
  )
}

///|
test "what a program cannot keep has a reason" {
  let kept : Array[@effect.F] = []
  let first = @effect.Effect::new(p => {
    kept.push(p.uv().x)
    @effect.V4::rgb(p.uv().x, 0.0, 0.0)
  })
  assert_eq(first.error(), None)
  let outside = Some("a number from outside the effect")
  let used = @effect.Effect::new(p => {
    @effect.V4::rgb(p.uv().y * kept[0], 0.0, 0.0)
  })
  assert_eq(used.error(), outside)
  assert_eq(used.source(), "")
  assert_eq(used.pixels(used.block(4, 4, 0.0, 1.0, [])).length(), 0)
  let shown = @effect.Effect::new(_ => @effect.V4::rgb(kept[0], 0.0, 0.0))
  assert_eq(shown.error(), outside)
  let long = @effect.Effect::new(p => {
    let mut v = p.uv().x
    for _ in 0..<100000 {
      v = v * 0.5 + 0.25
    }
    @effect.V4::rgb(v, v, v)
  })
  assert_eq(long.error(), Some("more than 2048 operations"))
  assert_true(long.ops() <= @effect.max_effect_ops)
  let many = @effect.Effect::new(p => {
    let mut sum : @effect.F = 0.0
    for _ in 0..<16 {
      sum = sum + p.number()
    }
    @effect.V4::rgb(sum, sum, sum)
  })
  assert_eq(many.error(), Some("more than 15 inputs"))
}

///|
test "noise stays within 0 to 1, spreads and shows no grid" {
  let e = @effect.Effect::new(p => {
    let at = p.uv().scale(16.0)
    @effect.V4::rgb(at.noise(), at.clouds(4), 0.0)
  })
  let side = 48
  let pixels = e.pixels(e.block(side, side, 0.0, 1.0, []))
  for c in 0..<2 {
    let mut sum = 0
    let mut low = 255
    let mut high = 0
    for i in 0..<(side * side) {
      let v = pixels[4 * i + c].to_int()
      sum += v
      low = low.min(v)
      high = high.max(v)
    }
    let mean = sum / (side * side)
    assert_true(mean > 112 && mean < 144, msg="\{c}: \{mean}")
    assert_true(low < 80 && high > 176, msg="\{c}: \{low} to \{high}")
  }
  // The guide and `V2::clouds` name about 70 operations a layer.
  assert_true(e.ops() <= 5 * 70)
}
