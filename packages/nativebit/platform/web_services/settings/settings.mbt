///|
fn read() -> String = "host" "settings_read"

///|
fn register(f : FuncRef[() -> Unit]) -> Unit = "host" "settings_register"

///|
let shared : Ref[@api.Source?] = Ref(None)

///|
fn refresh() -> Unit {
  if shared.val is Some(source) && @api.decode(read()) is Some(next) {
    source.publish(next)
  }
}

///|
pub fn source() -> @api.Source? {
  if shared.val is None && @api.decode(read()) is Some(initial) {
    shared.val = Some(@api.Source::new(initial))
    register(fn() { refresh() })
  }
  shared.val
}
