///|
// Elm: Explorer search checks the elapsed budget after each row slice
test "Explorer search checks the elapsed budget after each row slice" {
  let committed = with_files(initial_state(), [
    ("rows.log", "skip\n".repeat(8192) + "hit"),
  ])
  let pending = start_search(committed, "hit")
  assert_true(
    step(pending, AdvanceSearch).search is Some(job) && job.scanned == 4096,
  )

  for (step_ms, slices) in [(2.0, 1), (1.0, 2)] {
    let mut reads = 0
    let now_ms = () => {
      reads += 1
      100.0 + step_ms * reads.to_double()
    }
    let r = rig(initial=committed, now_ms~)
    r.send(Search("hit"))
    for _ in 0..<2 {
      assert_true(frame_task(committed) is None)
      assert_true(frame_task(r.s()) is Some(AdvanceSearch))
    }
    assert_eq(reads, 0)
    r.tick()
    let next = r.s()
    assert_true(next.search is Some(job) && job.scanned == 4096 * slices)
    assert_eq(reads, 1 + slices)
    assert_committed_view(next, committed)
  }
}

///|
// Elm: Explorer search caps a frozen-clock update at sixteen slices
test "Explorer search caps a frozen-clock update at sixteen slices" {
  let committed = with_files(initial_state(), [
    ("rows.log", "hit\n" + "skip\n".repeat(65_535) + "hit"),
  ])
  let r = rig(initial=committed, now_ms=() => 100.0)
  r.send(Search("hit"))
  r.tick()
  let next = r.s()
  assert_true(next.search is Some(job) && job.scanned == 65_536)
  assert_committed_view(next, committed)
  r.tick()
  let done = r.s()
  assert_true(frame_task(done) is None)
  assert_eq(done.rows, [0, 65_536])
}

///|
// Elm: Explorer search resumes a Unicode prefix within a grouped update
test "Explorer search resumes a Unicode prefix within a grouped update" {
  let query = "🚀段🚀尾"
  // The comparison budget ends between the surrogate halves of the first rocket.
  let long = "x".repeat(131_071) + "🚀段🚀段🚀尾"
  let committed = with_files(initial_state(), [
    (
      "first.log",
      long + "\n🚀段🚀\n🚀段🚀尾 🚀段🚀尾\n🚀段🚀",
    ),
    ("second.log", "尾\n🚀段🚀尾"),
  ])
  let pending = start_search(committed, query)
  let partial = step(pending, AdvanceSearch)
  assert_true(
    partial.search is Some(job) &&
    job.scanned == 0 &&
    job.offset == 131_072 &&
    job.matched == 1,
  )
  assert_committed_view(partial, committed)
  let sliced = step(partial, AdvanceSearch)

  let r = rig(initial=committed, now_ms=() => 100.0)
  r.send(Search(query))
  r.tick()
  let grouped = r.s()
  assert_true(grouped.search is None)
  assert_true(grouped.page is Matches)
  assert_eq(grouped.query, query)
  assert_eq(grouped.rows, [0, 2, stride + 1])
  assert_committed_view(grouped, sliced)
}

///|
// Elm: Explorer search cancellation and replacement discard partial hits
test "Explorer search cancellation and replacement discard partial hits" {
  let initial = with_files(initial_state(), [
    ("rows.log", "keep\n" + "old\n".repeat(4096) + "new"),
  ])
  let mut reads = 0
  let mut time = 100.0
  let mut step_ms = 0.0
  let now_ms = () => {
    reads += 1
    time += step_ms
    time
  }
  let r = rig(initial~, now_ms~)
  r.send(Search("keep"))
  r.tick()
  let committed = r.s()
  assert_eq(committed.rows, [0])

  step_ms = 2.0
  r.send(Search("old"))
  r.tick()
  let partial = r.s()
  assert_true(partial.search is Some(job) && job.scanned == 4096)
  assert_committed_view(partial, committed)
  let reads_after_slice = reads
  let cancelled = step(partial, CancelSearch, now_ms~)
  assert_true(frame_task(cancelled) is None)
  let after_stale_advance = step(cancelled, AdvanceSearch, now_ms~)
  assert_true(frame_task(after_stale_advance) is None)
  assert_committed_view(after_stale_advance, committed)

  r.send(Search("new"))
  let replacement = r.s()
  assert_true(frame_task(replacement) is Some(AdvanceSearch))
  assert_committed_view(replacement, committed)
  assert_eq(reads, reads_after_slice)
  step_ms = 0.0
  r.tick()
  let done = r.s()
  assert_true(frame_task(done) is None)
  assert_eq(done.query, "new")
  assert_eq(done.rows, [4097])
}
