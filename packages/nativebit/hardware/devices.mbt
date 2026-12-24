///|
pub(all) enum Scan {
  Serial
  Hid
  RequestSerialFromGesture
  RequestHidFromGesture
}

///|
pub(all) enum Parity {
  Even
  Odd
  NoParity
}

///|
pub(all) struct SerialConfig {
  baud : Int32
  bits : Int32
  parity : Parity
  stops : Int32
  hardware_flow : Bool
  dtr : Bool?
  rts : Bool?
}

///|
#derive(Eq)
pub(all) struct DeviceInfo {
  id : String
  vendor : Int32
  product : Int32
  page : Int32
  usage : Int32
}

///|
pub fn DeviceInfo::protected_input(i : DeviceInfo) -> Bool {
  i.page == 7 || (i.page == 1 && i.usage is (1 | 2 | 6 | 7))
}

///|
pub fn DeviceInfo::matches(
  i : DeviceInfo,
  vendor? : Int32,
  product? : Int32,
  page? : Int32,
  usage? : Int32,
) -> Bool {
  vendor.unwrap_or(i.vendor) == i.vendor &&
  product.unwrap_or(i.product) == i.product &&
  page.unwrap_or(i.page) == i.page &&
  usage.unwrap_or(i.usage) == i.usage
}

///|
#derive(Eq)
pub(all) enum DeviceEvent {
  Found(Array[DeviceInfo])
  Connected
  Input(Bytes)
  Report(Byte, Bytes)
  Feature(Byte, Bytes)
  Written
  Failed(Failure)
}

///|
struct Devices {
  link : Link
  hid : Bool
  // -1 closed, 0 choosing, 1 opening, 2 ready, 3 writing
  mut state : Int32
}

///|
pub fn Devices::close(d : Devices) -> Unit {
  if d.state >= 0 {
    d.state = -1
    (d.link.close)(0)
  }
}

///|
pub fn Port::devices(
  p : Port,
  sc : @signal.Scope,
  scan : Scan,
) -> Result[Devices, Failure] {
  guard !sc.is_disposed() else { return Err(Closed) }
  let k = match scan {
    Serial => 3
    Hid => 4
    RequestSerialFromGesture => 5
    RequestHidFromGesture => 6
  }
  guard (p.start)(k, "", 0) is Some(link) else { return Err(Unsupported) }
  let d : Devices = { link, hid: k % 2 == 0, state: 0, }
  sc.on_cleanup(() => d.close())
  Ok(d)
}

///|
pub fn Devices::open(
  d : Devices,
  item : DeviceInfo,
  serial? : SerialConfig,
) -> Result[Unit, Failure] {
  guard d.state >= 0 else { return Err(Closed) }
  guard d.state == 0 else { return Err(Busy) }
  let id = @utf8.encode(item.id)
  let mut config = 0
  let mut baud = 0
  if serial is Some(s) {
    guard !d.hid &&
      s.baud > 0 &&
      s.baud <= 4000000 &&
      (s.bits == 7 || s.bits == 8) &&
      (s.stops == 1 || s.stops == 2) &&
      !(s.hardware_flow && s.rts is Some(_)) else {
      return Err(Invalid)
    }
    let flag = fn(b : Bool?) {
      match b {
        None => 0
        Some(false) => 1
        Some(true) => 2
      }
    }
    baud = s.baud
    config = s.bits -
      7 +
      2 * (s.stops - 1) +
      4 *
      (match s.parity {
        NoParity => 0
        Even => 1
        Odd => 2
      }) +
      (if s.hardware_flow { 16 } else { 0 }) +
      32 * flag(s.dtr) +
      128 * flag(s.rts)
  } else {
    guard d.hid else { return Err(Invalid) }
    guard !item.protected_input() else { return Err(Denied) }
  }
  guard (d.link.send)(1024 + config, id, baud.to_double()) else {
    d.close()
    return Err(Invalid)
  }
  d.state = 1
  Ok(())
}

///|
pub(all) enum Transfer {
  Serial(Bytes)
  Output(Byte, Bytes)
  SetFeature(Byte, Bytes)
  GetFeature(Byte)
}

///|
pub fn Devices::write(d : Devices, request : Transfer) -> Result[Unit, Failure] {
  guard d.state >= 0 else { return Err(Closed) }
  guard d.state == 2 else { return Err(Busy) }
  let (op, b) = match request {
    Serial(b) => (11, b)
    Output(id, b) => (12, Bytes::make(1, id) + b)
    SetFeature(id, b) => (13, Bytes::make(1, id) + b)
    GetFeature(id) => (14, Bytes::make(1, id))
  }
  guard (op != 11) == d.hid && b.length() > 0 && b.length() <= 65536 else {
    return Err(Invalid)
  }
  guard (d.link.send)(op, b, 0) else { return Err(Invalid) }
  d.state = 3
  Ok(())
}

///|
pub fn Devices::step(d : Devices, emit : (DeviceEvent) -> Unit) -> Unit {
  while d.state >= 0 {
    guard (d.link.take)() is Some((code, v, b)) else { break }
    match code {
      1 => {
        let items = []
        for line in @utf8.decode_lossy(b).split("\n") {
          let cols = line.split("\t").to_array()
          if cols.length() == 5 {
            let num = i => @string.parse_int(cols[i]) catch { _ => 0 }
            items.push({
              id: cols[0].to_owned(),
              vendor: num(1),
              product: num(2),
              page: num(3),
              usage: num(4),
            })
          }
        }
        emit(Found(items))
      }
      2 => {
        d.state = 2
        emit(Connected)
      }
      3 => emit(Input(b))
      4 => emit(Failed(Overflow(v.to_int())))
      6 | 7 => {
        guard b.length() > 0 else { continue }
        let data = b[1:].to_owned()
        if code == 7 {
          d.state = 2
          emit(Feature(b[0], data))
        } else {
          emit(Report(b[0], data))
        }
      }
      8 => {
        d.state = 2
        emit(Written)
      }
      _ => {
        d.close()
        emit(Failed(if code == -2 { Denied } else { Disconnected }))
      }
    }
  }
}
