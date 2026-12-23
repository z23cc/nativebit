///|
#borrow(out)
extern "C" fn zoom_domain_counts(
  handle : Int64,
  out : FixedArray[Int32],
) -> Int32 = "nb_host_bench_domain_counts"

///|
/// A window of `w` by `h` points whose content is drawn `zoom` times as large.
priv struct ZoomTextFx {
  shaper : @macos_host.MacosTextShaper
  driver : @signal.SceneDriver
  ext : @signal.WorkbenchExt
  scope : @signal.Scope
  page : @signal.NodeHandle
  zoom : @signal.Signal[Double]
  size : (Int32, Int32)
}

///|
fn zoom_text_fx(
  app : @macos_host.AppContext,
  w : Int32,
  h : Int32,
) -> ZoomTextFx raise {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let sized = @engine.LayoutStyle::default()
    .with_w(Pt(Float::from_int(w)))
    .with_h(Pt(Float::from_int(h)))
  let root = driver.mount_root(1UL, layout=sized).unwrap()
  let ext = @signal.WorkbenchExt::new(driver)
  assert_true(ext.install())
  let scope = root.scope()
  let page = @signal.NodeHandle::box(scope, driver.scene(), 2UL, layout={
    ..sized,
    direction: Column,
    align_items: Start,
  })
  root.append(page) |> ignore
  let zoom = scope.signal(1.0)
  ext.bind_zoom(page, () => (zoom.get(), 0.0, 0.0))
  let shaper = @macos_host.MacosTextShaper::new(app)
  { shaper, driver, ext, scope, page, zoom, size: (w, h), }
}

///|
/// One accepted frame, drawn by Metal at two pixels for a point.
fn ZoomTextFx::draw(
  self : ZoomTextFx,
  target : @macos_host.OffscreenTarget,
) -> Unit raise {
  let (w, h) = self.size
  let out = self.driver.frame_ext(
    self.shaper,
    viewport_w=Float::from_int(w),
    viewport_h=Float::from_int(h),
    scale=2.0,
  )
  assert_true(out is (Staged(_) | Unchanged))
  let (base, sidecar, _) = self.ext.last_accepted().unwrap()
  let result = match sidecar {
    Some(sidecar) => target.submit_packet_ext(base, sidecar)
    None => target.submit_packet(base)
  }
  assert_eq(result, Accepted)
  // Frames wait for each other here, as they do on a display.
  target.wait_timing() |> ignore
}

///|
test "CoreText glyphs end where the caret stands at 2x and at 0.5x, and a press finds it" {
  let app = @macos_host.AppContext::new()
  defer app.destroy()
  let f = zoom_text_fx(app, 900, 120)
  let target = @macos_host.OffscreenTarget::new(app, 1800, 240)
  defer target.destroy()
  let text = "The quick brown fox jumps over the lazy dog"
  let buffer = @signal.TextBuffer::new(f.scope, initial=text)
  let field = f.driver
    .mount_text_field(
      f.scope,
      f.page,
      3UL,
      buffer,
      layout=@engine.LayoutStyle::default().with_w(Pt(440.0)).with_h(Pt(34.0)),
    )
    .unwrap()
  f.draw(target)
  assert_true(f.driver.focus_id(field.id()))
  let key = (code : UInt32) => {
    f.driver.push_key(@signal.KeyInput::selector(code)) |> ignore
  }
  // Where the last column with something other than the ground in it ends, in points.
  let ink_end = () => {
    let px = target.read_all_rgba()
    let mut last = 0
    for y in 0..<240 {
      for x in 0..<1800 {
        let at = (y * 1800 + x) * 4
        let mut differs = false
        for c in 0..<3 {
          differs = differs ||
            (px[at + c].to_int() - px[px.length() - 4 + c].to_int()).abs() > 40
        }
        if differs && x > last {
          last = x
        }
      }
    }
    (last + 1).to_double() / 2.0
  }
  let mut now = 0UL
  let shape = f.driver.scene().shaped_paragraph(field.id()).unwrap().shape_id
  for zoom in [2.0, 0.5, 1.0] {
    f.zoom.set(zoom)
    key(@engine.sel_move_to_beginning_of_line)
    f.draw(target)
    let ink = ink_end()
    let (_, start) = f.driver.ime_caret_rect().unwrap()
    key(@engine.sel_move_to_end_of_line)
    f.draw(target)
    let (at, end) = f.driver.ime_caret_rect().unwrap()
    assert_eq(at, text.length())
    assert_true(end.x.to_double() > start.x.to_double() + 200.0 * zoom)
    // The last glyph has less than a point and a half of side bearing at its own size.
    let gap = end.x.to_double() - ink
    assert_true(gap.abs() < 1.5 * zoom + 0.5, msg="\{zoom}: \{gap}")
    // Presses at the caret of every offset give that offset back.
    let y = end.y + end.h * 0.5
    let spots = []
    key(@engine.sel_move_to_beginning_of_line)
    for i in 0..<=text.length() {
      f.draw(target)
      spots.push((i, f.driver.ime_caret_rect().unwrap().1.x))
      key(@engine.sel_move_right)
    }
    for spot in spots {
      // Far enough apart to be no double clicks.
      now += 1_000_000_000UL
      f.driver.push_pointer(spot.1, y, Down, now_ns=now)
      f.driver.push_pointer(spot.1, y, Up, now_ns=now)
      assert_eq(buffer.state().selection_range().0, spot.0)
      f.draw(target)
    }
    assert_eq(
      f.driver.scene().shaped_paragraph(field.id()).unwrap().shape_id,
      shape,
    )
  }
  f.driver.scene().release_all_shapes(f.shaper)
}

///|
test "120 zoom steps over a page of text keep the glyph atlas within its pages" {
  let app = @macos_host.AppContext::new()
  defer app.destroy()
  let window = @macos_host.NativeWindow::new(app, b"Zoom", 800, 600)
  defer window.destroy()
  let target = @macos_host.OffscreenTarget::new_for_window(window, 1600, 1200)
  defer target.destroy()
  let f = zoom_text_fx(app, 800, 600)
  for i in 0..<40 {
    let line = @signal.NodeHandle::text(
      f.scope,
      f.driver.scene(),
      10UL + i.to_uint64(),
      "\{i} Sphinx of black quartz, judge my vow. 0123456789 (ABC) \{i * 7919}",
    )
    f.page.append(line) |> ignore
  }
  let counts = () => {
    let out = FixedArray::make(6, -1)
    zoom_domain_counts(window.resource_domain_handle(), out) |> ignore
    out
  }
  f.draw(target)
  let first = counts()
  let mut pages = 0
  let mut glyphs = 0
  let mut scale = 0.25
  for _ in 0..<120 {
    scale *= 1.03
    f.zoom.set(scale)
    f.draw(target)
    let now = counts()
    pages = pages.max(now[0])
    glyphs = glyphs.max(now[2])
    // Nothing is shaped for a zoom.
    assert_eq(now[3], first[3])
  }
  // The host has 8 pages of glyphs at most.
  assert_true(first[0] >= 1 && pages <= 8)
  // Another round trip finds no more room to take.
  for _ in 0..<120 {
    scale *= 0.97
    f.zoom.set(scale)
    f.draw(target)
  }
  let last = counts()
  assert_true(last[0] <= 8 && last[2] <= glyphs + glyphs / 4)
  f.driver.scene().release_all_shapes(f.shaper)
}
