///|
#derive(Eq, Debug)
pub(all) enum Failure {
  Invalid
  Missing
  Exists
  Denied
  NotDirectory
  NotEmpty
  Limit
  Busy
  Closed
  Unsupported
  Io
}

///|
pub(all) enum Folder {
  Data
  Cache
  Temporary
}

///|
pub(all) struct Info {
  kind : @filetree.Kind
  size : Int64
  modified_ms : Int64
}

///|
pub(all) struct Page {
  entries : Array[@filetree.Entry]
  next : (() -> Unit)?
}

///|
#derive(Eq, Debug)
pub(all) enum Change {
  Paths(Array[String])
  Rescan
}

///|
pub struct Request {
  action : String
  path : String
  other : String
  data : Bytes
  offset : Int64
  max_bytes : Int32
  count : Int32
}

///|
pub type Emit = (Result[(Bytes, String, Bool), Failure]) -> Unit

///|
pub type Start = (Request, Emit) -> (() -> Unit, () -> Unit)

///|
struct Port(Start)

///|
pub fn connect(start : Start) -> Port {
  Port(start)
}

///|
pub fn fake(
  record : (Int32, Request, Emit) -> Unit,
  cancel~ : (Int32) -> Unit = _ => (),
) -> Port {
  let mut serial = 0
  connect((q, emit) => {
    serial += 1
    let id = serial
    (() => record(id, q, emit), () => cancel(id))
  })
}

///|
pub fn failure(code : Int32) -> Failure {
  match code {
    -1 => Invalid
    -2 => Missing
    -3 => Exists
    -4 => Denied
    -5 => NotDirectory
    -6 => NotEmpty
    -7 => Limit
    -8 => Busy
    -9 => Closed
    -10 => Unsupported
    _ => Io
  }
}

///|
fn request(
  action : String,
  path : String,
  other~ : String = "",
  data~ : Bytes = b"",
  offset~ : Int64 = 0L,
  max_bytes~ : Int32 = 0,
  count~ : Int32 = 1,
) -> Request {
  { action, path, other, data, offset, max_bytes, count, }
}

///|
fn[T] Port::run(
  self : Port,
  scope : @signal.Scope,
  q : Request,
  done : (Result[T, Failure]) -> Unit,
  decode : (Bytes, String, (() -> Unit)?) -> T,
) -> () -> Unit {
  guard !scope.is_disposed() else { return () => () }
  let invalid = !@links.valid_target(q.path) ||
    (
      (q.other != "" || q.action is ("copy" | "rename")) &&
      !@links.valid_target(q.other)
    ) ||
    q.offset < 0L ||
    q.count <= 0 ||
    q.max_bytes < 0
  if invalid || q.data.length() > q.max_bytes {
    done(Err(if invalid { Invalid } else { Limit }))
    return () => ()
  }
  let live = scope.child()
  let mut pull = () => ()
  let (start, close) = (self.0)(q, fn(reply) {
    guard !live.is_disposed() else { return }
    match reply {
      Err(e) => {
        live.dispose()
        done(Err(e))
      }
      Ok((data, text, more)) => {
        let mut used = false
        let next = () => {
          if !used && !live.is_disposed() {
            used = true
            pull()
          }
        }
        if !more {
          live.dispose()
        }
        done(Ok(decode(data, text, if more { Some(next) } else { None })))
        if q.action == "watch" {
          next()
        }
      }
    }
  })
  pull = start
  live.on_cleanup(() => {
    pull = () => ()
    close()
  })
  start()
  () => live.dispose()
}

///|
pub fn Port::read(
  self : Port,
  scope : @signal.Scope,
  path : String,
  done : (Result[Bytes, Failure]) -> Unit,
  max_bytes~ : Int32,
  offset~ : Int64 = 0L,
  length? : Int32,
) -> () -> Unit {
  let n = length.unwrap_or(max_bytes)
  if n > max_bytes && !scope.is_disposed() {
    done(Err(Limit))
    return () => ()
  }
  let op = if length is None { "read" } else { "range" }
  self.run(scope, request(op, path, offset~, max_bytes=n), done, (b, _, _) => b)
}

///|
pub fn Port::write(
  self : Port,
  scope : @signal.Scope,
  path : String,
  data : Bytes,
  done : (Result[Unit, Failure]) -> Unit,
  max_bytes~ : Int32,
  append~ : Bool = false,
) -> () -> Unit {
  let op = if append { "append" } else { "write" }
  self.run(scope, request(op, path, data~, max_bytes~), done, (_, _, _) => ())
}

///|
fn kind(name : StringView) -> @filetree.Kind {
  match name[0] {
    'd' => Directory
    'f' => File
    'l' => Symlink
    _ => Other
  }
}

///|
pub fn Port::info(
  self : Port,
  scope : @signal.Scope,
  path : String,
  done : (Result[Info, Failure]) -> Unit,
) -> () -> Unit {
  self.run(scope, request("info", path), done, (_, text, _) => {
    let fields = text.split(" ").to_array()
    {
      kind: kind(fields[0]),
      size: @string.parse_int64(fields[1]) catch {
        _ => 0L
      },
      modified_ms: @string.parse_int64(fields[2]) catch {
        _ => 0L
      },
    }
  })
}

///|
/// The text stored in a symbolic link or a Windows junction. It is not
/// followed, checked or made absolute. Any other entry answers Invalid, and
/// the Web, which has no links, Unsupported.
pub fn Port::link_target(
  self : Port,
  scope : @signal.Scope,
  path : String,
  done : (Result[String, Failure]) -> Unit,
) -> () -> Unit {
  self.run(scope, request("link", path), done, (_, text, _) => text)
}

///|
pub fn Port::list(
  self : Port,
  scope : @signal.Scope,
  path : String,
  done : (Result[Page, Failure]) -> Unit,
  count~ : Int32,
  max_bytes~ : Int32,
  below~ : String = "",
) -> () -> Unit {
  self.run(
    scope,
    request("list", path, count~, max_bytes~, other=below),
    done,
    (_, text, next) => {
      let entries : Array[@filetree.Entry] = []
      for name in text.split("\u0000") {
        if !name.is_empty() {
          entries.push({ name: name[1:].to_owned(), kind: kind(name), })
        }
      }
      { entries, next, }
    },
  )
}

///|
pub fn Port::watch(
  self : Port,
  scope : @signal.Scope,
  path : String,
  done : (Result[Change, Failure]) -> Unit,
) -> () -> Unit {
  self.run(scope, request("watch", path), done, (_, text, _) => {
    if text.is_empty() {
      Rescan
    } else {
      Paths(text.split("\u0000").map(s => s.to_owned()).to_array())
    }
  })
}

///|
pub fn Port::folder(
  self : Port,
  scope : @signal.Scope,
  folder : Folder,
  done : (Result[String, Failure]) -> Unit,
) -> () -> Unit {
  let key = match folder {
    Data => "data"
    Cache => "cache"
    Temporary => "tmp"
  }
  self.run(scope, request("folder", key), done, (_, s, _) => s)
}

///|
pub fn Port::mkdir(
  self : Port,
  scope : @signal.Scope,
  path : String,
  done : (Result[Unit, Failure]) -> Unit,
) -> () -> Unit {
  self.run(scope, request("mkdir", path), done, (_, _, _) => ())
}

///|
pub fn Port::remove(
  self : Port,
  scope : @signal.Scope,
  path : String,
  done : (Result[Unit, Failure]) -> Unit,
) -> () -> Unit {
  self.run(scope, request("remove", path), done, (_, _, _) => ())
}

///|
pub fn Port::rename(
  self : Port,
  scope : @signal.Scope,
  path : String,
  other : String,
  done : (Result[Unit, Failure]) -> Unit,
) -> () -> Unit {
  self.run(scope, request("rename", path, other~), done, (_, _, _) => ())
}

///|
pub fn Port::copy(
  self : Port,
  scope : @signal.Scope,
  path : String,
  other : String,
  done : (Result[Unit, Failure]) -> Unit,
  max_bytes~ : Int32,
) -> () -> Unit {
  self.run(scope, request("copy", path, other~, max_bytes~), done, (_, _, _) => {
    ()
  })
}
