///|
fn read() -> String = "host" "settings_read"

///|
fn register(f : FuncRef[() -> Unit]) -> Unit = "host" "settings_register"

///|
let shared : Ref[@api.Source?] = Ref(None)

///|
fn clock_read() -> String = "host" "settings_clock"

///|
fn refresh() -> Unit {
  if shared.val is Some(source) && @api.decode(read()) is Some(next) {
    let raw = clock_read()
    source.publish_clock(raw[1:].to_owned(), adjusted=raw.has_prefix("1"))
    source.publish(next)
  }
}

///|
pub fn source() -> @api.Source? {
  if shared.val is None && @api.decode(read()) is Some(initial) {
    shared.val = Some(@api.Source::new(initial))
    refresh()
    register(fn() { refresh() })
  }
  shared.val
}
