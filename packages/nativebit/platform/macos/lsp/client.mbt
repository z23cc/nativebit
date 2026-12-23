///|
priv type Handle

///|
pub struct Client {
  priv handle : Handle
}

///|
#borrow(executable, root)
extern "C" fn spawn(executable : Bytes, root : Bytes) -> Handle = "nb_lsp_spawn"

///|
#borrow(handle, body)
extern "C" fn enqueue(handle : Handle, body : Bytes) -> Bool = "nb_lsp_enqueue"

///|
#borrow(handle)
extern "C" fn pump(handle : Handle) -> Bytes = "nb_lsp_pump"

///|
#borrow(handle)
extern "C" fn running(handle : Handle) -> Bool = "nb_lsp_running"

///|
#borrow(handle)
extern "C" fn ready(handle : Handle) -> Bool = "nb_lsp_ready"

///|
/// True if poll can make progress, including buffered messages or peer exit.
pub fn Client::ready(self : Client) -> Bool {
  ready(self.handle)
}

///|
#borrow(handle)
extern "C" fn stop(handle : Handle) -> Unit = "nb_lsp_stop"

///|
pub fn Client::start(executable : String, root : String) -> Client? {
  if !executable.has_prefix("/") ||
    executable.contains("\u0000") ||
    root.contains("\u0000") {
    return None
  }
  let handle = spawn(
    @utf8.encode(executable + "\u0000"),
    @utf8.encode(root + "\u0000"),
  )
  if running(handle) {
    Some({ handle, })
  } else {
    None
  }
}

///|
/// Queue one JSON body. Call poll regularly to advance both directions.
pub fn Client::send(self : Client, body : String) -> Bool {
  body.length() <= 8388608 && enqueue(self.handle, @utf8.encode(body))
}

///|
/// Return at most one message. A malformed frame closes the connection.
pub fn Client::poll(self : Client) -> String? {
  let bytes = pump(self.handle)
  if bytes.is_empty() {
    return None
  }
  Some(@utf8.decode(bytes)) catch {
    _ => {
      self.close()
      None
    }
  }
}

///|
pub fn Client::alive(self : Client) -> Bool {
  running(self.handle)
}

///|
pub fn Client::close(self : Client) -> Unit {
  stop(self.handle)
}
