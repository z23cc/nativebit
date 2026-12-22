///|
test "UTF-8 decoder emits complete text and carries split two-, three- and four-byte scalars" {
  let decoder = @streams.Utf8Decoder::new(3)
  assert_eq(decoder.push(b"a\xC2"), "a")
  assert_eq(decoder.push(b"\xA2\xE2\x82"), "¢")
  assert_eq(decoder.push(b"\xAC\xF0"), "€")
  assert_eq(decoder.push(b"\x9F"), "")
  assert_eq(decoder.push(b"\x98"), "")
  assert_eq(decoder.push(b""), "")
  assert_eq(decoder.push(b"\x80z"), "😀z")
  decoder.finish()
}

///|
test "UTF-8 decoder preserves U+FEFF at the beginning of complete and split chunks" {
  let decoder = @streams.Utf8Decoder::new(4)
  assert_eq(decoder.push(b"\xEF\xBB\xBFx"), "\u{FEFF}x")
  assert_eq(decoder.push(b"\xEF"), "")
  assert_eq(decoder.push(b"\xBB\xBFy"), "\u{FEFF}y")
  decoder.finish()
}

///|
test "UTF-8 decoder rejects malformed scalars without retaining bytes from the chunk" {
  let decoder = @streams.Utf8Decoder::new(6)
  let malformed : Array[Bytes] = [
    b"\x80", b"\xC0\xAF", b"\xE0\x80", b"\xED\xA0\x80", b"\xF4\x90\x80\x80", b"a\xE2b",
  ]
  for chunk in malformed {
    let result = Ok(decoder.push(chunk)) catch { error => Err(error) }
    assert_true(result is Err(@streams.InvalidUtf8))
    decoder.finish()
  }
  assert_eq(decoder.push(b"valid"), "valid")
}

///|
test "UTF-8 decoder retains the original tail after invalid and oversized pushes" {
  let decoder = @streams.Utf8Decoder::new(3)
  assert_eq(decoder.push(b"\xF0\x9F\x98"), "")
  let invalid = Ok(decoder.push(b"\x80a\xFF")) catch { error => Err(error) }
  assert_true(invalid is Err(@streams.InvalidUtf8))
  let oversized = Ok(decoder.push(b"\x80abc")) catch { error => Err(error) }
  assert_true(oversized is Err(@streams.ChunkTooLarge))
  let incomplete = Ok(decoder.finish()) catch { error => Err(error) }
  assert_true(incomplete is Err(@streams.IncompleteUtf8))
  assert_eq(decoder.push(b"\x80xy"), "😀xy")
  decoder.finish()
}
