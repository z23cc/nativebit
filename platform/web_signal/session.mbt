///|
fn host_publish_ax_snapshot(packed : String, len : Int32) -> Unit = "host" "publish_ax_snapshot"

///|
fn host_ax_stage_value(
  revision : UInt32,
  id_lo : UInt32,
  id_hi : UInt32,
  value : String,
) -> Unit = "host" "ax_stage_value"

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
/// With external values, pass the packet's revision for the staging key.
pub fn SignalWebDriver::publish_ax_bytes(
  self : SignalWebDriver,
  bytes : FixedArray[Byte],
  revision~ : UInt32 = 0U,
  external_values~ : Array[(UInt64, String)] = [],
) -> Unit {
  guard self.accepting_ax else { return }
  for (id, value) in external_values {
    host_ax_stage_value(revision, id.to_uint(), (id >> 32).to_uint(), value)
  }
  host_publish_ax_snapshot(@web.pack_bytes_u16(bytes), bytes.length())
}

///|
/// Only statuses that the bundle has read can drive its status effects.
/// Comparing them in MoonBit also observes native controls and backend updates.
fn SignalWebDriver::refresh_form_statuses(self : SignalWebDriver) -> Unit {
  guard self.driver().phase() is Idle else { return }
  let stale : Array[Int32] = []
  for form, previous in self.form_statuses {
    let current = self.host.nb_rt_form_status_json(form)
    if current == stale_form_status {
      stale.push(form)
    } else if current != previous {
      self.form_statuses[form] = current
      self.bundle.request_work(drain=false)
    }
  }
  for form in stale {
    self.form_statuses.remove(form)
  }
}
