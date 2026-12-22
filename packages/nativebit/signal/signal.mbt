///|
/// Reactive cells and cached derivations.

///|
/// A writable reactive cell owned by the scope that created it.
pub struct Signal[T] {
  priv core : SourceCore
  priv mut value : T
  priv mut writes : Int32
}

///|
pub fn[T] Scope::signal(self : Scope, init : T) -> Signal[T] {
  let s : Signal[T] = {
    core: SourceCore::new(self.graph),
    value: init,
    writes: 0,
  }
  self.on_cleanup(() => s.release())
  s
}

///|
fn[T] Signal::release(self : Signal[T]) -> Unit {
  let g = self.core.graph
  g.subscriptions = g.subscriptions - self.core.observers.length()
  self.core.observers.clear()
}

///|
/// Reads the value and, inside an effect or a `Memo`, records the dependency.
/// Under `Graph::untrack` it records nothing.
pub fn[T] Signal::get(self : Signal[T]) -> T {
  if self.core.graph.current_observer() is Some(observer) {
    self.core.link(observer)
  }
  self.value
}

///|
/// Reads without recording a dependency.
pub fn[T] Signal::peek(self : Signal[T]) -> T {
  self.value
}

///|
pub fn[T] Signal::writes(self : Signal[T]) -> Int32 {
  self.writes
}

///|
pub fn[T] Signal::subscriber_count(self : Signal[T]) -> Int32 {
  self.core.observers.length()
}

///|
/// Writes unconditionally and paints every dependent computation.
///
/// Nothing recomputes here: the queue is drained by `Graph::flush`, which the
/// driver calls once per frame inside the write window.
pub fn[T] Signal::set(self : Signal[T], value : T) -> Unit {
  self.value = value
  self.writes = self.writes + 1
  self.core.notify()
}

///|
/// Writes only when the value actually changed, which is what keeps a
/// single-point update from waking the whole subtree.
pub fn[T : Eq] Signal::set_if_changed(self : Signal[T], value : T) -> Bool {
  if self.value == value {
    return false
  }
  self.set(value)
  true
}

///|
pub fn[T] Signal::update(self : Signal[T], f : (T) -> T) -> Unit {
  self.set(f(self.value))
}

///|
/// A cached derivation.
///
/// Recomputes on the first read after a source changed, and forwards the change
/// to its own readers only when the new value differs. That `Eq` cut-off is why
/// a derived value that happens to land on the same result does not spend a
/// `Scene` write.
pub struct Memo[T] {
  priv node : Node
  priv out : SourceCore
  /// Kept so a read can still answer after the owning scope is gone: `dispose`
  /// replaces `node.run`, so without it a memo torn down before its first read
  /// would have no way to produce a value at all.
  priv compute : () -> T
  priv mut cached : T?
  priv mut computations : Int32
}

///|
pub fn[T : Eq] Scope::memo(self : Scope, compute : () -> T) -> Memo[T] {
  let out = SourceCore::new(self.graph)
  let node : Node = {
    graph: self.graph,
    id: self.graph.alloc_id(),
    state: Dirty,
    sources: [],
    out: Some(out),
    run: () => (),
    is_effect: false,
    disposed: self.disposed,
    queued: false,
  }
  let m : Memo[T] = { node, out, compute, cached: None, computations: 0, }
  // A memo created on a disposed scope never joins the graph: it stays a plain
  // lazy thunk rather than a node holding subscriptions nobody will release.
  if self.disposed {
    return m
  }
  out.owner = Some(node)
  node.run = () => {
    let next = compute()
    m.computations = m.computations + 1
    let changed = match m.cached {
      Some(prev) => prev != next
      None => true
    }
    m.cached = Some(next)
    if changed {
      // Only a real change reaches the readers, and it reaches them as `Dirty`
      // rather than `Check`, which is what ends a diamond's re-check walk.
      out.notify()
    }
  }
  // The node is owned by the scope so `dispose` releases both directions of its
  // subscriptions in the same cascade as the effects around it.
  self.nodes.push(node)
  m
}

///|
/// Settles the derivation and returns it, recording the dependency in the
/// surrounding computation.
pub fn[T] Memo::get(self : Memo[T]) -> T {
  self.node.settle() |> ignore
  // A disposed memo can still return its cached value, but cannot notify readers.
  if !self.node.disposed && self.out.graph.current_observer() is Some(observer) {
    self.out.link(observer)
  }
  self.peek()
}

///|
/// Settles the derivation without recording a dependency.
///
/// A memo torn down before it was ever read has no cached value and no live
/// node to produce one, so it falls back to computing once, untracked. Reading
/// a dead memo is strange, but it must not be fatal.
pub fn[T] Memo::peek(self : Memo[T]) -> T {
  self.node.settle() |> ignore
  match self.cached {
    Some(v) => v
    None => {
      let v = self.out.graph.untrack(self.compute)
      self.computations = self.computations + 1
      self.cached = Some(v)
      v
    }
  }
}

///|
/// How many times the compute closure actually ran.
pub fn[T] Memo::computations(self : Memo[T]) -> Int32 {
  self.computations
}

///|
pub fn[T] Memo::subscriber_count(self : Memo[T]) -> Int32 {
  self.out.observers.length()
}
