///|
priv struct Probe {
  root : @signal.Scope
  audio : @sound.Audio
  tick : () -> Unit
  sample : Ref[@signal.MediaSample]
  holds : Ref[Int32]
  closes : Ref[Int32]
  volume : Ref[Double]
  seeks : Array[(Int32, Double)]
  stop : () -> Unit
}

///|
fn probe() -> Probe {
  let graph = @signal.Graph::new()
  let root = @signal.Scope::root(graph)
  let holds = Ref(0)
  let closes = Ref(0)
  let volume = Ref(0.0)
  let seeks = []
  let sample = Ref(@signal.MediaSample::{
    generation: 0,
    width: 0,
    height: 0,
    picture: NoPicture,
    time: 0.0,
    duration: 60.0,
    completed: 0,
    network_wait: false,
    buffering: false,
    ended: false,
    error: None,
  })
  let audio = @sound.Audio::new(
    root,
    port=@sound.Port::new(() => abort("unexpected alert")),
  )
  let port : @signal.MediaPort = {
    base: Desktop("/app"),
    open: (_, _, gen) => {
      sample.val = {
        ..sample.val,
        generation: gen,
        error: None,
        ended: false,
        time: 0.0,
      }
      Some({
        control: (p, v, _) => volume.val = if p { v } else { 0.0 },
        seek: (n, t) => seeks.push((n, t)),
        sample: () => sample.val,
        place: _ => abort("track requested a picture"),
        changed: _ => true,
        close: () => closes.val += 1,
      })
    },
  }
  let now = Ref(0UL)
  let (drain, stop) = audio.attach_track(port, 1L, now_ns=() => now.val, hold=() => {
    holds.val += 1
    () => holds.val -= 1
  })
  let tick = () => {
    now.val += 250000000UL
    graph.flush() |> ignore
    drain()
    graph.flush() |> ignore
  }
  { root, audio, holds, closes, volume, seeks, sample, tick, stop, }
}

///|
test "track survives its starting window and holds only starting or running playback" {
  let p = probe()
  let window = p.root.child()
  let w = @signal.MediaWish::new("one.mp3", paused=false, volume=0.75, rate=1.5)
  p.audio.set_track(w)
  (p.tick)()
  window.dispose()
  assert_eq(p.holds.val, 1)
  assert_eq(p.volume.val, 0.75)
  p.audio.mute(true)
  assert_eq(p.volume.val, 0.0)
  p.sample.val = { ..p.sample.val, time: 1.0, }
  (p.tick)()
  assert_eq(p.audio.track().state().time, 1.0)
  p.audio.mute(false)
  assert_eq(p.volume.val, 0.75)
  p.audio.set_track({ ..w, paused: true, })
  (p.tick)()
  assert_eq(p.holds.val, 0)
  let n = p.audio.track().seek(12.0)
  (p.tick)()
  assert_true(p.seeks == [(n, 12.0)])
  assert_eq(p.holds.val, 0)
  p.sample.val = { ..p.sample.val, time: 12.0, completed: n, }
  (p.tick)()
  assert_eq(p.audio.track().state().completed, n)
  p.audio.set_track(w)
  (p.tick)()
  p.sample.val = { ..p.sample.val, ended: true, time: 60.0, }
  (p.tick)()
  (p.tick)()
  assert_eq(p.audio.track().state().ends, 1)
  assert_true(p.audio.track().state().ended)
  assert_eq(p.holds.val, 0)
  p.root.dispose()
  (p.stop)()
  assert_eq(p.closes.val, 1)
}

///|
test "track loops without releasing, ignores stale samples and releases on error or detach" {
  let p = probe()
  let w = @signal.MediaWish::new(
    "https://example.org/t",
    paused=false,
    repeat=true,
  )
  p.audio.set_track(w)
  (p.tick)()
  let gen = p.sample.val.generation
  p.sample.val = { ..p.sample.val, ended: true, }
  (p.tick)()
  assert_eq(p.holds.val, 1)
  assert_eq(p.audio.track().state().ends, 1)
  (p.tick)()
  assert_true(p.seeks == [(-1, 0.0)])
  p.audio.set_track({ ..w, src: "other.wav", })
  (p.tick)()
  assert_eq(p.closes.val, 1)
  let cur = p.sample.val
  p.sample.val = { ..cur, generation: gen, error: Some(Network), }
  (p.tick)()
  assert_true(p.audio.track().state().error is None)
  p.sample.val = { ..cur, error: Some(Network), }
  (p.tick)()
  assert_true(p.audio.track().state().error is Some(Network))
  assert_eq(p.holds.val, 0)
  p.audio.track().retry() |> ignore
  (p.tick)()
  assert_eq(p.holds.val, 1)
  (p.stop)()
  (p.tick)()
  assert_eq(p.holds.val, 0)
  assert_eq(p.closes.val, 3)
  p.root.dispose()
}

///|
test "track starts synchronously, simulated progress and seek replay without media or windows" {
  let root = @signal.Scope::root(@signal.Graph::new())
  defer root.dispose()
  let now = Ref(0UL)
  let log = []
  let audio = @sound.Audio::new(root, now_ns=() => now.val, record=e => {
    log.push(e)
  })
  audio.simulate_track(12.0)
  let run = (a : @sound.Audio) => {
    let w = @signal.MediaWish::new("memo.wav", paused=false, rate=1.5)
    a.set_track(w)
    now.val = 1000000000UL
    a.step()
    let time = a.track().state().time
    a.track().seek(12.0) |> ignore
    (time, a.track().state().ended)
  }
  assert_true(run(audio) == (1.5, true))
  now.val = 0UL
  let replay = @sound.Audio::replay(root, log, now_ns=() => now.val)
  assert_true(run(replay) == (1.5, true))
  assert_true(replay.replayed())
}

///|
test "locked track keeps its element and current wish through the gesture without a timeout" {
  let p = probe()
  let w = @signal.MediaWish::new("memo.wav", paused=false)
  p.audio.set_track(w)
  p.sample.val = { ..p.sample.val, error: Some(AutoplayBlocked), }
  for _ in 0..<55 {
    (p.tick)()
  }
  assert_true(p.audio.track().state().error is Some(AutoplayBlocked))
  assert_eq(p.holds.val, 0)
  assert_eq(p.closes.val, 0)
  p.sample.val = { ..p.sample.val, error: None, time: 0.1, }
  (p.tick)()
  assert_true(p.audio.track().state().error is None)
  assert_eq(p.audio.track().state().time, 0.1)
  p.root.dispose()
  assert_eq(p.closes.val, 1)
}
