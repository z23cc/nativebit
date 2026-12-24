///|
test "a moving canvas sleeps on the page's timer, with any image port or none" {
  // `MockImagePort` keeps the default `wake_after`, which does nothing.
  for images in ([None, Some(@engine.MockImagePort::new())] : Array[_]) {
    for loop_ms in [1000UL, 0UL] {
      let (d, card, _) = ext_session(@engine.host_cap_all)
      let port = @engine.MockPixelPort::new()
      let images = images.map(p => p as &@engine.ImagePort)
      d.set_surface_host(Some(@signal.SurfaceHost::new(port, images?)))
      d.bind_canvas(card, size => size.buffer(), loop_ms~)
      let asked : Array[Int32] = []
      let polls = () => polls_pictures(d, ms => asked.push(ms))
      // The frame that finds the canvas, and nothing before it.
      assert_true(d.needs_frame() || polls())
      ext_step_frame(d, 1_000_000_000UL, Accepted) |> ignore
      assert_true(d.scene().node_surface(card.id()) is Some(_))
      asked.clear()
      assert_false(polls())
      if loop_ms == 0UL {
        assert_true(asked.is_empty())
        continue
      }
      assert_true(asked is [1..<=34])
      // A page that sleeps for as long as it was told finds a frame owed.
      let mut now = 1_000_000_000UL
      for i in 1..<=10 {
        now += asked.pop().unwrap().to_uint64() * 1_000_000UL
        d.set_frame_time_ns(now)
        assert_true(polls())
        assert_true(asked.is_empty())
        ext_step_frame(d, now, Accepted) |> ignore
        assert_eq(port.upload_count(), i + 1)
        assert_false(polls())
      }
    }
  }
}

///|
test "a plain entry borrows no surfaces and owes no picture frames" {
  let entry = mounted_entry()
  let web = entry.web.unwrap()
  (entry.on_session)(web)
  assert_true(web.loan is None)
  assert_true(web.driver().surface_host() is None)
  assert_true(
    web.host.flush(@engine.DeterministicMetricsShaper::new())
    is Frame(_, Some(Accepted)),
  )
  assert_eq(entry.needs_frame(), 0)
  // SignalWebDriver.dispose links host.release_shape, absent in moonrun.
  assert_eq(web.host.close(), 0)
}
