///|
fn fade_case(
  m : MotionFixture,
  mode : @engine.SharedScale,
  clip~ : Bool = true,
  split~ : Bool = false,
  alpha~ : Int32 = 255,
) -> @signal.Signal[Array[UInt64]] {
  let keys = m.f.scope.signal([30UL])
  @signal.for_each_in(m.f.scope, m.f.root, () => keys.get(), (sc, k) => {
    let small = k == 30
    let n = @signal.NodeHandle::box(
      sc,
      m.f.scene(),
      k,
      layout={
        ..@engine.LayoutStyle::default()
        .with_w(Pt(if small { 60 } else { 120 }))
        .with_h(Pt(40)),
        margin_l: if small {
          0
        } else {
          180
        },
        flex_shrink: 0,
      },
      paint={
        ..@engine.PaintStyle::default(),
        bg: if small {
          @nb.Color::rgba(210, 15, 10, alpha)
        } else {
          @nb.Color::rgb(10, 15, 210)
        },
        radius: @nb.Corners::all(if small { 4 } else { 12 }),
      },
    )
    m.ext.glide(
      n,
      Timed(200, Linear),
      shared=77UL,
      shared_group=if split { k } else { 1 },
      fade=mode,
      clip~,
    )
    |> ignore
    n
  })
  keys
}

///|
test "crossfade without a shared key leaves the node free for registration" {
  let m = motion_fixture()
  assert_false(m.ext.glide(m.node, Timed(100, Linear), fade=Fit))
  assert_true(m.ext.glide(m.node, Timed(100, Linear), shared=1UL, fade=Fit))
}

///|
test "crossfade resumes both accepted pictures and corners on reversal" {
  let m = motion_fixture()
  let keys = fade_case(m, Fit)
  motion_frame(m)
  let original = glide_quads(m)
  keys.set([31UL])
  motion_frame(m, result=NeedFull)
  motion_frame(m)
  assert_eq(glide_quads(m), original)
  motion_frame(m, dt=100_000_000UL, result=Retry)
  assert_eq(glide_quads(m), original)
  m.f.driver.on_submit_result_ext(Accepted)
  let middle = glide_quads(m)
  assert_eq(middle.length(), 2)
  let cmds = @engine.decode_packet(m.ext.last_accepted().unwrap().0).cmds
  assert_true(cmds.any(c => c is PushClip(90, _, _, _, _)))
  assert_eq(
    (middle[0].x, middle[0].w, middle[1].x, middle[1].w),
    (105.0F, 60.0F, 90.0F, 90.0F),
  )
  assert_true(middle.all(q => q.r_tl == 8.0))
  pixel_at(middle, [110, 15, 110])
  keys.set([30UL])
  motion_frame(m)
  assert_eq(glide_quads(m), middle)
  motion_frame(m, dt=100_000_000UL)
  let back = glide_quads(m)
  assert_eq(back.length(), 3)
  pixel_at(back, [160, 15, 60])
  motion_frame(m, dt=100_000_000UL)
  assert_eq(glide_quads(m), original)
  motion_idle(m)
}

///|
test "shared cover grows both pictures while unscaled preserves both natural sizes" {
  for (mode, width) in [(@engine.Cover, 90.0F), (Unscaled, 60.0F)] {
    let m = motion_fixture()
    let keys = fade_case(m, mode, clip=false)
    motion_frame(m)
    keys.set([31UL])
    motion_frame(m)
    motion_frame(m, dt=100_000_000UL)
    let q = glide_quads(m)
    assert_eq(q.length(), 2)
    let cmds = @engine.decode_packet(m.ext.last_accepted().unwrap().0).cmds
    assert_false(cmds.any(c => c is PushClip(90, _, _, _, _)))
    assert_eq(q[0].w, width)
    assert_eq(q[1].w, 120.0)
    motion_frame(m, dt=100_000_000UL)
    motion_idle(m)
  }
}

///|
test "shared groups isolate equal keys and reduced motion fades in place for 100ms" {
  for split in [true, false] {
    let m = motion_fixture(reduced=true)
    let keys = fade_case(m, Fit, split~)
    motion_frame(m)
    keys.set([31UL])
    motion_frame(m)
    if split {
      assert_eq(glide_quads(m)[0].fill.b(), 210)
      motion_idle(m)
    } else {
      assert_eq(glide_quads(m)[0].x, 210.0)
      motion_frame(m, dt=50_000_000UL)
      assert_eq(glide_quads(m).length(), 2)
      motion_frame(m, dt=50_000_000UL)
      assert_eq(glide_quads(m).length(), 1)
      assert_eq(glide_quads(m)[0].x, 180.0)
      motion_idle(m)
    }
  }
}

///|
test "repeated interruptions keep a bounded picture history and settle" {
  let m = motion_fixture()
  let keys = fade_case(m, Cover)
  motion_frame(m)
  for i in 0..<40 {
    keys.set(if i % 2 == 0 { [31UL] } else { [30UL] })
    motion_frame(m)
    motion_frame(m, dt=20_000_000UL)
    let n = glide_quads(m).length()
    assert_true(n > 0 && n <= 16)
  }
  motion_frame(m, dt=200_000_000UL)
  assert_eq(glide_quads(m).length(), 1)
  assert_eq(glide_quads(m)[0].fill.r(), 210)
  motion_idle(m)
}

///|
/// Sample the shared center of the solid quads over white in packet order.
fn pixel_at(qs : Array[@engine.NbQuad], want : Array[Int32]) -> Unit raise {
  let rgb = [255, 255, 255]
  for q in qs {
    let c = q.fill
    let a = c.a()
    for i, v in [c.r(), c.g(), c.b()] {
      rgb[i] = (v * a + rgb[i] * (255 - a) + 127) / 255
    }
  }
  for i, v in rgb {
    assert_true((v - want[i]).abs() <= 2, msg="channel \{i} was \{v}")
  }
}

///|
test "a translucent root keeps plain fade weights" {
  let m = motion_fixture()
  let keys = fade_case(m, Fit, alpha=128)
  motion_frame(m)
  keys.set([31UL])
  motion_frame(m)
  motion_frame(m, dt=100_000_000UL)
  pixel_at(glide_quads(m), [127, 105, 202])
}
