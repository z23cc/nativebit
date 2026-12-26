///|
struct WritableMemo[T](Memo[T])

///|
/// A local edit lasts until a tracked input changes, even if compute
/// then returns the same default as before.
pub fn[T : Eq] Scope::writable_memo(
  self : Scope,
  compute : () -> T,
) -> WritableMemo[T] {
  WritableMemo(self.memo(compute))
}

///|
pub fn[T] WritableMemo::get(self : WritableMemo[T]) -> T {
  self.0.get()
}

///|
pub fn[T] WritableMemo::peek(self : WritableMemo[T]) -> T {
  self.0.peek()
}

///|
pub fn[T : Eq] WritableMemo::set(self : WritableMemo[T], value : T) -> Unit {
  let memo = self.0
  // Settle first, including before the first read, to track the current inputs.
  if !memo.node.disposed && memo.peek() != value {
    memo.cached = Some(value)
    memo.out.notify(write=true)
  }
}

///|
let next_context_key : Ref[UInt64] = Ref(0UL)

///|
struct ContextKey[T] {
  id : UInt64
  default_value : T
  mut slot : T
}

///|
pub fn[T] ContextKey::new(default_value : T) -> ContextKey[T] {
  next_context_key.val += 1UL
  { id: next_context_key.val, default_value, slot: default_value, }
}

///|
/// A binding belongs to the scope. Provide a signal or accessor for live data.
pub fn[T] Scope::provide(self : Scope, key : ContextKey[T], value : T) -> Unit {
  guard !self.disposed else { return }
  let providers = match self.providers {
    Some(map) => map
    None => {
      let map = Map([])
      self.providers = Some(map)
      map
    }
  }
  providers[key.id] = () => key.slot = value
}

///|
pub fn[T] ContextKey::get(self : ContextKey[T], scope : Scope) -> T {
  for cursor = Some(scope); cursor is Some(sc); cursor = sc.context_parent {
    if sc.providers is Some(map) && map.get(self.id) is Some(bind) {
      // Only this key's closure writes its typed slot. Never retain the value here.
      bind()
      let value = self.slot
      self.slot = self.default_value
      return value
    }
  }
  self.default_value
}
