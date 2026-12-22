///|
#borrow(url, headers)
extern "c" fn sse_start(url : Bytes, headers : Bytes) -> Int64 = "nb_sse_start"

///|
extern "c" fn sse_state(handle : Int64) -> Int32 = "nb_sse_state"

///|
extern "c" fn sse_reason(handle : Int64) -> Bytes = "nb_sse_reason"

///|
extern "c" fn sse_take_overflowed(handle : Int64) -> Int32 = "nb_sse_take_overflowed"

///|
extern "c" fn sse_pop(handle : Int64) -> Int64 = "nb_sse_pop"

///|
extern "c" fn sse_event_is_cursor(frame : Int64) -> Int32 = "nb_sse_event_is_cursor"

///|
extern "c" fn sse_event_has_id(frame : Int64) -> Int32 = "nb_sse_event_has_id"

///|
extern "c" fn sse_event_has_name(frame : Int64) -> Int32 = "nb_sse_event_has_name"

///|
extern "c" fn sse_event_id(frame : Int64) -> Bytes = "nb_sse_event_id"

///|
extern "c" fn sse_event_name(frame : Int64) -> Bytes = "nb_sse_event_name"

///|
extern "c" fn sse_event_data(frame : Int64) -> Bytes = "nb_sse_event_data"

///|
extern "c" fn sse_event_free(frame : Int64) -> Unit = "nb_sse_event_free"

///|
extern "c" fn sse_release(handle : Int64) -> Int32 = "nb_sse_release"

///|
/// One dispatched server-sent event. `id` is this frame's own `id:` field and
/// is None when the frame carried none, so it does not persist across frames
/// the way the stream's `last_event_id` does. `event` is None for the default
/// message type, including an explicit empty `event:`.
#derive(Eq, Debug)
pub struct SseEvent {
  id : String?
  event : String?
  data : String
}

///|
/// `Closed` carries the reason: `HTTP <code>` for a response that is not 200,
/// `Unexpected Content-Type` for a 200 that is not `text/event-stream`,
/// `Idle timeout` after 45s without a byte, `EOF` when the remote closed a
/// healthy stream, or the libcurl error text. Only `HTTP 401` and `HTTP 403`
/// mean stop; a server dropped mid-chunk reports an error text rather than
/// `EOF`, so treat every other reason as retryable.
#derive(Eq, Debug)
pub(all) enum SseState {
  Idle
  Connecting
  Open
  Closed(String)
}

///|
/// A single server-sent event stream for one window. Every call returns at
/// once, so poll it from the window thread and call dispose on exit.
/// Executables using this package must link with -lcurl.
pub struct SseClient {
  priv mut handle : Int64
  priv mut resting : SseState
  priv mut last_id : String?
  priv mut overflowed : Bool
  priv mut disposed : Bool
}

///|
pub fn SseClient::new() -> SseClient {
  {
    handle: 0L,
    resting: Idle,
    last_id: None,
    overflowed: false,
    disposed: false,
  }
}

///|
fn header_safe(text : String) -> Bool {
  !text.iter().any(c => c == '\r' || c == '\n' || c == '\u{0000}')
}

///|
/// Cancels the stream and keeps the overflow latch, which outlives the C
/// handle so a reconnect cannot lose a resynchronisation it still owes.
/// Cancelling and reading the flag is one locked step in C, so the background
/// parser cannot raise it in between and have it discarded.
fn SseClient::stop(self : SseClient) -> Unit {
  if self.handle != 0L {
    if sse_release(self.handle) != 0 {
      self.overflowed = true
    }
    self.handle = 0L
  }
  self.resting = Idle
}

///|
/// Opens a stream, cancelling any current one first. `Accept:
/// text/event-stream` and `Cache-Control: no-cache` are always sent, so
/// headers~ must not repeat them. Passing last_event_id~ adds
/// `Last-Event-ID` and seeds last_event_id(); omitting it starts a fresh
/// stream and clears last_event_id() — resuming is always explicit.
///
/// A header key or value holding CR, LF or NUL, an empty key, and the same
/// characters in url~ are rejected without opening anything, leaving
/// `Closed("Invalid header")` or `Closed("Invalid URL")`.
pub fn SseClient::connect(
  self : SseClient,
  url~ : String,
  headers? : Array[(String, String)],
  last_event_id? : String,
) -> Unit {
  self.stop()
  // Cleared before anything can fail, so a rejected argument cannot leave the
  // previous stream's resume point behind.
  self.last_id = None
  guard !self.disposed else { return }
  guard header_safe(url) else {
    self.resting = Closed("Invalid URL")
    return
  }
  let lines = StringBuilder()
  lines.write_string("Accept: text/event-stream\nCache-Control: no-cache")
  for pair in headers.unwrap_or([]) {
    let (key, value) = pair
    guard key != "" && header_safe(key) && header_safe(value) else {
      self.resting = Closed("Invalid header")
      return
    }
    lines.write_string("\n\{key}: \{value}")
  }
  if last_event_id is Some(id) && id != "" {
    guard header_safe(id) else {
      self.resting = Closed("Invalid header")
      return
    }
    lines.write_string("\nLast-Event-ID: \{id}")
    self.last_id = Some(id)
  }
  let handle = sse_start(@utf8.encode(url), @utf8.encode(lines.to_string()))
  if handle == 0L {
    self.resting = Closed("Could not start stream.")
  } else {
    self.handle = handle
  }
}

///|
/// Takes every event the background thread has finished framing, oldest
/// first, and advances last_event_id() over them in stream order. The queue
/// holds 64 entries, so one call drains everything that was waiting. A frame
/// carrying only an `id:` moves the resume point without being returned here.
pub fn SseClient::poll(self : SseClient) -> Array[SseEvent] {
  let events = []
  guard self.handle != 0L else { return events }
  if sse_take_overflowed(self.handle) != 0 {
    self.overflowed = true
  }
  for _ in 0..<64 {
    let frame = sse_pop(self.handle)
    if frame == 0L {
      break
    }
    let id = if sse_event_has_id(frame) != 0 {
      Some(@utf8.decode_lossy(sse_event_id(frame)))
    } else {
      None
    }
    let name = if sse_event_has_name(frame) != 0 {
      Some(@utf8.decode_lossy(sse_event_name(frame)))
    } else {
      None
    }
    let data = @utf8.decode_lossy(sse_event_data(frame))
    let cursor = sse_event_is_cursor(frame) != 0
    sse_event_free(frame)
    // An empty id clears the resume point, as the spec prescribes.
    match id {
      Some("") => self.last_id = None
      Some(value) => self.last_id = Some(value)
      None => ()
    }
    if cursor {
      continue
    }
    events.push({ id, event: if name is Some("") { None } else { name }, data, })
  }
  events
}

///|
pub fn SseClient::state(self : SseClient) -> SseState {
  guard self.handle != 0L else { return self.resting }
  match sse_state(self.handle) {
    1 => Connecting
    2 => Open
    3 => Closed(@utf8.decode_lossy(sse_reason(self.handle)))
    _ => Idle
  }
}

///|
pub fn SseClient::active(self : SseClient) -> Bool {
  self.state() is (Connecting | Open)
}

///|
/// The id to resume from: the last `id:` the stream delivered, or the value
/// handed to connect. A frame carrying only an `id:` advances it too, and an
/// empty `id:` clears it. It tracks delivered frames only, so once
/// take_overflowed reports a gap it is no longer a safe resume point and the
/// window has to refetch the whole resource instead.
pub fn SseClient::last_event_id(self : SseClient) -> String? {
  self.last_id
}

///|
/// Reports and clears whether events were dropped, either because more than 64
/// were waiting or because one exceeded 64 KiB. A true answer means the window
/// has a gap and should refetch the whole resource.
pub fn SseClient::take_overflowed(self : SseClient) -> Bool {
  if self.handle != 0L && sse_take_overflowed(self.handle) != 0 {
    self.overflowed = true
  }
  let dropped = self.overflowed
  self.overflowed = false
  dropped
}

///|
/// Cancels the stream and returns to Idle, discarding events not yet polled.
/// Idempotent, and never waits on the socket. The client stays reusable, and
/// last_event_id() survives for the next connect.
pub fn SseClient::disconnect(self : SseClient) -> Unit {
  self.stop()
}

///|
/// Like disconnect, and refuses every later connect.
pub fn SseClient::dispose(self : SseClient) -> Unit {
  self.stop()
  self.disposed = true
}
