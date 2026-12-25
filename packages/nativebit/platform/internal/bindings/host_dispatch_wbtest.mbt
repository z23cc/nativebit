///|
test "dispatch strings stop at a truncated record or the reported byte limit" {
  let buf : FixedArray[Byte] = [1, 0, 0, 0, 65, 2, 0, 0, 0, 66, 67]
  assert_eq(decode_length_prefixed_utf8_strings(buf, 10, 2), ["A"])
  assert_eq(decode_length_prefixed_utf8_strings(buf, 12, 2), ["A", "BC"])
  assert_eq(decode_length_prefixed_utf8_strings(buf, 11, 1), ["A"])
}

///|
test "pasteboard retries decode only populated UTF-16 units" {
  let value = read_pasteboard_utf16((buf, cap) => {
    if cap == 0 {
      return 1
    }
    if cap < 3 {
      return 3
    }
    buf[0] = 0x3D
    buf[1] = 0xD8
    buf[2] = 0x00
    buf[3] = 0xDE
    buf[5] = 0xDC
    3
  })
  assert_eq(value, "😀�")
  assert_eq(read_pasteboard_utf16((_, cap) => cap + 1), "")
}
