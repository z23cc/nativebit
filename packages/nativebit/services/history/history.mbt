///|
/// One location per window. The application maps locations to its own page ids.
struct History {
  scope : @signal.Scope
  value : @signal.Signal[String]
  write : (String, Bool) -> String
  traverse : (Int32, String) -> Unit
}

///|
fn valid(path : String) -> Bool {
  if !path.has_prefix("/") ||
    path.has_prefix("//") ||
    path.contains("\\") ||
    path.iter().any(c => c < ' ' || c == '\u{7f}') {
    return false
  }
  let end = path
    .find("?")
    .unwrap_or(path.length())
    .min(path.find("#").unwrap_or(path.length()))
  for part in path[:end].split("/") {
    let segment = part.to_owned().to_lower().replace_all(old="%2e", new=".")
    if segment == "." || segment == ".." {
      return false
    }
  }
  true
}

///|
/// Adapter boundary. A write returns the committed location, or the empty
/// string on failure. Traversal publishes only once its destination is known.
pub fn connect(
  scope : @signal.Scope,
  initial : String,
  write : (String, Bool) -> String,
  traverse : (Int32, String) -> Unit,
  subscribe : ((String) -> Unit) -> () -> Unit,
) -> History {
  let value = scope.signal(if valid(initial) { initial } else { "/" })
  let history = { scope, value, write, traverse, }
  scope.on_cleanup(
    subscribe(path => {
      if !scope.is_disposed() && valid(path) {
        value.set_if_changed(path) |> ignore
      }
    }),
  )
  history
}

///|
/// The oldest entry expires when the window has more than 1,000 entries.
pub fn memory(scope : @signal.Scope, initial~ : String = "/") -> History {
  let entries = [if valid(initial) { initial } else { "/" }]
  let mut index = 0
  let mut notify : (String) -> Unit = _ => ()
  connect(
    scope,
    entries[0],
    (path, replace) => {
      if !replace {
        while entries.length() > index + 1 {
          entries.pop() |> ignore
        }
        if entries.length() == 1000 {
          entries.remove(0) |> ignore
        } else {
          index += 1
        }
        entries.push(path)
      } else {
        entries[index] = path
      }
      path
    },
    (delta, parent) => {
      if !parent.is_empty() && (index == 0 || entries[index - 1] != parent) {
        entries[index] = parent
      } else {
        guard index + delta >= 0 && index + delta < entries.length() else {
          return
        }
        index += delta
      }
      notify(entries[index])
    },
    publish => {
      notify = publish
      () => notify = _ => ()
    },
  )
}

///|
pub fn History::current(self : History) -> String {
  self.value.get()
}

///|
fn History::commit(self : History, path : String, replace : Bool) -> Bool {
  guard !self.scope.is_disposed() && valid(path) else { return false }
  let location = (self.write)(path, replace)
  guard valid(location) else { return false }
  self.value.set_if_changed(location) |> ignore
  true
}

///|
pub fn History::push(self : History, path : String) -> Bool {
  self.commit(path, false)
}

///|
pub fn History::replace(self : History, path : String) -> Bool {
  self.commit(path, true)
}

///|
/// Pass the stack's parent on an in-app back action. A deep link without
/// that predecessor replaces the current entry instead of leaving the app.
pub fn History::back(self : History, parent? : String) -> Unit {
  if !self.scope.is_disposed() && (parent is None || valid(parent.unwrap())) {
    (self.traverse)(-1, parent.unwrap_or(""))
  }
}

///|
pub fn History::forward(self : History) -> Unit {
  if !self.scope.is_disposed() {
    (self.traverse)(1, "")
  }
}

///|
/// Install once, before other launch listeners drain cold arrivals.
/// Map registered protocols to an internal path and handle files and other
/// arrivals in the same callback. An explicit launch wins over restored state.
pub fn History::launch(
  self : History,
  arrivals : @services.Events[@launch.Arrival],
  handle : (@launch.Arrival) -> String?,
) -> Unit {
  guard !self.scope.is_disposed() else { return }
  let mut cold = true
  let mut linked = false
  let receive = (event : @launch.Arrival) => {
    if event is Url(_) {
      linked = true
    }
    if handle(event) is Some(path) {
      if cold {
        if path != self.value.peek() {
          self.replace(path) |> ignore
        }
      } else {
        self.push(path) |> ignore
      }
    }
  }
  self.scope.on_cleanup((arrivals.listen)(receive))
  if !linked {
    receive(Url(self.value.peek()))
  }
  cold = false
}

///|
pub struct Leave {
  dirty : () -> Bool
  priv confirm : () -> Bool
}

///|
pub fn Leave::new(dirty : () -> Bool, confirm : () -> Bool) -> Leave {
  { dirty, confirm, }
}

///|
/// Bind to the native window's on_close for both a close and a quit.
pub fn Leave::allow(self : Leave) -> Bool {
  !(self.dirty)() || (self.confirm)()
}
