///|
/// A sound device. `id` stays the same over a restart, `name` is for people and
/// can be empty in a browser. `system` marks the one the system uses.
#derive(Eq, Debug)
pub(all) struct Device {
  id : String
  name : String
  input : Bool
  system : Bool
}

///|
struct DevicePort {
  list : () -> Array[Device]
  watch : (() -> Unit) -> () -> Unit
  choose : (String) -> Bool
}

///|
/// `watch` calls back on each change until its answer is called. `choose` gets
/// the id of an output, or "" for that of the system, and answers false where
/// there is no choice. Supply a fake here in tests.
pub fn device_port(
  list : () -> Array[Device],
  watch : (() -> Unit) -> () -> Unit,
  choose : (String) -> Bool,
) -> DevicePort {
  { list, watch, choose, }
}

///|
/// What the hosts send: a letter, the id and the name of each device, every one
/// ended by a zero. The letter is `i` or `o`, a capital for the system's own.
pub fn read_devices(text : String) -> Array[Device] {
  let parts = text.split("\u{0}").map(s => s.to_owned()).to_array()
  let devices = []
  for i = 0; i + 3 < parts.length(); i = i + 3 {
    let kind = parts[i]
    devices.push(Device::{
      id: parts[i + 1],
      name: parts[i + 2],
      input: kind is ("i" | "I"),
      system: kind is ("I" | "O"),
    })
  }
  devices
}

///|
/// The sound devices of the machine as a list that changes.
struct Devices {
  scope : @signal.Scope
  port : DevicePort
  list : @signal.Signal[Array[Device]]
  choice : @signal.Signal[String?]
}

///|
/// Follows the devices until `scope` ends. It opens none and asks for nothing.
pub fn Devices::new(scope : @signal.Scope, port : DevicePort) -> Devices {
  let list = scope.signal((port.list)())
  let stop = (port.watch)(() => {
    if !scope.is_disposed() {
      list.set_if_changed((port.list)()) |> ignore
    }
  })
  scope.on_cleanup(stop)
  { scope, port, list, choice: scope.signal(None), }
}

///|
/// Tracked. Some systems fill the list a moment after the start.
pub fn Devices::outputs(self : Devices) -> Array[Device] {
  if self.scope.is_disposed() {
    []
  } else {
    self.list.get().filter(d => !d.input)
  }
}

///|
/// Tracked.
pub fn Devices::inputs(self : Devices) -> Array[Device] {
  if self.scope.is_disposed() {
    []
  } else {
    self.list.get().filter(d => d.input)
  }
}

///|
/// Plays the clips and streams of this app on the output `id`, or with `None`
/// on that of the system again. The setting of the system stays as it is.
/// `Unsupported` where an app has no choice, `NoDevice` for an id that is not
/// in `outputs`. While the chosen device is gone the system's output plays.
pub fn Devices::choose(self : Devices, id : String?) -> Result[Unit, Failure] {
  guard !self.scope.is_disposed() else { return Err(Closed) }
  if id is Some(id) && !self.list.peek().iter().any(d => !d.input && d.id == id) {
    return Err(NoDevice)
  }
  guard (self.port.choose)(id.unwrap_or("")) else { return Err(Unsupported) }
  self.choice.set(id)
  Ok(())
}

///|
/// The last choice, also while that device is gone. Tracked.
pub fn Devices::chosen(self : Devices) -> String? {
  if self.scope.is_disposed() {
    None
  } else {
    self.choice.get()
  }
}
