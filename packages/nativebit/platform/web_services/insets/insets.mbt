///|
fn read() -> String = "host" "insets_read"

///|
fn register(f : FuncRef[() -> Unit]) -> Unit = "host" "insets_register"

///|
let shared : Ref[@api.Source?] = Ref(None)

///|
fn refresh() -> Unit {
  if shared.val is Some(source) && @api.decode(read()) is Some(next) {
    source.publish(next)
  }
}

///|
/// The shared insets source for this page, once the host hook is connected.
pub fn source() -> @api.Source? {
  if shared.val is None && @api.decode(read()) is Some(initial) {
    shared.val = Some(@api.Source::new(initial))
    register(fn() { refresh() })
  }
  shared.val
}
