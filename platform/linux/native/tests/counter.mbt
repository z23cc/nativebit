///|
extern "C" fn click(close : Bool) = "nb_test_click"

///|
extern "C" fn turn() -> Bool = "nb_test_turn"

///|
fn main {
  menu_test() catch { err => abort(@debug.to_string(err)) }
  let idle = @app.Counter::load(platform="linux") catch { err => abort(@debug.to_string(err)) }
  @linux.run_signal_windows(m => {
    m.open(() => idle.host(),width=480,height=320,primary=true,extended_packets=true) |> ignore
    click(true)
  }) catch { err => abort(@debug.to_string(err)) }
  guard turn() && idle.count()==1 else { abort("Idle poll woke unexpectedly or missed click") }
  let counter = @app.Counter::load(platform="linux") catch { err => abort(@debug.to_string(err)) }
  let mut sent = false
  @linux.run_signal_windows(
    m => {
      m.open(() => counter.host(),width=480,height=320,primary=true,extended_packets=true) |> ignore
    },
    on_turn=m => {
      let slept = turn()
      if !sent {
        sent = true
        click(false)
      } else if counter.count() == 1 {
        guard !slept else { fail("Application turn stopped") }
        m.request_quit() |> ignore
      }
    },
  ) catch { err => abort(@debug.to_string(err)) }
  assert_true(counter.count() == 1) catch { err => abort(@debug.to_string(err)) }
  println("LINUX_SIGNAL_COUNTER_PASS")
}
