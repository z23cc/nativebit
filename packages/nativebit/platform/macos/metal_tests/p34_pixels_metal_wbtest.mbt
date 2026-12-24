///|
/// 32 by 16 upright, left half red and right half blue, stored on its side with EXIF
/// orientation 6.
let p34_turned_jpeg : Bytes = b"\xff\xd8\xff\xe0\x00\x10\x4a\x46\x49\x46\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xff\xe1\x00\x22\x45\x78\x69\x66\x00\x00\x4d\x4d\x00\x2a\x00\x00\x00\x08\x00\x01\x01\x12\x00\x03\x00\x00\x00\x01\x00\x06\x00\x00\x00\x00\x00\x00\xff\xdb\x00\x43\x00\x0d\x09\x0a\x0b\x0a\x08\x0d\x0b\x0a\x0b\x0e\x0e\x0d\x0f\x13\x20\x15\x13\x12\x12\x13\x27\x1c\x1e\x17\x20\x2e\x29\x31\x30\x2e\x29\x2d\x2c\x33\x3a\x4a\x3e\x33\x36\x46\x37\x2c\x2d\x40\x57\x41\x46\x4c\x4e\x52\x53\x52\x32\x3e\x5a\x61\x5a\x50\x60\x4a\x51\x52\x4f\xff\xdb\x00\x43\x01\x0e\x0e\x0e\x13\x11\x13\x26\x15\x15\x26\x4f\x35\x2d\x35\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\x4f\xff\xc0\x00\x11\x08\x00\x20\x00\x10\x03\x01\x11\x00\x02\x11\x01\x03\x11\x01\xff\xc4\x00\x16\x00\x01\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x05\x06\xff\xc4\x00\x14\x10\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\xff\xc4\x00\x16\x01\x01\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x07\x04\xff\xc4\x00\x14\x11\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\xff\xda\x00\x0c\x03\x01\x00\x02\x11\x03\x11\x00\x3f\x00\xc1\x29\x2c\x60\x00\x02\xea\x3a\xaa\x80\x00\x0f\xff\xd9"

///|
/// 8 by 8: a red frame, then one that draws only a green 4 by 4 square at the bottom right.
let p34_partial_gif : Bytes = b"\x47\x49\x46\x38\x39\x61\x08\x00\x08\x00\x81\x00\x00\xff\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x21\xff\x0b\x4e\x45\x54\x53\x43\x41\x50\x45\x32\x2e\x30\x03\x01\x00\x00\x00\x21\xf9\x04\x04\x0a\x00\x00\x00\x2c\x00\x00\x00\x00\x08\x00\x08\x00\x00\x08\x0f\x00\x01\x08\x1c\x48\xb0\xa0\xc1\x83\x08\x13\x2a\x4c\x18\x10\x00\x21\xf9\x04\x05\x14\x00\x02\x00\x2c\x04\x00\x04\x00\x04\x00\x04\x00\x81\x00\xff\x00\xff\x00\x00\x00\x00\x00\x00\x00\x00\x08\x09\x00\x01\x08\x1c\x48\xb0\x20\x80\x80\x00\x3b"

///|
/// 2 by 1: opaque blue, then red at half alpha.
let p34_alpha_png : Bytes = b"\x89\x50\x4e\x47\x0d\x0a\x1a\x0a\x00\x00\x00\x0d\x49\x48\x44\x52\x00\x00\x00\x02\x00\x00\x00\x01\x08\x06\x00\x00\x00\xf4\x22\x7f\x8a\x00\x00\x00\x11\x49\x44\x41\x54\x78\xda\x63\x60\x60\xf8\xff\xff\x3f\x03\x43\x03\x00\x0f\x7a\x03\x7e\xea\x72\x81\xb9\x00\x00\x00\x00\x49\x45\x4e\x44\xae\x42\x60\x82"

///|
/// 8 by 4, green.
let p34_green_webp : Bytes = b"\x52\x49\x46\x46\x1c\x00\x00\x00\x57\x45\x42\x50\x56\x50\x38\x4c\x0f\x00\x00\x00\x2f\x07\xc0\x00\x00\x07\xd0\xff\x88\xfe\x07\x22\xa2\xff\x01\x00"

///|
/// Draws the surface over the whole target, 32 by `h`, on white.
fn p34_show(
  target : @macos_host.OffscreenTarget,
  surface : @engine.SurfaceRef,
  h~ : Int32 = 16,
) -> Unit raise {
  let enc = @engine.PacketEncoder::new(
    1U,
    32,
    h,
    1.0,
    @nb.Color::rgb(255, 255, 255),
  )
  let sc = @engine.SidecarEncoder::new(1U, 0U)
  let clear = @nb.Color::transparent()
  let ord = enc.push_surface_quad(
    {
      x: 0.0,
      y: 0.0,
      w: 32.0,
      h: Float::from_int(h),
      r_tl: 0.0,
      r_tr: 0.0,
      r_br: 0.0,
      r_bl: 0.0,
      fill: clear,
      border: clear,
      border_width: 0.0,
      shadow_blur: 0.0,
      shadow: clear,
      shadow_offset_y: 0.0,
      shadow_offset_x: 0.0,
    },
    1.0,
  )
  sc.push_surface_quad(
    ord.reinterpret_as_uint(),
    surface.id,
    surface.gen,
    65535U,
    Stretch,
    straight_alpha=true,
  )
  assert_eq(target.submit_packet_ext(enc.finish(), sc.finish()), Accepted)
}

///|
fn p34_near(
  px : @nb.Color,
  want : (Int32, Int32, Int32),
  within~ : Int32 = 1,
) -> Unit raise {
  let (r, g, b, _) = p34_unpack_rgba(px)
  if p34_u8_diff(r, want.0) > within ||
    p34_u8_diff(g, want.1) > within ||
    p34_u8_diff(b, want.2) > within {
    fail("(\{r}, \{g}, \{b}) is not \{want.0}, \{want.1}, \{want.2}")
  }
}

///|
extern "C" fn p34_usleep(us : UInt32) -> Int32 = "usleep"

///|
fn p34_wait(
  port : @macos_host.MacosImagePort,
  ticket : Int32,
) -> @engine.ImagePoll raise {
  for _ in 0..<500 {
    let poll = @engine.ImagePort::poll(port, ticket)
    if !(poll is Pending) {
      return poll
    }
    p34_usleep(10_000U) |> ignore
  }
  fail("the decode did not finish")
}

///|
test "p34_pixel_port_partial_upload_keeps_the_rest_and_blends_soft_edges_in_srgb" {
  let app = @macos_host.AppContext::new()
  let port = @macos_host.MacosSurfacePort::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 32, 16)
  let surface = @engine.PixelPort::create(port, 32, 16).unwrap()
  // The first write leaves what it does not cover transparent.
  let blue = p34_make_solid_bgra(16, 16, b'\xff', b'\x00', b'\x00', b'\xff')
  let upload = fn(x, w, bytes, offset, stride) {
    @engine.PixelPort::upload(
      port,
      surface,
      { x, y: 0, w, h: 16, },
      bytes,
      offset~,
      stride~,
    )
  }
  assert_true(upload(16, 16, blue, 0, 64))
  p34_show(target, surface)
  p34_near(target.read_pixel(4, 8), (255, 255, 255))
  p34_near(target.read_pixel(27, 8), (0, 0, 255))
  // Green at half alpha, premultiplied, from the middle of a wider buffer.
  let wide = p34_make_solid_bgra(20, 16, b'\x00', b'\x80', b'\x00', b'\x80')
  let revision = port.revision(surface)
  assert_true(upload(0, 16, wide, 16, 80))
  assert_true(port.revision(surface) > revision)
  p34_show(target, surface)
  // Half green over white, blended in linear light; alpha applied twice would
  // pull green down to 225.
  p34_near(target.read_pixel(4, 8), (187, 255, 187), within=2)
  p34_near(target.read_pixel(27, 8), (0, 0, 255))
  assert_false(upload(17, 16, blue, 0, 64))
  assert_false(upload(0, 16, blue, 4, 64))
  assert_true(@engine.PixelPort::create(port, 16385, 1) is None)
  port.release(surface)
  target.destroy()
  app.destroy()
}

///|
/// Each window has a port of its own, and a ticket outlives the one that opened it.
test "p34_every_port_of_a_context_names_the_format_of_a_shared_ticket" {
  let app = @macos_host.AppContext::new()
  let one = @macos_host.MacosImagePort::new(app)
  let two = @macos_host.MacosImagePort::new(app)
  let ticket = @engine.ImagePort::open(one, b"no picture at all", Webp)
  @engine.ImagePort::decode(two, ticket, frame=0, max_side=16)
  assert_eq(p34_wait(two, ticket), Failed(Unsupported(Webp)))
  @engine.ImagePort::close(two, ticket)
  assert_eq(one.open_count(), 0)
  app.destroy()
}

///|
test "p34_image_port_turns_scales_composites_and_reports_typed_errors" {
  let app = @macos_host.AppContext::new()
  let pixels = @macos_host.MacosSurfacePort::new(app)
  let port = @macos_host.MacosImagePort::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 32, 16)
  let open = fn(bytes, format) raise {
    let ticket = @engine.ImagePort::open(port, bytes, format)
    assert_true(ticket > 0)
    ticket
  }
  let jpeg = open(p34_turned_jpeg, Jpeg)
  @engine.ImagePort::decode(port, jpeg, frame=0, max_side=2048)
  assert_eq(p34_wait(port, jpeg), Ready(32, 16, full=(32, 16)))
  let surface = @engine.PixelPort::create(pixels, 32, 16).unwrap()
  assert_true(@engine.ImagePort::place(port, jpeg, surface))
  p34_show(target, surface)
  p34_near(target.read_pixel(4, 8), (255, 0, 0), within=6)
  p34_near(target.read_pixel(27, 8), (0, 0, 255), within=6)
  // Half the size, by the longer side after the turn; the old surface no longer fits.
  @engine.ImagePort::decode(port, jpeg, frame=0, max_side=16)
  assert_eq(p34_wait(port, jpeg), Ready(16, 8, full=(32, 16)))
  assert_false(@engine.ImagePort::place(port, jpeg, surface))
  let gif = open(p34_partial_gif, Gif)
  @engine.ImagePort::decode(port, gif, frame=1, max_side=2048)
  assert_eq(p34_wait(port, gif), Ready(8, 8, full=(8, 8)))
  let frame = @engine.ImagePort::pixels(port, gif).unwrap()
  let at = fn(p : @engine.PixelBuffer, x : Int32, y : Int32) {
    let i = y * p.stride + x * 4
    (p.pixels[i], p.pixels[i + 1], p.pixels[i + 2], p.pixels[i + 3])
  }
  // The second frame draws a corner; the rest is still the first one.
  assert_eq(at(frame, 1, 1), (b'\x00', b'\x00', b'\xff', b'\xff'))
  assert_eq(at(frame, 6, 6), (b'\x00', b'\xff', b'\x00', b'\xff'))
  let png = open(p34_alpha_png, Png)
  @engine.ImagePort::decode(port, png, frame=0, max_side=2048)
  assert_eq(p34_wait(port, png), Ready(2, 1, full=(2, 1)))
  let soft = @engine.ImagePort::pixels(port, png).unwrap()
  assert_eq(at(soft, 0, 0), (b'\xff', b'\x00', b'\x00', b'\xff'))
  assert_eq(at(soft, 1, 0), (b'\x00', b'\x00', b'\x80', b'\x80'))
  let webp = open(p34_green_webp, Webp)
  @engine.ImagePort::decode(port, webp, frame=0, max_side=2048)
  assert_eq(p34_wait(port, webp), Ready(8, 4, full=(8, 4)))
  let broken = open(p34_alpha_png[:30].to_owned(), Png)
  @engine.ImagePort::decode(port, broken, frame=0, max_side=2048)
  assert_true(p34_wait(port, broken) is Failed(_))
  assert_eq(port.open_count(), 5)
  for ticket in [jpeg, gif, png, webp, broken] {
    @engine.ImagePort::close(port, ticket)
  }
  assert_eq(port.open_count(), 0)
  // Closed, and torn down, with decodes still running.
  for i in 0..<8 {
    let ticket = open(p34_turned_jpeg, Jpeg)
    @engine.ImagePort::decode(port, ticket, frame=0, max_side=2048)
    if i < 4 {
      @engine.ImagePort::close(port, ticket)
    }
  }
  target.destroy()
  app.destroy()
}
