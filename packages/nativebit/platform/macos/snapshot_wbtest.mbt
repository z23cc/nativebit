///|
test "snapshot args only opt in at argv[1]" {
  let cases : Array[Array[String]] = [
    [],
    ["exe"],
    ["exe", "--probe"],
    ["exe", "--open", "--nb-snapshot", "x.png"],
    ["exe", "x", "--nb-snapshot", "a.png"],
  ]
  for args in cases {
    assert_true(parse_snapshot_args(args) is None, msg=args.join(" "))
  }
}

///|
test "snapshot args read a path and optional size" {
  let cases : Array[(String, Array[String], (Int32, Int32)?)] = [
    ("a.png", [], None),
    ("a.png", ["--foo"], None),
    ("folder/a b.png", ["--foo", "--nb-size", "640x360"], None),
    ("a.png", ["--nb-size", "640x360"], Some((640, 360))),
    ("a.png", ["--nb-size", "0x10"], Some((0, 10))),
  ]
  for case in cases {
    let (expected_path, tail, expected_size) = case
    let args = ["exe", "--nb-snapshot", expected_path, ..tail]
    let command = args.join(" ")
    match parse_snapshot_args(args) {
      Some({ path, size, }) => {
        assert_eq(path, expected_path, msg=command)
        assert_eq(size, expected_size, msg=command)
      }
      None => fail("expected a snapshot request for \{command}")
    }
  }
}

///|
test "snapshot args reject missing or malformed path and size" {
  let base = ["exe", "--nb-snapshot"]
  let cases = [
    base,
    [..base, ""],
    [..base, "--foo"],
    [..base, "a.png", "--nb-size"],
  ]
  let malformed = [
    "10by10", "x10", "10x", "10x10x10", "+5x5", "-5x5", "123456x5", "",
  ]
  for size in malformed {
    cases.push([..base, "a.png", "--nb-size", size])
  }
  for args in cases {
    let result = Ok(parse_snapshot_args(args)) catch { err => Err(err) }
    assert_true(result is Err(InvalidArgs(_)), msg=args.join(" "))
  }
}

///|
test "snapshot size accepts five ASCII digits per dimension" {
  assert_eq(parse_snapshot_size("00001x99999"), Some((1, 99999)))
  for size in ["5x123456", "5X5", "5x 5", "5x5 ", "５x5"] {
    assert_eq(parse_snapshot_size(size), None, msg="size=\{size}")
  }
}
