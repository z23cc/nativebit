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
/// That holds whichever run is remembered when several woke an effect. It is one that the effect's
/// own last run did not lead to, when there is one: a sum that looks at its own result is woken by
/// itself each time it is woken by a chain, and has to see the end of that chain.
priv struct Causes {
  /// The run of a queued effect that is going on. A memo that is brought up to date before it is
  /// known whether the effect runs counts as one: its body may write as well.
  mut run : Run?
  /// The effect whose memos are brought up to date, `0` for none.
  mut asking : Int32
  /// The runs that made the memo stale which is worked out. Its new value is put down to them, not
  /// to whoever asks for it.
  mut stale : Map[Int32, Run]
  /// The runs that made each waiting effect and each stale memo so.
  woken_by : Map[Int32, Map[Int32, Run]]
  /// The number of the last run of each effect.
  last : Map[Int32, Int32]
  mut runs : Int32
  /// How many successors there were up to each effect made since.
  births : Map[Int32, Int32]
  /// The effects this flush wakes no more.
  refused : Map[Int32, Refusal]
  /// Those among them that would have run again.
  stopped : Array[Node]
}

///|
/// One run of a queued effect and the line of runs it goes back to.
priv struct Run {
  node : Int32
  number : Int32
  by : Run?
  mut depth : Int32
  births : Int32
  mut looked : Bool
  mut reported : Bool
}

///|
priv struct Refusal {
  mut reported : Bool
  mut rests : Int32
}

///|
/// How many rounds a flush takes before its causes are kept.
let patient_rounds : Int32 = 64

///|
let self_causes : Int32 = 64

///|
fn Causes::new() -> Causes {
  {
    run: None,
    asking: 0,
    stale: Map([]),
    woken_by: Map([]),
    last: Map([]),
    runs: 0,
    births: Map([]),
    refused: Map([]),
    stopped: [],
  }
}

///|
/// `node` read something that has just changed: a memo, or a signal.
fn Causes::woken(self : Causes, node : Node, memo~ : Bool) -> Unit {
  let runs = match self.woken_by.get(node.id) {
    Some(runs) => runs
    None => {
      let runs : Map[Int32, Run] = Map([])
      self.woken_by[node.id] = runs
      runs
    }
  }
  if memo {
    for number, run in self.stale {
      runs[number] = run
    }
  } else if self.run is Some(run) {
    runs[run.number] = run
  }
}

///|
fn Causes::take(self : Causes, node : Node) -> Map[Int32, Run] {
  let runs = self.woken_by.get(node.id).unwrap_or(Map([]))
  self.woken_by.remove(node.id)
  runs
}

///|
/// The effect `node` runs.
fn Causes::start(self : Causes, node : Node) -> Unit {
  self.asking = 0
  self.begin(node.id, self.take(node))
  self.last[node.id] = self.runs
}

///|
/// Works out the memo `node`.
fn Causes::renew(self : Causes, node : Node) -> Unit {
  let { run, stale, .. } = self
  self.stale = self.take(node)
  if self.asking != 0 {
    self.begin(self.asking, self.stale)
  }
  node.execute()
  self.run = run
  self.stale = stale
}

///|
fn Causes::begin(self : Causes, node : Int32, causes : Map[Int32, Run]) -> Unit {
  let mut by = None
  for _, run in causes {
    if by is None {
      by = Some(run)
    }
    guard causes.length() > 1 && self.last.get(node) is Some(last) else {
      break
    }
    if !run.leads_back_to(node, last) {
      by = Some(run)
      break
    }
  }
  let born = self.births.get(node).unwrap_or(0)
  let (depth, births) = match by {
    Some(run) => (run.depth + 1, run.births.max(born))
    None => (1, born)
  }
  self.runs += 1
  self.run = Some({
    node,
    number: self.runs,
    by,
    depth,
    births,
    looked: false,
    reported: false,
  })
}

///|
/// Whether run `number` of `node` is on the line up to this one.
fn Run::leads_back_to(self : Run, node : Int32, number : Int32) -> Bool {
  let mut at = Some(self)
  while at is Some(run) && run.number >= number {
    if run.node == node {
      return true
    }
    at = run.by
  }
  false
}

///|
/// Notes which line of successors a new effect belongs to. The mistake is in the run that makes one
/// too many, so it is reported there.
fn Causes::born(self : Causes, graph : Graph, node : Node) -> Unit {
  guard self.run is Some(run) else { return }
  self.births[node.id] = run.births + 1
  guard run.births >= self_causes else { return }
  self.refused[node.id] = { reported: true, rests: 0, }
  if !run.reported {
    run.reported = true
    graph.report(Fault::new(EffectNeverEnds, detail=run.node.to_uint64()))
  }
}

///|
/// Whether `node` may run again. One that is refused is put aside, and reported in the write that
/// asked for it.
fn Causes::wakes(self : Causes, graph : Graph, node : Node) -> Bool {
  if self.run is Some(run) {
    self.look_back(run)
  }
  guard self.refused.get(node.id) is Some(refusal) else { return true }
  if !refusal.reported {
    refusal.reported = true
    graph.report(Fault::new(EffectNeverEnds, detail=node.id.to_uint64()))
  }
  // Memos that write can wake it again each time it is put to rest.
  if refusal.rests < self_causes {
    refusal.rests += 1
    node.state = Dirty
    self.stopped.push(node)
  } else {
    node.state = Clean
  }
  false
}

///|
/// Refuses the effect that has caused itself too often on the line up to `run`. A line is looked at
/// each time its length has doubled, so that costs no more than its runs did. It starts anew after
/// an effect refused before: that one had a part in all that came earlier, and is gone.
fn Causes::look_back(self : Causes, run : Run) -> Unit {
  guard !run.looked &&
    run.depth >= self_causes &&
    (run.depth & (run.depth - 1)) == 0 else {
    return
  }
  run.looked = true
  run.depth = 0
  let times : Map[Int32, Int32] = Map([])
  let mut at = Some(run)
  while at is Some(before) && !self.refused.contains(before.node) {
    let n = times.get(before.node).unwrap_or(0) + 1
    if n == self_causes {
      self.refused[before.node] = { reported: false, rests: 0, }
      run.depth = 0
      break
    }
    times[before.node] = n
    run.depth += 1
    at = before.by
  }
}
