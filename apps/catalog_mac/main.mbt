///|
/// `NATIVEBIT_CATALOG_PAGE` opens a page by its slug and `NATIVEBIT_CATALOG_DARK=1` starts dark,
/// so `--nb-snapshot` can render any page.
fn main {
  let run = () => {
    let app = @catalog.Catalog::load(
      platform="macos",
      width=960,
      height=720,
      page=@env.get_env_var("NATIVEBIT_CATALOG_PAGE").unwrap_or(""),
      dark=@env.get_env_var("NATIVEBIT_CATALOG_DARK") is Some("1"),
    )
    @mac.run_signal(
      app.host(),
      title="NativeBit Catalog",
      width=960,
      height=720,
    )
  }
  run() catch {
    e => {
      println("catalog_mac: \{e}")
      @env.exit(1)
    }
  }
}
