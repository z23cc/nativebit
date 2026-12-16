///|
fn host_publish_ax_snapshot(packed : String, len : Int32) -> Unit = "host" "publish_ax_snapshot"

///|
/// Loads the compiler's embedded row template manifest and mounts the bundle.
pub fn SignalWebDriver::mount_bundle(
  self : SignalWebDriver,
  templates_json : String,
) -> Int32 {
  let rc = self.host().load(self.bundle, templates_json)
  if rc != 0 {
    return rc
  }
  self.host().mount()
}

///|
pub fn SignalWebDriver::set_primary_mod(
  self : SignalWebDriver,
  mods : UInt32,
) -> Unit {
  self.driver().set_primary_mod(mods)
}

///|
/// Schedules a bundle drain and flush for asynchronous work. Native scroll and
/// paint run without calling app JS when no application work was requested.
pub fn SignalWebDriver::request_bundle_work(self : SignalWebDriver) -> Unit {
  if self.host().state() is Mounted {
    self.bundle.request_work()
  }
}

///|
/// Publishes AX bytes only while the Accepted frame's encoder runs.
pub fn SignalWebDriver::publish_ax_bytes(
  self : SignalWebDriver,
  bytes : FixedArray[Byte],
) -> Unit {
  if self.accepting_ax {
    host_publish_ax_snapshot(@web.pack_bytes_u16(bytes), bytes.length())
  }
}
