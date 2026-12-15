///|
pub using @desktop {type WindowManager}

///|
/// Run peers on one AppKit ledger until the last window closes or Cmd+Q.
/// Each turn delivers input before pumping sources and calling on_turn.
/// An idle app can sleep indefinitely. Supply a source for periodic work.
/// on_close receives the peer's current state for a native close or app quit.
/// Return Some(message) to keep it open and deliver the message. During app
/// quit, one refusal keeps every peer open.
pub fn[S, M] run_windows(
  app : @element.App[S, M],
  start : (WindowManager[S, M]) -> Unit raise,
  on_turn? : (WindowManager[S, M]) -> Unit raise,
  frame_task? : (S) -> M?,
  toolbar? : Toolbar[S, M],
  on_close? : (S) -> M?,
  nbax_v2~ : Bool = false,
  nbax_v3~ : Bool = false,
  nbax_v4~ : Bool = false,
  nbax_v5~ : Bool = false,
) -> Unit raise {
  @element.check_host_protocol(host_protocol_versions())
  let ctx = AppContext::new()
  defer ctx.destroy()
  check_run_nbax(ctx, nbax_v2, nbax_v3, nbax_v4, nbax_v5)
  @desktop.drive(
    start,
    on_turn?,
    on_close?,
    poll=(ms, resize) => ctx.poll_dispatch(wait_ms=ms, on_live_resize=resize),
    tracking_poll=() => ctx.poll_dispatch(wait_ms=0),
    ack=serial => ctx.ack_barrier(serial),
    cancel_quit=token => ignore(ctx.cancel_quit(token)),
    quit=token => ignore(ctx.cancel_quit(token)),
    create=fn(init, title, width, height) raise {
      let win = NativeWindow::new(
        ctx,
        string_to_utf8_bytes(title),
        width,
        height,
      )
      errdefer win.destroy()
      let id = win.window_id()
      let caps = @element.shell_cap_multi_window |
        run_nbax_cap(nbax_v2, nbax_v3, nbax_v4, nbax_v5)
      let view = RunWindow::attach(
        ctx, win, app, init, width, height, frame_task, caps, toolbar,
      )
      let ax = WindowAxSync::new(nbax_v2~, nbax_v3~, nbax_v4~, nbax_v5~)
      let { session, clock, host, shaper, icons, clipboard, .. } = view
      {
        id,
        session,
        release: () => {
          win.set_frame_demand(false)
          session.runtime().dispose(shaper, icons)
          win.destroy()
        },
        render: force => {
          if force || clock.due(win) {
            view.render(force, (packet, ext) => {
              win.submit_packet_ext(packet, ext)
            })
          }
        },
        process: item => {
          ignore(
            session.process(
              { items: [item], max_barrier_serial: 0UL, },
              host_now_ns(),
              shaper,
              icons,
              host,
              clipboard,
            ),
          )
        },
        wait_ms: () => {
          let now = host_now_ns()
          if ax.sync(host.win, session.runtime(), now) {
            session.request_frame()
          }
          let wants = session.wants_frame()
          host.win.set_frame_demand(wants)
          ax.next_wait_ms(
            now,
            run_wait_ms(wants, now, clock.next_due_ns, clock.frame_ns),
          )
        },
      }
    },
  )
}
