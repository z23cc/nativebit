///|
test "a promise is claimed on drop, delivered once per file and removed with the window" {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=200,
    viewport_h=100,
  )
  assert_true(d.bind_window(8U))
  let node = d
    .mount_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(200)).with_h(Pt(100)),
    )
    .unwrap()
  node.bind_control_flags(() => @engine.ctrl_focusable)
  assert_true(
    d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(Accepted),
  )
  let mut dispatch = (w : UInt32, x : Float, y : Float, k : Int64, m : Int32) => {
    ignore((w, x, y, k, m))
    false
  }
  let mut count = 129
  let mut quota = 0L
  let mut released = 0
  let mut ready = false
  let p = @promises.connect(
    f => if f is Some(cb) { dispatch = cb },
    _ => Array::make(count, @promises.Info::new("", file_type="public.data")),
    (_, limit) => {
      quota = limit
      count
    },
    (_, i) => {
      if i == 1 {
        Some(Err(Invalid))
      } else if ready {
        Some(Ok("photo"))
      } else {
        None
      }
    },
    _ => released += 1,
  )
  let log = []
  let mut batch : @promises.Batch? = None
  assert_true(
    @promises.Port::unsupported().receive(d, node, _ => ())
    is Err(Absent(Unsupported)),
  )
  assert_true(p.receive(d, node, _ => (), max_bytes=0L) is Err(Invalid))
  assert_true(
    p.receive(d, node, ev => {
      match ev {
        Enter(xs) => log.push(xs.length())
        Leave => log.push(-1)
        Drop(b) => {
          batch = Some(b)
          log.push(-2)
        }
        File(i, Err(Invalid)) => log.push(i)
        File(_, Ok(_)) => log.push(42)
        _ => abort("unexpected event")
      }
    })
    is Ok(_),
  )
  assert_true(d.accepts_file_drops())
  let fire = m => dispatch(8U, 10, 10, 3L, m)
  assert_false(fire(-1))
  count = 20
  assert_false(dispatch(9U, 10, 10, 3L, -1))
  assert_false(dispatch(8U, 999, 10, 3L, -1))
  assert_true(fire(-1) && fire(-1))
  assert_false(fire(-3))
  assert_eq(quota, 0L)
  assert_true(fire(-2))
  assert_eq(quota, 1073741824L)
  assert_true(log.is_empty())
  p.drain()
  assert_eq(log, [20, -1, 20, -2, 1])
  ready = true
  p.drain()
  p.drain()
  assert_eq(log.length(), 24)
  batch.unwrap().close()
  assert_eq(released, 1)
  assert_true(fire(-2))
  assert_true(d.detach_window(d.window_serial()))
  p.drain()
  assert_eq(log.length(), 24)
  assert_false(d.accepts_file_drops())
  p.close()
  assert_eq(released, 2)
}
