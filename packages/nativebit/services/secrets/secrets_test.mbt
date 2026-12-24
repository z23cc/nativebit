///|
test "fake only records keys, distinguishes empty from missing and enforces bytes" {
  let names = []
  let api = @secrets.fake(name => names.push(name))
  let result = []
  let get = () => {
    (api.get.call)("user", r => {
      result.push(
        match r {
          Ok(Some(v)) => v.reveal().length()
          Ok(None) => -1
          Err(_) => -2
        },
      )
    })
    |> ignore
  }
  get()
  let set = n => {
    (api.set.call)(("user", @secrets.Secret::new(Bytes::make(n, b'\x7f'))), r => {
      result.push(
        if r is Ok(Saved) {
          1
        } else if r is Err(Invalid) {
          0
        } else {
          -2
        },
      )
    })
    |> ignore
  }
  set(0)
  get()
  set(2560)
  set(2561)
  get()
  (api.remove.call)("user", _ => ()) |> ignore
  get()
  assert_eq(result, [-1, 1, 0, 1, 0, 2560, -1])
  assert_eq(names, Array::make(7, "user"))
  let web = @secrets.unsupported()
  assert_true((web.get.status)() is Unsupported)
}

///|
test "locked refused and cancelled are distinct from absence" {
  let seen = []
  let api = @secrets.connect((_, name, _) => {
    if name == "a" {
      Err(Locked)
    } else if name == "b" {
      Err(Refused)
    } else {
      Err(Cancelled)
    }
  })
  for key in ["a", "b", "c", "invalid/key"] {
    (api.get.call)(key, r => seen.push(r)) |> ignore
  }
  assert_true(seen is [Err(Locked), Err(Refused), Err(Cancelled), Err(Invalid)])
}
