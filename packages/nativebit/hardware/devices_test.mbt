///|
test "serial setup, one outstanding write, completion, disconnect and cleanup" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let ops = []
  let q : Array[(Int32, Double, Bytes)] = [(1, 0, b"COM2\t10\t9\t0\t0")]
  let link : @hardware.Link = {
    take: () => q.pop(),
    send: (op, b, t) => {
      ops.push((op, b, t))
      true
    },
    close: _ => ops.push((-1, b"", 0)),
  }
  let p : @hardware.Port = {
    start: (k, _, _) => if k == 3 { Some(link) } else { None },
    now_ms: () => 0,
  }
  assert_true(p.devices(sc, RequestSerialFromGesture) is Err(Unsupported))
  let d = p.devices(sc, Serial).unwrap()
  let events = []
  let step = () => d.step(e => events.push(e))
  step()
  let item : @hardware.DeviceInfo = {
    id: "COM2",
    vendor: 10,
    product: 9,
    page: 0,
    usage: 0,
  }
  assert_true(events == [Found([item])])
  assert_true(item.matches(vendor=10, product=9))
  assert_false(item.matches(vendor=10, usage=1))
  let s : @hardware.SerialConfig = {
    baud: 1000000,
    bits: 8,
    parity: Odd,
    stops: 2,
    hardware_flow: false,
    dtr: Some(true),
    rts: Some(false),
  }
  assert_true(
    d.open(item, serial={ ..s, hardware_flow: true, }) is Err(Invalid),
  )
  assert_true(d.open(item, serial={ ..s, baud: 0, }) is Err(Invalid))
  d.open(item, serial=s).unwrap()
  assert_true(ops == [(1227, b"COM2", 1000000)])
  q.push((2, 0, b""))
  step()
  assert_true(d.write(Serial(b"")) is Err(Invalid))
  d.write(Serial(b"abc")).unwrap()
  assert_true(d.write(Serial(b"d")) is Err(Busy))
  q.push((8, 0, b""))
  step()
  d.write(Serial(b"d")).unwrap()
  q.push((3, 0, b"123"))
  step()
  q.push((-1, 0, b""))
  step()
  assert_true(d.write(Serial(b"d")) is Err(Closed))
  sc.dispose()
  assert_true(
    events ==
    [Found([item]), Connected, Written, Input(b"123"), Failed(Disconnected)],
  )
  assert_true(ops.length() == 4)
}

///|
test "HID access refuses keyboards and mice, separates report ids and honors feature back pressure" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let q : Array[(Int32, Double, Bytes)] = []
  let ops = []
  let link : @hardware.Link = {
    take: () => q.pop(),
    send: (op, b, _) => {
      ops.push((op, b))
      true
    },
    close: _ => ops.push((-1, b"")),
  }
  let p : @hardware.Port = {
    start: (k, _, _) => if k == 6 { Some(link) } else { None },
    now_ms: () => 0,
  }
  let d = p.devices(sc, RequestHidFromGesture).unwrap()
  let item : @hardware.DeviceInfo = {
    id: "1",
    vendor: 15,
    product: 16,
    page: 1,
    usage: 6,
  }
  for usage in [1, 2, 6, 7] {
    assert_true(d.open({ ..item, usage, }) is Err(Denied))
  }
  assert_true(ops.is_empty())
  d.open({ ..item, page: 65280, }).unwrap()
  let events = []
  let send = (code, b) => {
    q.push((code, 0, b))
    d.step(e => events.push(e))
  }
  send(2, b"")
  send(6, b"\x05abc")
  d.write(GetFeature(2)).unwrap()
  assert_true(d.write(Output(5, b"x")) is Err(Busy))
  send(7, b"\x02y")
  d.write(SetFeature(3, b"\x00")).unwrap()
  send(8, b"")
  sc.dispose()
  send(6, b"\x01")
  assert_true(
    events == [Connected, Report(5, b"abc"), Feature(2, b"y"), Written],
  )
  assert_true(
    ops == [(1024, b"1"), (14, b"\x02"), (13, b"\x03\x00"), (-1, b"")],
  )
}
