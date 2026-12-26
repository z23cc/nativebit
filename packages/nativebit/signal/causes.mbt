///|
/// Whether a flush will ever end, from what caused what.
///
/// Counting rounds or runs cannot tell: the last effect of a long chain comes late, and one that
/// only reads the chain runs as often as one that wakes itself. So a flush that takes longer than
/// `patient_rounds` remembers for each run one run that caused it, and stops two things:
///
/// - an effect that has caused itself `self_causes` times along one line of runs;
/// - what is made by the last of `self_causes` successors, each of which a run made that the one
///   before had led to.
///
/// A flush that does not end always comes to one of them. A run wakes only so many effects, so there
/// is a line of runs without end. If the effects on it are new ones for ever, what makes them is
/// another such line, with one successor less behind it; and on the last of those lines the same
/// effects return for ever. A chain has neither, however long it is, also when a run has just built
/// it.
///
/// That holds whichever run is remembered when several caused one, as long as each run counts as
/// news once for whoever reads what it wrote. A validation can schedule more work without writing
/// anything. The run that actually queued it is a cause too, even when no value is new.
/// The one that is remembered is one that the effect's
/// own last run did not lead to, when there is one: a sum that looks at its own result is woken by
/// itself each time it is woken by a chain, and has to see the end of that chain. All the causes are
/// known only when the run is over, because its body may bring further memos up to date, so it is
/// chosen then.
priv struct Causes {
  /// Every run of a queued effect, the last one going on. A run is named by its place here, and its
  /// cause has a lower one. Asking the memos of an effect whether it has to run belongs to its run:
  /// a memo's body may write as well.
  runs : Array[Run]
  /// What has caused the run or the memo that is worked out right now.
  mut news : News
  /// The runs whose writes made each waiting effect and each stale memo so.
  woken_by : Map[Int32, Set[Int32]]
  /// Unlike a value's origin, an enqueue belongs to exactly one waiting turn.
  queued_by : Map[Int32, Int32]
  /// The last turn, including validation. The same old value cannot sponsor every retry.
  last_run : Map[Int32, Int32]
  /// For each memo the runs behind its changes, each with the time of the change.
  changes : Map[Int32, Array[(Int32, Int32)]]
  /// Counts the changes of memos.
  mut time : Int32
  /// When the body of each effect and memo last ended.
  seen : Map[Int32, Int32]
  /// The run that the body of each effect last ran in. A new effect runs first in the run that made
  /// it.
  last : Map[Int32, Int32]
  /// Nodes from this number on are new in this flush.
  first_new : Int32
  /// The effects made by the run that is going on.
  made : Array[Node]
  /// How many successors there were up to each effect made since.
  births : Map[Int32, Int32]
  /// The effects this flush wakes no more, and whether that is reported. One that is gone stays: the
  /// lines of runs before it are still cut there.
  refused : Map[Int32, Bool]
  /// Those among them that would have run again.
  stopped : Map[Int32, Node]
}

///|
/// One run of a queued effect.
priv struct Run {
  node : Int32
  /// The run that caused it, or -1.
  mut by : Int32
  /// How many runs its line has, counted from its start or from an effect refused before.
  mut depth : Int32
  mut births : Int32
  /// Whether it wrote something that is read, so that it can be a cause.
  mut wrote : Bool
  mut queued_any : Bool
  /// The run that last asked whether this one goes back to it.
  mut asked : Int32
}

///|
/// What is found to have caused a run or a new value of a memo, while that is worked out.
priv struct News {
  runs : Set[Int32]
  /// Changes of memos up to this time are no news.
  since : Int32
}

///|
/// How many rounds a flush takes before its causes are kept.
let patient_rounds : Int32 = 64

///|
let self_causes : Int32 = 64

///|
fn Causes::new(first_new : Int32) -> Causes {
  {
    runs: [],
    news: { runs: Set([]), since: 0, },
    woken_by: Map([]),
    queued_by: Map([]),
    last_run: Map([]),
    changes: Map([]),
    time: 0,
    seen: Map([]),
    last: Map([]),
    first_new,
    made: [],
    births: Map([]),
    refused: Map([]),
    stopped: Map([]),
  }
}

///|
/// The run that is going on.
fn Causes::now(self : Causes) -> Int32 {
  self.runs.length() - 1
}

///|
/// The runs behind the change that is being told to its readers. A write belongs to the run that is
/// going on; the new value of a memo to what made it stale, not to whoever asks for it.
fn Causes::behind(self : Causes, write~ : Bool) -> Set[Int32] {
  if !write && !self.news.runs.is_empty() {
    return self.news.runs
  }
  guard self.runs.last() is Some(run) else { return Set([]) }
  run.wrote = true
  Set([self.now()])
}

///|
fn Causes::changed(self : Causes, memo : Node, write~ : Bool) -> Unit {
  self.time += 1
  let changes = self.changes.get_or_init(memo.id, () => [])
  for run in self.behind(write~) {
    changes.push((self.time, run))
  }
}

///|
/// `node` reads something that has just changed. One that is stopped does not wait for anything.
fn Causes::woken(self : Causes, node : Node, write~ : Bool) -> Unit {
  guard !self.stopped.contains(node.id) else { return }
  let runs = self.woken_by.get_or_init(node.id, () => Set([]))
  for run in self.behind(write~) {
    runs.insert(run)
  }
}

///|
fn Causes::take(self : Causes, node : Node) -> Unit {
  if self.woken_by.get(node.id) is Some(runs) {
    self.woken_by.remove(node.id)
    for run in runs {
      self.news.runs.insert(run)
    }
  }
}

///|
/// `memo` is read. It may have changed when nothing told the reader: another one brought it up to
/// date while this one was running, or did not read it yet.
fn Causes::read(self : Causes, memo : Node) -> Unit {
  guard self.changes.get(memo.id) is Some(changes) else { return }
  for i = changes.length() - 1; i >= 0; i = i - 1 {
    let (time, run) = changes[i]
    guard time > self.news.since else { break }
    self.news.runs.insert(run)
  }
}

///|
fn Causes::queued(self : Causes, node : Node) -> Unit {
  if self.runs.last() is Some(run) {
    run.queued_any = true
    self.queued_by[node.id] = self.now()
  }
}

///|
/// Take the queue edge before validation can enqueue this same effect again.
fn Causes::begin(self : Causes, node : Node) -> Unit {
  let by = self.queued_by.get(node.id).unwrap_or(-1)
  self.queued_by.remove(node.id)
  self.runs.push({
    node: node.id,
    by,
    depth: 1,
    births: self.births.get(node.id).unwrap_or(0),
    wrote: false,
    queued_any: false,
    asked: -1,
  })
  self.news = { runs: Set([]), since: self.seen.get(node.id).unwrap_or(0), }
  self.take(node)
}

///|
/// Works out the memo `node`. What is behind it is also behind whatever asks for it, whether its
/// value is another one or not: it may have written something.
fn Causes::renew(self : Causes, node : Node) -> Unit {
  let asking = self.news
  // A memo without a value yet has seen nothing. What is news to it is what is news to the one that
  // asks, or a memo made anew in each run would find the same old change each time.
  let since = match self.seen.get(node.id) {
    Some(time) => time
    None => if node.id < self.first_new { 0 } else { asking.since }
  }
  self.news = { runs: Set([]), since, }
  self.take(node)
  node.execute()
  if !node.disposed {
    self.seen[node.id] = self.time
  }
  for run in self.news.runs {
    asking.runs.insert(run)
  }
  self.news = asking
}

///|
/// The body of the effect `node` has run, in its own turn or as it was made.
fn Causes::ran(self : Causes, node : Node) -> Unit {
  if !node.disposed {
    self.seen[node.id] = self.time
    self.last[node.id] = self.now()
    self.last_run[node.id] = self.now()
  }
}

///|
/// The turn of `node` is over: chooses its cause and looks whether something has to stop. An effect
/// that waits already has its turn, and is refused when it is woken again; so the mistake is
/// reported in the write that makes it.
fn Causes::finish(
  self : Causes,
  graph : Graph,
  node : Node,
  ran~ : Bool,
) -> Unit {
  let run = self.runs[self.now()]
  run.by = self.cause(run)
  if run.by >= 0 {
    let by = self.runs[run.by]
    run.depth = by.depth + 1
    run.births = run.births.max(by.births)
  }
  if ran {
    self.ran(node)
  } else if !node.disposed {
    self.last_run[node.id] = self.now()
  }
  if run.wrote || run.queued_any {
    self.look_back(run)
  }
  let mut too_many = false
  for made in self.made {
    guard !made.disposed else { continue }
    self.births[made.id] = run.births + 1
    if run.births >= self_causes {
      too_many = true
      self.refused[made.id] = true
      if made.queued {
        graph.dequeue(made)
        self.stop(made)
      }
    }
  }
  self.made.clear()
  if too_many {
    graph.report(Fault::new(EffectNeverEnds, detail=run.node.to_uint64()))
  }
}

///|
/// One of the runs that caused the one that is over, if possible one that its effect's `last` run
/// did not lead to.
fn Causes::cause(self : Causes, current : Run) -> Int32 {
  let now = self.now()
  let since = self.last_run.get(current.node).unwrap_or(-1)
  let last = self.last.get(current.node).unwrap_or(-1)
  let mut by = -1
  for run in self.news.runs {
    guard run > since && run < now else { continue }
    if by < 0 {
      by = run
    }
    if last < 0 ||
      (run == current.by && self.news.runs.length() == 1) ||
      !self.leads_back(run, last) {
      return run
    }
  }
  if by < 0 || (current.by >= 0 && !self.leads_back(current.by, last)) {
    current.by
  } else {
    by
  }
}

///|
/// Whether run `last` is on the line up to `run`. The runs passed on the way are marked: the search
/// ends with the first line that does not lead back, so a marked one does.
fn Causes::leads_back(self : Causes, run : Int32, last : Int32) -> Bool {
  let now = self.now()
  let mut at = run
  while at > last {
    let run = self.runs[at]
    if run.asked == now {
      return true
    }
    run.asked = now
    at = run.by
  }
  at == last
}

///|
/// Refuses the effect that has caused itself too often on the line up to `run`. A line is looked at
/// each time its length has doubled, so that costs no more than its runs did. It starts anew after
/// an effect refused before: that one had a part in all that came earlier, and is gone.
fn Causes::look_back(self : Causes, run : Run) -> Unit {
  guard run.depth >= self_causes && (run.depth & (run.depth - 1)) == 0 else {
    return
  }
  run.depth = 0
  let times : Map[Int32, Int32] = Map([])
  let mut at = run
  while !self.refused.contains(at.node) {
    let n = times.get(at.node).unwrap_or(0) + 1
    if n == self_causes {
      self.refused[at.node] = false
      run.depth = 0
      break
    }
    times[at.node] = n
    run.depth += 1
    guard at.by >= 0 else { break }
    at = self.runs[at.by]
  }
}

///|
/// Whether `node` may run again. One that is refused is put aside, and reported in the write that
/// asked for it.
fn Causes::wakes(self : Causes, graph : Graph, node : Node) -> Bool {
  guard self.refused.get(node.id) is Some(reported) else { return true }
  self.stop(node)
  if !reported {
    self.refused[node.id] = true
    graph.report(Fault::new(EffectNeverEnds, detail=node.id.to_uint64()))
  }
  false
}

///|
/// Puts an effect aside that still has to run. It stays `Dirty`, so nothing else wakes it in this
/// flush.
fn Causes::stop(self : Causes, node : Node) -> Unit {
  self.queued_by.remove(node.id)
  node.state = Dirty
  self.stopped[node.id] = node
  self.woken_by.remove(node.id)
}

///|
fn Causes::forget(self : Causes, node : Node) -> Unit {
  self.queued_by.remove(node.id)
  self.last_run.remove(node.id)
  self.woken_by.remove(node.id)
  self.changes.remove(node.id)
  self.seen.remove(node.id)
  self.last.remove(node.id)
  self.births.remove(node.id)
  self.stopped.remove(node.id)
}

///|
/// The flush is over. Lets the next write through to the effects it has stopped: the memos on the
/// way are still stale, and one that is stale has told its readers and keeps the next change to
/// itself. They are not brought up to date here, because that would run code of the application that
/// may write again.
fn Causes::reopen(self : Causes) -> Unit {
  let nodes = self.stopped.values().to_array()
  let passed : Set[Int32] = Set([])
  while nodes.pop() is Some(node) {
    guard !passed.contains(node.id) else { continue }
    passed.insert(node.id)
    if !(node.state is Clean) {
      node.open = true
    }
    for source in node.sources {
      if source.owner is Some(memo) {
        nodes.push(memo)
      }
    }
  }
}
