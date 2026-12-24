///|
test "each window removes exactly its own listener" {
  let source = Source::new(decode("de\nDE\n1\n1\n100\n0\n0").unwrap())
  let a = @signal.Scope::root(@signal.Graph::new())
  let b = a.child()
  source.watch(a) |> ignore
  source.watch(b) |> ignore
  assert_eq(source.listeners.length(), 2)
  b.dispose()
  assert_eq(source.listeners.length(), 1)
  a.dispose()
  assert_eq(source.listeners.length(), 0)
}
