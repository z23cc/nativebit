///|
test "an empty panel never registers and only its latest playing owner handles keys" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let log = []
  let key = Ref(-64.0)
  let panel = @sound.Panel::new(sc, {
    send: (mode, title, artist, png, mask, _, _, _) => {
      log.push((mode, title, artist, mask, png.length()))
      if mode != 1 {
        key.val = -64.0
      }
      mask | 448
    },
    poll: () => {
      let k = key.val
      key.val = -64.0
      k
    },
  })
  let a = @sound.Audio::new(sc)
  let b = @sound.Audio::new(sc)
  a.simulate_track(10)
  b.simulate_track(10)
  let w = @signal.MediaWish::new("file.wav", paused=false)
  assert_true(panel.publish(Track(a), "", "", []) is Err(NotReady))
  assert_true(panel.step() is None)
  assert_eq(log.length(), 0)
  let keys : Array[(@sound.MediaKey, (Double) -> Bool)] = [
    (
      Play,
      _ => {
        a.set_track(w)
        true
      },
    ),
    (
      Pause,
      _ => {
        a.set_track({ ..w, paused: true, })
        true
      },
    ),
    (
      Seek,
      t => {
        a.track().seek(t) |> ignore
        true
      },
    ),
    (Previous, _ => false),
  ]
  a.set_track(w)
  a.step()
  assert_true(panel.step() is None)
  assert_eq(log.length(), 0)
  let art = @vector.Bitmap::new(16, 16)
  assert_true(panel.publish(Track(a), "A", "Test", keys, cover=art) is Ok(_))
  assert_eq(log[0], (2, "A", "Test", 42, art.png().length()))
  assert_eq(panel.capabilities(), 448 | 42)
  key.val = -16
  assert_eq(panel.step(), Some(false))
  key.val = -8
  assert_eq(panel.step(), Some(false))
  key.val = 1.25
  assert_eq(panel.step(), Some(true))
  a.step()
  assert_eq(a.track().state().time, 1.25)
  key.val = -2
  assert_eq(panel.step(), Some(true))
  assert_eq(panel.capabilities(), 448 | 41)
  b.set_track(w)
  b.step()
  key.val = -1
  assert_true(panel.publish(Track(b), "B", "", [(Stop, _ => true)]) is Ok(_))
  assert_eq(panel.step(), None)
  assert_eq(panel.capabilities(), 448 | 4)
  a.set_track(w)
  ignore(panel.step())
  assert_true(panel.publish(Track(b), "B2", "", [(Stop, _ => true)]) is Ok(_))
  assert_eq(panel.capabilities(), 448 | 42)
  ignore(panel.step())
  assert_eq(panel.capabilities(), 448 | 42)
  a.set_track({ ..w, src: "other.wav", })
  ignore(panel.step())
  assert_eq(panel.capabilities(), 448 | 4)
  key.val = -4
  assert_eq(panel.step(), Some(true))
  assert_eq(panel.capabilities(), 0)
  assert_eq(log.last(), Some((0, "", "", 0, 0)))
  sc.dispose()
  assert_true(panel.publish(Track(b), "B", "", []) is Err(Closed))
}

///|
test "a stopped voice gives the panel back and a reused slot cannot own it" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let a = @sound.Audio::new(sc)
  let owner = Ref("")
  let panel = @sound.Panel::new(sc, {
    send: (_, t, _, _, k, _, _, _) => {
      owner.val = t
      k | 64
    },
    poll: () => -64.0,
  })
  let clip = load_clip(a, wav(16))
  let v = clip.play(looping=true).unwrap()
  assert_true(
    panel.publish(Voice(v), "X", "", [], cover=@vector.Bitmap::new(513, 1))
    is Err(Limit),
  )
  assert_true(panel.publish(Voice(v), "X", "", [(Seek, _ => true)]) is Ok(_))
  assert_eq(panel.capabilities(), 64)
  let y = clip.play().unwrap()
  assert_true(panel.publish(Voice(y), "Y", "", []) is Ok(_))
  assert_eq(owner.val, "Y")
  y.stop()
  let _ = clip.play()
  ignore(panel.step())
  assert_eq(owner.val, "X")
  sc.dispose()
  assert_eq(owner.val, "")
}

///|
test "an unsupported panel reports the missing capability and holds no source" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let a = @sound.Audio::new(sc)
  let panel = @sound.Panel::new(sc, {
    send: (_, _, _, _, _, _, _, _) => 0,
    poll: () => abort("no keys"),
  })
  a.set_track(@signal.MediaWish::new("x", paused=false))
  assert_true(panel.publish(Track(a), "x", "", []) is Err(Unsupported))
  assert_true(panel.step() is None)
  assert_eq(panel.capabilities(), 0)
  sc.dispose()
}

///|
test "ten seconds need only two corrections, seek once and pause keeps one cover and queue" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let now = Ref(0UL)
  let audio = @sound.Audio::new(sc, now_ns=() => now.val)
  audio.simulate_track(60)
  let wish = @signal.MediaWish::new("a", paused=false)
  audio.set_track(wish)
  audio.step()
  let modes = []
  let key = Ref(-64.0)
  let panel = @sound.Panel::new(sc, {
    send: (mode, _, _, b, k, _, _, _) => {
      modes.push((mode, b.length() > 0))
      k | 64
    },
    poll: () => {
      let v = key.val
      key.val = -64
      v
    },
  })
  let run = paused => {
    audio.set_track({ ..wish, paused, })
    true
  }
  assert_true(
    panel.publish(
      Track(audio),
      "a",
      "",
      [(Play, _ => run(false)), (Pause, _ => run(true))],
      cover=@vector.Bitmap::new(2, 2),
    )
    is Ok(_),
  )
  for i in 1..<=600 {
    now.val = i.to_uint64() * 1000000000UL / 60UL
    audio.step()
    ignore(panel.step())
  }
  assert_eq(modes, [(2, true), (1, false), (1, false)])
  ignore(audio.track().seek(23))
  audio.step()
  ignore(panel.step())
  ignore(panel.step())
  assert_eq(modes.length(), 4)
  key.val = -2
  assert_eq(panel.step(), Some(true))
  key.val = -1
  assert_eq(panel.step(), Some(true))
  assert_eq(modes, [
    (2, true),
    (1, false),
    (1, false),
    (1, false),
    (1, false),
    (1, false),
  ])
  sc.dispose()
}
