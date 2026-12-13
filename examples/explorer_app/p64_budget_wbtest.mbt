///|
test "Explorer search checks the elapsed budget after each row slice" {
  let committed = with_files(initial_state(), [
    ("rows.log", "skip\n".repeat(8192) + "hit"),
  ])
  let pending = start_search(committed, "hit")
  let untimed = explorer_app().update
  assert_true(
    untimed(pending, AdvanceSearch).search is Some(job) && job.scanned == 4096,
  )

  for (step_ms, slices) in [(2.0, 1), (1.0, 2)] {
    let mut reads = 0
    let now_ms = () => {
      reads += 1
      100.0 + step_ms * reads.to_double()
    }
    let advance = explorer_app(now_ms~).update
    for _ in 0..<2 {
      assert_true(frame_task(committed) is None)
      assert_true(frame_task(pending) is Some(AdvanceSearch))
    }
    assert_eq(reads, 0)
    let next = advance(pending, AdvanceSearch)
    assert_true(next.search is Some(job) && job.scanned == 4096 * slices)
    assert_eq(reads, 1 + slices)
    assert_committed_view(next, committed)
  }
}

///|
test "Explorer search caps a frozen-clock update at sixteen slices" {
  let committed = with_files(initial_state(), [
    ("rows.log", "hit\n" + "skip\n".repeat(65_535) + "hit"),
  ])
  let advance = explorer_app(now_ms=() => 100.0).update
  let next = advance(start_search(committed, "hit"), AdvanceSearch)
  assert_true(next.search is Some(job) && job.scanned == 65_536)
  assert_committed_view(next, committed)
  let done = advance(next, AdvanceSearch)
  assert_true(frame_task(done) is None)
  assert_eq(done.rows, [0, 65_536])
}

///|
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
  let untimed = explorer_app().update
  let partial = untimed(pending, AdvanceSearch)
  assert_true(
    partial.search is Some(job) &&
    job.scanned == 0 &&
    job.offset == 131_072 &&
    job.matched == 1,
  )
  assert_committed_view(partial, committed)
  let sliced = untimed(partial, AdvanceSearch)

  let advance = explorer_app(now_ms=() => 100.0).update
  let grouped = advance(pending, AdvanceSearch)
  assert_true(grouped.search is None)
  assert_true(grouped.page is Matches)
  assert_eq(grouped.query, query)
  assert_eq(grouped.rows, [0, 2, stride + 1])
  assert_committed_view(grouped, sliced)
}

///|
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
  let update = explorer_app(now_ms~).update
  let committed = update(start_search(initial, "keep"), AdvanceSearch)
  assert_eq(committed.rows, [0])

  step_ms = 2.0
  let partial = update(start_search(committed, "old"), AdvanceSearch)
  assert_true(partial.search is Some(job) && job.scanned == 4096)
  assert_committed_view(partial, committed)
  let reads_after_slice = reads
  let cancelled = update(partial, CancelSearch)
  assert_true(frame_task(cancelled) is None)
  let after_stale_advance = update(cancelled, AdvanceSearch)
  assert_true(frame_task(after_stale_advance) is None)
  assert_committed_view(after_stale_advance, committed)

  let replacement = update(
    { ..partial, input: @base.TextInputModel::new(text="new"), },
    Search,
  )
  assert_true(frame_task(replacement) is Some(AdvanceSearch))
  assert_committed_view(replacement, committed)
  assert_eq(reads, reads_after_slice)
  step_ms = 0.0
  let done = update(replacement, AdvanceSearch)
  assert_true(frame_task(done) is None)
  assert_eq(done.query, "new")
  assert_eq(done.rows, [4097])
}
