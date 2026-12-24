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
  center(bus, aumid~, scheme~).notifications
}

///|
#borrow(buf)
extern "C" fn take_ids(buf : Bytes, cap : Int32) -> Int32 = "nb_notify_ids"

///|
#borrow(id)
extern "C" fn develop(id : String, n : Int32) -> Int32 = "nb_notify_develop"

///|
/// Explicit opt-in for a Windows development build. Close before exit to remove its shortcut.
pub fn register_development(
  bus : @desktop.Desktop,
  id : String,
) -> Result[@api.Center, @services.Failure] {
  match develop(id, id.length()) {
    1 => Ok(open_center(bus, 1))
    -1 => Err(Absent(Unsupported))
    -2 => Err(Invalid)
    -3 => Err(Busy)
    code => Err(Os(code))
  }
}

///|
pub fn center(
  bus : @desktop.Desktop,
  aumid~ : String = "",
  scheme~ : String = "",
) -> @api.Center {
  let config = aumid + "\u0000" + scheme
  let mode = setup(config, config.length())
  open_center(bus, mode)
}

///|
fn open_center(bus : @desktop.Desktop, mode : Int32) -> @api.Center {
  let status = match mode {
    1 | 2 => @services.Available
    0 => NeedsPackage
    _ => Unsupported
  }
  @api.connect_center(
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
    focus=true,
    history=if take_ids(b"", 0) < 0 {
      None
    } else {
      Some(() => {
        let buf = Bytes::make(131072, 0)
        let n = take_ids(buf, 65536)
        @utf16.decode_lossy(buf[:n * 2], endianness=Little)
      })
    },
  )
}
