///|
#borrow(out)
extern "C" fn list_devices(out : FixedArray[Byte], cap : Int32) -> Int32 = "nb_sound_devices"

///|
/// Finishes the ticket on the next change.
extern "C" fn watch_devices(bus : Int64, ticket : Int32) = "nb_sound_watch"

///|
#borrow(id)
extern "C" fn choose_device(id : String, len : Int32) = "nb_sound_choose"

///|
/// The host has one choice for the process, so there is one port.
let port : @api.DevicePort = @api.device_port(
  () => {
    let out = FixedArray::make(65536, b'\x00')
    let n = list_devices(out, out.length())
    @api.read_devices(@utf8.decode_lossy(Bytes::makei(n, i => out[i])))
  },
  id => {
    choose_device(id, id.length())
    true
  },
)

///|
let watched : Array[@desktop.Desktop] = []

///|
/// The devices for `Devices::new`. Attach `bus` first, it brings the changes and
/// spends one wait on them for good.
pub fn devices(bus : @desktop.Desktop) -> @api.DevicePort {
  watched.retain(b => b.handle != 0L)
  if !watched.iter().any(b => physical_equal(b, bus)) &&
    bus.watch(ticket => {
      watch_devices(bus.handle, ticket)
      port.changed()
      true
    })
    is Ok(_) {
    watched.push(bus)
  }
  port
}
