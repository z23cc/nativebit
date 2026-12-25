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
/// The one place an app has its devices and its choice in. Every `Devices` on
/// it hears of both.
struct DevicePort {
  list : () -> Array[Device]
  choose : (String) -> Bool
  mut chosen : String?
  listeners : Array[(Array[Device]) -> Unit]
}

///|
/// `choose` gets the id of an output, or "" for that of the system, and answers
/// false where there is no choice. The host calls `changed`. Supply a fake here
/// in tests.
pub fn device_port(
  list : () -> Array[Device],
  choose : (String) -> Bool,
) -> DevicePort {
  { list, choose, chosen: None, listeners: [], }
}

///|
/// Reads the list again and tells every `Devices`.
pub fn DevicePort::changed(self : DevicePort) -> Unit {
  guard !self.listeners.is_empty() else { return }
  let list = (self.list)()
  for tell in self.listeners.copy() {
    tell(list)
  }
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
/// Any number of them can share a port.
pub fn Devices::new(scope : @signal.Scope, port : DevicePort) -> Devices {
  let list = scope.signal((port.list)())
  let choice = scope.signal(port.chosen)
  let tell = all => {
    if !scope.is_disposed() {
      list.set_if_changed(all) |> ignore
      choice.set_if_changed(port.chosen) |> ignore
    }
  }
  port.listeners.push(tell)
  scope.on_cleanup(() => port.listeners.retain(f => !physical_equal(f, tell)))
  { scope, port, list, choice, }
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
  self.port.chosen = id
  self.port.changed()
  Ok(())
}

///|
/// The app's last choice, also while that device is gone. Tracked.
pub fn Devices::chosen(self : Devices) -> String? {
  if self.scope.is_disposed() {
    None
  } else {
    self.choice.get()
  }
}
