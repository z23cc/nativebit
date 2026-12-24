///|
/// Minimal bounded table directory for the simulated host.
fn fixture_face(weight~ : Int32 = 400) -> FontFace {
  let b : FixedArray[Byte] = FixedArray::make(128, 0)
  b[1] = 1
  b[5] = 3
  for i, tag in [b"head", b"maxp", b"cmap"] {
    let at = 12 + 16 * i
    b.blit_from_bytes(at, tag, 0, 4)
    b[at + 11] = [60, 116, 124][i].to_byte()
    b[at + 15] = [54, 6, 4][i].to_byte()
  }
  FontFace::new(Bytes::from_array(b[:]), weight~)
}

///|
test "a batch publishes once before callbacks, and duplicates share a slot and a host load" {
  let shaper = DeterministicMetricsShaper::new()
  let book = FontBook::deterministic(shaper)
  let initial = shaper.current_font_epoch()
  let seen = []
  let family = [fixture_face(), fixture_face(weight=700)]
  let done = r => seen.push((r, shaper.current_font_epoch()))
  book.register(family, done~)
  book.register(family, done~)
  book.register([fixture_face()], done~)
  family.clear()
  assert_true(book.ready() && seen.is_empty())
  assert_true(book.flush())
  assert_eq(seen.length(), 3)
  assert_eq(seen[0], (Ok(App({ slot: 1U, })), initial + 1U))
  assert_eq(seen[1], seen[0])
  assert_eq(seen[2], (Ok(App({ slot: 2U, })), initial + 1U))
  book.register([fixture_face()], done~)
  assert_eq(seen[3], seen[2])
  assert_false(book.flush())
}

///|
test "rejected fonts never publish or spend a slot, pending requests share the failure" {
  let mut calls = 0
  let results = []
  let done = r => results.push(r)
  let book = FontBook::new(
    prepare=(_, _, finish) => {
      calls += 1
      finish(Err(InvalidFont))
    },
    publish=() => abort("published"),
  )
  for
    b in [
      b"",
      b"ABCD",
      b"\x00\x01\x00\x00",
      fixture_face().bytes[:122].to_owned(),
    ] {
    book.register([fixture_face(), FontFace::new(b, weight=700)], done~)
    assert_eq(results.pop(), Some(Err(InvalidFont)))
  }
  for b in [b"wOFF", b"wOF2", b"ttcf"] {
    book.register([FontFace::new(b)], done~)
    assert_eq(results.pop(), Some(Err(UnsupportedFormat)))
  }
  for batch in [[], [fixture_face(weight=0)], [fixture_face(), fixture_face()]] {
    book.register(batch, done~)
    assert_eq(results.pop(), Some(Err(InvalidFace)))
  }
  book.register(Array::make(256, fixture_face()), done~)
  assert_eq(results.pop(), Some(Err(FontLimit)))
  assert_eq(calls, 0)
  for _ in 0..<40 {
    book.register([fixture_face()], done~)
    book.register([fixture_face()], done~)
    assert_false(book.flush())
    assert_eq(results.pop(), Some(Err(InvalidFont)))
    assert_eq(results.pop(), Some(Err(InvalidFont)))
  }
  assert_eq(calls, 40)
  assert_eq((book.bytes, book.count), (0, 0))
}

///|
test "OpenType variants freeze their tags and have distinct slots for features and axes" {
  let face = fixture_face()
  for tag in ["", "ab", "abcd!", "abc\n", "漢abc"] {
    assert_true(face.with_settings(features=[(tag, 1U)]) is None)
  }
  for x in [0.0F / 0.0F, 1.0F / 0.0F, -1.0F / 0.0F] {
    assert_true(face.with_settings(axes=[("wdth", x)]) is None)
  }
  assert_true(face.with_settings(axes=[("wdth", 25), ("wdth", 50)]) is None)
  let axes : Array[(String, Float)] = [("wdth", 25)]
  let narrow = face.with_settings(axes~).unwrap()
  let split = face.with_settings(features=[("liga", 0U)], axes~).unwrap()
  axes.clear()
  let words = split.setting_words()
  assert_eq(words.length(), 4)
  assert_eq(words[0], 0x6c696761U)
  assert_eq(words[1], 0U)
  assert_eq(words[2], 0xf7647468U)
  assert_eq(words[3], 25.0F.reinterpret_as_uint())
  let book = FontBook::deterministic(DeterministicMetricsShaper::new())
  let seen = []
  for f in [face, narrow, split, split] {
    book.register([f], done=r => seen.push(r))
  }
  assert_true(book.flush())
  assert_true(seen[0] != seen[1] && seen[1] != seen[2] && seen[2] == seen[3])
}

///|
test "compressed directories charge expanded size, reject forged lengths before prepare, and refund failed slots" {
  let file : FixedArray[Byte] = FixedArray::make(68, 0)
  file.blit_from_bytes(0, b"wOFF\x00\x01\x00\x00", 0, 8)
  file[11] = 68
  file[13] = 1
  file[51] = 64
  file[55] = 4
  let put = (total : Int32, original : Int32) => {
    for i in 0..<4 {
      file[19 - i] = (total >> (i * 8)).to_byte()
      file[59 - i] = (original >> (i * 8)).to_byte()
    }
    FontFace::new(Bytes::from_array(file[:]))
  }
  let mut calls = 0
  let book = FontBook::new(
    prepare=(_, _, cb) => {
      calls += 1
      cb(Err(InvalidFont))
    },
    publish=() => abort("published"),
  )
  let results = []
  let done = r => results.push(r)
  for (total, original) in [(33554433, 4), (32, 33554432)] {
    book.register([put(total, original)], done~)
    assert_eq(results.pop(), Some(Err(FontLimit)))
  }
  book.register([put(32, 5000)], done~)
  assert_eq(results.pop(), Some(Err(InvalidFont)))
  assert_eq(calls, 0)
  book.register([put(33554432, 33554404)], done~)
  assert_eq(book.bytes, 33554432)
  assert_false(book.flush())
  assert_eq(book.bytes, 0)
  assert_eq(calls, 1)
  file[3] = 50
  file[48] = 10
  file[49] = 4
  file.blit_from_bytes(50, b"\x90\x80\x80\x01", 0, 4)
  book.register([put(32, 0)], done~)
  assert_eq(results.pop(), Some(Err(FontLimit)))
  assert_eq(calls, 1)
}

///|
test "all nonzero eight-bit family indices are usable without wrapping to Ui" {
  let book = FontBook::deterministic(DeterministicMetricsShaper::new())
  let answers = []
  for i in 1..<=256 {
    book.register([FontFace::installed("Face \{i}")], done=r => answers.push(r))
  }
  assert_eq(answers, [Err(FontLimit)])
  assert_true(book.flush())
  assert_eq(answers.length(), 256)
  assert_eq(answers[255], Ok(App({ slot: 255U, })))
}
