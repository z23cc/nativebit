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

///|
let step_accepted : @signal_host.StepReport = {
  code: 0,
  submitted: Some(Accepted),
  error: 0,
}

///|
let step_unchanged : @signal_host.StepReport = {
  code: -2,
  submitted: None,
  error: 0,
}

///|
let step_retry : @signal_host.StepReport = {
  code: 1,
  submitted: Some(Retry),
  error: 0,
}

///|
let step_refused : @signal_host.StepReport = {
  code: -7,
  submitted: None,
  error: -7,
}

///|
/// Runs the snapshot loop on scripted steps, the last one repeating. Each pump takes 2 ms, and
/// the pictures load after `loaded_after` pumps, never when it is `None`. Returns the steps run.
fn settle_script(
  steps : Array[@signal_host.StepReport],
  loaded_after~ : Int32?,
) -> (Result[Unit, Error], Int32) {
  let mut ran = 0
  let mut pumps = 0
  let result : Result[Unit, Error] = Ok(
    settle_snapshot(
      step=() => {
        let report = steps[if ran < steps.length() {
            ran
          } else {
            steps.length() - 1
          }]
        ran = ran + 1
        report
      },
      pictures_pending=() => {
        loaded_after is None || (loaded_after is Some(n) && pumps < n)
      },
      now_ns=() => pumps.to_uint64() * 2_000_000UL,
      pump=() => pumps = pumps + 1,
    ),
  ) catch {
    err => Err(err)
  }
  (result, ran)
}

///|
test "a snapshot waits through unchanged steps for its pictures" {
  // Many more unchanged steps than the tries for a first frame, then the picture is drawn.
  let steps = [step_accepted]
  for _ in 0..<99 {
    steps.push(step_unchanged)
  }
  steps.push(step_accepted)
  let (result, ran) = settle_script(steps, loaded_after=Some(100))
  assert_true(result is Ok(_))
  assert_eq(ran, 101)
  // A picture outside the frame changes nothing when it loads.
  let (result, _) = settle_script(
    [step_accepted, step_unchanged],
    loaded_after=Some(3),
  )
  assert_true(result is Ok(_))
}

///|
test "a snapshot whose picture never answers ends in ImagesNotLoaded" {
  let (result, _) = settle_script(
    [step_accepted, step_unchanged],
    loaded_after=None,
  )
  assert_true(result is Err(ImagesNotLoaded))
}

///|
test "a snapshot without a first frame gives up after 16 tries" {
  for report in [step_unchanged, step_retry, step_refused] {
    let (result, ran) = settle_script([report], loaded_after=Some(0))
    assert_true(result is Err(NotAccepted(16)))
    assert_eq(ran, 16)
  }
  let (result, _) = settle_script(
    [step_retry, step_accepted],
    loaded_after=Some(0),
  )
  assert_true(result is Ok(_))
}

///|
test "a snapshot frame that fails after the first one is an error" {
  for report in [step_retry, step_refused] {
    let (result, ran) = settle_script(
      [step_accepted, step_unchanged, report],
      loaded_after=None,
    )
    assert_true(result is Err(NotAccepted(16)))
    assert_eq(ran, 18)
    // The failed frame is still missing when later steps find nothing to do.
    let (result, _) = settle_script(
      [step_accepted, report, step_unchanged],
      loaded_after=Some(1),
    )
    assert_true(result is Err(NotAccepted(16)))
  }
}
