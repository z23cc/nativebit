///|
test "submillisecond wheel timing picks the expected rows at the click boundary" {
  let glide =
    #|frame 1000000 accepted
    #|frame 2900000 accepted
    #|scroll changed x=8 y=140 dx=0 dy=424 precise=0 momentum=none
    #|frame 19100000 accepted
    #|frame 24000000 accepted
  let signal_rows = []
  for y in [132, 133, 155, 156] {
    let click = "ptr down x=8 y=\{y} seq=1\nptr up x=8 y=\{y} seq=1"
    let signal = replay_min(glide + "\n" + click)
    signal_rows.push(signal[3].picked)
  }
  assert_eq(signal_rows, ["syn-19", "syn-19", "syn-20", "syn-20"])
}

///|
test "the accepted SVG hides the caret only while blurred" {
  let (signal, _) = make_p25_signal(@engine.DeterministicMetricsShaper::new())
  let focus =
    #|frame 1 accepted
    #|frame 2 accepted
    #|ptr down x=40 y=24 seq=1
    #|ptr up x=40 y=24 seq=1
  let caret = "fill=\"#38bdf8ff\""
  for
    (script, visible) in [
      (focus, true),
      ("frame 3 accepted\nsignal focus 0", false),
      ("frame 4 accepted\nsignal focus 1", true),
    ] {
    @signal_replay.replay_script(signal, script) |> ignore
    assert_eq(
      signal.last_accepted_svg().unwrap().contains(caret),
      visible,
      msg=script,
    )
  }
}
