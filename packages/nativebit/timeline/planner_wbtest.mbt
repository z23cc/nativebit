///|
test "random move and ripple plans rebuild and undo exactly" {
  let mut seed = 19
  let random = n => {
    seed = (seed * 16807 + 13) % 100003
    seed % n
  }
  let tracks = [Track::new(1UL, "A"), Track::new(2UL, "B")]
  for _ in 0..<300 {
    let gap = random(10).to_int64()
    let clips = Array::makei(12, i => {
      Clip::new(
        i.to_uint64(),
        1UL,
        "X",
        i.to_int64() * (10L + gap),
        10L,
        source_in=20L,
        source_length=50L,
      )
    })
    let d = Document::new(tracks, clips)
    let i = random(11)
    let delta = random(31).to_int64() - 15L
    for action in [Move(random(2)), Left, Right] {
      let ripple = action != Move(0) && action != Move(1)
      let result = Ok(d.plan([clips[i].key], action, delta, ripple~)) catch {
        e => Err(e)
      }
      if result is Ok(edit) {
        let next = d.apply(edit)
        let rebuilt = Document::new(tracks, next.clips())
        assert_true(next.clips() == rebuilt.clips())
        assert_true(next.apply(edit.inverse()).clips() == d.clips())
        for lane in next.lanes {
          let mut end = 0L
          for c in lane.items {
            assert_true(
              c.start >= end &&
              c.length >= 1L &&
              c.source_in >= 0L &&
              c.source_in + c.length <= 50L,
            )
            if ripple && c.key > clips[i].key {
              assert_eq(c.start - end, gap)
            }
            end = c.start + c.length
          }
        }
      } else if ripple && delta.abs() < 10L {
        fail("valid ripple rejected")
      }
    }
  }
}

///|
test "source, locks, collision and duplicate keys" {
  let a = Clip::new(0UL, 1UL, "A", 5L, 5L, source_length=6L)
  let b = Clip::new(1UL, 1UL, "B", 11L, 4L, locked=true)
  let tracks = [Track::new(1UL, "A"), Track::new(2UL, "B", locked=true)]
  let d = Document::new(tracks, [a, b])
  for
    (act, delta) in [
      (Left, -1L),
      (Right, 2L),
      (Move(1), 0L),
      (Move(0), 2L),
      (Move(0), -6L),
    ] {
    assert_true(
      try {
        ignore(d.plan([0UL], act, delta))
        false
      } catch {
        _ => true
      },
    )
  }
  assert_true(
    try {
      ignore(d.plan([0UL], Right, 1L, ripple=true))
      false
    } catch {
      Locked(_) => true
      _ => false
    },
  )
  assert_true(
    try {
      ignore(Document::new(tracks, [a, a]))
      false
    } catch {
      Duplicate(_) => true
      _ => false
    },
  )
  let m = Mapping::new(800, 100)
  assert_eq(d.snap(m, [a], Right, 0L, 30L).0, 1L)
  assert_eq(d.jump(10L, true), 11L)
  assert_eq(m.reveal(d, 5L, Some(0)).row(1), 0)
  let audio = Document::new([], [], length=48000L * 36000L)
  assert_true(m.zoom(audio, 400, 0).x(audio.length) <= 800.001)
  assert_eq(timecode(48001L, 48000), "00:00:01:01")
}
