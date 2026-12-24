///|
#borrow(config)
extern "C" fn setup(config : String, n : Int32) -> Int32 = "nb_notify_init"

///|
#borrow(s)
extern "C" fn send(
  bus : Int64,
  ticket : Int32,
  op : Int32,
  s : String,
  n : Int32,
) -> Unit = "nb_notify_send"

///|
extern "C" fn shutdown() -> Unit = "nb_notify_close"

///|
/// Call once after launch.start, before attaching the app or creating a window.
pub fn notifications(
  bus : @desktop.Desktop,
  aumid~ : String = "",
  scheme~ : String = "",
) -> @api.Notifications {
  let config = aumid + "\u0000" + scheme
  let mode = setup(config, config.length())
  let status = match mode {
    1 | 2 => @services.Available
    0 => NeedsPackage
    _ => Unsupported
  }
  @api.connect(
    status,
    mode == 2,
    (op, s, done) => {
      if bus.handle == 0L {
        done(Err(Closed))
        return
      }
      bus.pump.submit(
        id => send(bus.handle, id, op, s, s.length()),
        code => if code == -2147024809 { Err(Invalid) } else { Ok(code) },
        done,
      )
      |> ignore
    },
    () => if mode > 0 { shutdown() },
  )
}
