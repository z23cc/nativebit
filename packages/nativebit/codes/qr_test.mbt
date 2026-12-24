///|
/// HELLO WORLD at Q in version 1, as rows of dark (#) and light (.).
/// This exact matrix decodes as "HELLO WORLD" in an independent reader.
let hello_world_q : Array[String] = [
  "#######....#..#######", "#.....#.##..#.#.....#", "#.###.#..#.##.#.###.#", "#.###.#.#####.#.###.#",
  "#.###.#.##.#..#.###.#", "#.....#..#..#.#.....#", "#######.#.#.#.#######", "........##.##........",
  ".#.####.##..###.##.#.", "#.####.#....####.###.", "..#.#.##...#..##.....", "#.##.#...#.##...##...",
  "##.########.###.#####", "........#...#..#.#...", "#######..##..##..####", "#.....#.#.#..#..#.###",
  "#.###.#.##.#..#...###", "#.###.#.#.###...#.#..", "#.###.#..#....#....##", "#.....#.###..###..##.",
  "#######..#.#.......#.",
]

///|
test "HELLO WORLD at Q is the known version 1 matrix" {
  let qr = @codes.qr_encode("HELLO WORLD", @codes.Q)
  assert_eq(qr.version(), 1)
  assert_eq(qr.size(), 21)
  for y in 0..<21 {
    let mut row = ""
    for x in 0..<21 {
      row = row + (if qr.dark(x, y) { "#" } else { "." })
    }
    assert_eq(row, hello_world_q[y])
  }
}

///|
test "versions grow with the text and levels shrink the room" {
  let small = @codes.qr_encode("A", @codes.L)
  assert_eq(small.version(), 1)
  let digits = @codes.qr_encode("01234567890123456789", @codes.H)
  assert_true(digits.version() <= 2)
  let mut text = ""
  for _ in 0..<25 {
    text = text + "pack my box with five dozen liquor jugs. "
  }
  let big = @codes.qr_encode(text, @codes.H)
  assert_true(big.version() > 10)
  assert_eq(big.size(), big.version() * 4 + 17)
}

///|
test "too much text raises TooLong, not a panic" {
  let mut text = ""
  for _ in 0..<4000 {
    text = text + "x"
  }
  let failed = try {
    ignore(@codes.qr_encode(text, @codes.H))
    false
  } catch {
    TooLong(_) => true
    _ => false
  }
  assert_true(failed)
}

///|
test "bytes are encoded as themselves, not as spaces" {
  let a = @codes.qr_encode_bytes(b"\x01\x02\x03\xff\x00abc", @codes.M)
  let b = @codes.qr_encode_bytes(b"\xff\xfe\xfd\xfc\xfb\xfa\xf9\xf8", @codes.M)
  let spaces = @codes.qr_encode("        ", @codes.M)
  assert_true(a != b)
  assert_true(a != spaces)
  assert_true(b != spaces)
}

///|
test "the largest numeric text fits and far larger text is refused" {
  let digits = String::make(7089, '7')
  let code = @codes.qr_encode(digits, @codes.L)
  assert_eq(code.version(), 40)
  let huge = String::make(100_000, 'x')
  assert_true(
    try {
      @codes.qr_encode(huge, @codes.L) |> ignore
      false
    } catch {
      TooLong(_) => true
      _ => false
    },
  )
}

///|
test "segmentation keeps the known versions of short texts" {
  assert_eq(@codes.qr_encode("HELLO WORLD", @codes.M).version(), 1)
  assert_eq(@codes.qr_encode(String::make(40, '5'), @codes.L).version(), 1)
  assert_eq(@codes.qr_encode("1234567890", @codes.H).version(), 1)
}
