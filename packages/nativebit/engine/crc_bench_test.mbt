///|
test "10 MB APNG" (b : @bench.T) {
  let bytes = sample_apng[:53].to_owned() +
    b"\x00\x98\x96\x80npAD" +
    Bytes::make(10000000, b'\x00') +
    b"\x88\x36\x60\xca" +
    sample_apng[53:].to_owned()
  assert_eq(@engine.read_image_header(bytes).delays_ms.length(), 3)
  b.bench(fn() { try! (@engine.read_image_header(bytes) |> ignore) })
}
