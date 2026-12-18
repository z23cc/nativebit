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
  self.request_copy(text, result => done(result is Done))
}

///|
fn SignalWebDriver::request_copy(
  self : SignalWebDriver,
  text : String,
  done : (@signal.ClipboardResult) -> Unit,
) -> Unit {
  guard self.host.state() is Mounted else {
    done(Unavailable)
    return
  }
  self.next_copy = self.next_copy + 1
  let id = self.next_copy
  let generation = self.host.generation()
  self.copies[id] = done
  let code = host_command_copy(id, 0, text, generation)
  if code != -1 {
    self.finish_copy(id, code, generation)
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
    done(
      match code {
        0 => Done
        1 => Denied
        _ => Unavailable
      },
    )
  }
}

///|
/// Installs the browser clipboard port for opt-in Signal commands. Process
/// activation commands from the input event to preserve user activation.
pub fn SignalWebDriver::enable_command_clipboard(
  self : SignalWebDriver,
) -> Unit {
  self
  .driver()
  .set_clipboard_writer(Some((text, done) => self.request_copy(text, done)))
}

///|
pub fn SignalWebDriver::dispatch_activation(
  self : SignalWebDriver,
  action : String,
) -> Int32 {
  let code = self.host.dispatch_activation(action)
  if code >= 0 {
    self.driver().flush_commands() |> ignore
  }
  code
}
