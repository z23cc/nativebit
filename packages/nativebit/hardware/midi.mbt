///|
#derive(Eq)
pub(all) enum Failure {
  Unsupported
  Denied
  Disconnected
  Invalid
  Busy
  Closed
  Overflow(Int32)
}

///|
pub(all) struct Link {
  take : () -> (Int32, Double, Bytes)?
  send : (Int32, Bytes, Double) -> Bool
  close : (Int32) -> Unit
}

///|
pub(all) struct Port {
  start : (Int32, String, Int32) -> Link?
  now_ms : () -> Double
}

///|
#derive(Eq)
pub(all) struct Endpoint {
  id : String
  name : String
  input : Bool
}

///|
#derive(Eq)
pub(all) enum MidiEvent {
  Ports(Array[Endpoint])
  Opened
  Message(Double, Bytes)
  Error(Failure)
}

///|
struct Decoder {
  sysex : Bool
  mut start : Double
  mut status : Byte
  data : Array[Byte]
}

///|
pub fn Decoder::new(sysex~ : Bool = false) -> Decoder {
  { sysex, start: 0, status: 0, data: [], }
}

///|
fn length(b : Byte) -> Int32 {
  match b {
    0x80..<=0xbf | 0xe0..<=0xef | 0xf2 => 3
    0xc0..<=0xdf | 0xf1 | 0xf3 => 2
    0xf6 | 0xf8 | 0xfa..<=0xfc | 0xfe | 0xff => 1
    _ => 0
  }
}

///|
pub fn Decoder::feed(d : Decoder, t : Double, b : Byte) -> MidiEvent? {
  guard b < 0xf8 else {
    guard length(b) == 1 else { return None }
    return Some(Message(t, Bytes::make(1, b)))
  }
  if b >= 0x80 && !(b == 0xf7 && d.status == 0xf0) {
    d.data.clear()
    d.status = if length(b) > 0 || (b == 0xf0 && d.sysex) { b } else { 0 }
  }
  guard d.status != 0 else { return None }
  if d.data.is_empty() {
    d.start = t
    d.data.push(d.status)
  }
  if b < 0x80 || b == 0xf7 {
    d.data.push(b)
  }
  if d.status == 0xf0 && b != 0xf7 {
    guard d.data.length() >= 65536 else { return None }
    d.status = 0
    return Some(Error(Overflow(1)))
  }
  guard d.data.length() >= length(d.status) else { return None }
  let msg = Bytes::from_array(d.data)
  d.data.clear()
  if d.status >= 0xf0 {
    d.status = 0
  }
  Some(Message(d.start, msg))
}

///|
struct Midi {
  port : Port
  link : Link
  decoder : Decoder
  mut mode : Int32
  mut channels : Int32
}

///|
pub fn Midi::close(m : Midi) -> Unit {
  if m.mode >= 0 {
    m.mode = -1
    (m.link.close)(m.channels)
  }
}

///|
pub fn Port::midi(
  p : Port,
  sc : @signal.Scope,
  sysex~ : Bool = false,
) -> Result[Midi, Failure] {
  guard !sc.is_disposed() else { return Err(Closed) }
  let kind = if sysex { 2 } else { 1 }
  guard (p.start)(kind, "", 0) is Some(link) else { return Err(Unsupported) }
  let m : Midi = {
    port: p,
    link,
    decoder: Decoder::new(sysex~),
    mode: 0,
    channels: 0,
  }
  sc.on_cleanup(() => m.close())
  Ok(m)
}

///|
pub fn Midi::open(m : Midi, device : Endpoint) -> Result[Unit, Failure] {
  guard m.mode >= 0 else { return Err(Closed) }
  guard m.mode == 0 else { return Err(Busy) }
  let op = if device.input { 1 } else { 2 }
  let id = @utf8.encode(device.id)
  guard (m.link.send)(op, id, 0) else {
    m.close()
    return Err(Disconnected)
  }
  m.mode = op
  Ok(())
}

///|
pub fn Midi::send(
  m : Midi,
  b : Bytes,
  at_ms? : Double,
) -> Result[Unit, Failure] {
  guard m.mode >= 0 else { return Err(Closed) }
  guard m.mode == 3 else { return Err(Busy) }
  let n = b.length()
  guard n > 0 && n <= 65536 else { return Err(Invalid) }
  let status = b[0]
  let end = if status == 0xf0 { n - 1 } else { n }
  if status == 0xf0 {
    let allowed = m.decoder.sysex
    guard n > 1 && b[end] == 0xf7 && allowed else { return Err(Invalid) }
  } else {
    guard length(status) == n else { return Err(Invalid) }
  }
  for i in 1..<end {
    guard b[i] < 0x80 else { return Err(Invalid) }
  }
  let delay = if at_ms is Some(t) { t - (m.port.now_ms)() } else { 0.0 }
  guard delay.is_finite() && delay <= 86400000 else { return Err(Invalid) }
  let ms = if delay > 0 { delay } else { 0.0 }
  guard (m.link.send)(0, b, ms) else { return Err(Busy) }
  if status < 0xf0 {
    m.channels = m.channels | (1 << (status.to_int() & 15))
  }
  Ok(())
}

///|
pub fn Midi::step(m : Midi, emit : (MidiEvent) -> Unit) -> Unit {
  while m.mode >= 0 {
    guard (m.link.take)() is Some((code, value, data)) else { break }
    match code {
      1 => {
        let ports = []
        for line in @utf8.decode_lossy(data).split("\n") {
          if line.split_once("\t") is Some((key, name)) && key.length() > 1 {
            let id = key[1:].to_owned()
            let input = key[0] == 73
            ports.push({ id, input, name: name.to_owned(), })
          }
        }
        emit(Ports(ports))
      }
      2 => {
        m.mode = if m.mode == 2 { 3 } else { m.mode }
        emit(Opened)
      }
      3 => {
        let t = (m.port.now_ms)() - value
        for b in data {
          guard m.mode >= 0 else { break }
          if m.decoder.feed(t, b) is Some(e) {
            emit(e)
          }
        }
      }
      4 => {
        m.decoder.data.clear()
        m.decoder.status = 0
        emit(Error(Overflow(value.to_int())))
      }
      _ => {
        m.close()
        emit(Error(if code == -2 { Denied } else { Disconnected }))
      }
    }
  }
}
