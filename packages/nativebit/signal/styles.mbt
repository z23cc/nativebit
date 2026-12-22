///|
/// A scope-owned table of reactive styles. Reading a style tracks its ID
/// even if it has no definition yet. Updating an ID queues just its readers
/// for the next write window.
pub struct StyleRegistry[T] {
  priv scope : Scope
  priv entries : Map[Int32, Signal[T?]]
}

///|
pub fn[T] StyleRegistry::new(scope : Scope) -> StyleRegistry[T] {
  { scope, entries: Map([]), }
}

///|
fn[T] StyleRegistry::entry(self : StyleRegistry[T], id : Int32) -> Signal[T?] {
  match self.entries.get(id) {
    Some(entry) => entry
    None => {
      let entry = self.scope.signal(None)
      self.entries[id] = entry
      entry
    }
  }
}

///|
pub fn[T] StyleRegistry::get(self : StyleRegistry[T], id : Int32) -> T? {
  self.entry(id).get()
}

///|
pub fn[T] StyleRegistry::peek(self : StyleRegistry[T], id : Int32) -> T? {
  self.entries.get(id).bind(entry => entry.peek())
}

///|
pub fn[T : Eq] StyleRegistry::set(
  self : StyleRegistry[T],
  id : Int32,
  style : T,
) -> Unit {
  self.entry(id).set_if_changed(Some(style)) |> ignore
}
