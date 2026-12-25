///|
test "many lists of sound devices take one wait of the bus" {
  let root = @signal.Scope::root(@signal.Graph::new())
  for _ in 0..<2 {
    let bus = @desktop.Desktop::new(f => f())
    let (_, stop) = bus.attach(0L)
    defer stop()
    // The list is read, no device is opened.
    for _ in 0..<200 {
      let page = root.child()
      @sound.Devices::new(page, @device.devices(bus)) |> ignore
      page.dispose()
    }
    let mut waits = 0
    while bus.watch(_ => true) is Ok(_) {
      waits += 1
    }
    assert_eq(waits, 63)
  }
}
