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
