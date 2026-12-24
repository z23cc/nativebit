///|
struct Clipboard {
  send : (
    String,
    Bytes,
    String,
    String,
    Int32,
    (Result[Unit, @services.Failure]) -> Unit,
  ) -> Unit
  get : (String, (Result[Bytes?, @services.Failure]) -> Unit) -> Unit
  listen : ((() -> Unit)?) -> Bool
  dispose : () -> Unit
  mut closed : Bool
  mut watching : Bool
}

///|
pub fn connect(
  write~ : (
    String,
    Bytes,
    String,
    String,
    Int32,
    (Result[Unit, @services.Failure]) -> Unit,
  ) -> Unit,
  read~ : (String, (Result[Bytes?, @services.Failure]) -> Unit) -> Unit,
  watch~ : ((() -> Unit)?) -> Bool,
  close~ : () -> Unit,
) -> Clipboard {
  {
    send: write,
    get: read,
    listen: watch,
    dispose: close,
    closed: false,
    watching: false,
  }
}

///|
fn valid(name : String) -> Bool {
  guard name.length() > 0 && name.length() <= 96 else { return false }
  for c in name {
    if !(c is ('a'..<='z' | '0'..<='9' | '-' | '.')) {
      return false
    }
  }
  true
}

///|
/// A private application/x- format plus interoperable representations in the same item.
pub fn Clipboard::write(
  self : Clipboard,
  name : String,
  data : Bytes,
  text~ : String,
  html~ : String = "",
  done : (Result[Unit, @services.Failure]) -> Unit,
) -> Unit {
  if self.closed {
    done(Err(Closed))
  } else if !valid(name) ||
    data.length() > 16777216 ||
    text.contains("\u{0}") ||
    html.contains("\u{0}") {
    done(Err(Invalid))
  } else {
    (self.send)("application/x-" + name, data, text, html, 0, done)
  }
}

///|
pub fn Clipboard::read(
  self : Clipboard,
  name : String,
  done : (Result[Bytes?, @services.Failure]) -> Unit,
) -> Unit {
  if self.closed {
    done(Err(Closed))
  } else if !valid(name) {
    done(Err(Invalid))
  } else {
    (self.get)("application/x-" + name, done)
  }
}

///|
pub fn Clipboard::copy_secret(
  self : Clipboard,
  text : String,
  clear_after_ms~ : Int32,
  done : (Result[Unit, @services.Failure]) -> Unit,
) -> Unit {
  if self.closed {
    done(Err(Closed))
  } else if text.is_empty() || text.contains("\u{0}") || clear_after_ms <= 0 {
    done(Err(Invalid))
  } else {
    (self.send)("", b"", text, "", clear_after_ms, done)
  }
}

///|
pub fn Clipboard::watch(
  self : Clipboard,
  changed : () -> Unit,
) -> Result[() -> Unit, @services.Failure] {
  if self.closed {
    return Err(Closed)
  }
  if self.watching {
    return Err(Busy)
  }
  guard (self.listen)(Some(changed)) else { return Err(Absent(Unsupported)) }
  self.watching = true
  let mut active = true
  Ok(() => {
    if active && !self.closed {
      active = false
      self.watching = false
      (self.listen)(None) |> ignore
    }
  })
}

///|
pub fn Clipboard::close(self : Clipboard) -> Unit {
  if !self.closed {
    self.closed = true
    if self.watching {
      (self.listen)(None) |> ignore
    }
    (self.dispose)()
  }
}
