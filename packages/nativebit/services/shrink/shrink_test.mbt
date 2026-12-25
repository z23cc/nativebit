///|
/// A host that keeps what it was asked and answers when the test says so.
priv struct Host {
  asked : Array[(@shrink.Request, @shrink.Answer)]
  mut stopped : Int32
}

///|
fn Host::port(self : Host) -> @shrink.Port {
  @shrink.Port::new((request, answer) => {
    self.asked.push((request, answer))
    () => self.stopped += 1
  })
}

///|
fn fixture() -> (Host, @shrink.Port, @signal.Scope) {
  let host = { asked: [], stopped: 0, }
  (host, host.port(), @signal.Scope::root(@signal.Graph::new()))
}

///|
fn joined(parts : Array[Bytes]) -> Bytes {
  parts.fold(init=b"", (all, part) => all + part)
}

///|
fn part(mark : Byte, text : Bytes) -> Bytes {
  let size = text.length() + 2
  joined([[b'\xff', mark, (size >> 8).to_byte(), size.to_byte()], text])
}

///|
fn jpeg(notes : Array[Bytes], w~ : Byte = b'\x20') -> Bytes {
  joined([
    b"\xff\xd8",
    part(b'\xe0', b"JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00"),
    joined(notes),
    part(b'\xc0', [
      b'\x08', b'\x00', b'\x10', b'\x00', w, b'\x01', b'\x01', b'\x11', b'\x00',
    ]),
    part(b'\xda', b"\x01\x01\x00\x00\x3f\x00"),
    // An entropy-coded byte that looks like a mark stays.
    b"\x12\xff\x00\xe1\xff\xd9",
  ])
}

///|
fn chunk(tag : Bytes, data : Bytes) -> Bytes {
  joined([
    [b'\x00', b'\x00', b'\x00', data.length().to_byte()],
    tag,
    data,
    b"\x00\x00\x00\x00",
  ])
}

///|
fn png(w : Bytes, notes : Array[Bytes]) -> Bytes {
  joined([
    b"\x89PNG\r\n\x1a\n",
    chunk(b"IHDR", w + b"\x00\x00\x00\x02\x08\x06\x00\x00\x00"),
    joined(notes),
    chunk(b"IDAT", b"picture"),
    chunk(b"IEND", b""),
  ])
}

///|
test "a smaller picture comes back with its size and without notes of the original" {
  let (host, port, scope) = fixture()
  let got = []
  port.shrink(scope, jpeg([]), max_side=800, answer => got.push(answer))
  |> ignore
  let (request, answer) = host.asked[0]
  assert_eq(
    (request.mime, request.max_side, request.quality),
    ("image/jpeg", 800, 85),
  )
  assert_true(got.is_empty())
  answer(
    Ok(
      jpeg([
        part(b'\xe1', b"Exif\x00\x00GPS 48.1 11.5"),
        part(b'\xe1', b"http://ns.adobe.com/xap/1.0/"),
        part(b'\xed', b"Photoshop 3.0"),
        part(b'\xfe', b"taken at home"),
      ]),
    ),
  )
  guard got is [Ok(picture)] else { fail("one answer") }
  assert_eq((picture.width_px, picture.height_px), (32, 16))
  assert_true(picture.bytes == jpeg([]))
  got.clear()
  port.shrink(scope, jpeg([]), max_side=0, encoding=Png, answer => {
    got.push(answer)
  })
  |> ignore
  let (request, answer) = host.asked[1]
  assert_eq((request.max_side, request.quality), (1, 0))
  let clear = chunk(b"tRNS", b"\x00")
  answer(
    Ok(
      png(b"\x00\x00\x00\x03", [
        clear,
        chunk(b"tEXt", b"Author\x00me"),
        chunk(b"eXIf", b"MM"),
      ]),
    ),
  )
  guard got is [Ok(picture)] else { fail("one answer") }
  assert_eq((picture.width_px, picture.height_px), (3, 2))
  assert_true(picture.bytes == png(b"\x00\x00\x00\x03", [clear]))
}

///|
test "pictures are made one at a time, and one given up says nothing" {
  let (host, port, scope) = fixture()
  let got = []
  let ask = (name : String, scope) => {
    port.shrink(scope, jpeg([]), max_side=9, encoding=Jpeg(400), answer => {
      got.push((name, answer is Ok(_)))
    })
  }
  let first = ask("first", scope)
  let second = ask("second", scope)
  let child = scope.child()
  ask("third", child) |> ignore
  ask("fourth", scope) |> ignore
  assert_eq(host.asked.length(), 1)
  assert_eq(host.asked[0].0.quality, 100)
  first()
  first()
  second()
  child.dispose()
  assert_eq(host.stopped, 1)
  // The worker is busy until it says so.
  assert_eq(host.asked.length(), 1)
  (host.asked[0].1)(Err(Corrupt))
  (host.asked[0].1)(Err(Corrupt))
  assert_eq(host.asked.length(), 2)
  (host.asked[1].1)(Ok(jpeg([])))
  assert_eq(got, [("fourth", true)])
  scope.dispose()
  ask("late", scope) |> ignore
  assert_eq((host.asked.length(), host.stopped), (2, 1))
}

///|
test "a picture that cannot be read is refused with the reason" {
  let (host, port, scope) = fixture()
  let ask = bytes => {
    let mut got : @engine.ImageError? = None
    port.shrink(scope, bytes, max_side=100, max_pixels=1000L, answer => {
      if answer is Err(error) {
        got = Some(error)
      }
    })
    |> ignore
    got
  }
  // Refused by what the header says, before a host takes memory.
  let huge = png(b"\x7f\xff\xff\xff", [])
  assert_true(ask(huge) is Some(TooLarge(2147483647, 2)))
  let heic = b"\x00\x00\x00\x10ftypheic\x00\x00\x00\x00\x00\x00\x00\x30meta\x00\x00\x00\x00\x00\x00\x00\x24iprp\x00\x00\x00\x1cipco\x00\x00\x00\x14ispe\x00\x00\x00\x00\x00\x00\x10\x00\x00\x00\x0c\x00"
  assert_eq(ask(heic), Some(TooLarge(4096, 3072)))
  assert_eq(
    ask(b"<svg xmlns='http://www.w3.org/2000/svg' width='4' height='4'/>"),
    Some(Unsupported(Svg)),
  )
  assert_eq(ask(b""), Some(UnknownFormat))
  assert_true(ask(jpeg([])[:8].to_owned()) is Some(_))
  assert_true(host.asked.is_empty())
  // The host knows more kinds of files than the header reader.
  let mut got : @engine.ImageError? = None
  let answers = [
    (
      b"II*\x00 a TIFF",
      @engine.ImageError::Corrupt,
      @engine.ImageError::UnknownFormat,
    ),
    (jpeg([]), Corrupt, Corrupt),
    (jpeg([]), UnknownFormat, Unsupported(Jpeg)),
    (jpeg([]), OutOfMemory, OutOfMemory),
  ]
  for i, (bytes, said, told) in answers {
    port.shrink(scope, bytes, max_side=100, answer => {
      if answer is Err(error) {
        got = Some(error)
      }
    })
    |> ignore
    (host.asked[i].1)(Err(said))
    assert_eq(got, Some(told))
  }
  // An encoder that writes nonsense does not reach the caller as a picture.
  port.shrink(scope, jpeg([]), max_side=9, answer => {
    got = if answer is Err(e) { Some(e) } else { None }
  })
  |> ignore
  (host.asked[4].1)(Ok(b"nothing"))
  assert_eq(got, Some(UnknownFormat))
}

///|
test "a host that ends at once answers every job in order, and new ones too" {
  let (_, _, scope) = fixture()
  let said = []
  let first : Ref[@shrink.Answer?] = Ref(None)
  let port = @shrink.Port::new((_, answer) => {
    if first.val is None {
      first.val = Some(answer)
    } else {
      answer(Err(Unavailable))
    }
    () => ()
  })
  let ask = (name : Int32) => {
    port.shrink(scope, jpeg([]), max_side=9, answer => {
      said.push((name, answer is Err(Unavailable)))
    })
  }
  ask(0) |> ignore
  let quit = ask(1)
  for i in 2..<5000 {
    ask(i) |> ignore
  }
  quit()
  first.val.unwrap()(Err(Unavailable))
  ask(5000) |> ignore
  assert_eq(said.length(), 5000)
  assert_eq((said[1], said[4999]), ((2, true), (5000, true)))
}
