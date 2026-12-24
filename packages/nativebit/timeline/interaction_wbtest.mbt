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
        let (bg, fg) = clip_colors(p, t.color, t.muted, selected, false)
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

///|
fn active_option(driver : @signal.SceneDriver, label : String) -> Int32 raise {
  let b = driver.encode_ax_packet_v6(1U).unwrap()
  let word = (i : Int32) => {
    b[i].to_int() |
    (b[i + 1].to_int() << 8) |
    (b[i + 2].to_int() << 16) |
    (b[i + 3].to_int() << 24)
  }
  let mut id = None
  for i in 0..<word(16) {
    let r = 32 + 72 * i
    if word(r + 12) == 20 && (word(r + 56) & 1024) != 0 {
      assert_true(id is None)
      assert_eq(word(32 + 72 * word(r + 8) + 12), 19)
      assert_eq(word(r + 36), label.length())
      for j in 0..<label.length() {
        let k = word(20) + word(r + 32) + 2 * j
        assert_eq(b[k].to_int() | (b[k + 1].to_int() << 8), label[j].to_int())
      }
      id = Some(word(r))
    }
  }
  guard id is Some(v) else { fail("missing active list option") }
  v
}

///|
test "keyboard changes the active NBAX list child and names the edge" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver
    .mount_root(1UL, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(600)).with_h(Pt(320)),
      direction: Column,
    })
    .unwrap()
  let sc = root.scope()
  let doc = Document::new(
    [
      Track::new(1UL, "Picture", height=72),
      Track::new(2UL, "Sound", muted=true, height=52),
    ],
    [
      Clip::new(1UL, 1UL, "Arrival", 0L, 50L),
      Clip::new(2UL, 1UL, "The bridge", 54L, 62L),
    ],
  )
  let node = timeline(
    @widgets.Ui::new(driver, sc),
    sc,
    root,
    2UL,
    () => doc,
    playhead=() => 0L,
    on_seek=_ => (),
    on_edit=_ => None,
  )
  settle(driver)
  driver.focus_id(node.id()) |> ignore
  driver.push_key(@signal.KeyInput::key(@engine.vk_right), target=node.id())
  |> ignore
  settle(driver)
  let a = active_option(
    driver, "Arrival, Picture, start 00:00:00:00, length 00:00:01:20, selected",
  )
  driver.push_key(@signal.KeyInput::key(@engine.vk_right), target=node.id())
  |> ignore
  settle(driver)
  let name = "The bridge, Picture, start 00:00:01:24, length 00:00:02:02, selected"
  assert_true(active_option(driver, name) != a)
  driver.push_key(@signal.KeyInput::chord(0U, ']'), target=node.id()) |> ignore
  settle(driver)
  active_option(driver, name + ", trim end") |> ignore
  let m = Mapping::new(600, 90).bound(doc)
  assert_eq(m.row(71), 0)
  assert_eq(m.row(72), 1)
  assert_eq(m.reveal(doc, 0L, Some(1)).y(1), 38.0)
}

///|
test "ruler follows the rate and semantic and custom fills keep readable text" {
  assert_eq(ticks(30L, 2.5).0, 60L)
  assert_eq(ticks(24L, 24).0, 24L)
  assert_eq(ticks(48000L, 0.001).0, 240000L)
  for p in [@widgets.Palette::light(), @widgets.Palette::dark()] {
    for
      color in [
        Semantic(Accent),
        Semantic(Neutral),
        Semantic(Warning),
        Semantic(Success),
        Semantic(Danger),
        Semantic(Info),
        Custom(@nb.Color::rgb(125, 123, 124)),
      ] {
      for muted in [false, true] {
        for selected in [false, true] {
          for hover in [false, true] {
            let (bg, fg) = clip_colors(p, color, muted, selected, hover)
            assert_true(@widgets.contrast_ratio(bg, fg) >= 4.5)
          }
        }
      }
    }
  }
}
