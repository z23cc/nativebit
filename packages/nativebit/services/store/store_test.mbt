///|
test "writes publish to two window graphs only after persistence" {
  let mut full = false
  let log = []
  let store = @store.connect("{}", s => {
    log.push(s)
    if full {
      1
    } else {
      0
    }
  })
  let a = @signal.Scope::root(@signal.Graph::new())
  let b = @signal.Scope::root(@signal.Graph::new())
  let x = store.watch(a, "theme")
  let y = store.watch(b, "theme")
  assert_eq(x.get(), None)
  store.set("theme", "dark")
  assert_eq(x.get(), Some("dark"))
  assert_eq(y.get(), Some("dark"))
  full = true
  assert_true(
    (Ok(store.set("theme", "light")) catch { e => Err(e) })
    is Err(@store.DiskFull),
  )
  assert_eq(store.get("theme"), Some("dark"))
  assert_eq(y.get(), Some("dark"))
  full = false
  store.set("other", "v")
  assert_eq(y.writes(), 1)
  a.dispose()
  store.reload("{\"theme\":\"external\"}")
  assert_eq(y.get(), Some("external"))
  store.remove("theme")
  assert_eq(y.get(), None)
  store.clear()
  assert_eq(log.length(), 5)
  b.dispose()
  store.close()
  assert_true(
    (Ok(store.get("theme")) catch { e => Err(e) }) is Err(@store.Closed),
  )
  assert_true(
    (Ok(store.set("theme", "a")) catch { e => Err(e) }) is Err(@store.Closed),
  )
}

///|
test "limit named values and encoded bytes before changing data" {
  let s = @store.fake()
  for i in 0..<256 {
    s.set(i.to_string(), "")
  }
  assert_true(
    (Ok(s.set("full", "")) catch { e => Err(e) }) is Err(@store.Limit),
  )
  s.set("1", "a")
  assert_eq(s.names().length(), 256)
  s.clear()
  assert_true(
    (Ok(s.set("x", "海".repeat(24000))) catch { e => Err(e) })
    is Err(@store.Limit),
  )
  assert_true((Ok(s.set("", "x")) catch { e => Err(e) }) is Err(@store.Invalid))
  assert_true(s.names().is_empty())
}

///|
test "typed recovery preserves original first and rejects overlapping writes" {
  for bad in ["", "[]", "{", "{\"k\":0}", "{\"x\":\"a\",\"x\":\"b\"}"] {
    let saved = []
    let s = @store.connect(bad, text => {
      saved.push(text)
      0
    })
    assert_true(s.recovered is Some(BrokenFile))
    assert_true(s.names().is_empty())
    assert_eq(saved, [""])
  }
  assert_true(
    (Ok(@store.connect("x", _ => 2)) catch { e => Err(e) }) is Err(@store.Io),
  )
  let nested = Ref(false)
  let active = Ref(@store.fake())
  let s = @store.connect("{}", _ => {
    nested.val = (Ok(active.val.clear()) catch { e => Err(e) })
      is Err(@store.Busy)
    0
  })
  active.val = s
  s.set("a", "b")
  assert_true(nested.val)
  assert_eq(s.get("a"), Some("b"))
}
