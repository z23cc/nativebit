///|
pub struct WebJsBundlePort {
  priv mut app_js_calls : Int32
  priv mut lifecycle_calls : Int32
  priv mut flush_pending : Bool
  priv mut drain_pending : Bool
}

///|
pub fn WebJsBundlePort::new() -> WebJsBundlePort {
  {
    app_js_calls: 0,
    lifecycle_calls: 0,
    flush_pending: false,
    drain_pending: false,
  }
}

///|
/// Application setup and action entries. The bridge counts runtime
/// housekeeping separately via lifecycle_calls.
pub fn WebJsBundlePort::app_js_calls(self : WebJsBundlePort) -> Int32 {
  self.app_js_calls
}

///|
pub fn WebJsBundlePort::lifecycle_calls(self : WebJsBundlePort) -> Int32 {
  self.lifecycle_calls
}

///|
pub fn WebJsBundlePort::request_work(
  self : WebJsBundlePort,
  drain~ : Bool = true,
) -> Unit {
  self.flush_pending = true
  self.drain_pending = self.drain_pending || drain
}

///|
fn WebJsBundlePort::needs_work(self : WebJsBundlePort) -> Bool {
  self.flush_pending || self.drain_pending
}

///|
fn app_load(meta : String) -> Int32 = "host" "nb_app_load"

///|
fn app_mount(scope : Int32, node : Int32) -> Int32 = "host" "nb_app_mount"

///|
fn app_dispatch(action : String, payload : String, generation : Int32) -> Int32 = "host" "nb_app_dispatch"

///|
fn app_flush() -> Int32 = "host" "nb_app_flush"

///|
fn app_drain(budget_ms : Int32) -> Int32 = "host" "nb_app_drain"

///|
fn app_dispose(scope : Int32) -> Int32 = "host" "nb_app_dispose"

///|
fn app_close() -> Int32 = "host" "nb_app_close"

///|
pub impl @runtime_abi.BundlePort for WebJsBundlePort with fn load(self, meta) {
  self.lifecycle_calls += 1
  app_load(meta)
}

///|
pub impl @runtime_abi.BundlePort for WebJsBundlePort with fn mount(
  self,
  scope,
  node,
) {
  self.app_js_calls += 1
  self.lifecycle_calls += 1
  app_mount(scope, node)
}

///|
pub impl @runtime_abi.BundlePort for WebJsBundlePort with fn dispatch(
  self,
  action,
  payload,
  generation,
) {
  self.app_js_calls += 1
  self.request_work(drain=false)
  self.lifecycle_calls += 1
  app_dispatch(action, payload, generation)
}

///|
pub impl @runtime_abi.BundlePort for WebJsBundlePort with fn flush(self) {
  guard self.flush_pending else { return 0 }
  self.flush_pending = false
  self.lifecycle_calls += 1
  let rc = app_flush()
  self.flush_pending = self.flush_pending || rc != 0
  rc
}

///|
pub impl @runtime_abi.BundlePort for WebJsBundlePort with fn drain(
  self,
  budget_ms,
) {
  guard self.drain_pending else { return 0 }
  self.drain_pending = false
  self.lifecycle_calls += 1
  let rc = app_drain(budget_ms)
  self.drain_pending = self.drain_pending || rc != 0
  rc
}

///|
pub impl @runtime_abi.BundlePort for WebJsBundlePort with fn dispose(
  self,
  scope,
) {
  self.lifecycle_calls += 1
  app_dispose(scope)
}

///|
pub impl @runtime_abi.BundlePort for WebJsBundlePort with fn close(self) {
  self.flush_pending = false
  self.drain_pending = false
  self.lifecycle_calls += 1
  app_close()
}
