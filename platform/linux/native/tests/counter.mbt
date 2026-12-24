///|
extern "C" fn click(close : Bool) = "nb_test_click"

///|
extern "C" fn turn() -> Bool = "nb_test_turn"

///|
extern "C" fn worker(queue : Int64, ticket : Int32) = "nb_test_worker"

///|
extern "C" fn elapsed() -> Int32 = "nb_test_elapsed"

///|
fn main {
  menu_test() catch { err => abort(@debug.to_string(err)) }
  let idle = @app.Counter::load(platform="linux") catch { err => abort(@debug.to_string(err)) }
  let bus = @desktop.Desktop::new(f => f())
  let mut armed = false
  let mut woke = false
  @linux.run_signal_windows(m => {
    guard bus.watch(ticket => {
      if armed {
        woke = elapsed() < 500000
        false
      } else {
        armed = true
        worker(bus.handle, ticket)
        true
      }
    }) is Ok(_) else { fail("Cannot attach worker") }
    m.open(() => idle.host(),width=480,height=320,primary=true,extended_packets=true) |> ignore
    click(true)
  }, services=app => bus.attach(app)) catch { err => abort(@debug.to_string(err)) }
  guard woke else { abort("Worker completion did not wake idle poll") }
  println("LINUX_WORKER_WAKE_PASS")
  guard turn() && idle.count()==1 else { abort("Idle poll woke unexpectedly or missed click") }
  let counter = @app.Counter::load(platform="linux") catch { err => abort(@debug.to_string(err)) }
  let mut sent = false
  @linux.run_signal_windows(
    m => {
      m.open(() => counter.host(),width=480,height=320,primary=true,extended_packets=true) |> ignore
    },
    on_window=(app, win, req) => {
      guard win.install_host_views(app, req.host.driver(), session=1UL) is Some(_) else {
        fail("Cannot install GTK host views")
      }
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
