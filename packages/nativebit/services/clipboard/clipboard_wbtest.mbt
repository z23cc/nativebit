///|
test "multi-cursor copy, expiry and change notification use one clipboard" {
  let log = []
  let c = connect(
    write=(name, data, text, html, ttl, done) => {
      log.push((name, data, text, html, ttl))
      done(Ok(()))
    },
    read=(_, done) => done(Ok(Some(b"\x00a"))),
    watch=cb => {
      if cb is Some(f) {
        f()
      }
      true
    },
    close=() => (),
  )
  let mut changes = 0
  let stop = c.watch(() => changes += 1).unwrap()
  assert_eq(changes, 1)
  stop()
  let name = "example.editor"
  c.write(name, b"\x00a", text="ab", html="<b>ab</b>", r => {
    if r is Err(_) {
      abort("write")
    }
  })
  c.read(name, r => if !(r is Ok(Some(b"\x00a"))) { abort("metadata") })
  c.copy_secret("temporary", clear_after_ms=1200, r => {
    if r is Err(_) {
      abort("secret")
    }
  })
  assert_eq(log.length(), 2)
  assert_eq(
    log[0],
    ("application/x-example.editor", b"\x00a", "ab", "<b>ab</b>", 0),
  )
  assert_eq(log[1], ("", b"", "temporary", "", 1200))
  let mut invalid = 0
  for bad in ["", "foo/bar", "html\u{0}text", "A"] {
    c.write(bad, b"a", text="ab", r => if r is Err(Invalid) { invalid += 1 })
  }
  c.write(name, Bytes::make(16777217, 0), text="ab", r => {
    if r is Err(Invalid) {
      invalid += 1
    }
  })
  c.copy_secret("temporary", clear_after_ms=0, r => {
    if r is Err(Invalid) {
      invalid += 1
    }
  })
  assert_eq(invalid, 6)
  assert_eq(log.length(), 2)
  c.close()
  c.read(name, r => if !(r is Err(Closed)) { abort("closed") })
}
