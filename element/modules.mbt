///|
/// A non-owning reference to one opening of a child. Numeric IDs alone
/// cannot distinguish independent windows or branches of an old snapshot.
pub struct ModuleRef {
  id : UInt64
  priv stamp : Ref[Unit]
}

///|
/// A topic fans out in module order. A ticket must have one live owner
/// in its channel. Allocate fresh tickets for subsequent operations.
#derive(Eq, Hash, Debug)
pub(all) enum ModuleSubscription {
  Topic(String)
  Ticket(String, UInt64)
}

///|
priv struct ModuleEntry[S] {
  owner : ModuleRef
  state : S
  interests : Array[ModuleSubscription]
}

///|
/// Ordered child states owned by a parent, with one active child.
pub struct ModuleSet[S] {
  priv entries : Array[ModuleEntry[S]]
  priv active_index : Int32
  priv last_id : UInt64
  priv describe : ((S) -> Array[ModuleSubscription])?
  priv routes : Map[ModuleSubscription, Array[Int32]]
}

///|
pub fn[S] ModuleSet::new(first : S) -> ModuleSet[S] {
  let owner : ModuleRef = { id: 1UL, stamp: Ref::Ref(()), }
  {
    entries: [{ owner, state: first, interests: [], }],
    active_index: 0,
    last_id: 1UL,
    describe: None,
    routes: {},
  }
}

///|
/// Derive subscriptions from immutable child state. The projection must be
/// pure. It runs on insertion and replacement, never on lookup or activation.
pub fn[S] ModuleSet::subscribed(
  first : S,
  describe : (S) -> Array[ModuleSubscription],
) -> ModuleSet[S] {
  let modules = ModuleSet::new(first)
  { ..modules, describe: Some(describe), }.replace(1UL, first)
}

///|
fn[S] ModuleSet::interests(
  self : ModuleSet[S],
  state : S,
) -> Array[ModuleSubscription] {
  guard self.describe is Some(describe) else { return [] }
  describe(state).copy()
}

///|
/// Indices shift on close. Keep old snapshots intact and never re-run
/// another child's projection when rebuilding the reverse index.
fn[S] ModuleSet::reindex(self : ModuleSet[S]) -> ModuleSet[S] {
  guard self.describe is Some(_) else { return self }
  let routes : Map[ModuleSubscription, Array[Int32]] = Map([])
  for i, entry in self.entries {
    for key in entry.interests {
      match routes.get(key) {
        None => routes[key] = [i]
        Some(indices) => if indices.last() != Some(i) { indices.push(i) }
      }
    }
  }
  { ..self, routes, }
}

///|
pub fn[S] ModuleSet::active_id(self : ModuleSet[S]) -> UInt64 {
  self.entries[self.active_index].owner.id
}

///|
pub fn[S] ModuleSet::ids(self : ModuleSet[S]) -> Array[UInt64] {
  self.entries.map(entry => entry.owner.id)
}

///|
pub fn[S] ModuleSet::length(self : ModuleSet[S]) -> Int32 {
  self.entries.length()
}

///|
pub fn[S] ModuleSet::active(self : ModuleSet[S]) -> S {
  self.entries[self.active_index].state
}

///|
fn[S] ModuleSet::index_of(self : ModuleSet[S], id : UInt64) -> Int32? {
  match self.entries.binary_search_by(entry => entry.owner.id.compare(id)) {
    Ok(i) => Some(i)
    Err(_) => None
  }
}

///|
pub fn[S] ModuleSet::get(self : ModuleSet[S], id : UInt64) -> S? {
  guard self.index_of(id) is Some(index) else { return None }
  Some(self.entries[index].state)
}

///|
pub fn[S] ModuleSet::ref_for(self : ModuleSet[S], id : UInt64) -> ModuleRef? {
  guard self.index_of(id) is Some(index) else { return None }
  Some(self.entries[index].owner)
}

///|
pub fn[S] ModuleSet::resolve(self : ModuleSet[S], owner : ModuleRef) -> S? {
  guard self.index_of(owner.id) is Some(i) &&
    physical_equal(self.entries[i].owner.stamp, owner.stamp) else {
    return None
  }
  Some(self.entries[i].state)
}

///|
/// Missing and ambiguous tickets both fail closed.
pub fn[S] ModuleSet::owner(
  self : ModuleSet[S],
  channel : String,
  ticket : UInt64,
) -> ModuleRef? {
  guard self.routes.get(Ticket(channel, ticket)) is Some([i]) else {
    return None
  }
  Some(self.entries[i].owner)
}

///|
pub fn[S] ModuleSet::subscribers(
  self : ModuleSet[S],
  topic : String,
) -> Array[UInt64] {
  guard self.routes.get(Topic(topic)) is Some(indices) else { return [] }
  indices.map(i => self.entries[i].owner.id)
}

///|
/// Deliver once to each subscriber in the original snapshot. Changes of
/// interest take effect for the next publication.
pub fn[S, M] ModuleSet::publish(
  self : ModuleSet[S],
  topic : String,
  msg : M,
  reducer : (S, M) -> S,
) -> ModuleSet[S] {
  guard self.routes.get(Topic(topic)) is Some(indices) else { return self }
  let entries = self.entries.copy()
  let mut changed = false
  for i in indices {
    let entry = entries[i]
    let state = reducer(entry.state, msg)
    let interests = self.interests(state)
    entries[i] = { ..entry, state, interests, }
    changed = changed || entry.interests != interests
  }
  let next = { ..self, entries, }
  if changed {
    next.reindex()
  } else {
    next
  }
}

///|
pub fn[S] ModuleSet::open(self : ModuleSet[S], value : S) -> ModuleSet[S] {
  guard self.last_id < 18446744073709551615UL else {
    abort("ModuleSet IDs exhausted")
  }
  let id = self.last_id + 1UL
  let entries = self.entries.copy()
  entries.push({
    owner: { id, stamp: Ref::Ref(()), },
    state: value,
    interests: self.interests(value),
  })
  { ..self, entries, active_index: self.length(), last_id: id, }.reindex()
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
  { ..self, entries, active_index, }.reindex()
}

///|
pub fn[S, M] ModuleSet::update(
  self : ModuleSet[S],
  id : UInt64,
  msg : M,
  reducer : (S, M) -> S,
) -> ModuleSet[S] {
  guard self.index_of(id) is Some(index) else { return self }
  let entry = self.entries[index]
  let state = reducer(entry.state, msg)
  let interests = self.interests(state)
  let entries = self.entries.copy()
  entries[index] = { ..entry, state, interests, }
  let next = { ..self, entries, }
  if entry.interests == interests {
    next
  } else {
    next.reindex()
  }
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

///|
/// Identity includes the opening, not just its window-local numeric ID.
pub impl Eq for ModuleRef with fn equal(self, other) {
  physical_equal(self.stamp, other.stamp)
}

///|
pub fn[S] ModuleSet::active_ref(self : ModuleSet[S]) -> ModuleRef {
  self.entries[self.active_index].owner
}
