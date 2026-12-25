///|
/// A video that answers when it is told to.
priv struct FakeVideo {
  log : Array[String]
  mut answer : Result[@signal.Still, @signal.MediaError]?
}

///|
fn FakeVideo::port(self : FakeVideo) -> @signal.StillPort {
  {
    base: Page,
    open: (_, src, side, exact) => {
      self.log.push("open \{src} \{side} \{exact}")
      Some({
        ask: t => self.log.push("ask \{t}"),
        poll: () => {
          let answer = self.answer
          self.answer = None
          answer
        },
        close: () => self.log.push("close"),
      })
    },
  }
}

///|
fn still(time : Double) -> Result[@signal.Still, @signal.MediaError] {
  Ok({ picture: @engine.PixelBuffer::new(1, 1).unwrap(), time, duration: 4, })
}

///|
fn seen(result : Result[@signal.Still, @signal.MediaError]) -> String {
  match result {
    Ok(s) => "\{s.time}"
    Err(e) => e.message()
  }
}

///|
test "stills come one by one, and a bad time costs only its own answer" {
  let (d, root) = watch_fx()
  let video : FakeVideo = { log: [], answer: None, }
  let got = []
  let nan = 0.0 / 0.0
  let inf = 1.0 / 0.0
  d.video_stills(
    root.scope(),
    video.port(),
    "a.mp4",
    [-3, nan, inf, 2],
    (i, s) => got.push("\{i} \{seen(s)}"),
    longest_side=0,
  )
  |> ignore
  let mut now = 0UL
  let step = () => {
    now += 20
    watch_frame(d, now)
  }
  assert_eq(video.log, [])
  for _ in 0..<4 {
    step()
  }
  assert_eq(video.log, ["open a.mp4 1 false", "ask 0"])
  assert_eq(got, [])
  video.answer = Some(still(0))
  for _ in 0..<8 {
    step()
  }
  let bad = "Media could not be loaded"
  assert_eq(got, ["0 0", "1 \{bad}", "2 \{bad}"])
  assert_eq(video.log[2:], ["ask 2"])
  video.answer = Some(Err(UnsupportedFormat))
  step()
  step()
  assert_eq(got[3:], ["3 Unsupported media format"])
  assert_eq(video.log[3:], ["close"])
  step()
  assert_false(d.needs_frame())
}

///|
test "cancelling, the end of the scope and a host that never answers close the video" {
  let (d, root) = watch_fx()
  let video : FakeVideo = { log: [], answer: None, }
  let got = []
  let mut now = 0UL
  let step = () => {
    now += 20
    watch_frame(d, now)
  }
  let mut cancel = () => ()
  cancel = d.video_stills(
    root.scope(),
    video.port(),
    "a.mp4",
    [0, 1],
    (i, _) => {
      got.push(i)
      cancel()
    },
    exact=true,
  )
  video.answer = Some(still(0))
  for _ in 0..<5 {
    step()
  }
  cancel()
  assert_eq(got, [0])
  assert_eq(video.log, ["open a.mp4 8192 true", "ask 0", "close"])
  let part = root.scope().child()
  d.video_stills(part, video.port(), "b.mp4", [0], (i, _) => got.push(i))
  |> ignore
  for _ in 0..<4 {
    step()
  }
  part.dispose()
  assert_eq(video.log[3:], ["open b.mp4 8192 false", "ask 0", "close"])
  let late = []
  d.video_stills(root.scope(), video.port(), "c.mp4", [0, 1], (_, s) => {
    late.push(seen(s))
  })
  |> ignore
  for _ in 0..<4 {
    step()
  }
  now += 30000
  for _ in 0..<6 {
    step()
  }
  assert_eq(late, ["Media unavailable", "Media unavailable"])
  assert_eq(video.log.last(), Some("close"))
  assert_eq(got, [0])
}

///|
test "stills of a refused address and of no times" {
  let (d, root) = watch_fx()
  let video : FakeVideo = { log: [], answer: None, }
  let got = []
  let run = (src, times) => {
    d.video_stills(root.scope(), video.port(), src, times, (_, s) => {
      got.push(seen(s))
    })
    |> ignore
  }
  run("http://example.test/a.mp4", [0])
  run("a.mp4", [])
  assert_eq(got, [])
  for i in 1..<5 {
    watch_frame(d, i.to_uint64() * 20)
  }
  assert_eq(got, ["Media could not be loaded"])
  assert_eq(video.log, [])
  assert_false(d.needs_frame())
}
