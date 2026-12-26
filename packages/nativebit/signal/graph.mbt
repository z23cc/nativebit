///|
/// The reactive graph: id allocation, the tracking stack, the effect queue and
/// the rule for when it runs (`Graph::flush`).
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
  /// The next write still counts, although the node is stale already: an effect that was stopped
  /// waits for one, a memo has not told its readers of one yet. The new value of a memo is no write.
  mut open : Bool
}

///|
fn Node::new(
  graph : Graph,
  is_effect~ : Bool,
  disposed~ : Bool,
  out? : SourceCore,
) -> Node {
  {
    graph,
    id: graph.alloc_id(),
    state: Dirty,
    sources: [],
    out,
    run: () => (),
    is_effect,
    disposed,
    queued: false,
    open: false,
  }
}

///|
struct Graph {
  mut next_id : Int32
  /// Creation stamp for handles made in the same layout pass.
  mut layout_tick : UInt64
  mut subscriptions : Int32
  mut live_scopes : Int32
  mut effect_runs : Int32
  mut flushes : Int32
  mut batch_depth : Int32
  /// Observer stack. `None` is an `untrack` barrier: a read under it records
  /// nothing, no matter how deep the surrounding effect nests.
  trackers : Array[Node?]
  pending : Array[Node]
  mut flushing : Bool
  /// Effects, memos and builders on the stack (`enter`), and the window while it answers a packet.
  /// None of them may run inside itself, so a flush asked for meanwhile is `flush_due` and runs
  /// when the outermost one ends.
  mut running : Int32
  mut flush_due : Bool
  /// What caused what, kept only while a flush takes so long that it may never end.
  mut causes : Causes?
  /// Hears the faults (`on_fault`).
  mut faults : ((Fault) -> Unit)?
  /// Which binding source holds each node, per scene and by packed node id: `true` for a native
  /// handler, `false` for a host binding. A node belongs to one source; the other is refused
  /// (`claim_node`). Scenes number their nodes independently, so an id names a node only together
  /// with its scene.
  claims : Array[(@engine.Scene, Map[UInt64, Bool])]
  /// A `SceneDriver` owns this graph: one window, one run of turns.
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
    layout_tick: 0UL,
    subscriptions: 0,
    live_scopes: 0,
    effect_runs: 0,
    flushes: 0,
    batch_depth: 0,
    trackers: [],
    pending: [],
    flushing: false,
    running: 0,
    flush_due: false,
    causes: None,
    faults: None,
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
/// Effects waiting for the next flush.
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
/// Nested `batch` calls settle with the outermost one.
pub fn Graph::batch(self : Graph, f : () -> Unit) -> Unit {
  self.batch_depth = self.batch_depth + 1
  f()
  self.batch_depth = self.batch_depth - 1
  if self.batch_depth == 0 {
    self.flush() |> ignore
  }
}

///|
/// Whether a batch, a flush, an effect, a memo or a builder is open: code running now is inside
/// one, and what it writes has not reached the tree.
pub fn Graph::is_busy(self : Graph) -> Bool {
  self.batch_depth > 0 || self.flushing || self.running > 0
}

///|
/// Opens a computation: an effect or a memo, or a builder that runs outside of one (a layer, the
/// rows of a list). Until the `leave` that goes with it no flush runs, so nothing it is in the
/// middle of building is torn down or built a second time under it.
fn Graph::enter(self : Graph) -> Unit {
  self.running += 1
}

///|
fn Graph::leave(self : Graph) -> Unit {
  self.running -= 1
  if self.running == 0 && self.flush_due {
    self.flush_due = false
    self.flush() |> ignore
  }
}

///|
/// Runs every queued effect, owner first, and reports how many bodies ran.
///
/// Asked for inside an effect, a memo or a builder it returns `0` and runs when the outermost of
/// them ends; inside a batch, when the batch ends. Order is by creation id: a control flow effect
/// always settles before the bind effects of the subtree it owns, so a branch that is about to be
/// unmounted never gets to write through a handle its owner is in the middle of freeing.
///
/// Every chain runs to its end, however long it is. An effect that causes itself again and again is
/// stopped alone (`Causes`, `FaultCode::EffectNeverEnds`), and everything else settles.
pub fn Graph::flush(self : Graph) -> Int32 {
  if self.running > 0 && !self.flushing {
    self.flush_due = true
    return 0
  }
  if self.batch_depth > 0 || self.flushing {
    return 0
  }
  self.flushing = true
  self.flushes = self.flushes + 1
  let mut ran = 0
  let mut round = 0
  while !self.pending.is_empty() {
    if round == patient_rounds {
      self.causes = Some(Causes::new(self.next_id))
    }
    round += 1
    // A single effect is already ordered. Pop before settling so any write
    // from its body still starts a new round.
    if self.pending.length() <= 1 {
      if self.pending.pop() is Some(node) && node.run_queued() {
        ran = ran + 1
      }
      continue
    }
    let batch = self.pending.copy()
    self.pending.clear()
    batch.sort_by(fn(a, b) { a.id - b.id })
    for node in batch {
      if node.run_queued() {
        ran = ran + 1
      }
    }
  }
  if self.causes is Some(causes) {
    self.causes = None
    causes.reopen()
  }
  self.effect_runs = self.effect_runs + ran
  self.flushing = false
  ran
}

///|
fn Node::run_queued(self : Node) -> Bool {
  self.queued = false
  // `settle`, not `execute`: an effect woken only because something upstream of a `Memo` changed
  // still has to pull that memo, and skips its body entirely when the memo landed on the same
  // value.
  guard !self.disposed && self.graph.causes is Some(causes) else {
    return self.settle()
  }
  causes.begin(self)
  let ran = self.settle()
  causes.finish(self.graph, self, ran~)
  ran
}

///|
fn Graph::enqueue(self : Graph, node : Node) -> Unit {
  if node.disposed || node.queued {
    return
  }
  if self.causes is Some(causes) && !causes.wakes(self, node) {
    return
  }
  node.queued = true
  self.pending.push(node)
  if self.causes is Some(causes) {
    causes.queued(node)
  }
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
/// Paints every reader of this source `Dirty`. `write` says that the application has set it; else it
/// is a memo that was worked out anew.
fn SourceCore::notify(self : SourceCore, write~ : Bool) -> Unit {
  if self.graph.causes is Some(causes) {
    if self.owner is None && self.observers.is_empty() {
      return
    }
    let origins = causes.changed(self.owner, self.graph.next_id, write~)
    for _, observer in self.observers {
      causes.woken(observer, origins)
      observer.mark_dirty(write~)
    }
  } else {
    self.observers.each((_, observer) => observer.mark_dirty(write~))
  }
}

///|
/// A signal, or a memo, that `self` reads has changed.
fn Node::mark_dirty(self : Node, write~ : Bool) -> Unit {
  let through = write && self.open
  if self.disposed || (self.is_effect && self.open && !through) {
    return
  }
  let before = self.state
  if before is Dirty && !through {
    return
  }
  self.state = Dirty
  // An effect that is just asking its memos runs as soon as one of them has changed. Queued here it
  // would come a second time, and look as if it had woken itself.
  if !(self.is_effect && before is Settling) {
    self.pass_on(write~, before)
  }
}

///|
/// Something further up has changed.
fn Node::mark_check(self : Node, write~ : Bool) -> Unit {
  let before = self.state
  if self.disposed || !(before is Clean || (write && self.open)) {
    return
  }
  if before is Clean {
    self.state = Check
  }
  self.pass_on(write~, before)
}

///|
/// `self` has become stale, or a write goes through it once more. An effect is queued. Of a memo the
/// own value may change: downstream only learns that it has to re-check, never that it has to
/// re-run.
fn Node::pass_on(self : Node, write~ : Bool, before : NodeState) -> Unit {
  if self.is_effect {
    self.open = false
    self.graph.enqueue(self)
    return
  }
  if write {
    self.open = false
  } else if before is Clean {
    self.open = true
  }
  if self.out is Some(out) {
    for _, observer in out.observers {
      observer.mark_check(write~)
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
  self.open = false
  let g = self.graph
  g.trackers.push(Some(self))
  g.enter()
  (self.run)()
  // A popped observer would otherwise keep the graph alive via Node.graph.
  g.trackers[g.trackers.length() - 1] = None
  g.trackers.unsafe_pop() |> ignore
  g.leave()
}

///|
/// Runs a body that has become stale.
fn Node::run_again(self : Node) -> Unit {
  match self.graph.causes {
    None => self.execute()
    Some(causes) if self.is_effect => {
      // What its memos have added while it asked them. What the body writes is for the next run.
      causes.take(self)
      self.execute()
    }
    Some(causes) => causes.renew(self)
  }
}

///|
/// Brings `self` up to date, pulling through the memos it reads. Reports
/// whether the body actually ran.
///
/// `Check` is resolved by asking each cached source to settle first: only a
/// source whose value actually changed repaints `self` `Dirty`, so a diamond
/// recomputes its tip exactly once and never on a stale half-update.
fn Node::settle(self : Node) -> Bool {
  guard self.is_stale() else { return false }
  self.run_again()
  true
}

///|
/// Resolve a check without running the reader. Draw computations also use this
/// to decide whether a new frame is due.
fn Node::is_stale(self : Node) -> Bool {
  guard !self.disposed else { return false }
  guard self.state is Check else { return self.state is Dirty }
  self.state = Settling
  for source in self.sources.copy() {
    if source.owner is Some(owner) {
      owner.settle() |> ignore
    }
    if self.state is Dirty {
      return !self.disposed
    }
  }
  // A later memo can write an earlier one's input without changing its own
  // value. Check the whole set after the walk. A Settling ancestor is still
  // on the stack and will pass on any outstanding change itself.
  for source in self.sources {
    if source.owner is Some(owner) && owner.state is (Dirty | Check) {
      self.state = Check
      self.pass_on(write=true, Settling)
      return false
    }
  }
  self.state = Clean
  self.open = false
  false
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
  if self.graph.causes is Some(causes) {
    causes.forget(self)
  }
  self.unlink()
  if self.out is Some(out) {
    self.graph.subscriptions = self.graph.subscriptions - out.observers.length()
    out.observers.clear()
    out.owner = None
    self.out = None
  }
  self.run = () => ()
}
