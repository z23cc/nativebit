///|
#borrow(url, headers, payload)
extern "c" fn start(url : Bytes, headers : Bytes, payload : Bytes) -> Int64 = "nb_http_start"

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
      let job = start(
        @utf8.encode(request.url),
        @utf8.encode(request.headers),
        @utf8.encode(request.body),
      )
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
  let code = status(handle)
  guard code != 0 else { return None }
  defer slot.clear(ticket=id)
  let result : Result[@http.Response, String] = match code {
    -2 => Err("Request timed out.")
    -3 => Err("Response exceeds 256 KiB.")
    -1 => Err("Could not complete HTTP request.")
    _ =>
      Ok({
        status: code,
        elapsed_ms: elapsed(handle),
        body: @utf8.decode_lossy(body(handle)),
      })
  }
  Some((id, result))
}
