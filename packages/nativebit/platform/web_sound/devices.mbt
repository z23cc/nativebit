///|
fn watch_devices(f : FuncRef[(String) -> Unit]) -> Unit = "host" "sound_watch"

///|
fn choose_device(id : String) -> Int32 = "host" "sound_choose"

///|
let listed : Ref[String] = Ref("")

///|
let shared : Ref[@api.DevicePort?] = Ref(None)

///|
/// The devices for `Devices::new`. Install connectSound in setup. Until the
/// page may use the microphone the browser names none.
pub fn devices() -> @api.DevicePort {
  if shared.val is Some(port) {
    return port
  }
  let port = @api.device_port(() => @api.read_devices(listed.val), id => {
    choose_device(id) != 0
  })
  shared.val = Some(port)
  watch_devices(fn(text) {
    listed.val = text
    if shared.val is Some(port) {
      port.changed()
    }
  })
  port
}
