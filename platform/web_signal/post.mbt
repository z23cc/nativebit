///|
/// Hands `f` the current session's app as application code, in input order:
/// for page callbacks between steps (a file reader, restored preferences).
/// It runs after the input that arrived before it and only while the write
/// gate is open; if the session ends first it never runs. `1` once queued or
/// run, so the page wakes its frame loop; `0` without a live session.
pub fn[A] SignalWebEntry::post(
  self : SignalWebEntry[A],
  f : (A) -> Unit,
) -> Int32 {
  guard !self.in_init && self.app is Some(app) && self.web is Some(web) else {
    return 0
  }
  let d = web.driver()
  // Releasing a session settles its queue first: a callback that comes due
  // while the session is being replaced or closed belongs to no session.
  d
  .push_app_input(d.root_scope(), () => {
    if !self.in_init &&
      self.web is Some(current) &&
      physical_equal(current, web) {
      f(app)
    }
  })
  .to_int()
}
