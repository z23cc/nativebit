///|
#derive(Eq, Debug)
pub(all) enum Event {
  Stdout(Bytes)
  Stderr(Bytes)
  Writable
  InputClosed
  Exited(Int32)
  Limit
  Failed
}

///|
pub(all) enum Failure {
  Invalid
  Unsupported
  Busy
  Closed
}

///|
pub(all) struct Child {
  write : (Bytes) -> Bool
  close_stdin : () -> Unit
  kill : () -> Unit
}

///|
pub type Launch = (@signal.Scope, String, Int32, Bool, Int64, (Event) -> Unit) -> Result[
  Child,
  Failure,
]

///|
pub struct Port(Launch)

///|
pub fn connect(start : Launch) -> Port {
  Port(start)
}

///|
pub fn unsupported() -> Port {
  Port((_, _, _, _, _, _) => Err(Unsupported))
}

///|
pub fn Port::spawn(
  self : Port,
  scope : @signal.Scope,
  program : String,
  args : Array[String],
  receive : (Event) -> Unit,
  max_bytes~ : Int64,
  cwd? : String,
  env? : Map[String, String],
) -> Result[Child, Failure] {
  guard !scope.is_disposed() else { return Err(Closed) }
  let fields = [cwd.unwrap_or(""), program] + args
  if env is Some(vars) {
    for key, value in vars {
      if key.is_empty() || key.contains("=") {
        return Err(Invalid)
      }
      fields.push(key + "=" + value)
    }
  }
  if program.is_empty() ||
    cwd == Some("") ||
    max_bytes < 0L ||
    fields.any(s => !s.is_empty() && !@links.valid_target(s)) {
    return Err(Invalid)
  }
  (self.0)(
    scope,
    fields.join("\u0000") + "\u0000",
    args.length() + 1,
    env is None,
    max_bytes,
    receive,
  )
}
