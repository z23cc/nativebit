///|
pub using @desktop {type WindowManager}

///|
/// Run independent Win32 peers on the calling thread. The WARP option is
/// intended for software-rendered validation on machines without a GPU.
/// on_close receives the peer's current state for a native close or app quit.
/// Return Some(message) to keep it open and deliver the message. During app
/// quit, one refusal keeps every peer open.
pub fn[S, M] run_windows(
  app : @element.App[S, M],
  start : (WindowManager[S, M]) -> Unit raise,
  on_turn? : (WindowManager[S, M]) -> Unit raise,
  frame_task? : (S) -> M?,
  on_close? : (S) -> M?,
  nbax_v2~ : Bool = false,
  nbax_v3~ : Bool = false,
  nbax_v4~ : Bool = false,
  warp~ : Bool = false,
) -> Unit raise {
  @element.check_host_protocol(host_protocol_versions())
  let ctx = if warp { AppContext::new_warp() } else { AppContext::new() }
  defer ctx.destroy()
  if nbax_v4 {
    @element.check_nbax_v4(ctx.shell_caps())
  } else if nbax_v3 {
    @element.check_nbax_v3(ctx.shell_caps())
  } else if nbax_v2 {
    @element.check_nbax_v2(ctx.shell_caps())
  }
  @desktop.drive(
    start,
    on_turn?,
    on_close?,
    poll=(ms, _) => ctx.poll_dispatch(wait_ms=ms),
    ack=serial => ctx.ack_barrier(serial),
    cancel_quit=token => ignore(ctx.cancel_quit(token)),
    quit=token => ignore(ctx.confirm_quit(token)),
    create=fn(init, title, width, height) raise {
      let name = @utf8.encode(title)
      let handle = nb_win_window_create_standard(
        ctx.handle,
        name,
        name.length(),
        width,
        height,
      )
      guard handle != 0L else { raise WindowInitFailed }
      let win : NativeWindow = { handle, id: nb_host_window_id(handle), }
      let shaper = WinTextShaper::for_window(ctx, win)
      let icons = WinIconPort::for_window(ctx, win)
      let host = RunHostPort::{ win, }
      let clipboard = RunClipboard::{ }
      win.show()
      let (w_pt, h_pt, scale) = match read_run_metrics(win) {
        Some((w_px, h_px, s)) =>
          (Float::from_int(w_px) / s, Float::from_int(h_px) / s, s)
        None => (Float::from_int(width), Float::from_int(height), 1.0)
      }
      let rt = @element.Runtime::new(app, init, w_pt, h_pt, scale, frame_task?)
      rt.set_host_caps(ctx.caps())
      // The runtime sees NBAX bits only when this window opted in; each version implies the lower ones.
      let nbax_cap = if nbax_v4 {
        @element.shell_cap_nbax_v2 |
        @element.shell_cap_nbax_v3 |
        @element.shell_cap_nbax_v4
      } else if nbax_v3 {
        @element.shell_cap_nbax_v2 | @element.shell_cap_nbax_v3
      } else if nbax_v2 {
        @element.shell_cap_nbax_v2
      } else {
        0U
      }
      rt.set_shell_caps(
        ctx.shell_caps() &
        (run_shell_caps | @element.shell_cap_multi_window | nbax_cap),
      )
      rt.set_primary_mod(ctx.primary_mod())
      rt.set_double_click_interval_ns(double_click_interval_ns())
      let session = @element.WindowSession::new(rt, win.window_id())
      let submit = fn(base : FixedArray[Byte], sidecar : FixedArray[Byte]) {
        win.submit_packet_ext(base, sidecar)
      }
      let metrics = fn() { read_run_metrics(win) }
      let mut next_due_ns = 0UL
      let mut attempt_gen = 0U
      let ax = WindowAxSync::new(nbax_v2~, nbax_v3~, nbax_v4~)
      {
        id: win.window_id(),
        session,
        release: () => {
          win.set_frame_demand(false)
          rt.dispose(shaper, icons)
          win.destroy()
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
        render: force => {
          let now = host_now_ns()
          let generation = win.metrics_gen()
          if force || generation != attempt_gen || now >= next_due_ns {
            next_due_ns = now + run_frame_ns
            attempt_gen = generation
            let _ = session.render(
              now, shaper, icons, host, clipboard, submit, metrics,
            )
          }
        },
        wait_ms: () => {
          let now_ns = host_now_ns()
          if ax.sync(win, rt, now_ns) {
            session.request_frame()
          }
          let wants = session.wants_frame()
          win.set_frame_demand(wants)
          ax.next_wait_ms(now_ns, run_wait_ms(wants, now_ns, next_due_ns))
        },
      }
    },
  )
}
