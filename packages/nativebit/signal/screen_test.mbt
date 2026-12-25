///|
test "screen sharing requires a host picker" {
  let (d, root, pixels) = canvas_window()
  d.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
  let screen = d.watch_screen(root.scope(), { watch: (_, _) => None, })
  screen.pick()
  assert_true(screen.state() is Unsupported)
  assert_true(screen.frames() is None)
  d.set_surface_host(None)
}

///|
test "picker only on demand, resize replaces the lease, system stop and disposal retire it" {
  let (d, root, pixels) = canvas_window()
  let sc = root.scope().child()
  let node = image_box(d, sc, 3UL)
  root.append(node) |> ignore
  d.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
  let fields = [0, 8, 4, 25]
  let changed = Ref(false)
  let picks = []
  let widths = []
  let closed = Ref(0)
  let detached = Ref(0)
  let screen = d.watch_screen(sc, {
    watch: (_, _) => {
      Some({
        pick: (side, fps, cursor) => picks.push((side, fps, cursor)),
        stop: () => fields[0] = 4,
        close: () => closed.val += 1,
        changed: () => changed.val,
        read: i => {
          changed.val = false
          fields[i]
        },
        source: (width, height) => {
          width,
          height,
          open: _ => {
            widths.push(width)
            Some({
              ready: () => false,
              place: _ => false,
              close: () => detached.val += 1,
            })
          },
        },
      })
    },
  })
  d.bind_frames(node, () => screen.frames()) |> ignore
  let tick = () => canvas_frame(d) |> ignore
  let report = n => {
    fields[0] = n
    changed.val = true
    tick()
    tick()
  }
  tick()
  assert_true(screen.state() is Idle)
  screen.pick(longest_side=0)
  screen.pick(fps=1001)
  assert_true(screen.state() is Failed)
  assert_true(picks.is_empty())
  screen.pick()
  assert_true(screen.state() is Requesting)
  report(6)
  assert_true(screen.state() is Denied)
  screen.pick(longest_side=8, fps=25, cursor=false)
  assert_eq(picks, [(1920, 30, true), (8, 25, false)])
  report(2)
  assert_true(screen.state() is Starting)
  report(3)
  assert_true(screen.state() is Live(8, 4, 25))
  fields[1] = 6
  report(3)
  assert_eq(widths, [8, 6])
  assert_eq(detached.val, 1)
  report(4)
  assert_true(screen.state() is Stopped)
  assert_true(screen.frames() is None)
  assert_eq(detached.val, 2)
  screen.pick()
  report(10)
  assert_true(screen.state() is DeviceLost)
  screen.pick()
  screen.stop()
  assert_eq(fields[0], 4)
  sc.dispose()
  screen.pick()
  assert_eq(picks.length(), 4)
  d.set_surface_host(None)
  assert_eq(closed.val, 1)
}
