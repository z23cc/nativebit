///|
struct Secret(Bytes)

///|
pub fn Secret::new(value : Bytes) -> Secret {
  Secret(value)
}

///|
pub fn Secret::reveal(self : Secret) -> Bytes {
  self.0
}

///|
pub(all) enum Receipt {
  Saved
  Removed
}

///|
pub(all) struct Secrets {
  get : @services.Op[String, Secret?]
  set : @services.Op[(String, Secret), Receipt]
  remove : @services.Op[String, Receipt]
}

///|
pub fn unsupported() -> Secrets {
  {
    get: @services.Op::absent(),
    set: @services.Op::absent(),
    remove: @services.Op::absent(),
  }
}

///|
fn[Q, R] op(run : (Q) -> Result[R, @services.Failure]) -> @services.Op[Q, R] {
  {
    status: () => Available,
    call: (q, done) => {
      done(run(q))
      () => ()
    },
  }
}

///|
pub fn connect(
  exchange : (Int32, String, Bytes) -> Result[Bytes?, @services.Failure],
) -> Secrets {
  let run = (op, name, value : Bytes) => {
    guard @launch.identifier(name) && value.length() <= 2560 else {
      return Err(@services.Invalid)
    }
    exchange(op, name, value)
  }
  {
    get: op(name => run(0, name, b"").map(v => v.map(Secret::new))),
    set: op(pair => run(1, pair.0, pair.1.reveal()).map(_ => Saved)),
    remove: op(name => run(2, name, b"").map(_ => Removed)),
  }
}

///|
pub fn fake(record : (String) -> Unit) -> Secrets {
  let map : Map[String, Bytes] = Map([])
  connect((op, key, value) => {
    record(key)
    if op == 1 {
      map[key] = value
    }
    if op == 2 {
      map.remove(key)
    }
    Ok(map.get(key))
  })
}
