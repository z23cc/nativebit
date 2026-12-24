///|
pub(all) enum Receipt {
  Submitted
}

///|
pub(all) struct Url {
  value : String
  allow : Array[String]
}

///|
pub fn Url::new(value : String, allow~ : Array[String] = []) -> Url {
  { value, allow, }
}

///|
pub(all) struct Links {
  open_url : @services.Op[Url, Receipt]
  /// Like double-clicking, open can run a program, script or app, so pass only paths your app created or the user chose.
  open : @services.Op[String, Receipt]
  reveal : @services.Op[String, Receipt]
  trash : @services.Op[String, Receipt]
}

///|
pub fn Links::absent() -> Links {
  {
    open_url: @services.Op::absent(),
    open: @services.Op::absent(),
    reveal: @services.Op::absent(),
    trash: @services.Op::absent(),
  }
}

///|
pub fn valid_target(s : String) -> Bool {
  guard !s.is_empty() && s.length() <= 32767 else { return false }
  let mut high = false
  for i in 0..<s.length() {
    let u = s.code_unit_at(i).to_int()
    if u == 0 || high != (u is (0xDC00..<0xE000)) {
      return false
    }
    high = u is (0xD800..<0xDC00)
  }
  !high
}

///|
pub fn Url::valid(self : Url) -> Bool {
  let s = self.value
  guard valid_target(s) && s.find(":") is Some(i) && i > 0 && i + 1 < s.length() else {
    return false
  }
  for c in s {
    if c <= ' ' || c == '"' || c == '\u007f' || c == '\\' {
      return false
    }
  }
  let scheme = s[:i].to_owned().to_lower()
  for j, c in scheme {
    if !c.is_ascii_alphabetic() &&
      (j == 0 || !(c.is_ascii_digit() || c is ('+' | '-' | '.'))) {
      return false
    }
  }
  match scheme {
    "javascript" | "file" => false
    "http" | "https" =>
      s[i + 1:].has_prefix("//") &&
      i + 3 < s.length() &&
      !(s[i + 3] is (47 | 63 | 35))
    "mailto" => true
    _ => self.allow.any(name => name.to_lower() == scheme)
  }
}

///|
pub fn Url::checked(
  op : @services.Op[Url, Receipt],
) -> @services.Op[Url, Receipt] {
  {
    ..op,
    call: (url, done) => {
      guard url.valid() else {
        done(Err(Invalid))
        return () => ()
      }
      (op.call)(url, done)
    },
  }
}

///|
/// Records calls without contacting the OS.
pub fn fake(record : (String, String) -> Unit) -> Links {
  let accepted = (
    name,
    value,
    done : (Result[Receipt, @services.Failure]) -> Unit,
  ) => {
    guard valid_target(value) else {
      done(Err(Invalid))
      return () => ()
    }
    record(name, value)
    done(Ok(Submitted))
    () => ()
  }
  let status = () => @services.Available
  {
    open_url: Url::checked({
      status,
      call: (u, f) => accepted("URL", u.value, f),
    }),
    open: { status, call: (p, f) => accepted("Open", p, f), },
    reveal: { status, call: (p, f) => accepted("Reveal", p, f), },
    trash: { status, call: (p, f) => accepted("Trash", p, f), },
  }
}
