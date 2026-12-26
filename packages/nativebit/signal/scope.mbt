///|
/// Lexical ownership tree.
///
/// Every reactive computation, every `Scene` node and every cleanup belongs to
/// exactly one `Scope`. `dispose` cascades into the children first, then runs
/// the cleanups in reverse registration order, so a subtree releases its
/// `Scene` nodes before the handles that reference them go away.
///
/// A disposed scope unlinks itself from its parent explicitly. Without that, a
/// long-lived parent accumulates one dead entry per mount/unmount cycle and the
/// zero-leak gate never comes back to its baseline.
struct Scope {
  graph : Graph
  children : Array[Scope]
  cleanups : Array[() -> Unit]
  nodes : Array[Node]
  mut parent : Scope?
  mut context_parent : Scope?
  mut departure : (() -> Unit)?
  /// The root mounted into this scope, or the one this scope is the stack of. It goes first when the
  /// scope is disposed, and takes itself out of here when it goes otherwise.
  mut window : LayerCtl?
  mut disposed : Bool
  mut shown : (() -> Bool)?
  mut providers : Map[UInt64, () -> Unit]?
}

///|
pub fn Scope::root(graph : Graph) -> Scope {
  graph.live_scopes = graph.live_scopes + 1
  {
    graph,
    children: [],
    cleanups: [],
    nodes: [],
    parent: None,
    context_parent: None,
    departure: None,
    window: None,
    disposed: false,
    shown: None,
    providers: None,
  }
}

///|
pub fn Scope::graph(self : Scope) -> Graph {
  self.graph
}

///|
/// Opens a child scope. A child of an already disposed scope is born disposed
/// and unattached, so a late callback cannot resurrect a torn-down branch.
pub fn Scope::child(self : Scope) -> Scope {
  if self.disposed {
    return {
      graph: self.graph,
      children: [],
      cleanups: [],
      nodes: [],
      parent: None,
      context_parent: None,
      departure: None,
      window: None,
      disposed: true,
      shown: None,
      providers: None,
    }
  }
  let c : Scope = {
    graph: self.graph,
    children: [],
    cleanups: [],
    nodes: [],
    parent: Some(self),
    context_parent: Some(self),
    departure: None,
    window: None,
    disposed: false,
    shown: None,
    providers: None,
  }
  self.graph.live_scopes = self.graph.live_scopes + 1
  self.children.push(c)
  c
}

///|
pub fn Scope::is_disposed(self : Scope) -> Bool {
  self.disposed
}

///|
/// Says when what this scope builds is on screen, for a page that stays mounted while another
/// covers it. Layers declared under the scope show only then, and `is_shown` tells the rest.
pub fn Scope::show_while(self : Scope, shown : () -> Bool) -> Unit {
  self.shown = Some(shown)
}

///|
/// Whether no `show_while` of this scope or of one around it says otherwise; a reactive read.
pub fn Scope::is_shown(self : Scope) -> Bool {
  for cursor = Some(self); cursor is Some(s); cursor = s.parent {
    if s.shown is Some(shown) && !shown() {
      return false
    }
  }
  true
}

///|
/// True for this scope and its descendants while the entire path is live.
pub fn Scope::owns(self : Scope, scope : Scope) -> Bool {
  for cursor = Some(scope); cursor is Some(owner); cursor = owner.parent {
    if owner.disposed {
      return false
    }
    if physical_equal(owner, self) {
      return true
    }
  }
  false
}

///|
/// Whether this scope and every one around it are live. A scope is marked disposed before its
/// children and cleanups go, one by one.
fn Scope::in_live_path(self : Scope) -> Bool {
  for cursor = Some(self); cursor is Some(s); cursor = s.parent {
    if s.disposed {
      return false
    }
  }
  true
}

///|
/// Whether this scope is `outer` or lies in it.
fn Scope::within(self : Scope, outer : Scope) -> Bool {
  for cursor = Some(self); cursor is Some(s); cursor = s.parent {
    if physical_equal(s, outer) {
      return true
    }
  }
  false
}

///|
pub fn Scope::child_count(self : Scope) -> Int32 {
  self.children.length()
}

///|
/// How many teardowns wait in this scope and in those below it. Work that begins and ends within a
/// living scope leaves it as it was.
pub fn Scope::cleanup_count(self : Scope) -> Int32 {
  self.children.fold(init=self.cleanups.length(), (n, sc) => {
    n + sc.cleanup_count()
  })
}

///|
/// Registers a teardown. Running it immediately on a disposed scope is the
/// honest behaviour: the resource it releases has no owner left to release it.
pub fn Scope::on_cleanup(self : Scope, f : () -> Unit) -> Unit {
  if self.disposed {
    f()
    return
  }
  self.cleanups.push(f)
}

///|
pub fn Scope::dispose(self : Scope) -> Unit {
  if self.disposed {
    return
  }
  self.disposed = true
  if self.window is Some(ctl) {
    ctl.leave()
  }
  self.depart()
  self.graph.live_scopes = self.graph.live_scopes - 1
  // Unlink from the parent before anything else, so a parent that outlives many
  // mount/unmount cycles does not grow one dead child entry per cycle.
  if self.parent is Some(p) {
    if p.children.search_by(c => physical_equal(c, self)) is Some(i) {
      p.children.remove(i) |> ignore
    }
  }
  self.parent = None
  self.context_parent = None
  self.shown = None
  self.providers = None
  // Computations die before the cleanups run: a queued effect must be off the
  // graph's pending list before a cleanup frees the `Scene` node it writes to.
  for node in self.nodes {
    node.dispose()
  }
  // Array.clear keeps the backing slots. Drop them too, since a callback
  // can point back to this scope even after it has run.
  self.nodes.clear()
  self.nodes.shrink_to_fit()
  // Snapshot first: each child unlinks itself from `children` as it disposes.
  let kids = self.children.copy()
  self.children.clear()
  self.children.shrink_to_fit()
  for i = kids.length() - 1; i >= 0; i = i - 1 {
    kids[i].parent = None
    kids[i].dispose()
  }
  for i = self.cleanups.length() - 1; i >= 0; i = i - 1 {
    self.cleanups[i]()
  }
  self.cleanups.clear()
  self.cleanups.shrink_to_fit()
  // Popped nodes retain their graph through the queue buffer. Keep that buffer
  // reusable during updates, but break the cycle when the last owner leaves.
  if self.graph.live_scopes == 0 {
    self.graph.pending.shrink_to_fit()
  }
}

///|
/// Registers an effect owned by this scope. It runs once straight away to
/// collect its dependencies, and again after each change to one of them.
pub fn Scope::effect(self : Scope, body : () -> Unit) -> Unit {
  // A disposed scope owns nothing, so an effect registered on it must never
  // join the graph: it would take subscriptions with no owner left to release
  // them.
  if self.disposed {
    return
  }
  let node = Node::new(self.graph, is_effect=true, disposed=false)
  node.run = body
  self.nodes.push(node)
  if self.graph.causes is Some(causes) {
    causes.made.push(node)
    node.execute()
    causes.ran(node)
  } else {
    node.execute()
  }
  self.graph.effect_runs = self.graph.effect_runs + 1
}
