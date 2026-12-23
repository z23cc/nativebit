///|
fn metal_fill_packet() -> (FixedArray[Byte], FixedArray[Byte]) raise {
  let white = @nb.Color::rgb(255, 255, 255)
  let red = @nb.Color::rgb(255, 0, 0)
  let blue = @nb.Color::rgb(0, 0, 255)
  let enc = @engine.PacketEncoder::new(9U, 336, 48, 1, white)
  let sc = @engine.SidecarEncoder::new(9U, 0U)
  let box : @engine.NbQuad = {
    x: 8,
    y: 8,
    w: 32,
    h: 32,
    r_tl: 10,
    r_tr: 10,
    r_bl: 10,
    r_br: 10,
    fill: @nb.Color::rgb(51, 102, 153),
    border: @nb.Color::rgb(0, 255, 0),
    border_width: 3,
    shadow: @nb.Color::transparent(),
    shadow_blur: 0,
    shadow_offset_x: 0,
    shadow_offset_y: 0,
  }
  enc.push_quad(box, 1)
  let shapes : Array[@engine.FillShape] = [
    Linear(0.5, 0.03125, 0),
    Radial(0, 2, -2, 0.03125, 0.0625),
    Conic(-0.0625, 0, 0),
    Stripes(0, 3, 8),
    Linear(0.5, 0.03125, 0),
  ]
  for i, shape in shapes {
    let q = { ..box, x: 56 + Float::from_int(i) * 48, }
    let ord = enc.push_surface_quad(q, 1)
    let half = @nb.Color::rgba(255, 0, 0, 128)
    sc.push_fill_quad(
      ord.reinterpret_as_uint(),
      shape,
      if i == 4 {
        [(0, half), (1, half)]
      } else {
        [(0, red), (1, blue)]
      },
    )
  }
  enc.push_quad({ ..box, x: 296, }, 1)
  (enc.finish(), sc.finish())
}

///|
test "Metal samples four fill shapes between plain quads, clips corners and respects opacity" {
  let app = @macos_host.AppContext::new()
  let target = @macos_host.OffscreenTarget::new(app, 336, 48)
  let (base, side) = metal_fill_packet()
  assert_eq(target.submit_packet(base), Accepted)
  let plain = target.read_all_rgba()
  assert_eq(target.submit_packet_ext(base, side), Accepted)
  let pixels = target.read_all_rgba()
  for i, b in pixels {
    let x = i / 4 % 336
    if x < 48 || x >= 288 {
      assert_eq(b, plain[i])
    }
  }
  // At diagonal samples the clockwise angles are exact eighths of a turn.
  for i in 0..<4 {
    let left = 56 + 48 * i
    p34_near(target.read_pixel(left, 8), (255, 255, 255))
    p34_near(target.read_pixel(left + 16, 9), (0, 255, 0))
    for
      (dx, dy, turn) in [
        (8, -7, 0.125),
        (8, 8, 0.375),
        (-7, 8, 0.625),
        (-7, -7, 0.875),
      ] {
      let x = dx.to_double() - 0.5
      let y = dy.to_double() - 0.5
      let t = match i {
        0 => 0.5 + x / 32
        1 => {
          let a = (x - 2) / 32
          let b = (y + 2) / 16
          (a * a + b * b).sqrt()
        }
        2 => turn - 0.0625
        _ => {
          let u = (x + y) / 2.0.sqrt()
          let mut total = 0.0
          for k in -2..<=2 {
            let start = k.to_double() * 8
            total += ((u + 0.5).min(start + 3) - (u - 0.5).max(start)).max(0)
          }
          total
        }
      }
      let px = target.read_pixel(left + 15 + dx, 23 + dy)
      p34_near(
        px,
        ((255.0 * (1 - t)).round().to_int(), 0, (255.0 * t).round().to_int()),
        within=2,
      )
      assert_eq(px.a(), 255)
    }
  }
  // Half red over white in linear light, then sRGB encoding.
  p34_near(target.read_pixel(264, 24), (255, 187, 187), within=2)
  side.unsafe_write_uint32_le(32 + 5 * 48 + 12, 0xff00ff00U)
  assert_eq(target.submit_packet_ext(base, side), Accepted)
  p34_near(target.read_pixel(72, 24), (124, 131, 0), within=2)
  target.destroy()
  app.destroy()
}

///|
test "Metal refuses malformed fill tables and geometry without changing accepted pixels" {
  let app = @macos_host.AppContext::new()
  let target = @macos_host.OffscreenTarget::new(app, 336, 48)
  let (base, side) = metal_fill_packet()
  assert_eq(target.submit_packet_ext(base, side), Accepted)
  let accepted = target.read_all_rgba()
  let table = 32 + 5 * 48
  for
    (at, word) in [
      (12, 0U),
      (24, 351U),
      (28, 11U),
      (32, 20U),
      (40, 0x204U),
      (40, 0x100U),
      (44, 1U),
      (52, 0U),
      (60, 1U),
      (76, 1U),
      (44 + 48, 0U),
      (60 + 48, 0U),
      (64 + 48, 0x7f800000U),
      (52 + 3 * 48, 0x41200000U),
      (table, 0x7fc00000U),
      (table + 8, 0xbf800000U),
    ] {
    let bad = side.copy()
    bad.unsafe_write_uint32_le(at, word)
    assert_eq(target.submit_packet_ext(base, bad), Retry)
  }
  assert_eq(target.read_all_rgba(), accepted)
  target.destroy()
  app.destroy()
}
