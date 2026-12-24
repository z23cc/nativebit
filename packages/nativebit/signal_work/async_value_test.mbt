///|
test "a task ticket carries async progress and completion, and stops on replacement" {
  let (driver, work) = work_fixture()
  let sc = driver.root_scope().child()
  let released = []
  let runs : Array[@signal.Load[Int32, String]] = []
  let tasks : @signal_work.ScopedTasks[Int32, Int32] = work
    .tasks(sc, 1, id => released.push(id), (
      id,
      update : @task.TaskUpdate[Int32],
    ) => {
      let run = runs[id - 1]
      match update {
        Progress(percent) => run.progress(percent.to_double() / 100)
        Complete(value) => run.finish(Ok(value))
        Event(_) => ()
      }
    })
    .unwrap()
  let value = sc.async_value(run => {
    runs.push(run)
    let id = runs.length()
    if tasks.start(id, () => id) {
      run.on_cancel(() => tasks.cancel(id) |> ignore)
    } else {
      run.finish(Err("busy"))
    }
  })
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(tasks.post(1, Progress(25)), Accepted)
  driver.frame(shaper) |> ignore
  assert_true(value.get() is Loading(None, Some(0.25)))
  sc.graph().batch(() => value.refetch())
  assert_eq(released, [1])
  assert_eq(tasks.post(1, Complete(1)), Dropped)
  assert_eq(tasks.post(2, Complete(2)), Accepted)
  driver.frame(shaper) |> ignore
  assert_true(value.get() is Ready(2))
  sc.dispose()
  assert_eq(released, [1, 2])
}
