///|
#cfg(platform="windows")
test "WARP rejects broken fonts without publishing and wakes to publish one good batch" {
  let app = AppContext::new_warp()
  defer app.destroy()
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  driver.set_surface_host(
    Some(@signal.SurfaceHost::new(WinSurfacePort::new(app), fonts=app.fonts())),
  )
  defer driver.set_surface_host(None)
  let before = app.font_epoch()
  let results : Array[@engine.FontResult] = []
  let done = r => results.push(r)
  let truncated = b"\x00\x01\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00head\x00\x00\x00\x00\x00\x00\x00\x1c\x00\x00\x00\x36"
  for bad in [b"", b"bad!", truncated] {
    driver.register_font([@engine.FontFace::new(bad)], done~)
    assert_eq(results.pop(), Some(Err(InvalidFont)))
  }
  for bad in [b"wOFF", b"wOF2", b"ttcf"] {
    driver.register_font([@engine.FontFace::new(bad)], done~)
    assert_eq(results.pop(), Some(Err(UnsupportedFormat)))
  }
  driver.register_font(
    [@engine.FontFace::installed("NativeBit missing font 814")],
    done~,
  )
  driver.register_font([@engine.FontFace::installed("Arial")], done~)
  assert_true(results.is_empty())
  for _ in 0..<100 {
    app.poll_dispatch(wait_ms=100) |> ignore
    if app.font_jobs is Some(jobs) && jobs.is_empty() {
      break
    }
  }
  assert_eq(app.font_epoch(), before)
  assert_true(results.is_empty())
  driver.publish_fonts()
  assert_eq(results.length(), 2)
  assert_true(results.contains(Err(Unavailable)))
  assert_true(results.any(r => r is Ok(App(_))))
  assert_eq(app.font_epoch(), before + 1U)
}
