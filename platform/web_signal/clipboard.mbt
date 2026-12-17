///|
fn host_command_copy(
  id_lo : Int32,
  id_hi : Int32,
  text : String,
  generation : Int32,
) -> Int32 = "host" "command_copy"

///|
/// Requests a clipboard write using the browser's current user activation.
/// Completion reports whether the platform accepted the write.
pub fn SignalWebDriver::copy_text(
  self : SignalWebDriver,
  text : String,
  done : (Bool) -> Unit,
) -> Unit {
  guard self.host.state() is Mounted else {
    done(false)
    return
  }
  self.next_copy = self.next_copy + 1
  let id = self.next_copy
  let code = host_command_copy(id, 0, text, self.host.generation())
  if code == -1 {
    self.copies[id] = done
  } else {
    done(code == 0)
  }
}

///|
/// Completes a pending clipboard command once. Old mounts cannot finish a
/// write on behalf of the current mount.
pub fn SignalWebDriver::finish_copy(
  self : SignalWebDriver,
  id : Int32,
  code : Int32,
  generation : Int32,
) -> Unit {
  guard self.host.state() is Mounted && generation == self.host.generation() else {
    return
  }
  if self.copies.get(id) is Some(done) {
    self.copies.remove(id)
    done(code == 0)
  }
}
