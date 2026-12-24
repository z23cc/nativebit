///|
test "watching cameras never requests access, open negotiates and stop ends the lease" {
  let (d, root, pixels) = canvas_window()
  let sc = root.scope().child()
  let node = image_box(d, sc, 2UL)
  root.append(node) |> ignore
  d.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
  let status = Ref(0)
  let count = Ref(1)
  let changed = Ref(true)
  let opens = Ref(0)
  let closes = Ref(0)
  let writers = Ref(0)
  let hide = Ref(false)
  let wish = Ref(0)
  let cam = d.watch_camera(sc, {
    watch: (_, _) => {
      Some({
        open: (_, w, _, _, stop) => {
          opens.val += 1
          hide.val = stop
          wish.val = w
          status.val = 1
          changed.val = true
        },
        stop: () => {
          status.val = 4
          changed.val = true
        },
        close: () => closes.val += 1,
        read: i => {
          changed.val = false
          [status.val, 8, 4, 25, count.val][i]
        },
        changed: () => changed.val,
        text: i => ["front", "Front"][i],
        source: (width, height) => {
          width,
          height,
          open: _ => {
            writers.val += 1
            Some({
              ready: () => false,
              place: _ => false,
              close: () => writers.val -= 1,
            })
          },
        },
      })
    },
  })
  let tick = () => canvas_frame(d) |> ignore
  tick()
  assert_eq(cam.devices()[0].id, "front")
  assert_eq(opens.val, 0)
  d.bind_frames(node, () => cam.frames()) |> ignore
  cam.open(id="front", width=640)
  assert_true(hide.val)
  assert_eq(wish.val, 640)
  let report = (n : Int32) => {
    status.val = n
    changed.val = true
    tick()
  }
  report(2)
  assert_true(cam.state() is Starting)
  report(3)
  tick()
  assert_true(cam.state() is Live(8, 4, 25))
  assert_eq(writers.val, 1)
  report(5)
  tick()
  assert_true(cam.state() is Hidden)
  assert_eq(writers.val, 0)
  assert_eq(opens.val, 1)
  cam.open(stop_when_hidden=false)
  assert_false(hide.val)
  report(6)
  assert_true(cam.state() is Denied)
  report(8)
  assert_true(cam.state() is Busy)
  count.val = 0
  report(7)
  assert_true(cam.state() is NotFound)
  assert_true(cam.devices().is_empty())
  report(11)
  assert_true(cam.state() is Timeout)
  cam.stop()
  assert_true(cam.state() is Stopped)
  sc.dispose()
  d.set_surface_host(None)
  assert_eq(closes.val, 1)
}
