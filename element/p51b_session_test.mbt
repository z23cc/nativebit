///|
test "p51b window session gates accepted v2 roles on shell capability" {
  let app : @element.App[Bool, Bool] = {
    update: fn(_, checkable) { checkable },
    view: fn(checkable) {
      let role = if checkable {
        @element.AxRole::CheckBox(true)
      } else {
        Button
      }
      @element.div().key(1UL).w_pt(160.0).h_pt(100.0).ax(role~, label="Choice")
    },
    on_host: fn(_) { None },
  }
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icons = @engine.DeterministicIconPort::new()
  let host = @element.NoopHostOutbound::new()
  let clipboard = @element.MemoryClipboard::new()
  let render = fn(
    session : @element.WindowSession[Bool, Bool],
    now_ns : UInt64,
    result : @engine.SubmitResult,
  ) raise {
    session.render(
      now_ns,
      shaper,
      icons,
      host,
      clipboard,
      fn(_, _) { result },
      fn() { None },
    )
  }

  let legacy = @element.WindowSession::new(
    @element.Runtime::new(app, true, 160.0, 100.0, 1.0),
    1U,
  )
  let rejected = Ok(render(legacy, 1UL, Accepted)) catch { err => Err(err) }
  assert_true(
    rejected
    is Err(@element.HostProtocolError::ProtocolMismatch("NBAX", 2U, 1U)),
  )

  let rt = @element.Runtime::new(app, false, 160.0, 100.0, 1.0)
  rt.set_shell_caps(@element.shell_cap_nbax_v2)
  let session = @element.WindowSession::new(rt, 1U)
  assert_eq(render(session, 1UL, Accepted), Some(Accepted))
  assert_false(rt.requires_nbax_v2())

  rt.dispatch_msg(true)
  assert_eq(render(session, 2UL, Retry), Some(Retry))
  assert_false(rt.requires_nbax_v2())
  assert_eq(render(session, 3UL, Accepted), Some(Accepted))
  assert_true(rt.requires_nbax_v2())

  rt.dispatch_msg(false)
  assert_eq(render(session, 4UL, Retry), Some(Retry))
  assert_true(rt.requires_nbax_v2())
  assert_eq(render(session, 5UL, Accepted), Some(Accepted))
  assert_false(rt.requires_nbax_v2())
}
