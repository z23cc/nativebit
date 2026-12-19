///|
test "submillisecond wheel timing picks the same accepted rows as Elm" {
  let glide =
    #|frame 1000000 accepted
    #|frame 2900000 accepted
    #|scroll changed x=8 y=140 dx=0 dy=424 precise=0 momentum=none
    #|frame 19100000 accepted
    #|frame 24000000 accepted
  let elm_rows = []
  let signal_rows = []
  for y in [132, 133, 155, 156] {
    let click = "ptr down x=8 y=\{y} seq=1\nptr up x=8 y=\{y} seq=1"
    let (elm, signal) = replay_both(glide + "\n" + click)
    elm_rows.push(elm[3].picked)
    signal_rows.push(signal[3].picked)
  }
  assert_eq(elm_rows, ["syn-19", "syn-19", "syn-20", "syn-20"])
  assert_eq(signal_rows, elm_rows)
}

///|
test "the accepted SVG hides the caret only while blurred, as Elm" {
  let elm = make_p25_elm()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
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
    @element.replay_script(elm, script, shaper, host, clip) |> ignore
    @signal_replay.replay_script(signal, script) |> ignore
    let expected = elm.last_accepted_svg().unwrap().contains(caret)
    assert_eq(expected, visible, msg=script)
    assert_eq(
      signal.last_accepted_svg().unwrap().contains(caret),
      expected,
      msg=script,
    )
  }
}
