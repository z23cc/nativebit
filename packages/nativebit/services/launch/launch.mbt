///|
#derive(Eq)
pub(all) enum Arrival {
  Url(String)
  Files(Array[String])
  Args(Array[String], String)
  Reopen(Bool)
  Overflow
  Notification(Activation)
  Search(String)
  Task(UInt32)
}

///|
pub fn absent() -> @services.Events[Arrival] {
  { listen: _ => () => (), }
}

///|
struct Source {
  take : () -> String
  schemes : Array[String]
  listeners : Map[Int32, (Arrival) -> Unit]
  mut next : Int32
  mut draining : Bool
  mut closed : Bool
}

///|
pub fn Source::new(take : () -> String, schemes : Array[String]) -> Source {
  {
    take,
    schemes: schemes.map(s => s.to_lower()),
    listeners: Map([]),
    next: 0,
    draining: false,
    closed: false,
  }
}

///|
fn Source::url(self : Source, s : String) -> Arrival? {
  guard s.find(":") is Some(i) &&
    i > 0 &&
    self.schemes.contains(s[:i].to_owned().to_lower()) else {
    return None
  }
  let rest = s[i + 1:]
  if rest.has_prefix("nb-toast/") {
    let parts = rest[9:].split("/").map(x => x.to_owned()).collect()
    return if parts.length() <= 2 { activation(parts) } else { None }
  }
  Some(Url(s))
}

///|
/// Only the canonical decimal spelling emitted by the desktop adapters.
fn task(s : String) -> Arrival? {
  guard !s.is_empty() && s.length() <= 10 && s[0] != 48 else { return None }
  let mut id = 0L
  for unit in s {
    guard unit.is_ascii_digit() else { return None }
    id = id * 10L + (unit.to_int() - 48).to_int64()
  }
  if id > 4294967295L {
    None
  } else {
    Some(Task(id.to_uint()))
  }
}

///|
fn Source::decode(self : Source, wire : String) -> Arrival? {
  let body = wire[1:].to_owned()
  match wire[0] {
    116 => task(body)
    115 => if body.is_empty() { None } else { Some(Search(body)) }
    110 => activation(body.split("\u0000").map(x => x.to_owned()).collect())
    117 => self.url(body)
    102 => Some(Files(body.split("\u0000").map(s => s.to_owned()).collect()))
    97 => {
      let fields = body.split("\u0000")
      guard fields.next() is Some(cwd) else { return None }
      let args = fields.map(s => s.to_owned()).collect()
      match args {
        ["--nb-url", url] => self.url(url)
        ["--nb-file", path] => Some(Files([path]))
        ["--nb-task", id] => task(id)
        ["--nb-url", ..] | ["--nb-file", ..] | ["--nb-task", ..] => None
        _ => Some(Args(args, cwd.to_owned()))
      }
    }
    118 => Some(Reopen(true))
    114 => Some(Reopen(false))
    _ => Some(Overflow)
  }
}

///|
/// Native and browser queues retain cold arrivals until the first listener.
pub fn Source::drain(self : Source) -> Unit {
  if self.draining {
    return
  }
  self.draining = true
  defer {
    self.draining = false
  }
  for _ in 0..<65 {
    if self.listeners.is_empty() {
      break
    }
    let s = (self.take)()
    if s.is_empty() {
      break
    }
    if self.decode(s) is Some(event) {
      for key in self.listeners.keys().collect() {
        if self.listeners.get(key) is Some(f) {
          f(event)
        }
      }
    }
  }
}

///|
pub fn Source::events(self : Source) -> @services.Events[Arrival] {
  {
    listen: f => {
      if self.closed {
        return () => ()
      }
      self.next += 1
      let key = self.next
      self.listeners[key] = f
      self.drain()
      () => self.listeners.remove(key)
    },
  }
}

///|
pub fn Source::close(self : Source) -> Unit {
  self.closed = true
  self.listeners.clear()
}

///|
#derive(Eq)
pub(all) enum Activation {
  Click(String)
  Action(String, String)
  Reply(String, String, String)
}

///|
pub fn identifier(s : String) -> Bool {
  guard s.length() > 0 && s.length() <= 64 else { return false }
  for c in s {
    if !(c.is_ascii_alphabetic() || c.is_ascii_digit() || c is ('_' | '-' | '.')) {
      return false
    }
  }
  true
}

///|
fn activation(parts : Array[String]) -> Arrival? {
  guard parts.length() > 0 && identifier(parts[0]) else { return None }
  match parts {
    [id] => Some(Notification(Click(id)))
    [id, key] if identifier(key) => Some(Notification(Action(id, key)))
    [id, key, text] if identifier(key) && text.length() <= 4096 =>
      Some(Notification(Reply(id, key, text)))
    _ => None
  }
}

///|
pub struct AppInfo {
  name : String
  version : String
  build : String
  identifier : String
  resources : String
  priv assets : String
}

///|
pub fn AppInfo::decode(text : String) -> Result[AppInfo, @services.Failure] {
  match text.split("\u0000").map(s => s.to_owned()).collect() {
    [resources, name, version, build, identifier] =>
      Ok({ name, version, build, identifier, resources, assets: "assets", })
    [resources, name, version, build, identifier, assets] =>
      Ok({ name, version, build, identifier, resources, assets, })
    _ => Err(Absent(NeedsPackage))
  }
}

///|
/// Resolve a portable file name under the bundle's assets. Without app
/// information (plain moon run), use assets/ in the working directory.
pub fn asset(name : String, info? : AppInfo) -> String? {
  for part in name.split("/") {
    guard !part.is_empty() &&
      !part.has_prefix(".") &&
      !part.has_suffix(".") &&
      !part.has_suffix(" ") &&
      part
      .iter()
      .all(c => {
        c is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | ' ' | '.' | '_' | '-')
      }) else {
      return None
    }
  }
  guard info is Some(app) else { return Some("assets/" + name) }
  let base = app.resources
  let web = base.has_prefix("https://") || base.has_prefix("http://")
  if web {
    return Some(
      base.trim_end(chars="/").to_owned() +
      "/assets/" +
      name.replace_all(old=" ", new="%20"),
    )
  }
  // The CLI records the project's absolute directory in development.
  let root = if app.assets.has_prefix("/") ||
    app.assets.contains(":") ||
    app.assets.has_prefix("\\") {
    app.assets
  } else {
    base + "/" + app.assets
  }
  Some(root + "/" + name)
}
