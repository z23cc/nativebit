///|
fn settle(driver : @signal.SceneDriver) -> Unit raise {
  let shaper = @engine.DeterministicMetricsShaper::new()
  for _ in 0..<6 {
    let out = driver.frame_ext(shaper, viewport_w=600, viewport_h=320)
    assert_true(out is (Staged(_) | Unchanged))
    if !driver.needs_frame() && !driver.ext_needs_frame() {
      return
    }
  }
  fail("timeline did not settle")
}

///|
test "live changes, release only, refusal, escape and alt" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver
    .mount_root(1UL, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(600)).with_h(Pt(320)),
      direction: Column,
    })
    .unwrap()
  let sc = root.scope()
  let ui = @widgets.Ui::new(driver, sc)
  let t = Track::new(1UL, "Video")
  let c = Clip::new(7UL, 1UL, "Scene", 10L, 50L)
  let source = sc.signal(Document::new([t], [c], length=1000L))
  let edits = []
  let head = sc.signal(72L)
  let mut reads = 0
  let node = timeline(
    ui,
    sc,
    root,
    2UL,
    () => source.get(),
    playhead=() => head.get(),
    on_seek=f => head.set(f),
    on_edit=e => {
      edits.push(e)
      Some("No")
    },
    selection=() => {
      reads += 1
      [7UL]
    },
  )
  settle(driver)
  let before = reads
  head.set(71L)
  settle(driver)
  assert_eq(reads, before)
  driver.push_pointer(170, 50, Down)
  driver.push_pointer(190, 50, Move)
  settle(driver)
  assert_eq(edits.length(), 0)
  source.set(Document::new([t], [{ ..c, name: "Renamed", }], length=1000L))
  settle(driver)
  driver.push_pointer(190, 50, Up, mods=@engine.mod_alt)
  settle(driver)
  assert_eq(edits.length(), 1)
  assert_eq(edits[0].changes[0].after.start, 20L)
  assert_eq(edits[0].changes[0].before.name, "Renamed")
  assert_true(source.peek().clip(7UL) is Some({ start: 10L, .. }))
  driver.push_pointer(170, 50, Down)
  driver.push_pointer(190, 50, Move)
  driver.push_key(@signal.KeyInput::key(@engine.vk_escape), target=node.id())
  |> ignore
  driver.push_pointer(190, 50, Up)
  settle(driver)
  assert_eq(edits.length(), 1)
  driver.push_pointer(170, 50, Down)
  source.set(Document::new([t], [{ ..c, start: 11L, }], length=1000L))
  driver.push_pointer(190, 50, Up)
  settle(driver)
  assert_eq(edits.length(), 1)
  driver.push_key(
    @signal.KeyInput::key(@engine.vk_right, mods=@engine.mod_alt),
    target=node.id(),
  )
  |> ignore
  settle(driver)
  assert_eq(edits.length(), 2)
  assert_eq(edits[1].changes[0].after.start, 12L)
}

///|
test "dense query, exact hit and contrast" {
  let tracks = Array::makei(100, i => Track::new(i.to_uint64(), "Lane"))
  let clips = Array::makei(50000, i => {
    Clip::new(
      i.to_uint64(),
      (i / 500).to_uint64(),
      "",
      (i % 500).to_int64() * 2L,
      1L,
    )
  })
  let d = Document::new(tracks, clips)
  let m = Mapping::new(800, 200, scale=0.01)
  let mut visits = 0
  m.visible(d.lanes[1], 0L, 0, (_, _, _) => visits += 1)
  assert_true(visits <= 11)
  assert_true(d.hit(m, 0.425, 45) is Some({ key: 521UL, .. }))
  let next = d.apply(d.plan([521UL], Move(0), 1L))
  assert_true(physical_equal(next.lanes[0].items, d.lanes[0].items))
  for p in [@widgets.Palette::light(), @widgets.Palette::dark()] {
    for
      t in [
        tracks[0],
        { ..tracks[0], muted: true, },
        { ..tracks[0], locked: true, },
      ] {
      for selected in [false, true] {
        let (bg, fg) = clip_colors(p, t, false, selected)
        assert_true(@widgets.contrast_ratio(bg, fg) >= 4.5)
      }
    }
  }
}

///|
test "overlap query skips expired clips and picks the top interval" {
  let t = Track::new(1UL, "A", overlap=true)
  let clips = Array::makei(100, i => {
    Clip::new(
      i.to_uint64(),
      1UL,
      "",
      i.to_int64() * 10L,
      if i == 0 {
        2000L
      } else {
        3L
      },
    )
  })
  let d = Document::new([t], clips)
  let m = Mapping::new(10, 100, origin=800L)
  let found = []
  m.visible(d.lanes[0], 0L, 0, (c, _, _) => found.push(c.key))
  assert_true(found == [0UL, 80UL])
  assert_true(d.hit(m, 1, 20) is Some({ key: 80UL, .. }))
  assert_true(d.hit(m, 9, 20) is Some({ key: 0UL, .. }))
}

///|
test "wheel and keyboard use the current viewport and app selection" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver
    .mount_root(1UL, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(600)).with_h(Pt(320)),
      direction: Column,
    })
    .unwrap()
  let sc = root.scope()
  let ui = @widgets.Ui::new(driver, sc)
  let tracks = Array::makei(12, i => Track::new(i.to_uint64(), "Lane"))
  let clips = Array::makei(12, i => {
    Clip::new(i.to_uint64(), i.to_uint64(), "a", 5L, 100L)
  })
  let doc = Document::new(tracks, clips, length=2000L)
  let picks = sc.signal([])
  let head = sc.signal(0L)
  let edits = []
  let node = timeline(
    ui,
    sc,
    root,
    2UL,
    () => doc,
    selection=() => picks.get(),
    on_selection=ks => picks.set(ks),
    playhead=() => head.get(),
    on_seek=f => head.set(f),
    on_edit=e => {
      edits.push(e)
      None
    },
  )
  settle(driver)
  assert_true(driver.push_scroll(200, 50, 0, 44))
  settle(driver)
  driver.push_pointer(170, 50, Down)
  driver.push_pointer(170, 50, Up)
  settle(driver)
  assert_true(picks.peek() == [1UL])
  driver.push_key(@signal.KeyInput::chord(0U, ']'), target=node.id()) |> ignore
  driver.push_key(
    @signal.KeyInput::key(@engine.vk_left, mods=@engine.mod_shift),
    target=node.id(),
  )
  |> ignore
  settle(driver)
  assert_eq(edits.length(), 1)
  assert_eq(edits[0].changes[0].after.length, 70L)
  assert_true(driver.push_scroll(316, 50, 0, -50, mods=@engine.mod_ctrl))
  settle(driver)
  driver.push_pointer(316, 16, Down)
  driver.push_pointer(316, 16, Up)
  settle(driver)
  assert_eq(head.peek(), 100L)
}
