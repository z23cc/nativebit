///|
test "spawn checks every field before passing a length-delimited argv to the host" {
  let scope = @signal.Scope::root(@signal.Graph::new())
  let mut wire = ""
  let port = @process.connect((_, block, argc, parent, max, _) => {
    wire = "\{argc}:\{parent}:\{max}:" +
      block.replace_all(old="\u0000", new="|")
    Err(Busy)
  })
  let receive = _ => ()
  assert_true(
    port.spawn(scope, "p", ["", "a b"], receive, max_bytes=33L, cwd="/", env={
      "A": "=1",
    })
    is Err(Busy),
  )
  assert_eq(wire, "3:false:33:/|p||a b|A==1|")
  assert_true(port.spawn(scope, "p", [], receive, max_bytes=0L) is Err(Busy))
  assert_eq(wire, "1:true:0:|p|")
  wire = ""
  for s in ["x\u0000y", "z".repeat(32768)] {
    assert_true(port.spawn(scope, s, [], receive, max_bytes=0L) is Err(Invalid))
    assert_true(
      port.spawn(scope, "p", [s], receive, max_bytes=0L) is Err(Invalid),
    )
    assert_true(
      port.spawn(scope, "p", [], receive, cwd=s, max_bytes=0L) is Err(Invalid),
    )
    assert_true(
      port.spawn(scope, "p", [], receive, env={ "a": s }, max_bytes=0L)
      is Err(Invalid),
    )
  }
  assert_true(port.spawn(scope, "", [], receive, max_bytes=0L) is Err(Invalid))
  assert_true(
    port.spawn(scope, "p", [], receive, max_bytes=-1L) is Err(Invalid),
  )
  assert_true(
    port.spawn(scope, "p", [], receive, env={ "a=b": "c" }, max_bytes=0L)
    is Err(Invalid),
  )
  assert_true(
    @process.unsupported().spawn(scope, "p", [], receive, max_bytes=8L)
    is Err(Unsupported),
  )
  scope.dispose()
  assert_true(port.spawn(scope, "p", [], receive, max_bytes=0L) is Err(Closed))
  assert_eq(wire, "")
}
