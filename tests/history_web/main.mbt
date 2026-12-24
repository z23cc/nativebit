///|
let scope : @signal.Scope = @signal.Scope::root(@signal.Graph::new())

///|
let edited : @signal.Signal[Bool] = scope.signal(false)

///|
let h : @history.History = @web.history(
  scope,
  leave=@history.Leave::new(() => edited.get(), () => false),
)

///|
#export_name("start")
pub fn start() -> Unit {
  h.launch(@startup.events(schemes=["web+notes"]), fn(a) {
    match a {
      Url(s) if s.has_prefix("web+notes:") => Some(s[10:].to_owned())
      _ => None
    }
  })
  scope.graph().flush() |> ignore
}

///|
#export_name("read")
pub fn read() -> String {
  h.current()
}

///|
#export_name("write")
pub fn write(path : String, replace : Bool) -> Bool {
  if replace {
    h.replace(path)
  } else {
    h.push(path)
  }
}

///|
#export_name("back")
pub fn back(parent : String) -> Unit {
  if parent == "" {
    h.back()
  } else {
    h.back(parent~)
  }
}

///|
#export_name("forward")
pub fn forward() -> Unit {
  h.forward()
}

///|
#export_name("dirty")
pub fn dirty(value : Bool) -> Unit {
  edited.set(value)
  scope.graph().flush() |> ignore
}

///|
#export_name("close")
pub fn close() -> Unit {
  scope.dispose()
}
