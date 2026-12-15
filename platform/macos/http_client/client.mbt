///|
#borrow(verb, url, headers, payload)
extern "c" fn start(
  verb : Bytes,
  url : Bytes,
  headers : Bytes,
  payload : Bytes,
) -> Int64 = "nb_http_start"

///|
extern "c" fn status(handle : Int64) -> Int32 = "nb_http_status"

///|
extern "c" fn elapsed(handle : Int64) -> Int32 = "nb_http_elapsed"

///|
extern "c" fn body(handle : Int64) -> Bytes = "nb_http_body"

///|
extern "c" fn release(handle : Int64) -> Unit = "nb_http_release"

///|
/// One active request per client. Poll from the window thread and call
/// dispose on exit. Executables using this package must link with -lcurl.
pub struct Client {
  priv slot : @element.TaskSlot[Int64]
}

///|
pub fn Client::new() -> Client {
  { slot: @element.TaskSlot::new(release), }
}

///|
pub fn Client::active(self : Client) -> Bool {
  self.slot.get(self.slot.ticket()) is Some(_)
}

///|
pub fn Client::dispose(self : Client) -> Unit {
  self.slot.clear()
}

///|
/// None cancels. Use strictly increasing positive tickets. Each ticket
/// delivers at most one result, including synchronous start failures.
pub fn Client::poll(
  self : Client,
  pending : (Int32, @http.Request)?,
) -> (Int32, Result[@http.Response, String])? {
  let slot = self.slot
  guard pending is Some((id, request)) else {
    slot.clear()
    return None
  }
  if id > slot.ticket() {
    slot.start(id, () => {
      let job = open_request(request)
      if job == 0L {
        None
      } else {
        Some(job)
      }
    })
    if slot.get(id) is None {
      return Some((id, Err("Could not start request.")))
    }
  }
  guard slot.get(id) is Some(handle) else { return None }
  guard read_request(handle) is Some(result) else { return None }
  slot.clear(ticket=id)
  Some((id, result))
}

///|
fn open_request(request : @http.Request) -> Int64 {
  start(
    @utf8.encode(request.verb.as_str()),
    @utf8.encode(request.url),
    @utf8.encode(request.headers),
    @utf8.encode(request.body),
  )
}

///|
fn read_request(handle : Int64) -> Result[@http.Response, String]? {
  guard handle != 0L else { return Some(Err("Could not start request.")) }
  let code = status(handle)
  guard code != 0 else { return None }
  Some(
    match code {
      -2 => Err("Request timed out.")
      -3 => Err("Response exceeds 256 KiB.")
      -1 => Err("Could not complete HTTP request.")
      _ =>
        Ok(
          @http.Response::new(
            status=code,
            elapsed_ms=elapsed(handle),
            body=@utf8.decode_lossy(body(handle)),
          ),
        )
    },
  )
}

///|
/// A bounded set of independently cancellable HTTP requests for a window.
pub struct ClientGroup {
  priv tasks : @element.TaskGroup[Int64, Result[@http.Response, String]]
}

///|
pub fn ClientGroup::new(capacity : Int32) -> ClientGroup {
  {
    tasks: @element.TaskGroup::new(capacity, handle => {
      if handle != 0L {
        release(handle)
      }
    }),
  }
}

///|
pub fn ClientGroup::active(self : ClientGroup) -> Bool {
  self.tasks.active()
}

///|
pub fn ClientGroup::dispose(self : ClientGroup) -> Unit {
  self.tasks.dispose()
}

///|
/// Supply the full live snapshot in increasing ticket order. Omitting a
/// ticket cancels it. A request over capacity waits in the application model.
pub fn ClientGroup::poll(
  self : ClientGroup,
  pending : Array[(Int32, @http.Request)],
) -> (Int32, Result[@http.Response, String])? {
  let tasks = self.tasks
  for id in tasks.tickets() {
    if !pending.any(entry => entry.0 == id) {
      ignore(tasks.cancel(id))
    }
  }
  let admit = () => {
    for entry in pending {
      ignore(tasks.start(entry.0, () => open_request(entry.1)))
    }
  }
  admit()
  // libcurl already enforces the transfer deadline.
  match
    tasks.poll(0, read=handle => {
      read_request(handle).map(result => Complete(result))
    }) {
    Some((id, Complete(result))) => {
      // Keep the window polling even when the only slot just freed up.
      admit()
      Some((id, result))
    }
    _ => None
  }
}
