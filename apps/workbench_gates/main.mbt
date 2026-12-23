///|
/// Runs one deterministic script of `apps/workbench_app` and exits with 1 when it fails. The
/// scripts have their own executable because the workbench people download must not carry them:
/// they are about a sixth of its size. No window or host library is needed, so the same program
/// runs on every desktop system.
fn main {
  match @env.args() {
    [_, "--script", name] =>
      match @wb_app.run_headless_script(name) {
        Ok(summary) => println(summary)
        Err(msg) => {
          println("workbench_gates error: \{msg}")
          @env.exit(1)
        }
      }
    _ => {
      println("usage: workbench_gates --script <name>")
      @env.exit(1)
    }
  }
}
