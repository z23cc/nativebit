///|
fn run() -> Unit raise {
  let args = @env.args()
  let smoke = args.contains("--smoke")
  let app = if args.contains("--workbench") {
    None
  } else {
    Some(
      @catalog.Catalog::load(
        platform="linux",
        width=960,
        height=720,
        page=@env.get_env_var("NATIVEBIT_CATALOG_PAGE").unwrap_or(""),
        dark=@env.get_env_var("NATIVEBIT_CATALOG_DARK") is Some("1"),
      ),
    )
  }
  let host = match app {
    Some(a) => a.host()
    None =>
      @workbench_app.Workbench::load(
        platform="linux",
        width=1100.0,
        height=740.0,
        unified_titlebar=false,
        primary_mod=@engine.mod_ctrl,
        stream_clock=@native.host_now_ns,
      ).host()
  }
  @gtk.run_signal_windows(
    m => {
      match app {
        Some(a) => a.open(m)
        None =>
          m.open(
            () => host,
            title="NativeBit Workbench",
            width=1100,
            height=740,
            primary=true,
            extended_packets=true,
          )
          |> ignore
      }
    },
    on_window=(ctx, win, req) => {
      if app is Some(a) &&
        physical_equal(req.host, host) &&
        win.install_host_views(ctx, host.driver(), session=1UL) is Some(views) {
        a.set_web_pages(views, sc => win.web_port(sc))
      }
    },
    on_turn?=if smoke {
      Some(m => {
        if host.driver().accepted_frames() > 0 {
          println("NATIVEBIT_SMOKE_OK")
          m.request_quit() |> ignore
        }
      })
    } else {
      None
    },
  )
}

///|
fn main {
  run() catch {
    e => {
      println(@debug.to_string(e))
      @env.exit(1)
    }
  }
}
