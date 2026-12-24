///|
/// A sidecar of fills as WEB_ABI.md lays it out, so the encoder is not part of the test: the
/// ordinal, shape, numbers and stops of each.
fn metal_fill_side(
  frame_id : UInt32,
  fills : Array[(Int32, UInt32, Array[Float], Array[(Float, @nb.Color)])],
) -> FixedArray[Byte] {
  let stop_count = fills.fold(init=0, (n, fill) => n + fill.3.length())
  let table = 32 + 48 * fills.length()
  let bytes = FixedArray::make(table + 8 * stop_count, b'\x00')
  let put = (at : Int32, word : UInt32) => {
    bytes.unsafe_write_uint32_le(at, word)
  }
  put(0, 0x5845424eU)
  put(4, 1U)
  put(8, frame_id)
  put(12, 8U)
  put(20, fills.length().reinterpret_as_uint())
  put(24, bytes.length().reinterpret_as_uint())
  put(28, stop_count.reinterpret_as_uint())
  let mut next = 0
  for i, fill in fills {
    let (ordinal, shape, numbers, stops) = fill
    let at = 32 + 48 * i
    put(at, ordinal.reinterpret_as_uint())
    put(at + 4, 4U)
    put(at + 8, shape | (stops.length().reinterpret_as_uint() << 8))
    put(at + 12, next.reinterpret_as_uint())
    for k, v in numbers {
      put(at + 16 + 4 * k, v.reinterpret_as_uint())
    }
    for stop in stops {
      put(table + 8 * next, stop.0.reinterpret_as_uint())
      put(table + 8 * next + 4, stop.1.to_uint())
      next += 1
    }
  }
  bytes
}

///|
fn metal_fill_packet() -> (FixedArray[Byte], FixedArray[Byte]) raise {
  let white = @nb.Color::rgb(255, 255, 255)
  let red = @nb.Color::rgb(255, 0, 0)
  let blue = @nb.Color::rgb(0, 0, 255)
  let enc = @engine.PacketEncoder::new(9U, 336, 48, 1, white)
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
  let shapes : Array[(UInt32, Array[Float])] = [
    (0U, [0.5, 0.03125, 0]),
    (1U, [0, 2, -2, 0.03125, 0.0625]),
    (2U, [-0.0625, 0, 0]),
    (3U, [0, 3, 8]),
    (0U, [0.5, 0.03125, 0]),
  ]
  let fills : Array[(Int32, UInt32, Array[Float], Array[(Float, @nb.Color)])] = []
  for i, shape in shapes {
    let q = { ..box, x: 56 + Float::from_int(i) * 48, }
    let ord = enc.push_surface_quad(q, 1)
    let half = @nb.Color::rgba(255, 0, 0, 128)
    fills.push(
      (
        ord,
        shape.0,
        shape.1,
        if i == 4 {
          [(0, half), (1, half)]
        } else {
          [(0, red), (1, blue)]
        },
      ),
    )
  }
  enc.push_quad({ ..box, x: 296, }, 1)
  (enc.finish(), metal_fill_side(9U, fills))
}

///|
test "Metal jumps between two stops at one place, alone, first or last" {
  let red = @nb.Color::rgb(255, 0, 0)
  let green = @nb.Color::rgb(0, 255, 0)
  let blue = @nb.Color::rgb(0, 0, 255)
  // The same list is in `bench/web/render.mjs` and `test_win_render_dwrite.cpp`.
  let shapes : Array[(UInt32, Array[Float])] = [
    (0U, [0.5, 0.03125, 0]),
    (1U, [0, 0, 0, 0.0625, 0.0625]),
    (2U, [0, 0, 0]),
  ]
  let jumps : Array[Array[(Float, @nb.Color)]] = [
    [(0.5, red), (0.5, blue)],
    [(0.5, red), (0.5, blue), (1, green)],
    [(0, green), (0.5, red), (0.5, blue)],
  ]
  let enc = @engine.PacketEncoder::new(9U, 432, 32, 1, green)
  let fills = []
  for i in 0..<9 {
    let ord = enc.push_surface_quad(
      {
        x: Float::from_int(48 * i),
        y: 0,
        w: 32,
        h: 32,
        r_tl: 0,
        r_tr: 0,
        r_bl: 0,
        r_br: 0,
        fill: green,
        border: green,
        border_width: 0,
        shadow: @nb.Color::transparent(),
        shadow_blur: 0,
        shadow_offset_x: 0,
        shadow_offset_y: 0,
      },
      1,
    )
    let (shape, numbers) = shapes[i / 3]
    fills.push((ord, shape, numbers, jumps[i % 3]))
  }
  let app = @macos_host.AppContext::new()
  let target = @macos_host.OffscreenTarget::new(app, 432, 32)
  assert_eq(
    target.submit_packet_ext(enc.finish(), metal_fill_side(9U, fills)),
    Accepted,
  )
  for i in 0..<9 {
    for (px, py) in [(2, 9), (14, 9), (17, 9), (29, 9), (20, 22), (11, 22)] {
      let x = px.to_double() - 15.5
      let y = py.to_double() - 15.5
      let t = match i / 3 {
        0 => 0.5 + x / 32
        1 => (x * x + y * y).sqrt() / 16
        _ => {
          let turn = @math.atan2(x, -y) / (2.0 * @math.PI)
          turn - turn.floor()
        }
      }
      let share = (2.0 * t - 1.0).clamp(min=0.0, max=1.0)
      let rest = (2.0 * t).clamp(min=0.0, max=1.0)
      let (r, g, b) = if t >= 0.5 {
        if i % 3 == 1 {
          (0.0, share, 1.0 - share)
        } else {
          (0.0, 0.0, 1.0)
        }
      } else if i % 3 == 2 {
        (rest, 1.0 - rest, 0.0)
      } else {
        (1.0, 0.0, 0.0)
      }
      let byte = (v : Double) => (255.0 * v).round().to_int()
      p34_near(
        target.read_pixel(48 * i + px, py),
        (byte(r), byte(g), byte(b)),
        within=2,
      )
    }
  }
  target.destroy()
  app.destroy()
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
  let half = 0x3f000000U
  // The header and the order of the entries answer as for every kind, a broken fill for good.
  for
    (at, word, answer) in [
      (12, 0U, @engine.SubmitResult::Retry),
      (24, 351U, Retry),
      (28, 11U, Retry),
      (32, 20U, Retry),
      (40, 0x204U, UnsupportedFeature),
      (40, 0x100U, UnsupportedFeature),
      (44, 1U, UnsupportedFeature),
      (52, 0U, UnsupportedFeature),
      (60, 1U, UnsupportedFeature),
      (76, 1U, UnsupportedFeature),
      (44 + 48, 0U, UnsupportedFeature),
      (60 + 48, 0U, UnsupportedFeature),
      (64 + 48, 0x7f800000U, UnsupportedFeature),
      (52 + 3 * 48, 0x41200000U, UnsupportedFeature),
      (table, 0x7fc00000U, UnsupportedFeature),
      (table + 8, 0xbf800000U, UnsupportedFeature),
      (table + 6 * 8, 0x80000001U, UnsupportedFeature),
      (table + 6 * 8, half, UnsupportedFeature),
      (table + 7 * 8, half, UnsupportedFeature),
    ] {
    let bad = side.copy()
    bad.unsafe_write_uint32_le(at, word)
    assert_eq(target.submit_packet_ext(base, bad), answer, msg="word at \{at}")
    let decoded : @engine.SubmitResult = try
      @engine.decode_sidecar_ext(base, bad, 15U) |> ignore
    catch {
      e => e.to_submit_result()
    } noraise {
      _ => Accepted
    }
    assert_eq(decoded, answer, msg="decoded word at \{at}")
  }
  let extra = FixedArray::makei(side.length() + 8, i => {
    if i < side.length() {
      side[i]
    } else {
      b'\x00'
    }
  })
  extra.unsafe_write_uint32_le(24, extra.length().reinterpret_as_uint())
  extra.unsafe_write_uint32_le(28, 11U)
  assert_eq(target.submit_packet_ext(base, extra), UnsupportedFeature)
  assert_eq(target.read_all_rgba(), accepted)
  target.destroy()
  app.destroy()
}
