///|
test "a page of Han text asks once for two of ten slices, then publishes together" {
  let graph = @signal.Graph::new()
  let d = @signal.SceneDriver::new(graph)
  let sc = @signal.Scope::root(graph)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let fonts = @signal.FontHost::new(@engine.FontBook::deterministic(shaper))
  d.set_surface_host(
    Some(@signal.SurfaceHost::new(@engine.MockPixelPort::new(), fonts~)),
  )
  defer d.set_surface_host(None)
  let family = @signal.FontSlices::new(d, sc)
  let pending : Map[Char, (Bytes?) -> Unit] = Map([])
  let asked = []
  for ch in "一二三四五六七八九十".iter() {
    assert_true(
      family.add(ch, ch, done => {
        asked.push(ch)
        pending[ch] = done
      }),
    )
  }
  assert_false(family.add('一', '一', _ => abort("duplicate")))
  assert_false(family.add('三', '一', _ => abort("reversed")))
  let initial = shaper.current_font_epoch()
  let mut updates = 0
  let mut runs = []
  sc.effect(() => {
    runs = family.runs("一一二一")
    updates += 1
  })
  graph.flush() |> ignore
  assert_true(runs.is_empty())
  assert_true(family.runs("二一").is_empty())
  assert_eq(asked, ['一', '二'])
  pending['一'](Some(@fonts.lilex()[0].bytes))
  pending['二'](Some(@fonts.roboto_flex().bytes))
  pending['二'](Some(b"bad"))
  assert_true(family.runs("二一").is_empty())
  d.publish_fonts()
  graph.flush() |> ignore
  assert_eq(updates, 2)
  assert_eq(shaper.current_font_epoch(), initial + 1U)
  assert_eq(runs.map(r => (r.start, r.end)), [(0, 2), (2, 3), (3, 4)])
  assert_eq(family.runs("🍵一\u{FE00}")[0].end, 4)
  assert_true(family.runs("五三").is_empty())
  pending['五'](None)
  pending['三'](Some(b"bad"))
  for _ in 0..<10 {
    assert_true(family.runs("三五").is_empty())
  }
  assert_eq(asked, ['一', '二', '五', '三'])
  family.runs("四") |> ignore
  sc.dispose()
  pending['四'](Some(@fonts.lilex()[1].bytes))
  assert_false(d.fonts_ready())
}

///|
test "both reference sizes of the bundled WOFF2 register in the engine" {
  let data = @fonts.roboto_flex().bytes
  let book = @engine.FontBook::deterministic(
    @engine.DeterministicMetricsShaper::new(),
  )
  for delta in [-4, 4] {
    let b = FixedArray::makei(data.length(), i => data[i])
    b[19] = (b[19].to_int() + delta).to_byte()
    let mut registered = false
    book.register([@engine.FontFace::new(Bytes::from_array(b[:]))], done=r => {
      registered = r is Ok(App(_))
    })
    assert_true(book.flush() && registered)
  }
}

///|
test "one long text resolves a hundred Han slices" {
  let graph = @signal.Graph::new()
  let d = @signal.SceneDriver::new(graph)
  let sc = @signal.Scope::root(graph)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let fonts = @signal.FontHost::new(@engine.FontBook::deterministic(shaper))
  d.set_surface_host(
    Some(@signal.SurfaceHost::new(@engine.MockPixelPort::new(), fonts~)),
  )
  defer d.set_surface_host(None)
  let family = @signal.FontSlices::new(d, sc)
  let text = StringBuilder()
  let file = @fonts.lilex()[0].bytes
  for i in 0..<100 {
    let ch = (0x4e00 + i).unsafe_to_char()
    text.write_char(ch)
    assert_true(
      family.add(ch, ch, done => {
        let b = FixedArray::makei(file.length(), j => file[j])
        b[23] = i.to_byte()
        done(Some(Bytes::from_array(b[:])))
      }),
    )
  }
  let s = text.to_string()
  assert_true(family.runs(s).is_empty())
  d.publish_fonts()
  assert_eq(family.runs(s).length(), 100)
}
