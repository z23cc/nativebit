///|
/// Ordered child states owned by a parent, with one active child.
pub struct ModuleSet[S] {
  priv entries : Array[(UInt64, S)]
  priv active_index : Int32
  priv last_id : UInt64
}

///|
pub fn[S] ModuleSet::new(first : S) -> ModuleSet[S] {
  { entries: [(1UL, first)], active_index: 0, last_id: 1UL, }
}

///|
pub fn[S] ModuleSet::active_id(self : ModuleSet[S]) -> UInt64 {
  self.entries[self.active_index].0
}

///|
pub fn[S] ModuleSet::ids(self : ModuleSet[S]) -> Array[UInt64] {
  self.entries.map(entry => entry.0)
}

///|
pub fn[S] ModuleSet::length(self : ModuleSet[S]) -> Int32 {
  self.entries.length()
}

///|
pub fn[S] ModuleSet::active(self : ModuleSet[S]) -> S {
  self.entries[self.active_index].1
}

///|
fn[S] ModuleSet::index_of(self : ModuleSet[S], id : UInt64) -> Int32? {
  for index, entry in self.entries {
    if entry.0 == id {
      return Some(index)
    }
  }
  None
}

///|
pub fn[S] ModuleSet::get(self : ModuleSet[S], id : UInt64) -> S? {
  guard self.index_of(id) is Some(index) else { return None }
  Some(self.entries[index].1)
}

///|
pub fn[S] ModuleSet::open(self : ModuleSet[S], value : S) -> ModuleSet[S] {
  guard self.last_id < 18446744073709551615UL else {
    abort("ModuleSet IDs exhausted")
  }
  let id = self.last_id + 1UL
  let entries = self.entries.copy()
  entries.push((id, value))
  { entries, active_index: self.length(), last_id: id, }
}

///|
pub fn[S] ModuleSet::activate(self : ModuleSet[S], id : UInt64) -> ModuleSet[S] {
  guard self.index_of(id) is Some(index) else { return self }
  { ..self, active_index: index, }
}

///|
pub fn[S] ModuleSet::close(self : ModuleSet[S], id : UInt64) -> ModuleSet[S] {
  guard self.length() > 1 && self.index_of(id) is Some(index) else {
    return self
  }
  let entries = self.entries.copy()
  ignore(entries.remove(index))
  // The right neighbor takes the removed index unless the removed child was last.
  let active_index = if index < self.active_index ||
    self.active_index == entries.length() {
    self.active_index - 1
  } else {
    self.active_index
  }
  { ..self, entries, active_index, }
}

///|
pub fn[S, M] ModuleSet::update(
  self : ModuleSet[S],
  id : UInt64,
  msg : M,
  reducer : (S, M) -> S,
) -> ModuleSet[S] {
  guard self.index_of(id) is Some(index) else { return self }
  let value = reducer(self.entries[index].1, msg)
  let entries = self.entries.copy()
  entries[index] = (id, value)
  { ..self, entries, }
}

///|
pub fn[S] ModuleSet::replace(
  self : ModuleSet[S],
  id : UInt64,
  value : S,
) -> ModuleSet[S] {
  self.update(id, value, (_, replacement) => replacement)
}

///|
pub fn[S, M, Out] ModuleSet::view(
  self : ModuleSet[S],
  render : (S) -> Element[M],
  lift : (UInt64, M) -> Out,
) -> Element[Out] {
  let id = self.active_id()
  render(self.active()).map(msg => lift(id, msg))
}
