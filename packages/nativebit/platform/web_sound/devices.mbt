///|
fn watch_devices(f : FuncRef[(String) -> Unit]) -> Unit = "host" "sound_watch"

///|
fn choose_device(id : String) -> Int32 = "host" "sound_choose"

///|
let listed : Ref[String] = Ref("")

///|
let watchers : Array[() -> Unit] = []

///|
/// The devices for `Devices::new`. Install connectSound in setup. Until the
/// page may use the microphone the browser names none.
pub fn devices() -> @api.DevicePort {
  @api.device_port(
    () => @api.read_devices(listed.val),
    changed => {
      watchers.push(changed)
      watch_devices(fn(text) {
        listed.val = text
        for f in watchers.copy() {
          f()
        }
      })
      () => watchers.retain(f => !physical_equal(f, changed))
    },
    id => choose_device(id) != 0,
  )
}
