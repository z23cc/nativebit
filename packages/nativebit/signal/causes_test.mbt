///|
/// Random apps against `Causes`: what ends by itself is left alone, and everything else is ended.
priv struct Dice {
  mut state : UInt64
}

///|
/// A number below `n`.
fn Dice::roll(self : Dice, n : Int32) -> Int32 {
  self.state = self.state * 6364136223846793005UL + 1442695040888963407UL
  ((self.state >> 33) % n.to_uint64()).to_int()
}

///|
/// Up to 80 effects made in random order, each of which writes one signal from up to three others:
/// ones further down, and now and then any when `circles`. Returns how many faults there were and
/// whether every signal is what its effect makes of the others.
fn settle_random_graph(seed : Int32, circles~ : Bool) -> (Int32, Bool) {
  let dice = { state: seed.to_uint64(), }
  let graph = @signal.Graph::new()
  let sc = @signal.Scope::root(graph)
  let mut faults = 0
  graph.on_fault(Some(_ => faults += 1))
  let n = 20 + dice.roll(60)
  let line = Array::makei(n, _ => sc.signal(0))
  let sources = Array::makei(n, i => {
    Array::makei(1 + dice.roll(3), _ => {
      if circles && dice.roll(20) == 0 {
        dice.roll(n)
      } else {
        dice.roll(i.max(1))
      }
    })
  })
  let value = (i : Int32, read : (@signal.Signal[Int32]) -> Int32) => {
    sources[i].fold(init=i, (v, source) => {
      (v * 31 + read(line[source])) & 0xfffff
    })
  }
  let order = Array::makei(n - 1, i => i + 1)
  while order.length() > 0 {
    let i = order.remove(dice.roll(order.length()))
    sc.effect(() => line[i].set(value(i, s => s.get())))
  }
  line[0].set(5)
  graph.flush() |> ignore
  let right = line.mapi((i, s) => i == 0 || s.peek() == value(i, s => s.peek()))
  (faults, graph.pending_effects() == 0 && right.all(ok => ok))
}

///|
test "effects without a circle settle on the right values, whatever their order" {
  for seed in 0..<100 {
    assert_eq(settle_random_graph(seed, circles=false), (0, true))
  }
}

///|
test "effects with circles end, and none ends wrong in silence" {
  let mut found = 0
  for seed in 0..<40 {
    let (faults, right) = settle_random_graph(seed, circles=true)
    assert_true(right || faults > 0)
    found += faults
  }
  assert_true(found > 0)
}

///|
/// A few random programs. An effect that runs again follows one: it reads and counts up signals,
/// swaps the effect it made before for a new one, drops that one or itself.
fn run_random_programs(seed : Int32) -> Int32 {
  let dice = { state: seed.to_uint64(), }
  let graph = @signal.Graph::new()
  let sc = @signal.Scope::root(graph)
  let mut faults = 0
  graph.on_fault(Some(_ => faults += 1))
  let signals = Array::makei(2 + dice.roll(5), _ => sc.signal(0))
  let kinds = 2 + dice.roll(4)
  let programs = Array::makei(kinds, _ => {
    Array::makei(1 + dice.roll(4), _ => {
      (dice.roll(5), dice.roll(signals.length()), dice.roll(kinds))
    })
  })
  letrec start = (owner : @signal.Scope, kind : Int32) => {
    let mine = owner.child()
    let mut made : @signal.Scope? = None
    let mut again = false
    mine.effect(() => {
      for step in programs[kind] {
        match step {
          (0, i, _) => signals[i].get() |> ignore
          _ if !again => ()
          (1, i, _) => signals[i].set(signals[i].peek() + 1)
          (4, i, _) => if i == 0 { mine.dispose() }
          (what, i, next) => {
            if made is Some(old) {
              old.dispose()
            }
            made = if what == 2 {
              Some(start(if i % 2 == 0 { mine } else { sc }, next))
            } else {
              None
            }
          }
        }
      }
      again = true
    })
    mine
  }
  for kind in 0..<kinds {
    start(sc, kind) |> ignore
  }
  for s in signals {
    s.set(1)
    graph.flush() |> ignore
  }
  faults
}

///|
test "effects that make, drop and wake each other always end" {
  let mut found = 0
  for seed in 0..<400 {
    found += run_random_programs(seed)
  }
  assert_true(found > 0)
}
