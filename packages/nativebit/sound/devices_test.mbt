///|
test "devices follow the host and an output is chosen among them" {
  let graph = @signal.Graph::new()
  let scope = @signal.Scope::root(graph)
  let mut text = "O\u{0}a\u{0}Speakers\u{0}i\u{0}m\u{0}\u{0}"
  let mut notify = () => ()
  let log = []
  let mut choice = true
  let port = @sound.device_port(
    () => @sound.read_devices(text),
    f => {
      notify = f
      () => log.push("stop")
    },
    id => {
      log.push("to \{id}")
      choice
    },
  )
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
  notify()
  graph.flush() |> ignore
  text = "o\u{0}a\u{0}Speakers\u{0}O\u{0}b\u{0}耳机\u{0}"
  notify()
  graph.flush() |> ignore
  assert_eq(seen, [["a"], ["a", "b"]])
  assert_eq(d.choose(Some("b")), Ok(()))
  text = ""
  notify()
  assert_eq(d.chosen(), Some("b"))
  choice = false
  assert_eq(d.choose(None), Err(Unsupported))
  assert_eq(d.chosen(), Some("b"))
  scope.dispose()
  notify()
  assert_eq(log, ["to b", "to ", "stop"])
  assert_eq(d.choose(None), Err(Closed))
  assert_eq(d.outputs(), [])
}

///|
test "a cut or empty list gives whole devices only" {
  assert_eq(@sound.read_devices(""), [])
  assert_eq(@sound.read_devices("\u{0}"), [])
  let cut = @sound.read_devices("o\u{0}a\u{0}A\u{0}o\u{0}b\u{0}B")
  assert_eq(cut.map(d => d.id), ["a"])
}
