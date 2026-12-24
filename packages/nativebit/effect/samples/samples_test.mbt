///|
test "the samples differ, change across the picture and stand a host that rounds badly" {
  let sources : Map[String, Bool] = Map([])
  let list = @samples.samples()
  let mut flat = 0
  for s in list {
    assert_eq(s.effect.error(), None)
    sources[s.effect.source()] = true
    let pixels = s.effect.pixels(s.block, nudge=1000)
    assert_eq(s.fault(pixels), None)
    let seen : Map[Byte, Bool] = Map([])
    for b in pixels {
      seen[b] = true
    }
    if seen.length() < 16 {
      flat += 1
    }
  }
  assert_eq(sources.length(), list.length())
  assert_true(flat <= 2)
}

///|
test "a picture that is off is found" {
  let s = @samples.samples()[7]
  let pixels = s.effect.pixels(s.block)
  assert_eq(s.fault(pixels), None)
  let was = pixels[40].to_int()
  pixels[40] = pixels[40] ^ b'\x04'
  assert_eq(
    s.fault(pixels),
    Some("noise: byte 40 is \{pixels[40].to_int()}, not \{was}"),
  )
  assert_eq(s.fault([]), Some("noise: 0 bytes"))
}
