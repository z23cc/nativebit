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
  if !phase.is_empty() && phase.iter().all(c => c >= '0' && c <= '9') {
    let original = "http://127.0.0.1:" + phase + "/chain/0"
    check_picture(bus, drain, disk, original)
    require(
      get(original, 100) is Some(e) && e.data.length() == 33,
      "redirected disk key",
    )
    println("PICTURE_REDIRECT_PASS")
    return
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

///|
fn check_picture(
  bus : @desktop.Desktop,
  drain : () -> Unit,
  disk : @picture.Disk,
  url : String,
) -> Unit {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=300.0,
    viewport_h=200.0,
  )
  let root = driver.mount_root(1UL).unwrap()
  driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(
        @engine.MockPixelPort::new(),
        images=@engine.MockImagePort::new(),
      ),
    ),
  )
  let work = @signal_work.FrameWork::install(driver).unwrap()
  let port = @desktop_http.port(bus)
  defer port.close()
  let pictures = @picture.Pictures::new(
    driver,
    root.scope(),
    port.bind(work, root.scope()).unwrap(),
    disk~,
    loopback=true,
  )
  let node = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(40.0)).with_h(Pt(20.0)),
  )
  require(root.append(node), "append")
  let status = driver.bind_image(node, () => pictures.source(url))
  for i in 1..<500 {
    sleep(5000)
    drain()
    driver.set_frame_time((i * 5).to_uint64())
    if driver.begin_frame_ext(
        300.0,
        200.0,
        1.0,
        @nb.Color::rgb(0, 0, 0),
        @engine.DeterministicMetricsShaper::new(),
      )
      is Staged(_) {
      driver.on_submit_result_ext(Accepted)
    }
    if status() is Failed(_) {
      abort("picture redirect failed")
    }
    if status() is Shown(_) {
      return
    }
  }
  abort("timeout")
}
