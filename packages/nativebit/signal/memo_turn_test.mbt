///|
fn check_memo_toggle(nested~ : Bool) -> Unit raise {
  let graph = @signal.Graph::new()
  let driver = @signal.SceneDriver::new(graph)
  let faults = driver.record_faults()
  let scope = driver.root_scope()
  let x = scope.signal(0)
  let y = scope.signal(0)
  let mut seen = 0
  let mut writes = 0
  let memo = scope.memo(() => {
    let v = x.get()
    let write = () => {
      if v > 0 && writes < 5000 {
        writes += 1
        y.set(3 - v)
      }
      v
    }
    if nested {
      let child = scope.child()
      let out = child.memo(write).get()
      child.dispose()
      out
    } else {
      write()
    }
  })
  scope.effect(() => seen = memo.get())
  scope.effect(() => {
    let v = y.get()
    if v > 0 {
      x.set(v)
    }
  })
  if nested {
    x.set(1)
  } else {
    y.set(1)
  }
  graph.flush() |> ignore
  assert_true(writes < 5000)
  assert_eq(heard(faults), [EffectNeverEnds])
  assert_eq(graph.pending_effects(), 0)
  x.set(-1)
  assert_true(graph.flush() > 0)
  assert_eq(seen, -1)
  assert_eq(heard(faults), [])
}

///|
test "a fresh child memo cannot hide a cycle" {
  check_memo_toggle(nested=true)
}

///|
test "an independent write after a cycle reaches a memo reader" {
  check_memo_toggle(nested=false)
}

///|
/// The mirror wakes itself, but each step also supplies a fresh input.
/// With two levels, the outer memo sees both the mirror and the input.
fn check_memo_mirror(
  two_levels~ : Bool,
  other_reader~ : Bool,
  pull_outer~ : Bool = false,
) -> Unit raise {
  let graph = @signal.Graph::new()
  let driver = @signal.SceneDriver::new(graph)
  let faults = driver.record_faults()
  let scope = driver.root_scope()
  let input = scope.signal(0)
  let twice = scope.memo(() => input.get() * 2)
  let mirror = scope.signal(0)
  let outer = scope.memo(() => (mirror.get(), twice.get()))
  let mut independent = 0
  if other_reader {
    // Created first, this reader settles its memo before the mirror runs.
    scope.effect(() => {
      independent = if pull_outer { outer.get().1 } else { twice.get() }
    })
  }
  let mut runs = 0
  scope.effect(() => {
    runs += 1
    let (current, value) = if two_levels {
      outer.get()
    } else {
      (mirror.get(), twice.get())
    }
    if current != value && runs < 5000 {
      if pull_outer {
        try! assert_eq(independent, value)
      }
      mirror.set(value)
    }
  })
  let steps = Array::makei(201, _ => scope.signal(0))
  for i in 0..<200 {
    scope.effect(() => {
      if steps[i].get() > 0 {
        input.set(i + 1)
        steps[i + 1].set(1)
      }
    })
  }
  steps[0].set(1)
  graph.flush() |> ignore
  assert_eq((input.peek(), mirror.peek()), (200, 400))
  if other_reader {
    assert_eq(independent, 400)
  }
  assert_true(runs < 5000)
  assert_eq(graph.pending_effects(), 0)
  assert_eq(heard(faults), [])
}

///|
test "a mirror reading its own result keeps up with 200 independent steps" {
  check_memo_mirror(two_levels=false, other_reader=false)
}

///|
test "a second memo preserves input changes even when another reader pulled them" {
  for other_reader in [false, true] {
    check_memo_mirror(two_levels=true, other_reader~)
  }
}

///|
test "a mirror sees both causes after another reader settles the outer memo" {
  check_memo_mirror(two_levels=true, other_reader=true, pull_outer=true)
}

///|
test "a fresh memo cannot turn an old change into a new cause on every run" {
  for keep in [false, true] {
    let graph = @signal.Graph::new()
    let scope = @signal.Scope::root(graph)
    let faults = []
    graph.on_fault(Some(f => faults.push(f.code)))
    let input = scope.signal(0)
    let copy = scope.memo(() => input.get())
    let step = scope.signal(0)
    scope.effect(() => copy.get() |> ignore)
    let mut runs = 0
    scope.effect(() => {
      let n = step.get()
      if n > 0 && n < 5000 {
        runs += 1
        if n == 100 {
          input.set(7)
        }
        let child = scope.child()
        child.memo(() => copy.get()).get() |> ignore
        if !keep {
          child.dispose()
        }
        step.set(n + 1)
      }
    })
    step.set(1)
    graph.flush() |> ignore
    assert_eq(input.peek(), 7)
    assert_true(runs < 400)
    assert_eq(faults, [EffectNeverEnds])
    assert_eq(graph.pending_effects(), 0)
  }
}

///|
test "a mirror sees a memo change that another reader pulled" {
  for fresh in [false, true] {
    let graph = @signal.Graph::new()
    let scope = @signal.Scope::root(graph)
    let faults = []
    graph.on_fault(Some(f => faults.push(f.code)))
    let input = scope.signal(0)
    let twice = scope.memo(() => input.get() * 2)
    let mirror = scope.signal(0)
    scope.effect(() => twice.get() |> ignore)
    scope.effect(() => {
      let value = if fresh {
        let child = scope.child()
        let out = child.memo(() => twice.get()).get()
        child.dispose()
        out
      } else {
        twice.peek()
      }
      if mirror.get() != value {
        mirror.set(value)
      }
    })
    let steps = Array::makei(201, _ => scope.signal(0))
    for i in 0..<200 {
      scope.effect(() => {
        if steps[i].get() > 0 {
          input.set(i + 1)
          steps[i + 1].set(1)
        }
      })
    }
    // Start both together. Only its own writes wake the mirror after this.
    mirror.set(-1)
    steps[0].set(1)
    graph.flush() |> ignore
    assert_eq((input.peek(), mirror.peek()), (200, 400))
    assert_eq(faults, [])
    assert_eq(graph.pending_effects(), 0)
  }
}

///|
test "a memo returning a constant still accounts for writes during validation" {
  let (driver, root, _, _) = contract_window()
  let faults = driver.record_faults()
  let scope = root.scope()
  let x = scope.signal(0)
  let y = scope.signal(0)
  let constant = scope.memo(() => {
    let n = x.get()
    if n > 0 && n < 5000 {
      y.set(n)
    }
    0
  })
  let mut bodies = 0
  scope.effect(() => {
    constant.get() |> ignore
    bodies += 1
  })
  scope.effect(() => {
    let n = y.get()
    if n > 0 {
      x.set(n + 1)
    }
  })
  x.set(1)
  driver.graph().flush() |> ignore
  assert_true(x.peek() < 5000)
  assert_eq(bodies, 1)
  assert_eq(heard(faults), [EffectNeverEnds])
  assert_eq(driver.graph().pending_effects(), 0)
}

///|
test "a constant memo writing its own source stops and hears the next input" {
  let graph = @signal.Graph::new()
  let scope = @signal.Scope::root(graph)
  let faults = []
  graph.on_fault(Some(f => faults.push(f.code)))
  let x = scope.signal(0)
  let constant = scope.memo(() => {
    let n = x.get()
    if n > 0 && n < 5000 {
      x.set(n + 1)
    }
    0
  })
  let mut runs = 0
  scope.effect(() => {
    constant.get() |> ignore
    runs += 1
  })
  x.set(1)
  graph.flush() |> ignore
  assert_true(x.peek() < 5000)
  assert_eq(faults, [EffectNeverEnds])
  assert_eq(graph.pending_effects(), 0)
  let stopped = runs
  x.set(-1)
  graph.flush() |> ignore
  assert_eq(runs, stopped + 1)
  assert_eq(graph.pending_effects(), 0)
  assert_eq(faults, [EffectNeverEnds])
}

///|
test "two writes by a memo settle without rerunning its reader for equal values" {
  let graph = @signal.Graph::new()
  let scope = @signal.Scope::root(graph)
  let faults = []
  graph.on_fault(Some(f => faults.push(f.code)))
  let x = scope.signal(0)
  let memo = scope.memo(() => {
    let n = x.get()
    if n == 1 || n == 2 {
      x.set(n + 1)
    }
    if n < 0 {
      n
    } else {
      0
    }
  })
  let seen = []
  scope.effect(() => seen.push(memo.get()))
  x.set(1)
  graph.flush() |> ignore
  assert_eq(x.peek(), 3)
  assert_eq(seen, [0])
  assert_eq(graph.pending_effects(), 0)
  x.set(-1)
  graph.flush() |> ignore
  assert_eq(seen, [0, -1])
  assert_eq(graph.pending_effects(), 0)
  assert_eq(faults, [])
}

///|
test "writing before reading a memo of the same signal still counts as feedback" {
  let (driver, root, _, _) = contract_window()
  let faults = driver.record_faults()
  let scope = root.scope()
  let x = scope.signal(0)
  let copy = scope.memo(() => x.get())
  scope.effect(() => {
    let n = x.get()
    if n < 5000 {
      x.set(n + 1)
    }
    copy.get() |> ignore
  })
  driver.graph().flush() |> ignore
  assert_true(x.peek() < 5000)
  assert_eq(heard(faults), [EffectNeverEnds])
  assert_eq(driver.graph().pending_effects(), 0)
}

///|
test "setting a writable memo is a write by the effect that set it" {
  let (driver, root, _, _) = contract_window()
  let faults = driver.record_faults()
  let scope = root.scope()
  let x = scope.writable_memo(() => 0)
  scope.effect(() => {
    let n = x.get()
    if n < 5000 {
      x.set(n + 1)
    }
  })
  driver.graph().flush() |> ignore
  assert_true(x.peek() < 5000)
  assert_eq(heard(faults), [EffectNeverEnds])
  assert_eq(driver.graph().pending_effects(), 0)
}

///|
/// The last write is still pending when the effect stops. Peeking at an
/// intermediate memo must neither wake the effect nor swallow the next write.
fn check_stopped_reader(peek_inner~ : Bool, peek_outer~ : Bool) -> Unit raise {
  let (driver, root, _, _) = contract_window()
  let faults = driver.record_faults()
  let scope = root.scope()
  let input = scope.signal(0)
  let inner = scope.memo(() => input.get())
  let outer = scope.memo(() => inner.get())
  let mut runs = 0
  let mut seen = 0
  let mut active = true
  scope.effect(() => {
    runs += 1
    seen = outer.get()
    if active && runs < 5000 {
      input.set(seen + 1)
    }
  })
  assert_true(show(driver) is Staged(Accepted))
  assert_true(runs < 5000)
  assert_eq(heard(faults), [EffectNeverEnds])
  let stopped = runs
  let last = seen
  active = false
  if !peek_inner {
    assert_eq((inner.computations(), outer.computations()), (runs, runs))
  }
  if peek_inner {
    assert_eq(inner.peek(), last + 1)
  }
  if peek_outer {
    assert_eq(outer.peek(), last + 1)
  }
  assert_eq(driver.graph().pending_effects(), 0)
  assert_false(driver.needs_frame())
  assert_true(show(driver) is Unchanged)
  assert_eq(runs, stopped)
  // Even when the outer cache matches, the stopped effect still owes a run.
  input.set(if peek_outer { last + 1 } else { last })
  driver.graph().flush() |> ignore
  assert_eq((runs, seen), (stopped + 1, input.peek()))
  input.set(-1)
  driver.graph().flush() |> ignore
  assert_eq((runs, seen), (stopped + 2, -1))
  assert_eq(heard(faults), [])
}

///|
test "stopping leaves dirty memos alone until a real write restores the cached value" {
  check_stopped_reader(peek_inner=false, peek_outer=false)
}

///|
test "peeking through a stopped path leaves the effect asleep for an idle frame" {
  for peek_outer in [false, true] {
    check_stopped_reader(peek_inner=true, peek_outer~)
  }
}

///|
test "a fresh effect's synchronous first write belongs to its creator" {
  let (driver, root, _, _) = contract_window()
  let scope = root.scope()
  let faults = driver.record_faults()
  let token = scope.signal(0)
  scope.effect(() => {
    let n = token.get()
    if n > 0 && n < 5000 {
      let child = scope.child()
      child.effect(() => token.set(n + 1))
      child.dispose()
    }
  })
  token.set(1)
  driver.graph().flush() |> ignore
  assert_true(token.peek() < 5000)
  assert_eq(heard(faults), [EffectNeverEnds])
  assert_eq(driver.graph().pending_effects(), 0)
}
