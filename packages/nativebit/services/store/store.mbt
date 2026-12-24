///|
pub(all) suberror StoreError {
  Invalid
  DiskFull
  BrokenFile
  Io
  Limit
  Closed
  Busy
}

///|
pub struct Store {
  recovered : StoreError?
  priv mut data : Map[String, String]
  priv save : (String) -> Int32
  priv watches : Map[Int32, () -> Unit]
  priv mut next : Int32
  priv mut writing : Bool
  priv mut closed : Bool
}

///|
fn valid(name : String, value : String) -> Bool {
  name.length() <= 128 &&
  @links.valid_target(name) &&
  (value.is_empty() || @links.valid_target(value))
}

///|
fn decode(s : String) -> Map[String, String] raise StoreError {
  guard s.length() <= 65536 else { raise BrokenFile }
  let data : Map[String, String] = @json.from_json(
    @json.parse(s, reject_duplicate_keys=true),
  ) catch {
    _ => raise BrokenFile
  }
  guard data.length() <= 256 else { raise BrokenFile }
  for name, value in data {
    guard valid(name, value) else { raise BrokenFile }
  }
  guard @utf8.encode(s).length() <= 65536 else { raise BrokenFile }
  data
}

///|
fn check(code : Int32) -> Unit raise StoreError {
  guard code == 0 else { raise if code == 1 { DiskFull } else { Io } }
}

///|
/// Empty text passed to save means preserve the damaged file beside the original.
pub fn connect(
  snapshot : String,
  save : (String) -> Int32,
) -> Store raise StoreError {
  let mut recovered = None
  let data = decode(snapshot) catch {
    e => {
      check(save(""))
      recovered = Some(e)
      Map([])
    }
  }
  {
    recovered,
    data,
    save,
    watches: {},
    next: 0,
    writing: false,
    closed: false,
  }
}

///|
pub fn fake() -> Store {
  try! connect("{}", _ => 0)
}

///|
pub fn Store::get(self : Store, name : String) -> String? raise StoreError {
  guard !self.closed else { raise Closed }
  guard valid(name, "") else { raise Invalid }
  self.data.get(name)
}

///|
pub fn Store::names(self : Store) -> Array[String] raise StoreError {
  guard !self.closed else { raise Closed }
  self.data.keys().collect()
}

///|
pub fn Store::watch(
  self : Store,
  sc : @signal.Scope,
  name : String,
) -> @signal.Signal[String?] raise StoreError {
  let signal = sc.signal(self.get(name))
  self.next += 1
  let key = self.next
  self.watches[key] = () => signal.set_if_changed(self.data.get(name)) |> ignore
  sc.on_cleanup(() => self.watches.remove(key))
  signal
}

///|
fn Store::update(
  self : Store,
  data : Map[String, String],
  write : Bool,
) -> Unit raise StoreError {
  guard !self.closed else { raise Closed }
  guard !self.writing else { raise Busy }
  self.writing = true
  defer {
    self.writing = false
  }
  if write {
    guard data.length() <= 256 else { raise Limit }
    let text = Json::object(data.map((_, v) => Json::string(v))).stringify()
    guard @utf8.encode(text).length() <= 65536 else { raise Limit }
    check((self.save)(text))
  }
  self.data = data
  for f in self.watches.values().collect() {
    f()
  }
}

///|
pub fn Store::reload(self : Store, s : String) -> Unit raise StoreError {
  self.update(decode(s), false)
}

///|
pub fn Store::set(
  self : Store,
  name : String,
  value : String,
) -> Unit raise StoreError {
  guard valid(name, value) else { raise Invalid }
  let data = self.data.copy()
  data[name] = value
  self.update(data, true)
}

///|
pub fn Store::remove(self : Store, name : String) -> Unit raise StoreError {
  guard self.get(name) is Some(_) else { return }
  let data = self.data.copy()
  data.remove(name)
  self.update(data, true)
}

///|
pub fn Store::clear(self : Store) -> Unit raise StoreError {
  self.update(Map([]), true)
}

///|
pub fn Store::close(self : Store) -> Unit {
  self.closed = true
  self.watches.clear()
  self.data.clear()
}
