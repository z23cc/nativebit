///|
/// `NATIVEBIT_CATALOG_PAGE` opens a page by its slug, `NATIVEBIT_CATALOG_DARK=1` starts dark and
/// `NATIVEBIT_CATALOG_OPEN` starts with an overlay of the page open (see `Catalog::load`), so `--nb-snapshot` can render any page.
fn main {
  let run = () => {
    let app = @catalog.Catalog::load(
      platform="macos",
      spelling?=if @env.args().get(1) == Some("--nb-snapshot") {
        None
      } else {
        Some(@spelling.desktop)
      },
      video=@video.native_video(),
      uuid=@entropy.uuid_v4,
      width=960,
      height=720,
      page=@env.get_env_var("NATIVEBIT_CATALOG_PAGE").unwrap_or(""),
      dark=@env.get_env_var("NATIVEBIT_CATALOG_DARK") is Some("1"),
      open=@env.get_env_var("NATIVEBIT_CATALOG_OPEN").unwrap_or(""),
    )
    if @env.args().get(1) == Some("--nb-snapshot") {
      @mac.run_signal(
        app.host(),
        title="NativeBit Catalog",
        unified_titlebar=true,
        width=960,
        height=720,
      )
    } else {
      @mac.run_signal_windows(manager => app.open(manager), on_window=(
        ctx,
        win,
        req,
      ) => {
        if physical_equal(req.host, app.host()) &&
          win.install_host_views(ctx, app.host().driver(), session=1UL)
          is Some(views) {
          app.set_web_pages(views, sc => win.web_port(sc))
        }
      })
    }
  }
  run() catch {
    e => {
      println("catalog_mac: \{e}")
      @env.exit(1)
    }
  }
}
