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
/// The devices for `Devices::new`. Attach `bus` first, it brings the changes.
pub fn devices(bus : @desktop.Desktop) -> @api.DevicePort {
  @api.device_port(
    () => {
      let out = FixedArray::make(65536, b'\x00')
      let n = list_devices(out, out.length())
      @api.read_devices(@utf8.decode_lossy(Bytes::makei(n, i => out[i])))
    },
    changed => {
      let mut live = true
      bus.watch(ticket => {
        if live {
          watch_devices(bus.handle, ticket)
          changed()
        }
        live
      })
      |> ignore
      () => live = false
    },
    id => {
      choose_device(id, id.length())
      true
    },
  )
}
