///|
test "the header of the Windows format says where the bytes of the copy are" {
  for html in ["", "<b>a</b>", "é中👍\u{0}x"] {
    let bytes = @clip_codec.write_cf_html(html)
    assert_eq(@clip_codec.read_cf_html(bytes), html)
    // Some apps leave zeros behind it.
    assert_eq(@clip_codec.read_cf_html(bytes + b"\x00\x00"), html)
  }
  assert_eq(
    @utf8.decode(@clip_codec.write_cf_html("é")),
    "Version:0.9\r\nStartHTML:0000000105\r\nEndHTML:0000000175\r\nStartFragment:0000000139\r\nEndFragment:0000000141\r\n<html><body>\r\n<!--StartFragment-->é<!--EndFragment-->\r\n</body></html>",
  )
}

///|
test "a wrong header gives nothing, so that the text is pasted" {
  let read = (from : String, to : String) => {
    @clip_codec.read_cf_html(
      @utf8.encode(
        "Version:0.9\r\nStartHTML:-1\r\nEndHTML:-1\r\nStartFragment:\{from}\r\nEndFragment:\{to}\r\nSourceURL:https://a.b/?StartFragment:1\r\n<i>é</i>",
      ),
    )
  }
  // The page is the bytes from 129 to 138.
  assert_eq(read("0000000129", "0000000138"), "<i>é</i>")
  let wrongs = [
    ("-1", "-1"),
    ("0000000138", "0000000129"),
    ("0000000129", "0000000139"),
    ("99999999999999999999", "0000000138"),
    ("9999999999", "9999999999"),
    // In the header, and inside of a letter.
    ("0000000000", "0000000138"),
    ("0000000133", "0000000138"),
    ("", ""),
    ("0x00000081", "0000000138"),
  ]
  for wrong in wrongs {
    assert_eq((wrong, read(wrong.0, wrong.1)), (wrong, ""))
  }
  for text in ["", "V", "Version:", "<b>a</b>", "Version:0.9\r\n<b>a</b>"] {
    assert_eq(@clip_codec.read_cf_html(@utf8.encode(text)), "")
  }
}

///|
test "text and HTML of a clipboard that changes are of one version" {
  // The version that each call of the host finds. The last one stays.
  let from = (versions : Array[(String, String)?]) => {
    let mut calls = 0
    let (text, html) = @clip_codec.read_rich((buffer, cap, _) => {
      calls += 1
      match versions[calls.min(versions.length()) - 1] {
        None => -1
        Some((text, html)) => {
          // The text goes through as it is, so any bytes do, two for a unit.
          let units = @utf8.encode(text)
          let count = [units.length() / 2, 0, 0, 0].map(n => n.to_byte())
          let all = Bytes::from_array(count) + units + @utf8.encode(html)
          if all.length() <= cap {
            for i, byte in all {
              buffer[i] = byte
            }
          }
          all.length()
        }
      }
    })
    (@utf8.decode_lossy(text), @clip_codec.read_public_html(html), calls)
  }
  let rich = Some(("👍é", "<b>👍é</b>"))
  assert_eq(from([rich]), ("👍é", "<b>👍é</b>", 2))
  assert_eq(from([rich, Some(("bb", ""))]), ("bb", "", 2))
  assert_eq(from([Some(("bb", "")), rich]), ("👍é", "<b>👍é</b>", 3))
  assert_eq(from([Some(("", "<i>a</i>"))]), ("", "<i>a</i>", 2))
  assert_eq(from([Some(("", ""))]), ("", "", 2))
  assert_eq(from([None]), ("", "", 1))
  assert_eq(from([rich, None]), ("", "", 2))
}

///|
test "HTML for macOS says that it is UTF-8" {
  let bytes = @clip_codec.write_public_html("é👍")
  assert_eq(
    @clip_codec.read_public_html(bytes),
    "<meta charset=\"utf-8\">é👍",
  )
  assert_eq(@clip_codec.read_public_html(b"\xEF\xBB\xBFa\xFFb"), "a\u{FFFD}b")
}
