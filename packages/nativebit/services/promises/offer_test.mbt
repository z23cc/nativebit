///|
test "only accepted contents request the export, and an answer after cancel is inert" {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  assert_true(d.bind_window(4U))
  let owner = d.root_scope().child()
  let info = @promises.Info::new(
    "export.pdf",
    file_type="com.adobe.pdf",
    size=10L,
  )
  let mut state = 0
  let mut polls = 0
  let calls = []
  let mut reply : ((Result[String, @services.Failure]) -> Unit)? = None
  let p = @promises.connect(
    _ => (),
    _ => [],
    (_, _) => 0,
    (_, _) => None,
    _ => (),
    begin=(wid, _) => wid.to_int64(),
    step=(key, op, path) => {
      if key != 4L {
        abort("wrong window")
      }
      if op == 0 {
        polls += 1
      } else {
        calls.push(path)
      }
      state
    },
  )
  let start = () => {
    p
    .offer(
      d,
      owner,
      info,
      write => {
        calls.push("request")
        reply = Some(write)
      },
      r => {
        calls.push(
          match r {
            Ok(_) => "copied"
            Err(Cancelled) => "cancel"
            Err(Closed) => "closed"
            Err(Refused) => "refused"
            _ => "error"
          },
        )
      },
    )
    .unwrap()
  }
  let cancel = start()
  p.drain()
  assert_true(calls.is_empty())
  state = 1
  for _ in 0..<500 {
    p.drain()
  }
  assert_true(polls == 501)
  assert_eq(calls, ["request"])
  cancel()
  reply.unwrap()(Ok("/ignored"))
  p.drain()
  assert_eq(calls, ["request", "", "cancel"])
  calls.clear()
  ignore(start())
  p.drain()
  reply.unwrap()(Ok("/generated"))
  reply.unwrap()(Ok("/late"))
  state = 2
  p.drain()
  assert_eq(calls, ["request", "/generated", "", "copied"])
  calls.clear()
  state = -2
  ignore(start())
  p.drain()
  assert_eq(calls, ["", "cancel"])
  calls.clear()
  state = 1
  ignore(start())
  p.drain()
  reply.unwrap()(Err(Refused))
  assert_eq(calls, ["request", "", "refused"])
  calls.clear()
  ignore(start())
  p.drain()
  assert_true(d.detach_window(d.window_serial()))
  assert_eq(calls, ["request", "", "closed"])
  p.drain()
  reply.unwrap()(Ok("/ignored"))
  assert_eq(calls, ["request", "", "closed"])
  p.close()
}
