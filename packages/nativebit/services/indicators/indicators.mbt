///|
pub(all) enum Receipt {
  Applied
}

///|
pub(all) struct Indicators {
  badge : @services.Op[Int32, Receipt]
  progress : @services.Op[Int32?, Receipt]
  attention : @services.Op[Bool, Receipt]
  close : () -> Unit
}

///|
pub fn connect(
  badge : Bool,
  desktop : Bool,
  send : (Int32, Int32, (Result[Receipt, @services.Failure]) -> Unit) -> Unit,
) -> Indicators {
  let mut closed = false
  let run = (
    op : Int32,
    value : Int32,
    done : (Result[Receipt, @services.Failure]) -> Unit,
  ) => {
    if closed {
      done(Err(Closed))
      return () => ()
    }
    if !(if op == 0 { badge } else { desktop }) {
      done(Err(Absent(Unsupported)))
      return () => ()
    }
    if value < (if op == 1 { -1 } else { 0 }) || (op == 1 && value > 100) {
      done(Err(Invalid))
      return () => ()
    }
    let cb = Ref(Some(done))
    send(op, value, r => {
      if !closed && cb.val is Some(f) {
        cb.val = None
        f(r)
      }
    })
    () => cb.val = None
  }
  let status = () => {
    if desktop && !closed {
      @services.Available
    } else {
      Unsupported
    }
  }
  {
    badge: {
      status: () => if badge && !closed { Available } else { Unsupported },
      call: (n, f) => run(0, n, f),
    },
    progress: {
      status,
      call: (n, f) => {
        if n is Some(i) && i < 0 {
          f(Err(Invalid))
          () => ()
        } else {
          run(1, n.unwrap_or(-1), f)
        }
      },
    },
    attention: { status, call: (a, f) => run(2, if a { 1 } else { 0 }, f), },
    close: () => {
      if !closed {
        closed = true
        send(3, 0, _ => ())
      }
    },
  }
}

///|
pub fn fake(record : (Int32, Int32) -> Unit) -> Indicators {
  connect(true, true, (op, value, done) => {
    record(op, value)
    done(Ok(Applied))
  })
}
