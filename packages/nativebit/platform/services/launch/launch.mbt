///|
#borrow(key)
extern "C" fn begin(key : String, n : Int32) -> Int32 = "nb_launch_start"

///|
#borrow(buf)
extern "C" fn take(buf : Bytes) -> Int32 = "nb_launch_take"

///|
extern "C" fn attach(app : Int64) -> Int32 = "nb_launch_attach"

///|
extern "C" fn stop() -> Unit = "nb_launch_close"

///|
pub struct Session {
  events : @services.Events[@api.Arrival]
  priv source : @api.Source
  priv mut closed : Bool
}

///|
/// Start before creating windows. None acknowledges forwarding to a primary.
pub fn start(
  schemes~ : Array[String] = [],
  single_instance? : String,
) -> Result[Session?, @services.Failure] {
  if single_instance is Some(key) {
    guard !key.is_empty() && key.length() <= 40 else { return Err(Invalid) }
    for c in key {
      if !(c.is_ascii_alphabetic() ||
        c.is_ascii_digit() ||
        c is ('.' | '-' | '_')) {
        return Err(Invalid)
      }
    }
  }
  let key = single_instance.unwrap_or("")
  match begin(key, key.length()) {
    -1 => Ok(None)
    0 => {
      let buf = Bytes::make(1048576, 0)
      let source = @api.Source::new(
        () => {
          let n = take(buf)
          @utf16.decode_lossy(buf[:n], endianness=Little)
        },
        schemes,
      )
      Ok(Some({ source, events: source.events(), closed: false, }))
    }
    n => Err(Os(n))
  }
}

///|
pub fn Session::close(self : Session) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.source.close()
  stop()
}

///|
pub fn Session::attach(self : Session, app : Int64) -> (() -> Unit, () -> Unit) {
  if self.closed || attach(app) == 0 {
    self.close()
    return (() => (), () => ())
  }
  self.source.drain()
  (() => self.source.drain(), () => self.close())
}

///|
#borrow(buf)
extern "C" fn info(buf : Bytes) -> Int32 = "nb_app_info"

///|
pub fn app_info() -> Result[@api.AppInfo, @services.Failure] {
  let buf = Bytes::make(73728, 0)
  let n = info(buf)
  @api.AppInfo::decode(@utf16.decode_lossy(buf[:n], endianness=Little))
}
