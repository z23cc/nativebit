///|
fn take() -> String = "host" "launch_take"

///|
fn register(f : FuncRef[() -> Unit]) -> Unit = "host" "launch_register"

///|
let source : Ref[@api.Source?] = Ref(None)

///|
fn drain() -> Unit {
  if source.val is Some(s) {
    s.drain()
  }
}

///|
pub fn events(schemes~ : Array[String] = []) -> @services.Events[@api.Arrival] {
  if source.val is Some(s) {
    return s.events()
  }
  let s = @api.Source::new(take, schemes)
  source.val = Some(s)
  register(fn() { drain() })
  s.events()
}

///|
fn info() -> String = "host" "app_info"

///|
pub fn app_info() -> Result[@api.AppInfo, @services.Failure] {
  @api.AppInfo::decode(info())
}
