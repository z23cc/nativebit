///|
#derive(Eq, Debug)
priv enum Payload {
  Png(Bytes)
  Files(Array[String])
}

///|
fn read_clip_data(read : (FixedArray[Byte], Int32, Int32) -> Int32) -> Payload? {
  read_data(read, 9, bytes => Png(bytes), paths => Files(paths))
}

///|
test "clipboard bytes are bounded before allocation and keep the entire path list" {
  for n in [0, 10, -10, -2147483648] {
    let mut calls = 0
    assert_true(
      read_clip_data((_, _, _) => {
        calls += 1
        n
      })
      is None,
    )
    assert_eq(calls, 1)
  }
  assert_true(
    read_clip_data((_, cap, _) => if cap == 0 { 8 } else { 9 }) is None,
  )
  let from = (data : Bytes, files : Bool) => {
    read_clip_data((out, cap, _) => {
      for i in 0..<cap {
        out[i] = data[i]
      }
      if files {
        -data.length()
      } else {
        data.length()
      }
    })
  }
  let png = b"\x89PNG\r\n\x1a\n\x00"
  assert_eq(from(png, false), Some(Png(png)))
  assert_eq(from(b"a\x00/\xc3\xa9", true), Some(Files(["a", "/é"])))
  assert_true(from(b"png", false) is None)
  assert_true(from(b"a\x00\x00b", true) is None)
  assert_true(from(b"\xff", true) is None)
}
