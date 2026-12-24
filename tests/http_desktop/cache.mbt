///|
fn check_disk(phase : String) -> Unit {
  let bus = @desktop.Desktop::new(f => f())
  let (drain, detach) = bus.attach(1L)
  defer detach()
  let disk = @desktop_picture.disk(bus, "nativebit.picture.test", budget=180)
  let entry : @picture.Entry = {
    data: Bytes::make(90, b'\xff'),
    tag: "\"v1\"",
    modified: "then",
    control: "max-age=120",
  }
  let url = "https://example.test/秘密.png?token=private"
  fn get(key : String, limit : Int32) -> @picture.Entry? {
    let mut called = false
    let mut found = None
    (disk.read)(key, limit, (value, age) => {
      require(age >= 0, "invalid cache age")
      found = value
      called = true
    })
    for _ in 0..<200 {
      drain()
      if called {
        return found
      }
      sleep(10000)
    }
    abort("disk timeout")
  }
  if phase == "write" {
    require(get(url, 100) is None, "cold miss")
    (disk.write)(url, Some(entry))
    require(get(url, 89) is None, "read bypassed byte limit")
    guard get(url, 100) is Some(v) else { abort("cache miss after write") }
    require(
      v.tag == entry.tag &&
      v.modified == entry.modified &&
      v.control == entry.control &&
      v.data == entry.data,
      "round trip",
    )
  } else {
    require(get(url, 100) is None, "corrupt file hit")
    (disk.write)(url, Some(entry))
    require(get(url, 100) is Some(_), "replace")
    sleep(50000)
    (disk.write)(url + "2", Some(entry))
    require(
      get(url, 100) is None && get(url + "2", 100) is Some(_),
      "evict oldest",
    )
    (disk.write)(url + "2", None)
    require(get(url + "2", 100) is None, "invalidation")
  }
  println("PICTURE_DISK_PASS " + phase)
}
