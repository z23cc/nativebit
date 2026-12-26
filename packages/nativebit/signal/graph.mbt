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
  /// The flush that found this effect in a circle and refuses to wake it once more, `0` for none.
  mut circling : Int32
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
    circling: 0,
  }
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
  mut flushing : Bool
  /// Effects, memos and builders on the stack (`enter`), and the window while it answers a packet.
  /// None of them may run inside itself, so a flush asked for meanwhile is `flush_due` and runs
  /// when the outermost one ends.
  mut running : Int32
  mut flush_due : Bool
  /// The queued effect that runs now.
  mut waker : Node?
  /// Which effect's run woke an effect last, by the id of the woken one. Kept only while a flush
  /// takes so long that it may never end (`Graph::find_circles`).
  mut wakers : Map[Int32, Node]?
  /// Effects this flush stopped waking.
  stopped : Array[Node]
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
    waker: None,
    wakers: None,
    stopped: [],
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
/// Every chain runs to its end, however long it is. An effect that its own run wakes again and again
/// is stopped alone (`FaultCode::EffectNeverEnds`), and everything else settles.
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
  let mut look = circle_rounds
  let mut born = 0
  while true {
    if self.pending.is_empty() {
      guard self.stopped.pop() is Some(node) else { break }
      node.rest()
      continue
    }
    if round == look {
      self.find_circles(born)
      self.wakers = Some(Map([]))
      born = self.next_id
      look = round * 2
    }
    round += 1
    // A single effect is already ordered. Pop before settling so any write
    // from its body still starts a new round.
    if self.pending.length() <= 1 {
      if self.pending.pop() is Some(node) && self.run_queued(node) {
        ran = ran + 1
      }
      continue
    }
    let batch = self.pending.copy()
    self.pending.clear()
    batch.sort_by(fn(a, b) { a.id - b.id })
    for node in batch {
      if self.run_queued(node) {
        ran = ran + 1
      }
    }
  }
  self.waker = None
  self.wakers = None
  self.effect_runs = self.effect_runs + ran
  self.flushing = false
  ran
}

///|
fn Graph::run_queued(self : Graph, node : Node) -> Bool {
  node.queued = false
  self.waker = Some(node)
  // `settle`, not `execute`: an effect woken only because something upstream of a `Memo` changed
  // still has to pull that memo, and skips its body entirely when the memo landed on the same
  // value.
  node.settle()
}

///|
/// How many rounds a flush takes before it is watched for a circle. It is looked at again each time
/// the number has doubled.
let circle_rounds : Int32 = 64

///|
/// Finds the effects that keep this flush going, from who woke whom since the last look (`wakers`).
///
/// A count of runs cannot tell: an effect that only reads the end of a long chain runs as often as
/// one that wakes itself. So each waiting effect is followed back to its waker, and to the waker of
/// that. Where such a path ends, a chain that has an end is still at work, and there is nothing to
/// say yet. When every path comes back to where it was, nothing but circles is left, and one effect
/// of each is not woken again. A path of effects made since the last look (`born`) that is as long
/// as `circle_rounds` is the same mistake with a new effect in every round.
///
/// A flush that never ends is found at the latest when the rounds between two looks outnumber the
/// effects.
fn Graph::find_circles(self : Graph, born : Int32) -> Unit {
  guard self.wakers is Some(wakers) else { return }
  let seen : Map[Int32, Int32] = Map([])
  let circles = []
  let replaced = []
  for path, start in self.pending {
    let mut node = start
    let mut fresh = 0
    while seen.get(node.id) is None {
      seen[node.id] = path
      if node.id >= born {
        fresh += 1
      }
      guard fresh < circle_rounds else {
        replaced.push(start)
        break
      }
      guard wakers.get(node.id) is Some(waker) else { return }
      node = waker
    } nobreak {
      if seen.get(node.id) == Some(path) {
        circles.push(node)
      }
    }
  }
  // The write that would close the circle finds the mark, so the fault is reported in that line.
  for node in circles {
    node.circling = self.flushes
  }
  for node in replaced {
    self.dequeue(node)
    self.stop(node)
  }
}

///|
fn Graph::stop(self : Graph, node : Node) -> Unit {
  node.state = Dirty
  self.stopped.push(node)
  self.report(Fault::new(EffectNeverEnds, detail=node.id.to_uint64()))
}

///|
fn Graph::enqueue(self : Graph, node : Node) -> Unit {
  if node.disposed || node.queued {
    return
  }
  if self.flushing && node.circling == self.flushes {
    self.stop(node)
    return
  }
  if self.wakers is Some(wakers) && self.waker is Some(waker) {
    wakers[node.id] = waker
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
/// Makes a stopped effect ready for the next flush. It has not seen the last change of what it
/// reads. The memos it reads are brought up to date for it: one that is left behind would keep the
/// next change to itself.
fn Node::rest(self : Node) -> Unit {
  guard !self.disposed else { return }
  self.state = Dirty
  for source in self.sources {
    if source.owner is Some(owner) {
      owner.settle() |> ignore
    }
  }
  self.state = Clean
}

///|
fn Node::mark_dirty(self : Node) -> Unit {
  if self.disposed || self.state is Dirty {
    return
  }
  // An effect that is just asking its memos runs as soon as one of them has changed. Queued here it
  // would come a second time, and look as if it had woken itself.
  let asking = self.state is Settling
  self.state = Dirty
  if self.is_effect {
    if !asking {
      self.graph.enqueue(self)
    }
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
  g.enter()
  (self.run)()
  // A popped observer would otherwise keep the graph alive via Node.graph.
  g.trackers[g.trackers.length() - 1] = None
  g.trackers.unsafe_pop() |> ignore
  g.leave()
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
