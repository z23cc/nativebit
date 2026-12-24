///|
fn wav(
  n : Int32,
  hz~ : Int32 = 8000,
  channels~ : Int32 = 1,
  format~ : Int32 = 1,
  data? : Int32,
) -> Bytes {
  let bytes = n * channels * 2
  let a = [
    0x46464952,
    36 + bytes,
    0x45564157,
    0x20746d66,
    16,
    format | (channels << 16),
    hz,
    hz * channels * 2,
    (16 << 16) | (channels * 2),
    0x61746164,
    data.unwrap_or(bytes),
  ]
  Bytes::makei(44, i => (a[i / 4] >> (i % 4 * 8)).to_byte()) +
  Bytes::make(bytes, 0)
}

///|
fn load_clip(a : @sound.Audio, bytes : Bytes) -> @sound.Clip {
  let result = Ref(None)
  let _ = a.load(bytes, r => result.val = Some(r))
  a.step()
  guard result.val is Some(Ok(c)) else { abort("missing clip") }
  c
}

///|
test "PCM16 validates chunk bounds, channels and duration before upload" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let a = @sound.Audio::new(sc)
  let failures = []
  for
    b in [
      wav(0),
      wav(1, data=-1),
      wav(2, data=3),
      wav(3, format=17),
      wav(1, hz=7999),
      wav(1, hz=48001),
      wav(1, channels=3),
      wav(40001),
      Bytes::make(1048577, 0),
    ] {
    let _ = a.load(b, fn(r) { if r is Err(e) { failures.push(e) } })
  }
  assert_true(
    failures ==
    [
      Invalid,
      Invalid,
      Invalid,
      UnsupportedFormat,
      UnsupportedFormat,
      UnsupportedFormat,
      UnsupportedFormat,
      Limit,
      Limit,
    ],
  )
  let bytes = wav(240000, hz=48000, channels=2)
  let first = load_clip(a, bytes)
  for _ in 0..<3 {
    ignore(load_clip(a, bytes))
  }
  let _ = a.load(bytes, fn(r) { if r is Err(e) { failures.push(e) } })
  assert_eq(failures.length(), 10)
  assert_true(failures[9] is Limit)
  first.dispose()
  ignore(load_clip(a, bytes))
  sc.dispose()
}

///|
test "16 overlapping voices, reuse ignores stale stop and mute releases the bank" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let time = Ref(0UL)
  let a = @sound.Audio::new(sc, now_ns=() => time.val)
  let c = load_clip(a, wav(8000))
  assert_true(c.play(volume=0.0 / 0.0) is Err(Invalid))
  assert_true(c.play(rate=2.01) is Err(Invalid))
  guard c.play(rate=2.0) is Ok(first) else { fail("no voice") }
  for _ in 0..<15 {
    assert_true(c.play() is Ok(_))
  }
  assert_true(c.play() is Err(Busy))
  time.val = 500000000UL
  assert_true(c.play() is Ok(_))
  first.stop()
  assert_true(c.play() is Err(Busy))
  a.mute(true)
  assert_true(c.play() is Err(Muted))
  a.mute(false)
  for _ in 0..<16 {
    assert_true(c.play() is Ok(_))
  }
  c.dispose()
  c.dispose()
  assert_true(c.play() is Err(Closed))
  sc.dispose()
  assert_true(a.output() is Closed)
}

///|
test "a pending load can be cancelled or disposed and clip count stays bounded" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let a = @sound.Audio::new(sc)
  let b = wav(1)
  let errors = []
  let load = () => {
    a.load(b, fn(r) {
      if r is Err(e) {
        errors.push(e)
      } else {
        abort("cancelled")
      }
    })
  }
  let cancel = load()
  ignore(load())
  cancel()
  cancel()
  a.step()
  for _ in 0..<64 {
    ignore(load_clip(a, b))
  }
  ignore(load())
  assert_true(errors == [Busy, Limit])
  let other = @sound.Audio::new(sc)
  let _ = other.load(b, _ => abort("disposed"))
  sc.dispose()
  other.step()
}

///|
test "locked host and automatic recovery, first play after rest, route loss and replay" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let state : Ref[@sound.Output] = Ref(Locked)
  let playing = FixedArray::make(16, false)
  let loss = Ref(false)
  let closed = Ref(false)
  let host : @sound.ClipPort = {
    output: () => state.val,
    enable: () => (),
    decoded: () => Ok((8000, 8000, 1)),
    load: (_, _, _, _, _, _) => !(state.val is Warming),
    gain: (_, _) => (),
    play: (i, _, _) => {
      playing[i] = true
      state.val = Ready
      true
    },
    active: i => playing[i],
    stop: i => playing[i] = false,
    drop: _ => (),
    track: _ => (),
    unplug: () => {
      let p = loss.val
      loss.val = false
      p
    },
    close: () => closed.val = true,
  }
  let saved = []
  let a = @sound.Audio::new(
    sc,
    port=@sound.Port::new(() => Err(Unsupported), clips=() => host),
    record=e => saved.push(e),
  )
  state.val = Warming
  let refused = Ref(false)
  let _ = a.load(wav(1), r => refused.val = r is Err(Busy))
  assert_true(refused.val)
  state.val = Locked
  let c = load_clip(a, wav(1))
  assert_true(c.play() is Err(Locked))
  state.val = NoDevice
  assert_true(c.play() is Err(NoDevice))
  state.val = Resting
  assert_true(c.play() is Ok(_))
  assert_true(c.play() is Ok(_))
  assert_true(playing[0] && playing[1])
  // Device loss frees a slot before the silent clock predicts its end.
  playing[0] = false
  assert_true(c.play() is Ok(_))
  a.stop_all()
  let replay = @sound.Audio::replay(sc, saved, now_ns=() => 0UL)
  let r = load_clip(replay, wav(1))
  assert_true(r.play() is Err(Locked))
  assert_true(r.play() is Err(NoDevice))
  assert_true(r.play() is Ok(_))
  assert_true(r.play() is Ok(_))
  assert_true(r.play() is Ok(_))
  replay.stop_all()
  assert_true(replay.replayed())
  a.set_track(@signal.MediaWish::new("memo.wav", paused=false))
  loss.val = true
  a.step()
  assert_true(saved[saved.length() - 1].command is Track(_, true, _, _, _, _))
  sc.dispose()
  assert_true(closed.val)
}

///|
test "loops retain their slots and group volume adjusts only matching live voices" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  defer sc.dispose()
  let time = Ref(0UL)
  let a = @sound.Audio::new(sc, now_ns=() => time.val)
  let c = load_clip(a, wav(1))
  assert_true(c.play(pan=0.0 / 0.0) is Err(Invalid))
  assert_true(c.play(pan=1.01) is Err(Invalid))
  assert_true(a.set_group_volume(Music, -1) is Err(Invalid))
  for _ in 0..<16 {
    assert_true(c.play(looping=true) is Ok(_))
  }
  time.val = 60000000000UL
  assert_true(c.play() is Err(Busy))
  a.mute(true)
  a.mute(false)
  assert_true(c.play() is Ok(_))
  let gains = []
  let host : @sound.ClipPort = {
    output: () => Ready,
    enable: () => (),
    decoded: () => Ok((8000, 8000, 1)),
    load: (_, _, _, _, _, _) => true,
    play: (i, _, m) => {
      gains.push((i, m.volume))
      true
    },
    gain: (i, v) => gains.push((i, v)),
    active: _ => true,
    stop: _ => (),
    drop: _ => (),
    track: _ => (),
    unplug: () => false,
    close: () => (),
  }
  let b = @sound.Audio::new(
    sc,
    port=@sound.Port::new(() => Err(Unsupported), clips=() => host),
  )
  let clip = load_clip(b, wav(1))
  assert_true(clip.play(group=Music, volume=0.5, pan=-1, looping=true) is Ok(_))
  assert_true(clip.play() is Ok(_))
  assert_true(b.set_group_volume(Music, 0.5) is Ok(_))
  assert_true(clip.play(group=Music) is Ok(_))
  assert_eq(gains, [(0, 0.5), (1, 1.0), (0, 0.25), (2, 0.5)])
}

///|
test "compressed loads keep a single ticket, check decoded bounds and replay without host data" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  defer sc.dispose()
  let state : Ref[@sound.Output] = Ref(Warming)
  let answer = Ref(@sound.clip_metadata(4800, 96001))
  let dropped = []
  let host : @sound.ClipPort = {
    output: () => state.val,
    enable: () => (),
    load: (_, bytes, start, n, _, _) => start == -1 && n == bytes.length(),
    decoded: () => answer.val,
    play: (_, _, _) => true,
    gain: (_, _) => (),
    active: _ => false,
    stop: _ => (),
    drop: i => dropped.push(i),
    track: _ => (),
    unplug: () => false,
    close: () => (),
  }
  let log = []
  let a = @sound.Audio::new(
    sc,
    port=@sound.Port::new(() => Err(Unsupported), clips=() => host),
    record=e => log.push(e),
  )
  let data = b"fLaC"
  let cancel = a.load(data, _ => abort("late completion"))
  a.step()
  cancel()
  assert_eq(dropped, [1])
  state.val = Ready
  let checked = (app : @sound.Audio) => {
    let errors = []
    for status in [-1, -2, 0, 240001] {
      answer.val = @sound.clip_metadata(status, 96001)
      ignore(app.load(data, r => if r is Err(e) { errors.push(e) }))
      app.step()
    }
    assert_eq(errors, [UnsupportedFormat, Limit, Invalid, Limit])
    answer.val = @sound.clip_metadata(240000, 96001)
    for _ in 0..<4 {
      ignore(load_clip(app, data))
    }
    let _ = app.load(data, r => if r is Err(e) { errors.push(e) })
    app.step()
    assert_eq(errors.length(), 5)
    assert_true(errors[4] is Limit)
  }
  checked(a)
  let replay = @sound.Audio::replay(sc, log, now_ns=() => 0UL)
  // The cancelled request never reached the command log.
  checked(replay)
  assert_true(replay.replayed())
  let late = a.load(data, _ => abort("disposed decode"))
  sc.dispose()
  late()
  assert_eq(dropped, [1, 2, 3, 4, 5, 10])
}
