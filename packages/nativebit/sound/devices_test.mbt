///|
test "devices follow the host and an output is chosen among them" {
  let graph = @signal.Graph::new()
  let scope = @signal.Scope::root(graph)
  let mut text = "O\u{0}a\u{0}Speakers\u{0}i\u{0}m\u{0}\u{0}"
  let log = []
  let mut choice = true
  let port = @sound.device_port(() => @sound.read_devices(text), id => {
    log.push("to \{id}")
    choice
  })
  let d = @sound.Devices::new(scope, port)
  let seen = []
  scope.effect(() => seen.push(d.outputs().map(x => x.id)))
  assert_eq(d.outputs(), [
    { id: "a", name: "Speakers", input: false, system: true, },
  ])
  assert_eq(d.inputs(), [{ id: "m", name: "", input: true, system: false, }])
  assert_eq(d.choose(Some("b")), Err(NoDevice))
  assert_eq(d.choose(Some("m")), Err(NoDevice))
  // The same list again tells nobody.
  port.changed()
  graph.flush() |> ignore
  text = "o\u{0}a\u{0}Speakers\u{0}O\u{0}b\u{0}耳机\u{0}"
  port.changed()
  graph.flush() |> ignore
  assert_eq(seen, [["a"], ["a", "b"]])
  assert_eq(d.choose(Some("b")), Ok(()))
  text = ""
  port.changed()
  assert_eq(d.chosen(), Some("b"))
  choice = false
  assert_eq(d.choose(None), Err(Unsupported))
  assert_eq(d.chosen(), Some("b"))
  scope.dispose()
  port.changed()
  assert_eq(log, ["to b", "to "])
  assert_eq(d.choose(None), Err(Closed))
  assert_eq(d.outputs(), [])
}

///|
test "all the devices of an app share its choice, and gone ones cost nothing" {
  let scope = @signal.Scope::root(@signal.Graph::new())
  let mut reads = 0
  let port = @sound.device_port(
    () => {
      reads += 1
      @sound.read_devices("O\u{0}a\u{0}A\u{0}o\u{0}b\u{0}B\u{0}")
    },
    _ => true,
  )
  for _ in 0..<200 {
    let page = scope.child()
    @sound.Devices::new(page, port) |> ignore
    page.dispose()
  }
  assert_eq(reads, 200)
  port.changed()
  assert_eq(reads, 200)
  let one = @sound.Devices::new(scope, port)
  let two = @sound.Devices::new(scope, port)
  assert_eq(one.choose(Some("b")), Ok(()))
  assert_eq(two.chosen(), Some("b"))
  assert_eq(two.choose(Some("a")), Ok(()))
  assert_eq(one.chosen(), Some("a"))
  assert_eq(@sound.Devices::new(scope, port).chosen(), Some("a"))
  assert_eq(one.choose(None), Ok(()))
  assert_eq(two.chosen(), None)
}

///|
test "a cut or empty list gives whole devices only" {
  assert_eq(@sound.read_devices(""), [])
  assert_eq(@sound.read_devices("\u{0}"), [])
  let cut = @sound.read_devices("o\u{0}a\u{0}A\u{0}o\u{0}b\u{0}B")
  assert_eq(cut.map(d => d.id), ["a"])
}
