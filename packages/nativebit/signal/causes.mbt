///|
/// Whether a flush will ever end, from what caused what.
///
/// Counting rounds or runs cannot tell: the last effect of a long chain comes late, and one that
/// only reads the chain runs as often as one that wakes itself. So a flush that takes longer than
/// `patient_rounds` remembers for each run which run woke its effect, and stops two things:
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
priv struct Causes {
  /// The run of a queued effect that is going on.
  mut now : Run?
  /// The run that woke each waiting effect.
  woken_by : Map[Int32, Run]
  /// How many successors there were up to each effect made since.
  births : Map[Int32, Int32]
  /// The effects this flush wakes no more, and whether that was reported.
  refused : Map[Int32, Bool]
  /// Those among them that would have run again, with the run that asked for it.
  stopped : Array[(Node, Run?)]
}

///|
/// One run of a queued effect and the line of runs it goes back to.
priv struct Run {
  node : Int32
  by : Run?
  mut depth : Int32
  births : Int32
  mut looked : Bool
  mut reported : Bool
}

///|
/// How many rounds a flush takes before its causes are kept.
let patient_rounds : Int32 = 64

///|
let self_causes : Int32 = 64

///|
fn Causes::new() -> Causes {
  {
    now: None,
    woken_by: Map([]),
    births: Map([]),
    refused: Map([]),
    stopped: [],
  }
}

///|
/// `node` leaves the queue and runs.
fn Causes::start(self : Causes, node : Node) -> Unit {
  let by = self.woken_by.get(node.id)
  self.woken_by.remove(node.id)
  let born = self.births.get(node.id).unwrap_or(0)
  let (depth, births) = match by {
    Some(run) => (run.depth + 1, run.births.max(born))
    None => (1, born)
  }
  self.now = Some({
    node: node.id,
    by,
    depth,
    births,
    looked: false,
    reported: false,
  })
}

///|
/// Notes which line of successors a new effect belongs to. The mistake is in the run that makes one
/// too many, so it is reported there.
fn Causes::born(self : Causes, graph : Graph, node : Node) -> Unit {
  guard self.now is Some(run) else { return }
  self.births[node.id] = run.births + 1
  guard run.births >= self_causes else { return }
  self.refused[node.id] = true
  if !run.reported {
    run.reported = true
    graph.report(Fault::new(EffectNeverEnds, detail=run.node.to_uint64()))
  }
}

///|
/// Whether `node` may run again. One that is refused is put aside, and reported in the write that
/// asked for it.
fn Causes::wakes(self : Causes, graph : Graph, node : Node) -> Bool {
  if self.now is Some(run) {
    self.look_back(run)
    self.woken_by[node.id] = run
  }
  guard self.refused.get(node.id) is Some(reported) else { return true }
  node.state = Dirty
  self.stopped.push((node, self.now))
  if !reported {
    self.refused[node.id] = true
    graph.report(Fault::new(EffectNeverEnds, detail=node.id.to_uint64()))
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
      self.refused[before.node] = false
      run.depth = 0
      break
    }
    times[before.node] = n
    run.depth += 1
    at = before.by
  }
}
