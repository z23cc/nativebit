///|
/// The reactive graph: id allocation, the tracking stack, the effect queue and
/// the single write gate that the frame driver opens and closes.
///
/// The graph is an explicit value rather than a package global, so every test
/// owns its own counters. That is what makes the zero-leak gates meaningful.
///
/// Propagation is *push the colour, pull the value* (Clean / Check / Dirty).
/// A write paints its direct readers `Dirty` and everything transitively
/// downstream `Check`; nothing recomputes at write time. A `Memo` only repaints
/// its own readers `Dirty` when its recomputed value actually differs, which is
/// what keeps an unchanged derivation from waking a bound `Scene` write.

///|
/// Colour of one reactive computation.
///
/// `Check` means "a transitive source changed, but maybe not in a way that
/// reaches me": the computation pulls its sources before deciding to re-run,
/// which is what makes a diamond glitch-free.
priv enum NodeState {
  Clean
  Check
  Dirty
  /// On the stack right now, inside its own `Check` walk. Two memos that read
  /// each other only on some inputs can reach each other again through that
  /// walk; the marker breaks the cycle instead of overflowing the stack.
  Settling
}

///|
/// The observer list of one reactive source.
///
/// `owner` is `Some` exactly for a `Memo`'s output, which is how a dependent
/// tells a cached derivation (must be pulled before it can be trusted) from a
/// plain `Signal` (always current).
priv struct SourceCore {
  graph : Graph
  observers : Map[Int32, Node]
  mut owner : Node?
}

///|
fn SourceCore::new(graph : Graph) -> SourceCore {
  { graph, observers: Map([]), owner: None, }
}

///|
/// One reactive computation: an `Effect` or the recompute side of a `Memo`.
priv struct Node {
  graph : Graph
  id : Int32
  mut state : NodeState
  /// Sources read during the last run, for precise unlinking.
  sources : Array[SourceCore]
  /// `Some` for a `Memo`: the readers to repaint when its value changed.
  mut out : SourceCore?
  /// Recomputes. A `Memo`'s closure repaints its own readers from inside, and
  /// only when the new value differs.
  mut run : () -> Unit
  is_effect : Bool
  mut disposed : Bool
  mut queued : Bool
}

///|
struct Graph {
  mut next_id : Int32
  mut subscriptions : Int32
  mut live_scopes : Int32
  mut effect_runs : Int32
  mut flushes : Int32
  mut batch_depth : Int32
  /// Observer stack. `None` is an `untrack` barrier: a read under it records
  /// nothing, no matter how deep the surrounding effect nests.
  trackers : Array[Node?]
  pending : Array[Node]
  /// Closed by the driver for the whole time a frame is in flight. While it is
  /// closed no effect body runs, so neither a signal written during a `Retry`
  /// nor an effect registered during one can touch the `Scene`.
  mut write_gate_closed : Bool
  /// Re-entrancy guard. A `batch` inside an effect body would otherwise start a
  /// second drain: that one runs nodes out of creation order and resets the
  /// round budget, so a cyclic graph could spin forever.
  mut flushing : Bool
  /// Teardown that must not touch the `Scene` while a frame is in flight.
  /// `Scope::dispose` is reachable from application code at any moment, and a
  /// refused cleanup would leak the node, so it is deferred rather than
  /// dropped. The driver drains this at the top of the next open frame.
  mut deferred : Array[() -> Unit]
  /// Which binding source holds each node, per scene and by packed node id: `true` for a native
  /// handler, `false` for a host binding. A node belongs to one source; the other is refused
  /// (`claim_node`). Scenes number their nodes independently, so an id names a node only together
  /// with its scene.
  claims : Array[(@engine.Scene, Map[UInt64, Bool])]
  /// A `SceneDriver` owns this graph: one window, one write gate.
  mut driven : Bool
  /// Hears that a bound text changed, or that a node went or was hidden, for whoever keeps a place
  /// in the text on screen (`text_select.mbt`).
  mut texts_changed : (() -> Unit)?
}

///|
fn Graph::tell_texts(self : Graph) -> Unit {
  if self.texts_changed is Some(f) {
    f()
  }
}

///|
pub fn Graph::new() -> Graph {
  {
    next_id: 1,
    subscriptions: 0,
    live_scopes: 0,
    effect_runs: 0,
    flushes: 0,
    batch_depth: 0,
    trackers: [],
    pending: [],
    write_gate_closed: false,
    flushing: false,
    deferred: [],
    claims: [],
    driven: false,
    texts_changed: None,
  }
}

///|
/// Gives the node `packed` to the native (`true`) or host (`false`) source and returns whether it
/// is now theirs. A node already held by the other source is refused, before the caller writes
/// any slot or registers any effect. The claim ends with `scope`.
fn Graph::claim_node(
  self : Graph,
  scene : @engine.Scene,
  scope : Scope,
  packed : UInt64,
  native : Bool,
) -> Bool {
  let claims = match self.claims.search_by(e => physical_equal(e.0, scene)) {
    Some(i) => self.claims[i].1
    None => {
      let m : Map[UInt64, Bool] = Map([])
      self.claims.push((scene, m))
      m
    }
  }
  match claims.get(packed) {
    Some(held) => held == native
    None => {
      claims[packed] = native
      scope.on_cleanup(() => {
        claims.remove(packed)
        if claims.is_empty() {
          self.claims.retain(e => !physical_equal(e.1, claims))
          self.claims.shrink_to_fit()
        }
      })
      true
    }
  }
}

///|
/// Live `Signal` and `Memo` subscriptions. The zero-leak gates require this to
/// return to its baseline once the owning scopes are disposed.
pub fn Graph::live_subscriptions(self : Graph) -> Int32 {
  self.subscriptions
}

///|
/// Undisposed `Scope`s, including the roots.
pub fn Graph::live_scopes(self : Graph) -> Int32 {
  self.live_scopes
}

///|
/// Effects waiting for the next open write window.
pub fn Graph::pending_effects(self : Graph) -> Int32 {
  self.pending.length()
}

///|
/// Cumulative effect bodies executed, registration runs included.
pub fn Graph::total_effect_runs(self : Graph) -> Int32 {
  self.effect_runs
}

///|
pub fn Graph::flushes(self : Graph) -> Int32 {
  self.flushes
}

///|
/// True while a frame is in flight: every effect body is queued instead of run,
/// and every imperative `Scene` mutator refuses.
pub fn Graph::is_write_gate_closed(self : Graph) -> Bool {
  self.write_gate_closed
}

///|
/// Teardown waiting for the gate to reopen.
pub fn Graph::deferred_cleanups(self : Graph) -> Int32 {
  self.deferred.length()
}

///|
/// Runs `f` now, or queues it until the gate reopens.
///
/// Refusing a cleanup is not an option: `Scope::dispose` is reachable from
/// application code while a frame is in flight, and a dropped cleanup is a
/// leaked `Scene` node. Deferring is the only answer that neither tears the
/// frame nor loses the node.
fn Graph::run_or_defer(self : Graph, f : () -> Unit) -> Unit {
  if self.write_gate_closed {
    self.deferred.push(f)
  } else {
    f()
  }
}

///|
/// Runs everything that was deferred while the gate was shut, oldest first.
/// The driver calls this at the top of the next open frame, before `flush`, so
/// the frame is staged from a tree with no dead nodes left in it.
pub fn Graph::drain_deferred(self : Graph) -> Int32 {
  if self.write_gate_closed || self.deferred.is_empty() {
    return 0
  }
  // Detach this batch so callbacks queued during teardown belong to the next drain.
  let queued = self.deferred
  self.deferred = []
  for f in queued {
    f()
  }
  queued.length()
}

///|
fn Graph::alloc_id(self : Graph) -> Int32 {
  let id = self.next_id
  self.next_id = id + 1
  id
}

///|
/// The observer a read should attach to, or `None` under an `untrack` barrier
/// or outside any computation.
fn Graph::current_observer(self : Graph) -> Node? {
  let n = self.trackers.length()
  if n == 0 {
    None
  } else {
    self.trackers[n - 1]
  }
}

///|
/// Runs `f` with dependency tracking switched off.
///
/// Every read inside — including reads several calls deep, inside a control
/// flow `build` — records nothing, so the surrounding effect cannot be woken by
/// state that belongs to the subtree it just built.
pub fn[T] Graph::untrack(self : Graph, f : () -> T) -> T {
  self.trackers.push(None)
  let v = f()
  self.trackers.unsafe_pop() |> ignore
  v
}

///|
/// Runs `f` and then settles the graph once, so a group of writes wakes each
/// dependent effect at most one time.
///
/// Nested `batch` calls settle with the outermost one. While the write gate is
/// closed the settle is skipped and the queue carries to the next open window.
pub fn Graph::batch(self : Graph, f : () -> Unit) -> Unit {
  self.batch_depth = self.batch_depth + 1
  f()
  self.batch_depth = self.batch_depth - 1
  if self.batch_depth == 0 {
    self.flush() |> ignore
  }
}

///|
/// Whether a batch or a flush is open: code running now is inside one.
pub fn Graph::is_busy(self : Graph) -> Bool {
  self.batch_depth > 0 || self.flushing
}

///|
/// Runs every queued effect, owner first, and reports how many bodies ran.
///
/// Returns `0` without touching the queue while the write gate is closed. Order
/// is by creation id: a control flow effect always settles before the bind
/// effects of the subtree it owns, so a branch that is about to be unmounted
/// never gets to write through a handle its owner is in the middle of freeing.
pub fn Graph::flush(self : Graph) -> Int32 {
  if self.write_gate_closed || self.batch_depth > 0 || self.flushing {
    return 0
  }
  self.flushing = true
  self.flushes = self.flushes + 1
  let mut ran = 0
  // An effect may queue another effect. Keep draining, but refuse to spin
  // forever on a cyclic graph.
  let mut rounds = 0
  while self.pending.length() > 0 && rounds < 64 {
    rounds = rounds + 1
    // A single effect is already ordered. Pop before settling so any write
    // from its body still starts a new round.
    if self.pending.length() == 1 {
      let node = self.pending.unsafe_pop()
      node.queued = false
      if node.settle() {
        ran = ran + 1
      }
      continue
    }
    let batch = self.pending.copy()
    self.pending.clear()
    batch.sort_by(fn(a, b) { a.id - b.id })
    for node in batch {
      node.queued = false
      // `settle`, not `execute`: an effect woken only because something
      // upstream of a `Memo` changed still has to pull that memo, and skips its
      // body entirely when the memo landed on the same value.
      if node.settle() {
        ran = ran + 1
      }
    }
  }
  self.effect_runs = self.effect_runs + ran
  self.flushing = false
  ran
}

///|
fn Graph::enqueue(self : Graph, node : Node) -> Unit {
  if node.disposed || node.queued {
    return
  }
  node.queued = true
  self.pending.push(node)
}

///|
/// Drops `node` from the queue the moment it is disposed, so a branch torn down
/// before the next flush leaves no dead reference behind and
/// `pending_effects` reports the truth immediately.
fn Graph::dequeue(self : Graph, node : Node) -> Unit {
  if !node.queued {
    return
  }
  node.queued = false
  if self.pending.search_by(n => physical_equal(n, node)) is Some(i) {
    self.pending.remove(i) |> ignore
  }
}

///|
/// Attaches `observer` to `source` once, and records the detach on both sides.
fn SourceCore::link(self : SourceCore, observer : Node) -> Unit {
  // A read taken after the reader was torn down must not create a subscription:
  // the observer's own `unlink` has already run, so nobody is left to release
  // it.
  if observer.disposed {
    return
  }
  if self.observers.contains(observer.id) {
    return
  }
  self.observers[observer.id] = observer
  observer.sources.push(self)
  self.graph.subscriptions = self.graph.subscriptions + 1
}

///|
/// Paints every reader of this source `Dirty`.
fn SourceCore::notify(self : SourceCore) -> Unit {
  self.observers.each((_, observer) => observer.mark_dirty())
}

///|
fn Node::mark_dirty(self : Node) -> Unit {
  if self.disposed || self.state is Dirty {
    return
  }
  self.state = Dirty
  if self.is_effect {
    self.graph.enqueue(self)
  } else if self.out is Some(out) {
    // A memo whose own value may change: downstream only learns that it has to
    // re-check, never that it has to re-run.
    for _, observer in out.observers {
      observer.mark_check()
    }
  }
}

///|
fn Node::mark_check(self : Node) -> Unit {
  if self.disposed || !(self.state is Clean) {
    return
  }
  self.state = Check
  if self.is_effect {
    self.graph.enqueue(self)
  } else if self.out is Some(out) {
    for _, observer in out.observers {
      observer.mark_check()
    }
  }
}

///|
/// Releases every source link this node holds.
fn Node::unlink(self : Node) -> Unit {
  for source in self.sources {
    if source.observers.contains(self.id) {
      source.observers.remove(self.id)
      self.graph.subscriptions = self.graph.subscriptions - 1
    }
  }
  self.sources.clear()
}

///|
/// Recomputes under a fresh dependency set.
fn Node::execute(self : Node) -> Unit {
  if self.disposed {
    return
  }
  self.unlink()
  self.state = Clean
  let g = self.graph
  g.trackers.push(Some(self))
  (self.run)()
  // A popped observer would otherwise keep the graph alive via Node.graph.
  g.trackers[g.trackers.length() - 1] = None
  g.trackers.unsafe_pop() |> ignore
}

///|
/// Brings `self` up to date, pulling through the memos it reads. Reports
/// whether the body actually ran.
///
/// `Check` is resolved by asking each cached source to settle first: only a
/// source whose value actually changed repaints `self` `Dirty`, so a diamond
/// recomputes its tip exactly once and never on a stale half-update.
fn Node::settle(self : Node) -> Bool {
  if self.disposed {
    return false
  }
  match self.state {
    Clean => false
    Dirty => {
      self.execute()
      true
    }
    Settling => false
    Check => {
      self.state = Settling
      for source in self.sources.copy() {
        if source.owner is Some(owner) {
          owner.settle() |> ignore
        }
        // An upstream memo that really changed repaints us `Dirty` from inside
        // its own recompute, which ends the walk early.
        if self.state is Dirty {
          break
        }
      }
      if self.state is Dirty {
        self.execute()
        true
      } else {
        self.state = Clean
        false
      }
    }
  }
}

///|
/// Tears the node down: no further body runs, no queue entry survives and every
/// subscription it took — in both directions — is released.
fn Node::dispose(self : Node) -> Unit {
  if self.disposed {
    return
  }
  self.disposed = true
  self.graph.dequeue(self)
  self.unlink()
  if self.out is Some(out) {
    self.graph.subscriptions = self.graph.subscriptions - out.observers.length()
    out.observers.clear()
    out.owner = None
    self.out = None
  }
  self.run = () => ()
}
