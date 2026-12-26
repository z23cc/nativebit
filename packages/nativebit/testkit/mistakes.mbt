///|
/// Stops the test at the call that made the mistake: the text says what to change, and the stack
/// trace under it names the line.
fn stop(driver : @signal.SceneDriver, fault : @signal.Fault) -> Unit {
  let node = match fault.node {
    Some(id) => driver.test_name(packed(id))
    None => None
  }
  println("testkit: " + @faults.text(fault, node?))
  abort("testkit: the app made a mistake")
}

///|
/// Runs `act` and the frames it causes, for a test of an app that is wrong on purpose. The step
/// fails when the mistake `code` does not come. Any other mistake still stops the test.
pub fn App::expect_fault(
  self : App,
  code : @signal.FaultCode,
  act : () -> Unit raise,
) -> Unit raise {
  let graph = self.driver.graph()
  let mut came = false
  graph.on_fault(
    Some(fault => {
      if fault.code == code {
        came = true
      } else {
        stop(self.driver, fault)
      }
    }),
  )
  defer graph.on_fault(Some(fault => stop(self.driver, fault)))
  act()
  self.settle()
  guard came else {
    fail(
      "testkit: \{@faults.explain(code).name} did not come: \{@faults.explain(code).what}",
    )
  }
}
