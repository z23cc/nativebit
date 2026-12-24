///|
test "MIDI access is explicit, list changes do not open and input keeps first-byte time" {
  let scope = @signal.Scope::root(@signal.Graph::new())
  let opens = []
  let packets : Array[(Int32, Double, Bytes)] = [
    (1, 0, b"I123\tKeys\nO9\tPad\n"),
    (1, 0, b"I123\tKeys\n"),
  ]
  let port : @hardware.Port = {
    now_ms: () => 100.0,
    start: (k, _, _) => {
      opens.push(k)
      Some({
        take: () => {
          if packets.is_empty() {
            None
          } else {
            Some(packets.remove(0))
          }
        },
        send: (op, id, _) => {
          opens.push(op)
          id == b"123"
        },
        close: _ => opens.push(-1),
      })
    },
  }
  assert_true(opens.is_empty())
  let m = port.midi(scope, sysex=true).unwrap()
  let events = []
  let input : @hardware.Endpoint = { id: "123", name: "Keys", input: true, }
  m.step(e => events.push(e))
  assert_true(events[1] == Ports([input]))
  assert_true(opens == [2])
  m.open(input).unwrap()
  assert_true(m.open(input) is Err(Busy))
  packets.append([
    (2, 0, b""),
    (3, 12, b"\x90\x30"),
    (3, 9, b"\xf8\x21\x40\x00\xf0\x7e"),
    (3, 5, b"\xf8\x00\xf7\x01\x02"),
  ])
  events.clear()
  m.step(e => events.push(e))
  assert_true(
    events ==
    [
      Opened,
      Message(91, b"\xf8"),
      Message(88, b"\x90\x30\x21"),
      Message(91, b"\x90\x40\x00"),
      Message(95, b"\xf8"),
      Message(91, b"\xf0\x7e\x00\xf7"),
    ],
  )
  packets.append([
    (3, 0, b"\xf0"),
    (3, 0, Bytes::make(65535, 1)),
    (3, 0, b"\xf7\x90\x30"),
    (4, 9, b""),
    (3, 0, b"\x7f\x40\x00\xf6"),
    (-1, 0, b""),
  ])
  events.clear()
  m.step(e => events.push(e))
  assert_true(
    events ==
    [
      Error(Overflow(1)),
      Error(Overflow(9)),
      Message(100, b"\xf6"),
      Error(Disconnected),
    ],
  )
  scope.dispose()
  assert_true(opens == [2, 1, -1])
}

///|
test "MIDI output validates complete messages, converts deadlines and closes only used channels" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let out = []
  let cleanup = []
  let ready : Array[(Int32, Double, Bytes)] = [
    (2, 0, b""),
    (3, 0, b"\xf0\x01\xf7"),
  ]
  let p : @hardware.Port = {
    now_ms: () => 45.0,
    start: (k, _, _) => {
      if k == 1 {
        Some({
          send: (op, b, ms) => {
            out.push((op, b, ms))
            true
          },
          take: () => {
            if ready.is_empty() {
              None
            } else {
              Some(ready.remove(0))
            }
          },
          close: mask => cleanup.push(mask),
        })
      } else {
        None
      }
    },
  }
  assert_true(p.midi(sc, sysex=true) is Err(Unsupported))
  let m = p.midi(sc).unwrap()
  m.open({ id: "A", name: "Port", input: false, }).unwrap()
  assert_true(m.send(b"\xf8") is Err(Busy))
  let events = []
  m.step(e => events.push(e))
  assert_true(events == [Opened])
  for
    b in [b"", b"\xf0\xf7", b"\x90\x01", b"\x90\xfa\x00", b"\xff\xff", b"\x42"] {
    assert_true(m.send(b) is Err(Invalid))
  }
  assert_true(m.send(b"\xf8", at_ms=0.0 / 0.0) is Err(Invalid))
  m.send(b"\x92\x01\x02", at_ms=50).unwrap()
  m.send(b"\xbf\x7b\x00", at_ms=42).unwrap()
  assert_true(
    out == [(2, b"A", 0), (0, b"\x92\x01\x02", 5), (0, b"\xbf\x7b\x00", 0)],
  )
  sc.dispose()
  m.close()
  assert_true(cleanup == [0x8004])
  assert_true(m.send(b"\xf8") is Err(Closed))
}
