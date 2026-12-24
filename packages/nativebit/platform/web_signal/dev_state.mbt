///|
/// Opens the development store of a page served by `nativebit dev`; the
/// store adapter refuses pages without the dev marker.
pub fn[A] arm_dev_state(entry : SignalWebEntry[A]) -> Unit {
  ignore(entry)
  let store = Some(@store_web.open()) catch { _ => None }
  @signal_persist.provide_dev_state(store)
}
