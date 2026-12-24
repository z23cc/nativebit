///|
/// Window coordinates in points. Drop ends the visit without a further Leave.
#derive(Eq, Debug)
pub(all) enum FileDrag {
  Enter
  Over(Float, Float)
  Leave
  Drop(Float, Float, Array[String])
}

///|
#derive(Eq, Debug)
pub enum TextDrag {
  Enter
  Over(Float, Float)
  Leave
  Drop(Float, Float, String)
}

///|
priv struct FileZone {
  node : NodeHandle
  text : Bool
  filters : Array[String]
  send : (FileDrag) -> Unit
}

///|
pub fn SceneDriver::on_file_drag(
  self : SceneDriver,
  node : NodeHandle,
  handler : (FileDrag) -> Unit,
  accept~ : Array[String] = [],
) -> Bool {
  self.add_zone(node, handler, accept, false)
}

///|
pub fn SceneDriver::on_text_drag(
  self : SceneDriver,
  node : NodeHandle,
  handler : (TextDrag) -> Unit,
) -> Bool {
  self.add_zone(
    node,
    ev => {
      handler(
        match ev {
          Enter => Enter
          Over(x, y) => Over(x, y)
          Leave => Leave
          Drop(x, y, items) => Drop(x, y, items[0])
        },
      )
    },
    [],
    true,
  )
}

///|
fn SceneDriver::add_zone(
  self : SceneDriver,
  node : NodeHandle,
  handler : (FileDrag) -> Unit,
  accept : Array[String],
  text : Bool,
) -> Bool {
  let s = self.files
  guard s.live && self.owns_node(node) else { return false }
  let zone : FileZone = {
    node,
    text,
    filters: accept.map(f => f.to_lower()),
    send: handler,
  }
  s.zones.push(zone)
  node
  .scope()
  .on_cleanup(() => {
    s.zones.retain(z => !physical_equal(zone, z))
    if s.over is Some(old) && physical_equal(old, zone) {
      s.over = None
    }
  })
  true
}

///|
// One basename and MIME per file. Browsers hide names until drop.
fn FileZone::takes(self : FileZone, pairs : Array[String]) -> Bool {
  if self.filters.is_empty() {
    return true
  }
  for i = 0; i < pairs.length(); i = i + 2 {
    let name = pairs[i]
    let mime = pairs[i + 1]
    guard self.filters.any(f => {
      if f.contains("/") {
        mime == f ||
        (name == "" && mime == "") ||
        (f.has_suffix("/*") && mime.has_prefix(f[:f.length() - 1]))
      } else {
        name == "" ||
        name.has_suffix(if f.has_prefix(".") { f } else { "." + f })
      }
    }) else {
      return false
    }
  }
  true
}

///|
fn SceneDriver::file_zone(
  self : SceneDriver,
  x : Float,
  y : Float,
  types : String,
) -> FileZone? {
  let zones = self.files.zones
  guard types != "" && !zones.is_empty() else { return None }
  // A file offer always contains at least one NUL separator.
  let text = types == "text/plain"
  let pairs = if text {
    []
  } else {
    types.to_lower().split("\u{0}").map(v => v.to_owned()).to_array()
  }
  guard pairs.length() % 2 == 0 else { return None }
  for id in self.drop_path(x, y) {
    for i = zones.length() - 1; i >= 0; i = i - 1 {
      let z = zones[i]
      if z.text == text &&
        z.node.id() == id &&
        z.node.is_alive() &&
        z.takes(pairs) {
        return Some(z)
      }
    }
  }
  None
}

///|
pub fn SceneDriver::can_drop_files(
  self : SceneDriver,
  x : Float,
  y : Float,
  types : String,
) -> Bool {
  types != "" &&
  (
    (types != "text/plain" && self.drop_target(self.files) is Some(_)) ||
    self.file_zone(x, y, types) is Some(_)
  )
}

///|
/// Hints alternate basename and MIME type, separated by NUL. Empty exits.
/// Text uses the single hint "text/plain" and one string on drop.
pub fn SceneDriver::push_file_drag(
  self : SceneDriver,
  x : Float,
  y : Float,
  types : String,
  paths? : Array[String],
) -> Bool {
  let s = self.files
  let paths = paths.map(p => p.copy())
  // A rejected browser drop releases its one-use keys when the event returns.
  // Never replay them if a target appears before the input queue drains.
  let rejected = paths is Some(p) &&
    types != "" &&
    (
      (types == "text/plain" && (p.length() != 1 || p[0].is_empty())) ||
      !self.can_drop_files(x, y, types)
    )
  let deliver = () => {
    guard self.file_session_current(s) else { return false }
    let hints = if rejected {
      ""
    } else if paths is Some(_) && types == "" {
      if s.types == "text/plain" {
        ""
      } else {
        s.types
      }
    } else {
      types
    }
    s.types = if paths is None { hints } else { "" }
    let target = self.file_zone(x, y, hints)
    if s.over is Some(prev) && !(target is Some(z) && physical_equal(z, prev)) {
      s.over = None
      self.invoke_app(() => (prev.send)(Leave))
    }
    guard target is Some(z) && z.node.is_alive() else {
      guard hints != "text/plain" else { return false }
      if !rejected && paths is Some(files) {
        return self.apply_files_dropped(s, files)
      }
      return hints != "" && self.drop_target(s) is Some(_)
    }
    if s.over is None {
      s.over = Some(z)
      self.invoke_app(() => (z.send)(Enter))
      guard z.node.is_alive() && self.file_session_current(s) else {
        return false
      }
      if paths is Some(_) {
        self.invoke_app(() => (z.send)(Over(x, y)))
      }
    }
    guard z.node.is_alive() && self.file_session_current(s) else {
      return false
    }
    if paths is Some(files) {
      s.over = None
      self.invoke_app(() => (z.send)(Drop(x, y, files)))
    } else {
      self.invoke_app(() => (z.send)(Over(x, y)))
    }
    true
  }
  guard self.begin_consume(Deliver(() => deliver() |> ignore)) else {
    return !rejected && self.can_drop_files(x, y, types)
  }
  let accepted = deliver()
  self.end_consume()
  accepted
}
