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
test "at most four videos are open, and a waiting one starts its own time" {
  let (d, root) = watch_fx()
  let log = []
  let ready : Array[String] = []
  let port : @signal.StillPort = {
    base: Page,
    open: (_, src, _, _) => {
      log.push("+" + src)
      Some({
        ask: _ => (),
        poll: () => if ready.contains(src) { Some(still(0)) } else { None },
        close: () => log.push("-" + src),
      })
    },
  }
  let got = []
  let mut now = 0UL
  let step = () => {
    for _ in 0..<5 {
      now += 20
      watch_frame(d, now)
    }
  }
  let cancels = ["1", "2", "3", "4", "5", "6", "7"].map(src => {
    d.video_stills(root.scope(), port, src, [0], (_, s) => {
      got.push(src + " " + seen(s))
    })
  })
  step()
  assert_eq(log, ["+1", "+2", "+3", "+4"])
  now += 20000
  // One that is cancelled while it waits takes no turn.
  cancels[4]()
  ready.push("2")
  step()
  step()
  assert_eq(log[4:], ["-2", "+6"])
  now += 15000
  step()
  step()
  let late = "Media unavailable"
  assert_eq(got, ["2 0", "1 \{late}", "3 \{late}", "4 \{late}"])
  assert_eq(log[6:], ["-1", "-3", "-4", "+7"])
  root.scope().dispose()
  assert_eq(log[10:], ["-7", "-6"])
}

///|
test "a port that ends the scope while it opens leaves nothing open" {
  let (d, root) = watch_fx()
  let log = []
  let part = root.scope().child()
  d.video_stills(
    part,
    {
      base: Page,
      open: (_, _, _, _) => {
        part.dispose()
        Some({
          ask: _ => log.push("ask"),
          poll: () => Some(still(0)),
          close: () => log.push("close"),
        })
      },
    },
    "a.mp4",
    [0],
    (_, _) => log.push("answer"),
  )
  |> ignore
  for i in 1..<6 {
    watch_frame(d, i.to_uint64() * 20)
  }
  assert_eq(log, ["close"])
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
