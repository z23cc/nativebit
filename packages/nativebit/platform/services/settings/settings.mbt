///|
#borrow(buf)
extern "C" fn read(buf : Bytes, cap : Int32) -> Int32 = "nb_settings_read"

///|
extern "C" fn start(app : Int64) -> Int64 = "nb_settings_start"

///|
extern "C" fn take(handle : Int64) -> Int32 = "nb_settings_take"

///|
extern "C" fn stop(handle : Int64) -> Unit = "nb_settings_stop"

///|
fn snapshot() -> @api.Snapshot? {
  let buf = Bytes::make(65536, 0)
  let n = read(buf, buf.length() / 2)
  guard n > 0 && n <= buf.length() / 2 else { return None }
  @api.decode(@utf16.decode_lossy(buf[:n * 2], endianness=Little))
}

///|
pub struct Session {
  source : @api.Source
  priv mut attached : Bool
}

///|
pub fn Session::new() -> Session? {
  snapshot().map(s => { source: @api.Source::new(s), attached: false, })
}

///|
pub fn Session::attach(self : Session, app : Int64) -> (() -> Unit, () -> Unit) {
  guard !self.attached else { return (() => (), () => ()) }
  let h = start(app)
  guard h != 0L else { return (() => (), () => ()) }
  self.attached = true
  let mut live = true
  let drain = () => {
    if live && take(h) != 0 && snapshot() is Some(next) {
      self.source.publish(next)
    }
  }
  drain()
  (
    drain,
    () => {
      if live {
        live = false
        self.attached = false
        stop(h)
      }
    },
  )
}
