///|
/// 32 by 16, left half red and right half blue. Byte 241 is the turn, in quarters
/// against the clock.
let shrink_heic : Bytes = b"\x00\x00\x00\x24\x66\x74\x79\x70\x68\x65\x69\x63\x00\x00\x00\x00\x6d\x69\x66\x31\x4d\x69\x50\x72\x6d\x69\x61\x66\x4d\x69\x48\x42\x68\x65\x69\x63\x00\x00\x01\x86\x6d\x65\x74\x61\x00\x00\x00\x00\x00\x00\x00\x21\x68\x64\x6c\x72\x00\x00\x00\x00\x00\x00\x00\x00\x70\x69\x63\x74\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x24\x64\x69\x6e\x66\x00\x00\x00\x1c\x64\x72\x65\x66\x00\x00\x00\x00\x00\x00\x00\x01\x00\x00\x00\x0c\x75\x72\x6c\x20\x00\x00\x00\x01\x00\x00\x00\x0e\x70\x69\x74\x6d\x00\x00\x00\x00\x00\x01\x00\x00\x00\x23\x69\x69\x6e\x66\x00\x00\x00\x00\x00\x01\x00\x00\x00\x15\x69\x6e\x66\x65\x02\x00\x00\x00\x00\x01\x00\x00\x68\x76\x63\x31\x00\x00\x00\x00\xe6\x69\x70\x72\x70\x00\x00\x00\xc5\x69\x70\x63\x6f\x00\x00\x00\x13\x63\x6f\x6c\x72\x6e\x63\x6c\x78\x00\x02\x00\x02\x00\x06\x80\x00\x00\x00\x0c\x63\x6c\x6c\x69\x00\xcb\x00\x40\x00\x00\x00\x14\x69\x73\x70\x65\x00\x00\x00\x00\x00\x00\x00\x20\x00\x00\x00\x10\x00\x00\x00\x09\x69\x72\x6f\x74\x00\x00\x00\x00\x10\x70\x69\x78\x69\x00\x00\x00\x00\x03\x08\x08\x08\x00\x00\x00\x71\x68\x76\x63\x43\x01\x03\x70\x00\x00\x00\xb0\x00\x00\x00\x00\x00\x1e\xf0\x00\xfc\xfd\xf8\xf8\x00\x00\x0b\x03\xa0\x00\x01\x00\x17\x40\x01\x0c\x01\xff\xff\x03\x70\x00\x00\x03\x00\xb0\x00\x00\x03\x00\x00\x03\x00\x1e\x70\x24\xa1\x00\x01\x00\x23\x42\x01\x01\x03\x70\x00\x00\x03\x00\xb0\x00\x00\x03\x00\x00\x03\x00\x1e\xa0\x14\x20\x41\xc0\x83\x0c\xe2\x1e\xe4\x59\x54\xdc\x08\x08\x18\x02\xa2\x00\x01\x00\x09\x44\x01\xc0\x62\x8b\x21\x11\x4d\x90\x00\x00\x00\x19\x69\x70\x6d\x61\x00\x00\x00\x00\x00\x00\x00\x01\x00\x01\x06\x81\x02\x03\x05\x86\x84\x00\x00\x00\x1e\x69\x6c\x6f\x63\x00\x00\x00\x00\x44\x00\x00\x01\x00\x01\x00\x00\x00\x01\x00\x00\x01\xba\x00\x00\x00\x3b\x00\x00\x00\x01\x6d\x64\x61\x74\x00\x00\x00\x00\x00\x00\x00\x4b\x00\x00\x00\x37\x28\x01\xaf\xa3\x47\xf7\xca\xbf\xf4\xd8\xbf\x00\xe9\x5b\x63\x67\xff\x5b\x7e\xb8\xe6\xbf\x45\x4c\xab\x83\xbb\x19\xb7\x8e\x17\xfa\xf8\xfc\xdc\x73\x66\xaf\xde\xd5\x40\xad\x1f\x4d\x27\x1c\x0f\xd6\xf2\xa1\xc2\xd9\x98\x01\x1e"

///|
fn shrink_now(
  bytes : Bytes,
  max_side~ : Int32,
  encoding? : @shrink.Encoding,
  max_pixels? : Int64,
) -> @shrink.Picture raise {
  let scope = @signal.Scope::root(@signal.Graph::new())
  let posted : Array[() -> Unit] = []
  let bus = @services_host.Desktop::new(f => posted.push(f))
  let (drain, close) = bus.attach(0L)
  defer close()
  defer scope.dispose()
  let mut got = None
  @shrink_host.open(bus).shrink(
    scope,
    bytes,
    max_side~,
    encoding?,
    max_pixels?,
    answer => got = Some(answer),
  )
  |> ignore
  for _ in 0..<500 {
    drain()
    while posted.pop() is Some(f) {
      f()
    }
    if got is Some(answer) {
      match answer {
        Ok(picture) => return picture
        Err(error) => raise error
      }
    }
    p34_usleep(2_000U) |> ignore
  }
  fail("no answer")
}

///|
/// The colors at a place given in 32nds of the width and 16ths of the height.
fn shrink_look(
  picture : @shrink.Picture,
  format : @engine.ImageFormat,
  places : Array[(Int32, Int32)],
) -> Array[Bytes] raise {
  let app = @macos_host.AppContext::new()
  defer app.destroy()
  let port = @macos_host.MacosImagePort::new(app)
  let ticket = @engine.ImagePort::open(port, picture.bytes, format)
  @engine.ImagePort::decode(port, ticket, frame=0, max_side=4096)
  let (w, h) = (picture.width_px, picture.height_px)
  assert_eq(p34_wait(port, ticket), Ready(w, h, full=(w, h)))
  let p = @engine.ImagePort::pixels(port, ticket).unwrap()
  @engine.ImagePort::close(port, ticket)
  places.map(at => {
    let i = at.1 * h / 16 * p.stride + at.0 * w / 32 * 4
    Bytes::makei(4, k => p.pixels[i + k])
  })
}

///|
fn shrink_red(px : Bytes) -> Bool {
  px[2] > b'\xe0' && px[0] < b'\x20' && px[1] < b'\x20'
}

///|
fn shrink_blue(px : Bytes) -> Bool {
  px[0] > b'\xe0' && px[2] < b'\x20' && px[1] < b'\x20'
}

///|
test "a photo comes out upright for each of the eight orientations" {
  // Stored 16 by 32: red below, blue above.
  for
    turn, (size, red, blue) in [
      ((8, 16), (16, 12), (16, 3)),
      ((8, 16), (16, 12), (16, 3)),
      ((8, 16), (16, 3), (16, 12)),
      ((8, 16), (16, 3), (16, 12)),
      ((16, 8), (24, 8), (6, 8)),
      ((16, 8), (6, 8), (24, 8)),
      ((16, 8), (6, 8), (24, 8)),
      ((16, 8), (24, 8), (6, 8)),
    ] {
    let file = Bytes::makei(p34_turned_jpeg.length(), i => {
      if i == 49 {
        (turn + 1).to_byte()
      } else {
        p34_turned_jpeg[i]
      }
    })
    let picture = shrink_now(file, max_side=16)
    assert_eq((picture.width_px, picture.height_px), size)
    let look = shrink_look(picture, Jpeg, [red, blue])
    if !(shrink_red(look[0]) && shrink_blue(look[1])) {
      fail("orientation \{turn + 1}")
    }
    // Nothing is left that would turn it once more, nor any other note.
    assert_true(picture.bytes.find(b"Exif") is None)
  }
}

///|
test "a small picture keeps its size, and alpha only in a PNG" {
  let clear = shrink_now(p34_alpha_png, max_side=500, encoding=Png)
  assert_eq((clear.width_px, clear.height_px), (2, 1))
  assert_eq(shrink_look(clear, Png, [(0, 0), (31, 0)]), [
    b"\xff\x00\x00\xff", b"\x00\x00\x80\x80",
  ])
  let white = shrink_now(p34_alpha_png, max_side=500, encoding=Jpeg(100))
  assert_eq((white.width_px, white.height_px), (2, 1))
  // Black under the half red would leave it no green at all.
  assert_true(shrink_look(white, Jpeg, [(31, 0)])[0][1] > b'\x50')
  let first = shrink_now(p34_partial_gif, max_side=500)
  assert_true(shrink_red(shrink_look(first, Jpeg, [(28, 14)])[0]))
}

///|
test "a HEIC photo becomes a JPEG where the system reads it" {
  for turn, size in [(32, 16), (16, 32)] {
    let file = Bytes::makei(shrink_heic.length(), i => {
      if i == 241 {
        turn.to_byte()
      } else {
        shrink_heic[i]
      }
    })
    let made = Ok(shrink_now(file, max_side=64)) catch { error => Err(error) }
    match made {
      Ok(picture) => {
        assert_eq((picture.width_px, picture.height_px), size)
        let look = shrink_look(
          picture,
          Jpeg,
          if turn == 0 {
            [(4, 8), (28, 8)]
          } else {
            [(16, 14), (16, 2)]
          },
        )
        assert_true(shrink_red(look[0]) && shrink_blue(look[1]))
      }
      Err(error) => assert_true(error is @engine.UnknownFormat)
    }
  }
}

///|
test "a file that lies about its size is refused by the host" {
  // A BMP, which only the host reads: 30000 by 30000.
  let bmp = b"BM\x46\x00\x00\x00\x00\x00\x00\x00\x36\x00\x00\x00\x28\x00\x00\x00\x30\x75\x00\x00\x30\x75\x00\x00\x01\x00\x18\x00\x00\x00\x00\x00\x10\x00\x00\x00\x13\x0b\x00\x00\x13\x0b\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\xff\x00\xff\x00\x00\x00\xff\x00\x00\x00\xff\x00\x00\x00"
  let refused = (bytes, max_pixels) => {
    let mut why : Error? = None
    (shrink_now(bytes, max_side=64, max_pixels~) |> ignore) catch {
      error => why = Some(error)
    }
    why
  }
  assert_true(refused(bmp, 1000000L) is Some(@engine.TooLarge(30000, 30000)))
  assert_true(
    refused(b"no picture at all", 1000000L) is Some(@engine.UnknownFormat),
  )
  assert_true(refused(p34_turned_jpeg, 511L) is Some(@engine.TooLarge(_, _)))
  assert_true(
    refused(p34_alpha_png[:30].to_owned(), 1000000L) is Some(@engine.Corrupt),
  )
}

///|
priv type ShrinkMarker

///|
extern "C" fn shrink_marker() -> ShrinkMarker = "nb_test_marker"

///|
#borrow(marker)
extern "C" fn shrink_touch(marker : ShrinkMarker) -> Int32 = "nb_test_touch"

///|
extern "C" fn shrink_markers() -> Int32 = "nb_test_markers"

///|
test "a closed window ends every request once, and new ones too" {
  let scope = @signal.Scope::root(@signal.Graph::new())
  defer scope.dispose()
  let posted : Array[() -> Unit] = []
  let bus = @services_host.Desktop::new(f => posted.push(f))
  let (drain, close) = bus.attach(0L)
  let port = @shrink_host.open(bus)
  let said = []
  let ask = (name : String, owner) => {
    port.shrink(owner, p34_turned_jpeg, max_side=16, answer => {
      said.push((name, answer is Err(Unavailable)))
    })
    |> ignore
  }
  let gone = scope.child()
  ask("active", scope)
  ask("gone", gone)
  ask("queued", scope)
  gone.dispose()
  close()
  assert_eq(said, [("active", true), ("queued", true)])
  ask("new", scope)
  p34_usleep(50_000U) |> ignore
  drain()
  while posted.pop() is Some(f) {
    f()
  }
  assert_eq(said[2:].to_owned(), [("new", true)])
}

///|
fn shrink_and_drop(port : @shrink.Port, scope : @signal.Scope) -> Unit {
  let marker = shrink_marker()
  port.shrink(scope, p34_turned_jpeg, max_side=16, _ => {
    shrink_touch(marker) |> ignore
  })
  |> ignore
}

///|
fn prefetch_and_drop(pictures : @picture.Pictures) -> Unit {
  let marker = shrink_marker()
  pictures.prefetch_then("not an address", _ => shrink_touch(marker) |> ignore)
  |> ignore
}

///|
test "an answered request leaves nothing behind in the port or the loader" {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=10.0,
    viewport_h=10.0,
  )
  let scope = driver.mount_root(1UL).unwrap().scope()
  let answers : Array[@shrink.Answer] = []
  let port = @shrink.Port::new((_, answer) => {
    answers.push(answer)
    () => ()
  })
  let before = shrink_markers()
  for _ in 0..<3 {
    shrink_and_drop(port, scope)
  }
  assert_eq(shrink_markers(), before + 3)
  for i in 0..<3 {
    answers[i](Err(Corrupt))
  }
  assert_eq(shrink_markers(), before)
  let work = @signal_work.FrameWork::install(driver).unwrap()
  let http = @http.fake((_, _, _) => (), cancel=_ => ())
  let pictures = @picture.Pictures::new(
    driver,
    scope,
    http.bind(work, scope).unwrap(),
  )
  prefetch_and_drop(pictures)
  assert_eq(shrink_markers(), before + 1)
  scope.dispose()
  assert_eq(shrink_markers(), before)
  assert_eq(pictures.progress(""), None)
  port.shrink(scope, b"", max_side=1, _ => ()) |> ignore
}
