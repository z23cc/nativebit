///|
/// Start a copy-only drag during a pointer gesture. The target's content request
/// calls write once. Reply with a local path kept alive until done, or an error.
/// The returned function cancels the export. Scope and window closure also end it.
pub fn Port::offer(
  self : Port,
  driver : @signal.SceneDriver,
  scope : @signal.Scope,
  info : Info,
  write : ((Result[String, @services.Failure]) -> Unit) -> Unit,
  done : (Result[Unit, @services.Failure]) -> Unit,
) -> Result[() -> Unit, @services.Failure] {
  if self.closed {
    return Err(Absent(Unsupported))
  }
  if info.name == "" ||
    info.name.length() > 200 ||
    info.file_type.length() > 255 ||
    info.file_type.contains("\u{0}") ||
    (info.size is Some(n) && n < 0L) {
    return Err(Invalid)
  }
  guard driver.export_scope(scope) is Some(owner) else { return Err(Closed) }
  let key = (self.begin)(driver.window_id(), info)
  if key == 0L {
    owner.dispose()
    return Err(Refused)
  }
  let mut outcome : Result[Unit, @services.Failure] = Err(Closed)
  let b = {
    closed: false,
    stop: () => {
      ignore((self.step)(key, -1, ""))
      owner.dispose()
      done(outcome)
    },
  }
  self.tickets.push(b)
  owner.on_cleanup(() => b.close())
  let finish = r => {
    if !b.closed {
      outcome = r
      b.close()
    }
  }
  let mut asked = false
  let mut replied = false
  self.jobs.push(() => {
    if b.closed {
      return false
    }
    match (self.step)(key, 0, "") {
      0 => ()
      1 =>
        if !asked {
          asked = true
          write(r => {
            if replied || b.closed {
              return
            }
            replied = true
            match r {
              Err(e) => finish(Err(e))
              Ok(path) =>
                if path == "" || path.length() > 32767 || path.contains("\u{0}") {
                  finish(Err(Invalid))
                } else {
                  ignore((self.step)(key, 1, path))
                }
            }
          })
        }
      2 => finish(Ok(()))
      -2 => finish(Err(Cancelled))
      code => finish(Err(Os(code)))
    }
    !b.closed
  })
  Ok(() => finish(Err(Cancelled)))
}
