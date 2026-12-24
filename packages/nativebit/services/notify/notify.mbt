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
pub struct Center {
  notifications : Notifications
  silent : @services.Op[Notice, Permission]
  clear_history : @services.Op[Unit, Receipt]
  delivered : @services.Op[Unit, Array[String]]
  interruptions : @services.Op[Unit, Bool]
}

///|
/// The adapter always completes, including after a caller cancels its own delivery.
pub fn connect(
  status : @services.Status,
  replies : Bool,
  submit : (Int32, String, (Result[Int32, @services.Failure]) -> Unit) -> Unit,
  cleanup : () -> Unit,
) -> Notifications {
  connect_center(status, replies, submit, cleanup, history=None, focus=false).notifications
}

///|
/// Wire operations 6–9 are silent post, clear history, interruption status and list.
/// A single outstanding request keeps the list bound to the completion that produced it.
pub fn connect_center(
  status : @services.Status,
  replies : Bool,
  submit : (Int32, String, (Result[Int32, @services.Failure]) -> Unit) -> Unit,
  cleanup : () -> Unit,
  history~ : (() -> String)?,
  focus~ : Bool,
) -> Center {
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
    let posting = op == 2 || op == 6
    if posting && live.length() >= 32 && !live.contains(id) {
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
        Ok(3) => Err(Absent(Unsupported))
        Ok(code) => Err(Os(code))
      }
      if answer is Ok(Granted) {
        if posting {
          live[id] = true
        }
        if op == 3 {
          live.remove(id)
        }
        if op == 4 || op == 7 {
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
  let notifications : Notifications = {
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
  let delivered = match history {
    None => @services.Op::absent()
    Some(read) =>
      {
        status: available,
        call: (_, done) => {
          dispatch(9, Ok(""), result => {
            match result {
              Ok(Granted) => {
                let data = read()
                let ids = if data.is_empty() {
                  []
                } else {
                  data.split("\n").map(x => x.to_owned()).to_array()
                }
                if ids.iter().all(@launch.identifier) {
                  done(Ok(ids))
                } else {
                  done(Err(Invalid))
                }
              }
              Err(e) => done(Err(e))
              _ => done(Err(Blocked))
            }
          })
        },
      }
  }
  {
    notifications,
    silent: {
      status: available,
      call: (n, done) => dispatch(6, encode(n, replies), done),
    },
    clear_history: if history is None {
      @services.Op::absent()
    } else {
      {
        status: available,
        call: (_, done) => dispatch(7, Ok(""), r => done(r.map(_ => Withdrawn))),
      }
    },
    delivered,
    interruptions: if !focus {
      @services.Op::absent()
    } else {
      {
        status: available,
        call: (_, done) => {
          dispatch(8, Ok(""), r => {
            match r {
              Ok(Granted) => done(Ok(true))
              Ok(Denied) => done(Ok(false))
              Ok(Undecided) => done(Err(Absent(Unsupported)))
              Err(e) => done(Err(e))
            }
          })
        },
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
