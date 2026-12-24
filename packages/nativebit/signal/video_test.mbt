///|
priv struct PlayerProbe {
  d : @signal.SceneDriver
  pixels : @engine.MockPixelPort
  scope : @signal.Scope
  node : @signal.NodeHandle
  wish : @signal.Signal[@signal.MediaWish]
  video : @signal.Media
  sample : Ref[@signal.MediaSample]
  controls : Array[(Bool, Double, Double)]
  seeks : Array[(Int32, Double)]
  polls : Ref[Int32]
  writes : Ref[Int32]
  busy : Ref[Bool]
  missing_device : Ref[Bool]
  closes : Ref[Int32]
  sources : Array[String]
}

///|
fn player_probe(
  clipped~ : Bool = false,
  base~ : @signal.MediaBase = Desktop("/app"),
) -> PlayerProbe {
  let (d, root, pixels) = canvas_window()
  let scope = root.scope().child()
  let node = image_box(d, scope, 2UL)
  if clipped {
    let parent = picture_scroller(d, root)
    node.bind_layout(() => { ..canvas_box(40.0, 20.0), flex_shrink: 0.0, })
    parent.append(node) |> ignore
  } else {
    root.append(node) |> ignore
  }
  let wish = scope.signal(@signal.MediaWish::new("/one.mp4", paused=false))
  let sample = Ref(@signal.MediaSample::{
    generation: 1,
    width: 8,
    height: 4,
    time: 0.0,
    duration: 10.0,
    buffering: false,
    network_wait: false,
    ended: false,
    completed: 0,
    picture: New,
    error: None,
  })
  let previous = Ref(sample.val)
  let controls = []
  let seeks = []
  let polls = Ref(0)
  let writes = Ref(0)
  let busy = Ref(false)
  let missing_device = Ref(false)
  let closes = Ref(0)
  let sources = []
  let port : @signal.MediaPort = {
    base,
    open: (_, src, _) => {
      sources.push(src)
      if missing_device.val {
        return None
      }
      Some({
        control: (p, v, r) => controls.push((p, v, r)),
        seek: (n, t) => seeks.push((n, t)),
        changed: _ => previous.val != sample.val,
        sample: () => {
          previous.val = sample.val
          polls.val += 1
          sample.val
        },
        place: _ => {
          if busy.val {
            false
          } else {
            writes.val += 1
            true
          }
        },
        close: () => closes.val += 1,
      })
    },
  }
  d.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
  let video = d.bind_video(node, node, port, () => wish.get())
  let f = PlayerProbe::{
    d,
    pixels,
    scope,
    node,
    wish,
    video,
    sample,
    controls,
    seeks,
    polls,
    writes,
    busy,
    missing_device,
    closes,
    sources,
  }
  f.tick(1UL)
  f
}

///|
fn PlayerProbe::tick(f : PlayerProbe, ms : UInt64) -> Unit {
  f.d.set_frame_time(ms)
  canvas_frame(f.d) |> ignore
}

///|
fn PlayerProbe::idle(f : PlayerProbe) -> Unit raise {
  let count = f.polls.val
  let drawn = f.d.accepted_frames()
  f.d.set_frame_time(50000UL)
  assert_false(f.d.ext_needs_frame())
  assert_false(f.d.needs_frame())
  assert_eq(f.d.picture_wait_ms(-1), -1)
  assert_false(canvas_frame(f.d) is Staged(_))
  assert_eq(f.polls.val, count)
  assert_eq(f.d.accepted_frames(), drawn)
}

///|
test "player clock never writes the wish and only newest seek completes" {
  let f = player_probe()
  let original = f.wish.peek()
  f.sample.val = { ..f.sample.val, time: 3.25, }
  f.tick(301UL)
  assert_eq(f.video.state().time, 3.25)
  assert_eq(f.wish.peek(), original)
  f.video.seek(4.0) |> ignore
  f.tick(400UL)
  let n = f.video.seek(18.0)
  f.sample.val = { ..f.sample.val, completed: n - 1, time: 4.0, }
  let writes = f.writes.val
  f.tick(500UL)
  assert_eq(f.video.state().completed, 0)
  assert_eq(f.writes.val, writes)
  assert_eq(f.seeks, [(1, 4.0), (2, 10.0)])
  f.sample.val = { ..f.sample.val, completed: n, time: 10.0, }
  f.tick(600UL)
  assert_eq(f.video.state().completed, n)
  assert_eq(f.video.state().time, 10.0)
}

///|
test "old generations cannot report or write after replacement and teardown" {
  let f = player_probe()
  let writes = f.writes.val
  f.wish.set({ ..f.wish.peek(), src: "/two.mp4", })
  f.sample.val = { ..f.sample.val, error: Some(Network), }
  f.tick(100UL)
  assert_eq(f.closes.val, 1)
  assert_eq(f.writes.val, writes)
  assert_true(f.video.state().error is None)
  f.d.set_surface_host(None)
  assert_eq(f.closes.val, 2)
  f.scope.dispose()
  assert_eq(f.closes.val, 2)
  assert_eq(f.writes.val, writes)
}

///|
test "paused and ended players settle with no wake or redraw" {
  let f = player_probe()
  f.wish.set({ ..f.wish.peek(), paused: true, })
  f.tick(50UL)
  f.idle()
  let g = player_probe()
  g.sample.val = { ..g.sample.val, ended: true, }
  g.tick(350UL)
  assert_eq(g.video.state().ends, 1)
  g.idle()
}

///|
test "a pause or seek frame survives exhausted slots until the fence releases" {
  let f = player_probe()
  let before = f.writes.val
  f.busy.val = true
  f.tick(100UL)
  f.wish.set({ ..f.wish.peek(), paused: true, })
  f.tick(200UL)
  assert_eq(f.writes.val, before)
  f.busy.val = false
  f.tick(300UL)
  assert_eq(f.writes.val, before + 1)
  f.idle()
  f.busy.val = true
  let n = f.video.seek(6.0)
  f.sample.val = { ..f.sample.val, completed: n, time: 6.0, }
  f.tick(50100UL)
  assert_eq(f.video.state().completed, 0)
  f.busy.val = false
  f.tick(50200UL)
  assert_eq(f.video.state().completed, n)
  f.idle()
}

///|
test "hidden windows stop now and resume the latest wish once" {
  let f = player_probe()
  f.d.set_occluded(true)
  assert_false(f.controls.last().unwrap().0)
  f.wish.set({ ..f.wish.peek(), rate: 2.0, })
  f.wish.set({ ..f.wish.peek(), rate: 0.5, })
  f.d.set_occluded(false)
  f.tick(100UL)
  assert_eq(f.controls.last(), Some((true, 1.0, 0.5)))
  assert_true(f.seeks.is_empty())
  f.node.bind_layout(() => canvas_box(0.0, 0.0))
  f.tick(200UL)
  assert_false(f.controls.last().unwrap().0)
  f.idle()
}

///|
test "failures are stable, distinguishable and have nonempty fallback text" {
  for
    e in [
      @signal.MediaError::UnsupportedFormat,
      LoadFailed,
      Network,
      AutoplayBlocked,
      MissingDecoder,
      NoAudioDevice,
    ] {
    let f = player_probe()
    f.sample.val = { ..f.sample.val, error: Some(e), }
    f.tick(40UL)
    assert_eq(f.video.state().error, Some(e))
    assert_false(e.message().is_empty())
    f.idle()
  }
}

///|
test "audio commands need no decoded frame and disposal stops audio immediately" {
  let f = player_probe()
  f.sample.val = { ..f.sample.val, picture: Same, }
  f.wish.set({ ..f.wish.peek(), muted: true, })
  f.tick(300UL)
  assert_eq(f.controls.last(), Some((true, 0.0, 1.0)))
  f.wish.set({ ..f.wish.peek(), muted: false, volume: 0.25, })
  f.tick(400UL)
  assert_eq(f.controls.last(), Some((true, 0.25, 1.0)))
  f.scope.dispose()
  assert_eq(f.closes.val, 1)
  assert_false(f.controls.last().unwrap().0)
}

///|
test "repeat seeks the player once and resumes without emitting a user completion" {
  let f = player_probe()
  f.wish.set({ ..f.wish.peek(), repeat: true, })
  f.sample.val = { ..f.sample.val, ended: true, time: 10.0, }
  f.tick(300UL)
  assert_eq(f.video.state().ends, 1)
  assert_false(f.controls.last().unwrap().0)
  f.sample.val = { ..f.sample.val, ended: false, time: 0.0, completed: -1, }
  f.tick(350UL)
  assert_eq(f.seeks, [(-1, 0.0)])
  f.sample.val = { ..f.sample.val, ended: true, time: 10.0, }
  f.tick(700UL)
  let writes = f.writes.val
  f.tick(710UL)
  assert_eq(f.writes.val, writes)
  assert_eq(f.seeks, [(-1, 0.0), (-2, 0.0)])
  f.sample.val = { ..f.sample.val, ended: false, time: 0.0, completed: -2, }
  f.tick(750UL)
  assert_eq(f.video.state().ends, 2)
  assert_eq(f.video.state().completed, 0)
  assert_true(f.controls.last().unwrap().0)
}

///|
test "seeking out of the ended state restores the requested playback" {
  let f = player_probe()
  f.sample.val = { ..f.sample.val, ended: true, time: 10.0, }
  f.tick(300UL)
  let n = f.video.seek(0.0)
  f.sample.val = { ..f.sample.val, ended: false, time: 0.0, completed: n, }
  f.tick(350UL)
  assert_true(f.controls.last().unwrap().0)
  assert_false(f.video.state().ended)
  assert_true(f.d.ext_needs_frame())
}

///|
test "a scrolled out video with a nonempty box never opens a player" {
  let f = player_probe(clipped=true)
  f.idle()
  assert_eq(f.polls.val, 0)
  assert_true(f.controls.is_empty())
}

///|
test "a seek with no response expires and stops polling" {
  let f = player_probe()
  f.wish.set({ ..f.wish.peek(), paused: true, })
  f.video.seek(1.0) |> ignore
  f.sample.val = { ..f.sample.val, picture: Same, completed: 0, }
  f.tick(100UL)
  f.tick(10099UL)
  assert_true(f.video.state().error is None)
  f.tick(10100UL)
  assert_eq(f.video.state().error, Some(MissingDecoder))
  assert_eq(f.video.state().completed, 0)
  assert_eq(f.closes.val, 1)
  f.idle()
}

///|
test "metadata makes progress but a moving clock alone cannot replace a first frame" {
  let f = player_probe()
  f.wish.set({ ..f.wish.peek(), src: "/two.mp4", })
  f.sample.val = {
    ..f.sample.val,
    generation: 2,
    picture: Same,
    duration: 0.0,
  }
  f.tick(100UL)
  f.sample.val = { ..f.sample.val, duration: 120.0, }
  f.tick(9100UL)
  f.sample.val = { ..f.sample.val, time: 8.0, }
  f.tick(18100UL)
  assert_true(f.video.state().error is None)
  f.sample.val = { ..f.sample.val, time: 9.0, }
  f.tick(19100UL)
  assert_eq(f.video.state().error, Some(MissingDecoder))
  f.idle()
}

///|
test "a new seek and resuming from hidden each start a fresh wait" {
  let f = player_probe()
  f.sample.val = { ..f.sample.val, picture: Same, }
  f.video.seek(2.0) |> ignore
  f.tick(100UL)
  let n = f.video.seek(3.0)
  f.tick(9800UL)
  f.tick(19000UL)
  f.d.set_occluded(true)
  f.d.set_occluded(false)
  f.tick(100000UL)
  assert_true(f.video.state().error is None)
  f.sample.val = { ..f.sample.val, picture: New, completed: n, }
  f.tick(109000UL)
  assert_eq(f.video.state().completed, n)
}

///|
test "a network wait allows sixty seconds and expires as a network error" {
  let f = player_probe()
  f.wish.set({ ..f.wish.peek(), src: "https://example.test/slow.mp4", })
  f.sample.val = {
    ..f.sample.val,
    generation: 2,
    picture: Same,
    buffering: true,
    network_wait: true,
  }
  f.tick(100UL)
  f.tick(60099UL)
  assert_true(f.video.state().buffering)
  assert_true(f.video.state().error is None)
  f.tick(60100UL)
  assert_eq(f.video.state().error, Some(Network))
  f.idle()
}

///|
test "paused seek reports waiting and settles with a reused picture or sound alone" {
  for width in [8, 0] {
    let f = player_probe()
    let written = f.writes.val
    f.wish.set({ ..f.wish.peek(), paused: true, })
    let n = f.video.seek(2.0)
    f.sample.val = {
      ..f.sample.val,
      picture: if width == 0 {
        NoPicture
      } else {
        Same
      },
      width,
    }
    f.tick(200UL)
    assert_true(f.video.state().buffering)
    assert_false(f.d.ext_needs_frame())
    f.sample.val = { ..f.sample.val, time: 2.0, completed: n, }
    f.tick(400UL)
    assert_eq(f.video.state().completed, n)
    assert_eq(f.video.state().width, width)
    assert_false(f.video.state().buffering)
    assert_eq(f.writes.val, written)
    f.idle()
  }
}

///|
test "paused at a repeat boundary reports only one end" {
  let f = player_probe()
  f.wish.set({ ..f.wish.peek(), paused: true, repeat: true, })
  f.sample.val = { ..f.sample.val, ended: true, time: 10.0, }
  f.tick(50UL)
  assert_eq(f.video.state().ends, 1)
  f.wish.set({ ..f.wish.peek(), paused: false, })
  f.tick(60UL)
  assert_eq(f.video.state().ends, 1)
  f.tick(70UL)
  assert_eq(f.seeks, [(-1, 0.0)])
}

///|
test "hidden pause owes both the clock report and a busy final frame" {
  for busy in [false, true] {
    let f = player_probe()
    f.sample.val = { ..f.sample.val, time: 2.0, buffering: true, }
    f.tick(400UL)
    let writes = f.writes.val
    f.sample.val = { ..f.sample.val, time: 2.2, buffering: false, }
    if !busy {
      f.d.set_occluded(true)
    }
    f.wish.set({ ..f.wish.peek(), paused: true, })
    if busy {
      f.busy.val = true
      f.tick(450UL)
      f.d.set_occluded(true)
      f.busy.val = false
    }
    f.d.set_occluded(false)
    f.tick(510UL)
    assert_eq(f.video.state().time, 2.2)
    assert_false(f.video.state().buffering)
    assert_eq(f.writes.val, writes + 1)
    f.idle()
  }
}

///|
test "lost device reopens the player at its last clock with a new generation" {
  for paused in [true, false] {
    let f = player_probe()
    f.wish.set({ ..f.wish.peek(), paused, })
    f.sample.val = { ..f.sample.val, time: 1.5, }
    f.tick(100UL)
    let writes = f.writes.val
    f.pixels.lose_device()
    assert_true(f.d.ext_needs_frame())
    f.tick(200UL)
    assert_eq(f.closes.val, 1)
    assert_eq(f.writes.val, writes)
    let (ticket, time) = f.seeks.last().unwrap()
    assert_eq(time, 1.5)
    f.sample.val = { ..f.sample.val, generation: 2, completed: ticket, }
    f.tick(210UL)
    assert_eq(f.pixels.live_count(), 1)
    assert_eq(f.writes.val, writes + 1)
    assert_eq(f.video.state().completed, 0)
    assert_eq(f.controls.last().unwrap().0, !paused)
    if paused {
      f.idle()
    }
  }
}

///|
test "refuse remote shares and device paths before opening a player" {
  for
    src in [
      "\\\\host\\share\\clip.mp4", "//host/share/clip.mp4", "file://host/clip.mp4",
      "\\\\?\\C:\\clip.mp4", "\\\\.\\pipe\\x", "/\\host/share", "http://test/video",
      "C:relative", "https:///missing-host", "a\u0000b",
    ] {
    let f = player_probe()
    f.wish.set({ ..f.wish.peek(), src, })
    f.tick(30UL)
    assert_eq(f.sources, ["/one.mp4"])
    assert_true(f.video.state().error is Some(_))
  }
}

///|
test "canonicalize HTTPS without changing the path" {
  let f = player_probe()
  f.wish.set({ ..f.wish.peek(), src: "HTTPS://example.test/Clip.mp4?A=B", })
  f.tick(30UL)
  assert_eq(f.sources.last(), Some("https://example.test/Clip.mp4?A=B"))
}

///|
test "paused is a state and only numbered retry reopens a failed generation" {
  let f = player_probe()
  f.sample.val = { ..f.sample.val, error: Some(AutoplayBlocked), }
  f.tick(30UL)
  f.wish.set({ ..f.wish.peek(), paused: true, })
  f.tick(50UL)
  f.wish.set({ ..f.wish.peek(), paused: false, })
  f.tick(60UL)
  assert_eq(f.sources.length(), 1)
  assert_eq(f.video.state().error, Some(AutoplayBlocked))
  assert_eq(f.video.retry(), 1)
  assert_eq(f.video.retry(), 2)
  f.sample.val = { ..f.sample.val, generation: 2, error: None, }
  f.tick(70UL)
  assert_eq(f.sources.length(), 2)
  assert_true(f.video.state().error is None)
}

///|
test "unrelated edits cannot poll a paused player waiting on the network" {
  let f = player_probe()
  f.wish.set({ ..f.wish.peek(), paused: true, })
  f.video.seek(2.0) |> ignore
  f.sample.val = {
    ..f.sample.val,
    network_wait: true,
    buffering: true,
    picture: Same,
  }
  f.tick(40UL)
  let polls = f.polls.val
  for i in 1..<50 {
    f.d.scene().mark_dirty(@engine.dirty_paint)
    f.tick(40UL + i.to_uint64() * 16UL)
  }
  assert_eq(f.polls.val, polls)
  f.tick(60040UL)
  assert_eq(f.video.state().error, Some(Network))
}

///|
test "page video forwards blob and inline video sources only" {
  let f = player_probe(base=Page)
  for src in ["blob:https://example.test/clip", "data:video/mp4;base64,AAAA"] {
    f.wish.set({ ..f.wish.peek(), src, })
    f.tick(40UL + f.sources.length().to_uint64())
    assert_eq(f.sources.last(), Some(src))
  }
  f.wish.set({ ..f.wish.peek(), src: "data:text/html,hello", })
  f.tick(50UL)
  assert_true(f.video.state().error is Some(_))
}

///|
test "source base is resolved before the desktop backend is called" {
  let f = player_probe(base=Desktop("C:\\app"))
  for src in ["clips/a.mp4", "D:\\clips\\a.mp4"] {
    f.wish.set({ ..f.wish.peek(), src, })
    f.tick(40UL + f.sources.length().to_uint64())
  }
  assert_eq(f.sources, ["C:/app/clips/a.mp4", "D:/clips/a.mp4"])
}

///|
test "the Windows device is absent until the lost frame is submitted" {
  let f = player_probe()
  f.pixels.lose_device()
  f.missing_device.val = true
  f.tick(100UL)
  assert_true(f.video.state().error is None)
  assert_true(f.d.ext_needs_frame())
  f.missing_device.val = false
  f.pixels.lose_device()
  f.sample.val = { ..f.sample.val, generation: 2, }
  f.tick(150UL)
  f.sample.val = { ..f.sample.val, completed: f.seeks.last().unwrap().0, }
  f.tick(200UL)
  assert_eq(f.pixels.live_count(), 1)
}
