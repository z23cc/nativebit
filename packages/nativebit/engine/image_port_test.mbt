///|
test "PNG and progressive JPEG dimensions come from the main image" {
  let png = b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR\x00\x00\x01\x02\x00\x00\x00\x07"
  let header = @engine.read_image_header(png)
  assert_eq((header.format, header.width_px, header.height_px), (Png, 258, 7))
  // APP1 contains a thumbnail's SOF0. The main SOF2 follows APP2 and fill bytes.
  let jpeg = b"\xff\xd8\xff\xe1\x00\x0f\xff\xd8\xff\xc0\x00\x07\x08\x00\x03\x00\x04\xff\xd9" +
    b"\xff\xe2\x00\x04ab\xff\xff\xff\xc2\x00\x0b\x08\x01\x02\x02\x03\x01\x01\x11\x00"
  let main = @engine.read_image_header(jpeg)
  assert_eq((main.format, main.width_px, main.height_px), (Jpeg, 515, 258))
}

///|
test "WebP dimensions use the encoding of each chunk" {
  let riff = b"RIFF\x16\x00\x00\x00WEBP"
  for
    (chunk, width, height) in [
      (
        b"VP8 \x0a\x00\x00\x00\x10\x00\x00\x9d\x01\x2a\x23\xc1\x45\x82", 291, 581,
      ),
      (b"VP8L\x0a\x00\x00\x00\x2f\x00\xc1\x01\x10\x00\x00\x00\x00\x00", 257, 8),
      (
        b"VP8X\x0a\x00\x00\x00\x00\x00\x00\x00\x02\x00\x01\x03\x00\x00", 65539, 4,
      ),
    ] {
    let h = @engine.read_image_header(riff + chunk)
    assert_eq((h.format, h.width_px, h.height_px), (Webp, width, height))
  }
}

///|
/// A 64 by 48 JPEG header whose metadata names `turn`, in either byte order.
fn turned_jpeg(turn : Byte, big : Bool) -> Bytes {
  let tiff = if big {
    b"MM\x00\x2a\x00\x00\x00\x08\x00\x01\x01\x12\x00\x03\x00\x00\x00\x01\x00" +
    [turn] +
    b"\x00\x00\x00\x00\x00\x00"
  } else {
    b"II\x2a\x00\x08\x00\x00\x00\x01\x00\x12\x01\x03\x00\x01\x00\x00\x00" +
    [turn] +
    b"\x00\x00\x00\x00\x00\x00\x00"
  }
  b"\xff\xd8\xff\xe1\x00\x22Exif\x00\x00" +
  tiff +
  b"\xff\xc0\x00\x0b\x08\x00\x30\x00\x40\x01\x01\x11\x00"
}

///|
test "the upright size follows the EXIF orientation, and says when it cannot" {
  let upright = fn(bytes) raise {
    @engine.read_image_header(bytes).upright_size()
  }
  for big in [false, true] {
    assert_eq(upright(turned_jpeg(b'\x01', big)), Some((64, 48)))
    assert_eq(upright(turned_jpeg(b'\x03', big)), Some((64, 48)))
    assert_eq(upright(turned_jpeg(b'\x06', big)), Some((48, 64)))
    assert_eq(upright(turned_jpeg(b'\x08', big)), Some((48, 64)))
    assert_eq(upright(turned_jpeg(b'\x63', big)), Some((64, 48)))
  }
  let png = b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR\x00\x00\x00\x08\x00\x00\x00\x04\x08\x06\x00\x00\x00abcd"
  assert_eq(upright(png + b"\x00\x00\x00\x00IDATabcd"), Some((8, 4)))
  assert_eq(
    upright(png + b"\x00\x00\x00\x02gAMAxxabcd\x00\x00\x00\x01eXIfxabcd"),
    None,
  )
  let webp = b"RIFF\x16\x00\x00\x00WEBPVP8X\x0a\x00\x00\x00\x08\x00\x00\x00\x02\x00\x00\x03\x00\x00"
  assert_eq(upright(webp), None)
}

///|
test "GIF delays, repetitions and truncation between frames" {
  let head = b"GIF89a\x02\x00\x01\x00\x00\x00\x00\x21\xff\x0bNETSCAPE2.0\x03\x01"
  let frame = b"\x2c\x00\x00\x00\x00\x02\x00\x01\x00\x00\x02\x02\x04\x0a\x00"
  let frames = b"\x21\xf9\x04\x00\x00\x00\x00\x00" +
    frame +
    b"\x21\xf9\x04\x00\x01\x00\x00\x00" +
    frame +
    b"\x21\xf9\x04\x00\x02\x00\x00\x00" +
    frame
  let gif = @engine.read_image_header(head + b"\x02\x01\x00" + frames + b"\x3b")
  assert_eq((gif.format, gif.width_px, gif.height_px), (Gif, 2, 1))
  assert_eq(gif.delays_ms, [100, 100, 20])
  assert_eq(gif.plays, 259)
  let partial = @engine.read_image_header(
    head + b"\x00\x00\x00" + frames + b"\x2c\x00",
  )
  assert_eq(partial.delays_ms, gif.delays_ms)
  assert_eq(partial.plays, 0)
  assert_eq(header_error(head), Some(Corrupt))
}

///|
fn header_error(data : Bytes) -> @engine.ImageError? {
  try {
    @engine.read_image_header(data) |> ignore
    None
  } catch {
    error => Some(error)
  }
}

///|
test "header errors distinguish unrecognised, broken and oversized files" {
  assert_eq(header_error(b"not a picture"), Some(UnknownFormat))
  for
    bad in [b"\x89PNG\r\n\x1a\n", b"\xff\xd8\xff\xe1\x00\x01", b"RIFF1234WEBP"] {
    assert_eq(header_error(bad), Some(Corrupt))
  }
  let huge = b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR\x00\x00\xff\xff\x00\x00\xff\xff"
  assert_eq(header_error(huge), Some(TooLarge(65535, 65535)))
}

///|
test "fit rounds to the nearest pixel, never upscales and preserves thin sides" {
  assert_eq(@engine.fit_image_size(5, 2, 6), (5, 2))
  assert_eq(@engine.fit_image_size(10, 5, 7), (7, 4))
  assert_eq(@engine.fit_image_size(4, 10, 6), (2, 6))
  assert_eq(@engine.fit_image_size(1, 65535, 4), (1, 4))
}

///|
test "an SVG is known by its root, also with a prefix" {
  for
    good in [
      "<svg/>", " \n<?xml version='1.0'?><!-- a:b --><svg>", "<s:svg xmlns:s='http://www.w3.org/2000/svg'/>",
      "<!DOCTYPE svg PUBLIC 'a'><x:svg>",
    ] {
    let header = @engine.read_image_header(@utf8.encode(good))
    assert_eq(header.format, Svg, msg=good)
  }
  for bad in ["<html><body>:svg", "<a b='x:svg'/>", "svg", "<s :svg/>"] {
    assert_eq(header_error(@utf8.encode(bad)), Some(UnknownFormat), msg=bad)
  }
}
