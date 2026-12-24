///|
#derive(Eq, Debug)
pub(all) enum Status {
  Running
  Draining
  Exited(Int32)
  Closed
}

///|
#derive(Eq, Debug)
pub suberror PtyError {
  StartFailed(Int32)
  ReadFailed(Int32)
  WriteFailed(Int32)
  ResizeFailed(Int32)
  InvalidOffset(Int32)
  InputClosed
}

///|
priv type Handle

///|
struct Session {
  handle : Handle
}

///|
extern "C" fn open_pty(rows : Int32, columns : Int32) -> Handle = "nb_pty_open"

///|
#borrow(handle)
extern "C" fn last_error(handle : Handle) -> Int32 = "nb_pty_last_error"

///|
#borrow(handle)
extern "C" fn read_pty(handle : Handle, limit : Int32) -> Bytes = "nb_pty_read"

///|
#borrow(handle, bytes)
extern "C" fn write_pty(
  handle : Handle,
  bytes : Bytes,
  offset : Int32,
) -> Int32 = "nb_pty_write"

///|
#borrow(handle)
extern "C" fn resize_pty(
  handle : Handle,
  rows : Int32,
  columns : Int32,
) -> Int32 = "nb_pty_resize"

///|
#borrow(handle)
extern "C" fn status_pty(handle : Handle) -> Int64 = "nb_pty_status"

///|
#borrow(handle)
extern "C" fn close_pty(handle : Handle) -> Unit = "nb_pty_close"

///|
pub fn Session::start(rows : Int32, columns : Int32) -> Session raise PtyError {
  let handle = open_pty(
    @terminal.clamp_rows(rows),
    @terminal.clamp_columns(columns),
  )
  let error = last_error(handle)
  if error != 0 {
    raise StartFailed(error)
  }
  { handle, }
}

///|
pub fn Session::read(
  self : Session,
  max_bytes~ : Int32 = 16384,
) -> Bytes raise PtyError {
  if max_bytes <= 0 {
    return b""
  }
  let bytes = read_pty(self.handle, max_bytes.min(16384))
  let error = last_error(self.handle)
  if error != 0 {
    raise ReadFailed(error)
  }
  bytes
}

///|
pub fn Session::write(
  self : Session,
  bytes : Bytes,
  offset~ : Int32 = 0,
) -> Int32 raise PtyError {
  if offset < 0 || offset > bytes.length() {
    raise InvalidOffset(offset)
  }
  let result = write_pty(self.handle, bytes, offset)
  if result == -1 {
    raise InputClosed
  }
  if result < -1 {
    raise WriteFailed(-result - 1)
  }
  result
}

///|
pub fn Session::resize(
  self : Session,
  rows : Int32,
  columns : Int32,
) -> Unit raise PtyError {
  let error = resize_pty(
    self.handle,
    @terminal.clamp_rows(rows),
    @terminal.clamp_columns(columns),
  )
  if error != 0 {
    raise ResizeFailed(error)
  }
}

///|
pub fn Session::status(self : Session) -> Status {
  match status_pty(self.handle) {
    -3 => Closed
    -2 => Draining
    -1 => Running
    code => Exited(code.to_int())
  }
}

///|
pub fn Session::close(self : Session) -> Unit {
  close_pty(self.handle)
}
