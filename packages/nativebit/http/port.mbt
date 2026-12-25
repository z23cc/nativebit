///|
#derive(Eq, Debug)
pub(all) enum Clock {
  Idle
  Total
}

///|
#derive(Eq, Debug)
pub(all) enum Failure {
  Invalid
  Unsupported
  ProxyAuthentication
  Busy
  Closed
  Timeout(Clock)
  Limit
  Redirect
  Tls
  Network
  Protocol
}

///|
pub type Headers = Array[(String, String)]

///|
pub struct Call {
  verb : Method
  url : String
  headers : Headers
  body : Bytes
  upload : Upload?
  max_upload : Int32
  max_download : Int32
  max_headers : Int32
  idle_ms : Int32
  total_ms : Int32?
  redirects : Int32
  manual_redirects : Bool
  browser_cache : Bool
  event_stream : Bool
}

///|
pub fn Call::new(
  verb : Method,
  url : String,
  headers~ : Headers = [],
  body~ : Bytes = b"",
  upload? : Upload,
  max_upload~ : Int32 = 8388608,
  max_download~ : Int32 = 16777216,
  max_headers~ : Int32 = 32768,
  idle_ms~ : Int32 = 60000,
  total_ms? : Int32,
  redirects~ : Int32 = 5,
  browser_cache~ : Bool = false,
) -> Call {
  {
    verb,
    url,
    headers,
    body,
    upload,
    max_upload,
    max_download,
    max_headers,
    idle_ms,
    total_ms,
    redirects,
    manual_redirects: false,
    browser_cache,
    event_stream: false,
  }
}

///|
/// Stop at the first response. Desktop delivers Head and the body. Fetch can
/// instead deliver OpaqueRedirect, which has neither a status nor a target.
pub fn Call::manual(self : Call) -> Call {
  { ..self, manual_redirects: true, }
}

///|
fn Call::validate(self : Call) -> Result[Unit, Failure] {
  guard self.idle_ms > 0 &&
    self.total_ms.unwrap_or(1) > 0 &&
    self.redirects >= 0 &&
    self.redirects <= 5 &&
    self.max_headers > 0 &&
    self.max_upload >= 0 &&
    self.max_download >= 0 &&
    (self.body.is_empty() || self.verb.allows_body()) &&
    check_url(self.url) else {
    return Err(Invalid)
  }
  if self.upload is Some(u) &&
    (
      !self.body.is_empty() ||
      !self.verb.allows_body() ||
      !u.valid(self.headers)
    ) {
    return Err(Invalid)
  }
  if self.upload is Some(Stream(src)) &&
    src.length.unwrap_or(0) > self.max_upload {
    return Err(Limit)
  }
  guard self.body.length() <= self.max_upload else { return Err(Limit) }
  let mut left = self.max_headers
  for (name, value) in self.headers {
    left -= 4
    guard name.length() <= left && value.length() <= left - name.length() else {
      return Err(Limit)
    }
    let cursor = self.event_stream && name == "Last-Event-ID"
    guard @signal.header_name(name[:]) &&
      !@signal.header_reserved(name.to_lower(), value) &&
      value.iter().all(c => c >= ' ' && c != '\u007f' && (cursor || c <= '~')) else {
      return Err(Invalid)
    }
    left -= name.length()
    if cursor {
      for c in value {
        left -= utf8_width(c)
        guard left >= 0 else { return Err(Limit) }
      }
    } else {
      left -= value.length()
    }
  }
  Ok(())
}

///|
#derive(Eq, Debug)
pub(all) enum Part {
  Head(Int32, Headers)
  Chunk(Bytes)
  OpaqueRedirect
}

///|
/// Raw Location, possibly relative. No method, body or credentials are replayed.
pub fn Part::location(self : Part) -> String? {
  guard self is Head(301 | 302 | 303 | 307 | 308, headers) else { return None }
  let mut value = None
  for (key, target) in headers {
    if key.to_lower() == "location" {
      guard value is None && !target.trim().is_empty() else { return None }
      value = Some(target)
    }
  }
  value
}

///|
#derive(Eq, Debug)
pub(all) struct Progress {
  uploaded : Int64?
  upload_total : Int64?
  downloaded : Int64
  download_total : Int64?
}

///|
pub type Update = @streams.Update[Part, Progress, Failure]

///|
pub type Offer = (Update) -> @streams.PostResult

///|
pub(all) struct Capabilities {
  upload_progress : Bool
  controlled_redirects : Bool
}

///|
/// All callbacks run on the owner thread. Start returns before the first offer.
/// Check limits before copying. Target 1 MiB of read-ahead including the
/// unacknowledged chunk. Run idle only during reads. macOS suspension is
/// advisory. Retain OS buffers up to 64 MiB unread per ticket, subject to
/// the remaining download budget. Deliver the accepted prefix before Limit.
/// Ack synchronously exposes buffered bytes in batches (up to 256 KiB) so one
/// turn can drain the window. All ends, including failures, follow buffered
/// data. Only cancel and close may discard it.
pub(all) struct Transport {
  capabilities : Capabilities
  start : (Int32, Call, Offer) -> Result[Unit, Failure]
  ack : (Int32) -> Unit
  cancel : (Int32) -> Unit
  close : () -> Unit
}

///|
priv enum Credit {
  Ready
  Pending
  Taken
}

///|
priv struct Job {
  ticket : Int32
  call : Call
  mut credit : Credit
  mut remaining : Int32
  mut ending : Result[Unit, Failure]?
  mut headed : Bool
  mut hidden_target : Bool
}

///|
struct Port {
  driver : Transport
  drain : () -> Unit
  capacity : Int32
  group : @streams.StreamGroup[Unit, Part, Progress, Failure]
  running : Map[Int32, Job]
  waiting : Map[Int32, Job]
  mut closed : Bool
  mut latest : Int32
}

///|
pub fn Port::new(
  driver : Transport,
  capacity~ : Int32 = 6,
  drain~ : () -> Unit = () => (),
) -> Port {
  {
    driver,
    drain,
    capacity,
    group: @streams.StreamGroup::new(2147483647, _ => ()),
    running: {},
    waiting: {},
    closed: false,
    latest: 0,
  }
}

///|
pub fn Port::capabilities(self : Port) -> Capabilities {
  self.driver.capabilities
}

///|
pub fn fake(
  record : (Int32, Call, Offer) -> Unit,
  capacity~ : Int32 = 6,
  ack~ : (Int32) -> Unit = _ => (),
  cancel~ : (Int32) -> Unit = _ => (),
) -> Port {
  Port::new(
    {
      capabilities: { upload_progress: true, controlled_redirects: true, },
      start: (id, call, offer) => {
        record(id, call, offer)
        Ok(())
      },
      ack,
      cancel,
      close: () => (),
    },
    capacity~,
  )
}

///|
fn Port::finish(self : Port, job : Job, result : Result[Unit, Failure]) -> Unit {
  job.ending = Some(result)
  if job.credit is Ready {
    self.group.post(job.ticket, End(result)) |> ignore
  }
}

///|
fn Port::offer(self : Port, job : Job, update : Update) -> @streams.PostResult {
  let id = job.ticket
  guard self.running.contains(id) && job.ending is None else { return Dropped }
  match update {
    End(result) => {
      self.finish(
        job,
        if !job.headed && result is Ok(_) {
          Err(Protocol)
        } else {
          result
        },
      )
      Accepted
    }
    Progress(_) => self.group.post(id, update)
    Data(_, part) => {
      guard job.credit is Ready else { return Backpressured }
      let error = match part {
        Head(status, headers) => job.check_head(status, headers)
        OpaqueRedirect =>
          if job.headed || !job.call.manual_redirects {
            Some(Protocol)
          } else {
            None
          }
        Chunk(bytes) =>
          if !job.headed || job.hidden_target {
            Some(Protocol)
          } else if !job.call.event_stream && bytes.length() > job.remaining {
            Some(Limit)
          } else {
            None
          }
      }
      if error is Some(e) {
        self.finish(job, Err(e))
        return Dropped
      }
      let posted = self.group.post(id, update)
      match posted {
        Accepted => {
          job.credit = Pending
          match part {
            Head(_, _) => job.headed = true
            OpaqueRedirect => {
              job.headed = true
              job.hidden_target = true
            }
            Chunk(bytes) =>
              if !job.call.event_stream {
                job.remaining -= bytes.length()
              }
          }
        }
        Gap(_) => self.finish(job, Err(Protocol))
        _ => ()
      }
      posted
    }
  }
}

///|
fn Port::launch(self : Port, job : Job) -> Result[Unit, Failure] {
  let id = job.ticket
  self.running[id] = job
  (self.driver.start)(id, job.call, update => self.offer(job, update))
}

///|
/// Tickets increase within one port. Only running requests own clocks.
pub fn Port::start(
  self : Port,
  ticket : Int32,
  call : Call,
) -> Result[Unit, Failure] {
  guard !self.closed else { return Err(Closed) }
  guard ticket > self.latest && self.capacity > 0 else { return Err(Invalid) }
  guard self.waiting.length() < 256 else { return Err(Busy) }
  if call.validate() is Err(e) {
    return Err(e)
  }
  if call.upload is Some(Stream(_)) && !self.driver.capabilities.upload_progress {
    return Err(Unsupported)
  }
  let job = {
    ticket,
    call: {
      ..call,
      headers: call.headers.copy(),
      upload: match call.upload {
        Some(Form(parts)) => Some(Form(parts.copy()))
        x => x
      },
    },
    credit: Ready,
    remaining: call.max_download,
    ending: None,
    headed: false,
    hidden_target: false,
  }
  if self.running.length() < self.capacity {
    if self.launch(job) is Err(e) {
      self.running.remove(ticket)
      return Err(e)
    }
  } else {
    self.waiting[ticket] = job
  }
  self.group.start(ticket, () => ()) |> ignore
  self.latest = ticket
  Ok(())
}

///|
fn Port::retire(self : Port, ticket : Int32) -> Unit {
  self.running.remove(ticket)
  (self.driver.cancel)(ticket)
  if self.waiting.values().next() is Some(next) {
    self.waiting.remove(next.ticket)
    if self.launch(next) is Err(e) {
      self.finish(next, Err(e))
    }
  }
}

///|
/// Custom loops poll one update at a time on the owner thread until empty.
/// Signal apps use bind instead. Its frame callback polls and acknowledges.
pub fn Port::poll(self : Port) -> (Int32, Update)? {
  guard !self.closed else { return None }
  let mut item = self.group.poll()
  if item is None {
    (self.drain)()
    item = self.group.poll()
  }
  match item {
    Some((ticket, Data(_, _))) => self.running[ticket].credit = Taken
    Some((ticket, End(_))) => self.retire(ticket)
    _ => ()
  }
  item
}

///|
/// Call once after consuming each Head or Chunk, never for Progress or End.
pub fn Port::ack(self : Port, ticket : Int32) -> Unit {
  guard self.running.get(ticket) is Some(job) && job.credit is Taken else {
    return
  }
  job.credit = Ready
  if job.ending is Some(result) {
    self.group.post(ticket, End(result)) |> ignore
  } else {
    (self.driver.ack)(ticket)
  }
}

///|
pub fn Port::cancel(self : Port, ticket : Int32) -> Unit {
  guard self.group.cancel(ticket) else { return }
  if self.waiting.remove_and_get(ticket) is None {
    self.retire(ticket)
  }
}

///|
pub fn Port::close(self : Port) -> Unit {
  guard !self.closed else { return }
  self.closed = true
  self.group.dispose()
  self.waiting.clear()
  let ids = self.running.keys().to_array()
  self.running.clear()
  for id in ids {
    (self.driver.cancel)(id)
  }
  (self.driver.close)()
}

///|
fn Job::check_head(self : Job, status : Int32, headers : Headers) -> Failure? {
  guard !self.headed && status >= 200 && status <= 599 else {
    return Some(Protocol)
  }
  let mut left = self.call.max_headers
  for (name, value) in headers {
    left -= 4
    guard name.length() <= left && value.length() <= left - name.length() else {
      return Some(Limit)
    }
    guard @signal.header_name(name[:]) &&
      name.to_lower() != "set-cookie" &&
      !value.iter().any(c => (c < ' ' && c != '\t') || c == '\u007f') else {
      return Some(Protocol)
    }
    left -= name.length() + value.length()
  }
  None
}

///|
pub type Send = (@signal.Scope, Call, (Update) -> Unit) -> Result[
  () -> Unit,
  Failure,
]

///|
/// Bind a fresh port once. Each call belongs to the given request scope.
pub fn Port::bind(
  self : Port,
  work : @signal_work.FrameWork,
  owner : @signal.Scope,
) -> Send? {
  let handlers : Map[Int32, (Update) -> Unit] = Map([])
  let mut next = None
  let ready = () => {
    guard !self.closed else { return false }
    if next is None {
      next = self.poll()
    }
    next is Some(_)
  }
  let step = () => {
    while ready() {
      guard next is Some((id, u)) else { break }
      next = None
      if handlers.get(id) is Some(f) {
        f(u)
      }
      if u is Data(_, _) {
        self.ack(id)
      }
    }
  }
  guard work.on_frame(owner, ready, step, while_hidden=true) else {
    return None
  }
  owner.on_cleanup(() => self.close())
  Some((scope, call, receive) => {
    guard owner.owns(scope) else { return Err(Closed) }
    let id = self.latest + 1
    if self.start(id, call) is Err(e) {
      return Err(e)
    }
    let life = scope.child()
    life.on_cleanup(() => {
      handlers.remove(id)
      self.cancel(id)
    })
    handlers[id] = update => {
      if update is End(_) {
        life.dispose()
      }
      receive(update)
    }
    Ok(() => life.dispose())
  })
}
