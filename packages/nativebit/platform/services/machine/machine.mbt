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
    source.controls(bind=(ticket, chord) => bind_key(h, ticket, chord), login~)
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
