///|
test "the picture taps interpolate premultiplied texels and retain straight output" {
  let e = @effect.Effect::new(p => p.sample(Content, { x: 0.5, y: 0.5, }))
  let images = Map([
    (
      @effect.PictureInput::Content,
      ([b'\xff', 0, 0, 255, 0, 0, 255, 0] : FixedArray[Byte]),
    ),
  ])
  let a = e.pixels(e.block(2, 1, 0, 1, []), images~)
  assert_eq(a[0].to_int(), 255)
  assert_eq(a[2].to_int(), 0)
  assert_eq(a[3].to_int(), 128)
  let edge = @effect.Effect::new(p => p.sample(Content, { x: -2, y: 3, }))
  assert_eq(edge.pixels(edge.block(2, 1, 0, 1, []), images~)[3].to_int(), 255)
  let bad = @effect.Effect::new(p => {
    for _ in 0..<16 {
      p.sample(Backdrop, p.uv()) |> ignore
    }
    p.sample(Previous, p.uv())
  })
  assert_true(bad.error() is Some(_))
}

///|
test "sample source and progress" {
  let e = @effect.Effect::new(p => {
    let a = p.sample(To, p.uv())
    let b = p.sample(Backdrop, p.uv())
    let c = p.sample(Previous, p.uv())
    let d = p.sample(From, p.uv())
    @effect.V4::rgb(a.r.mix(d.r, p.progress()), b.g, c.r)
  })
  assert_eq(e.picture_mask(), 31)
  assert_true(e.source().has_prefix("//nb-picture"))
  // WARP compiles with warnings as errors including FXC X3556.
  assert_false(e.source().contains("%"))
  assert_false(e.source().contains("j/"))
  let images = Map([
    (@effect.PictureInput::To, ([192, 96, 64, 255] : FixedArray[Byte])),
    (Backdrop, [192, 208, 224, 255]),
    (Previous, [64, 208, 0, 255]),
    (From, [64, 208, 0, 255]),
  ])
  let px = e.pixels(e.block(1, 1, 0, 1, []), progress=0.5, images~)
  assert_eq(px, [128, 208, 64, 255])
}
