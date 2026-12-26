///|
priv struct Recorder {
  mut submits : Int32
  mut clipboard : String
  // Answer every other submit with `Retry`, as a window without a drawable does.
  retry_alternate : Bool
  mut retries : Int32
}

///|
impl @signal_host.SignalWindowPort for Recorder with fn submit(self, _) {
  self.submits = self.submits + 1
  if self.retry_alternate && self.submits % 2 == 1 {
    self.retries = self.retries + 1
    return Retry
  }
  Accepted
}

///|
impl @signal_host.SignalWindowPort for Recorder with fn sync_ime_model(
  _,
  _,
  _,
  _,
  _,
  _,
  _,
  _,
  _,
) {
  ()
}

///|
impl @signal_host.SignalWindowPort for Recorder with fn sync_ime_geometry(
  _,
  _,
  _,
  _,
) {
  ()
}

///|
impl @signal_host.SignalWindowPort for Recorder with fn discard_ime(_, _) {
  ()
}

///|
impl @signal_host.SignalWindowPort for Recorder with fn write_clipboard(
  self,
  text,
) {
  self.clipboard = text
}

///|
impl @signal_host.SignalWindowPort for Recorder with fn read_clipboard(self) {
  self.clipboard
}

///|
impl @signal_host.SignalWindowPort for Recorder with fn ax_active(_) {
  false
}

///|
impl @signal_host.SignalWindowPort for Recorder with fn ax_expire(_, _) {
  false
}

///|
impl @signal_host.SignalWindowPort for Recorder with fn publish_ax(_, _, _) {
  true
}

///|
impl @signal_host.SignalWindowPort for Recorder with fn now_ns(_) {
  0UL
}

///|
test "the deterministic check passes headlessly and its digest is the shared one" {
  let app = @signal_min.MinApp::load(platform="headless")
  let rec : Recorder = {
    submits: 0,
    clipboard: "",
    retry_alternate: false,
    retries: 0,
  }
  let port = @signal_min.CheckPort::new(rec)
  let sig = @signal_host.SignalHost::new(
    app.host(),
    port,
    width_pt=Float::from_int(@signal_min.check_width_pt),
    height_pt=Float::from_int(@signal_min.check_height_pt),
  )
  let report = @signal_min.run_check(
    app,
    sig,
    port,
    @engine.DeterministicMetricsShaper::new(),
  )
  assert_eq(app.clicks(), 1)
  assert_eq(app.text(), "hi你")
  assert_eq(app.picked(), "syn-10")
  assert_true(rec.submits > 0)
  assert_eq(app.host().close(), 0)
  assert_eq(report.digest(), @signal_min.expected_digest)
}

///|
test "a window that asks to retry frames gets them again after idling, with the same digest" {
  let app = @signal_min.MinApp::load(platform="headless")
  let rec : Recorder = {
    submits: 0,
    clipboard: "",
    retry_alternate: true,
    retries: 0,
  }
  let port = @signal_min.CheckPort::new(rec)
  let sig = @signal_host.SignalHost::new(
    app.host(),
    port,
    width_pt=Float::from_int(@signal_min.check_width_pt),
    height_pt=Float::from_int(@signal_min.check_height_pt),
  )
  let mut idles = 0
  let report = @signal_min.run_check(
    app,
    sig,
    port,
    @engine.DeterministicMetricsShaper::new(),
    idle=() => idles = idles + 1,
  )
  assert_true(rec.retries > 0)
  assert_eq(idles, rec.retries)
  assert_eq(app.picked(), "syn-10")
  assert_eq(app.host().close(), 0)
  assert_eq(report.digest(), @signal_min.expected_digest)
}

///|
test "the digest keeps text that is drawn while its node is hidden from input and AX" {
  // `set_hidden` withdraws input and AX only; the text is still painted, so a user sees it.
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=300.0,
    viewport_h=200.0,
  )
  let root = driver
    .mount_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(200.0)),
    )
    .unwrap()
  let scope = driver.root_scope()
  let note = @signal.NodeHandle::text(
    scope,
    driver.scene(),
    2UL,
    "Drawn while hidden",
    layout=@engine.LayoutStyle::default().with_h(Pt(20.0)),
  )
  assert_true(root.append(note))
  assert_true(driver.set_hidden(note, true))
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(Accepted),
  )
  let digest = @signal_min.check_digest(driver, FixedArray::make(0, b'\x00'))
  assert_true(digest.contains("  Text \"Drawn while hidden\"\n"))
  assert_true(digest.contains("[visible]\nDrawn while hidden\n"))
}
