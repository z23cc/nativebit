///|
extern "C" fn start(app : Int64) -> Int64 = "nb_machine_start"

///|
#borrow(buf)
extern "C" fn next(h : Int64, buf : Bytes, cap : Int32) -> Int32 = "nb_machine_next"

///|
extern "C" fn stop(h : Int64) -> Unit = "nb_machine_stop"

///|
#borrow(s)
extern "C" fn hold(display : Bool, s : String, n : Int32) -> Int64 = "nb_machine_hold"

///|
extern "C" fn drop_hold(h : Int64) -> Unit = "nb_machine_release"

///|
pub fn source() -> @api.Source {
  @api.Source::new(desktop=true, acquire=(mode, s) => {
    let h = hold(mode is Display, s, s.length())
    guard h != 0L else { return Err(Blocked) }
    Ok(() => drop_hold(h))
  })
}

///|
extern "C" fn bind_key(h : Int64, ticket : Int32, chord : UInt32) -> Int32 = "nb_machine_bind"

///|
extern "C" fn login(op : Int32) -> Int32 = "nb_machine_login"

///|
pub fn attach(source : @api.Source, app : Int64) -> (() -> Unit, () -> Unit) {
  let h = start(app)
  let mut live = h != 0L
  if live {
    source.controls(
      bind=(ticket, chord) => bind_key(h, ticket, chord),
      login~,
      reason=() => reason(app),
    )
  }
  let buf = Bytes::make(4096, 0)
  let drain = () => {
    while live {
      let code = next(h, buf, 2048)
      if code == 0 {
        break
      }
      if code < 0 {
        let text = @utf16.decode_lossy(buf[:-2 * code], endianness=Little)
        source.accept(9, text)
      } else {
        source.accept(code, "")
      }
    }
  }
  drain()
  (
    drain,
    () => {
      source.close()
      if live {
        stop(h)
        live = false
      }
    },
  )
}

///|
extern "C" fn reason(app : Int64) -> Int32 = "nb_machine_reason"

///|
#borrow(s, buf)
extern "C" fn shell(op : Int32, s : String, n : Int32, buf : Bytes) -> Int32 = "nb_machine_shell"

///|
fn run(op : Int32, text : String) -> Result[Unit, @services.Failure] {
  match shell(op, text, text.length(), b"") {
    1 => Ok(())
    -1 => Err(Absent(Unsupported))
    _ => Err(Blocked)
  }
}

///|
pub fn find_text() -> Result[String, @services.Failure] {
  let buf = Bytes::make(131072, 0)
  match shell(0, "", 0, buf) {
    -1 => Err(Absent(Unsupported))
    n if n >= 0 && n <= 65536 =>
      Ok(@utf16.decode_lossy(buf[:n * 2], endianness=Little))
    _ => Err(Invalid)
  }
}

///|
pub fn set_find_text(text : String) -> Result[Unit, @services.Failure] {
  guard text.length() <= 65536 else { return Err(Invalid) }
  run(1, text)
}

///|
pub fn characters() -> Result[Unit, @services.Failure] {
  run(2, "")
}

///|
extern "C" fn stop_launch() -> Unit = "nb_launch_close"

///|
/// True means the vote started. Only a normal exit after unanimous approval launches a new process.
pub fn restart(
  manager : @desktop.SignalWindowManager,
  failed~ : (@services.Failure) -> Unit = _ => (),
) -> Bool {
  guard run(4, "") is Ok(_) else { return false }
  manager.request_guarded_quit(() => {
    manager.on_exit(normal => {
      if normal {
        stop_launch()
        if run(3, "") is Err(error) {
          failed(error)
        }
      }
    })
    true
  })
}
