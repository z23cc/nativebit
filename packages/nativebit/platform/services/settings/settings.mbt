///|
#borrow(buf)
extern "C" fn read(buf : Bytes, cap : Int32) -> Int32 = "nb_settings_read"

///|
extern "C" fn reader(handle : Int64) -> Int32 = "nb_settings_reader"

///|
extern "C" fn scrollbars(handle : Int64) -> Int32 = "nb_settings_scrollbars"

///|
fn flag(value : Int32) -> Bool? {
  match value {
    0 => Some(false)
    1 => Some(true)
    _ => None
  }
}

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
#borrow(buf)
extern "C" fn clock_read(buf : Bytes, cap : Int32) -> Int32 = "nb_settings_clock"

///|
extern "C" fn units() -> Int32 = "nb_settings_units"

///|
fn refresh_units(source : @api.Source) -> Unit {
  let n = units()
  source.publish_units(
    match n % 16 {
      1 => Some(Metric)
      2 => Some(Us)
      3 => Some(Uk)
      _ => None
    },
    match n / 16 {
      1 => Some(Celsius)
      2 => Some(Fahrenheit)
      _ => None
    },
  )
}

///|
fn refresh_clock(source : @api.Source, adjusted : Bool) -> Unit {
  let buf = Bytes::make(4096, 0)
  let n = clock_read(buf, 2048)
  source.publish_clock(
    if n > 0 && n <= 2048 {
      @utf16.decode_lossy(buf[:n * 2], endianness=Little)
    } else {
      "\n"
    },
    adjusted~,
  )
}

///|
pub struct Session {
  source : @api.Source
  priv mut attached : Bool
}

///|
pub fn Session::new() -> Session? {
  snapshot().map(s => {
    let source = @api.Source::new(s)
    refresh_clock(source, false)
    refresh_units(source)
    { source, attached: false, }
  })
}

///|
pub fn Session::attach(self : Session, app : Int64) -> (() -> Unit, () -> Unit) {
  guard !self.attached else { return (() => (), () => ()) }
  let h = start(app)
  guard h != 0L else { return (() => (), () => ()) }
  self.attached = true
  let mut live = true
  let drain = () => {
    guard live else { return }
    let change = take(h)
    if change != 0 {
      refresh_clock(self.source, change == 2)
      refresh_units(self.source)
      self.source.publish_reader(flag(reader(h)))
      self.source.publish_scrollbars(flag(scrollbars(h)))
      if snapshot() is Some(next) {
        self.source.publish(next)
      }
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
