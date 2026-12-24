///|
#derive(Eq)
pub(all) enum Permission {
  Undecided
  Granted
  Denied
}

///|
pub(all) enum Access {
  Read
  Request
}

///|
pub(all) enum Action {
  Button(String, String)
  Reply(String, String)
}

///|
pub(all) struct Notice {
  id : String
  title : String
  body : String
  actions : Array[Action]
}

///|
pub(all) enum Target {
  One(String)
  All
}

///|
pub(all) enum Receipt {
  Withdrawn
}

///|
pub(all) struct Notifications {
  permission : @services.Op[Access, Permission]
  show : @services.Op[Notice, Permission]
  withdraw : @services.Op[Target, Receipt]
  replies : @services.Status
  close : () -> Unit
}

///|
fn encode(n : Notice, replies : Bool) -> Result[String, @services.Failure] {
  guard @launch.identifier(n.id) &&
    n.title.length() <= 128 &&
    @links.valid_target(n.title) &&
    n.body.length() <= 1024 &&
    (n.body.is_empty() || @links.valid_target(n.body)) &&
    n.actions.length() <= 2 else {
    return Err(Invalid)
  }
  let parts = [n.id, n.title, n.body]
  for action in n.actions {
    let (kind, id, title) = match action {
      Button(i, t) => ("b", i, t)
      Reply(i, t) => ("r", i, t)
    }
    guard @launch.identifier(id) &&
      title.length() <= 48 &&
      @links.valid_target(title) &&
      (parts.length() == 3 || parts[4] != id) else {
      return Err(Invalid)
    }
    if kind == "r" && !replies {
      return Err(Absent(Unsupported))
    }
    parts.append([kind, id, title])
  }
  Ok(parts.join("\u0000"))
}

///|
/// The adapter always completes, including after a caller cancels its own delivery.
pub fn connect(
  status : @services.Status,
  replies : Bool,
  submit : (Int32, String, (Result[Int32, @services.Failure]) -> Unit) -> Unit,
  cleanup : () -> Unit,
) -> Notifications {
  let live : Map[String, Bool] = Map([])
  let mut closed = false
  let mut busy = false
  let dispatch = (
    op : Int32,
    arg : Result[String, @services.Failure],
    done : (Result[Permission, @services.Failure]) -> Unit,
  ) => {
    let error = if closed {
      Some(@services.Closed)
    } else if !(status is Available) {
      Some(Absent(status))
    } else if busy {
      Some(Busy)
    } else {
      None
    }
    if error is Some(e) {
      done(Err(e))
      return () => ()
    }
    let s = match arg {
      Ok(value) => value
      Err(e) => {
        done(Err(e))
        return () => ()
      }
    }
    let id = s.split("\u0000").next().unwrap_or("").to_owned()
    if op == 2 && live.length() >= 32 && !live.contains(id) {
      done(Err(Busy))
      return () => ()
    }
    let callback = Ref(Some(done))
    busy = true
    submit(op, s, result => {
      busy = false
      let answer : Result[Permission, @services.Failure] = match result {
        Err(e) => Err(e)
        Ok(0) => Ok(Undecided)
        Ok(1) => Ok(Granted)
        Ok(2) => Ok(Denied)
        Ok(code) => Err(Os(code))
      }
      if answer is Ok(Granted) {
        if op == 2 {
          live[id] = true
        }
        if op == 3 {
          live.remove(id)
        }
        if op == 4 {
          live.clear()
        }
      }
      if !closed && callback.val is Some(f) {
        callback.val = None
        f(answer)
      }
    })
    () => callback.val = None
  }
  let available = () => if closed { @services.Unsupported } else { status }
  {
    permission: {
      status: available,
      call: (q, f) => dispatch(if q is Read { 0 } else { 1 }, Ok(""), f),
    },
    show: {
      status: available,
      call: (n, f) => dispatch(2, encode(n, replies), f),
    },
    withdraw: {
      status: available,
      call: (target, done) => {
        let (op, arg) = match target {
          One(id) =>
            (
              3,
              if @launch.identifier(id) {
                Ok(id)
              } else {
                Err(@services.Invalid)
              },
            )
          All => (4, Ok(""))
        }
        dispatch(op, arg, r => done(r.map(_ => Withdrawn)))
      },
    },
    replies: if replies {
      status
    } else {
      Unsupported
    },
    close: () => {
      if !closed {
        closed = true
        live.clear()
        cleanup()
      }
    },
  }
}

///|
pub fn fake(
  permission : Permission,
  record : (Int32, String) -> Unit,
) -> Notifications {
  let mut state = permission
  connect(
    Available,
    true,
    (op, s, done) => {
      record(op, s)
      if op == 1 && state == Undecided {
        state = Granted
      }
      done(
        Ok(
          if op >= 3 || state == Granted {
            1
          } else if state == Denied {
            2
          } else {
            0
          },
        ),
      )
    },
    () => record(4, ""),
  )
}
