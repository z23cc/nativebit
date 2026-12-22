///|
#derive(Eq, Debug)
pub(all) enum CommandResult {
  Done
  Denied
  Unavailable
  MissingTarget
  Dropped
  Backpressured
}

///|
priv enum CommandEffect {
  Copy(String)
  Scroll(UInt64, Double?, Double)
  Append(AppendStream?, UInt64, UInt64, String)
  Cancel(AppendStream?, UInt64)
}

///|
priv enum CommandState {
  Queued(CommandEffect)
  AfterLayout(UInt64, Double?, Double)
  Dormant
}

///|
priv struct PendingCommand {
  owner : @signal.Scope
  lifetime : @signal.Scope
  done : (CommandResult) -> Unit
  mut state : CommandState
}

///|
fn FrameWork::submit(
  self : FrameWork,
  owner : @signal.Scope,
  effect : CommandEffect,
  done : (CommandResult) -> Unit,
) -> Bool {
  guard self.driver.owns_scope(owner) else { return false }
  let lifetime = owner.child()
  let command : PendingCommand = {
    owner,
    lifetime,
    done,
    state: Queued(effect),
  }
  self.commands.push(command)
  lifetime.on_cleanup(() => {
    if self.commands.search_by(c => physical_equal(c, command)) is Some(i) {
      self.commands.remove(i) |> ignore
    }
    if self.replies.search_by(reply => physical_equal(reply.0, command))
      is Some(i) {
      self.replies.remove(i) |> ignore
    }
  })
  true
}

///|
pub fn FrameWork::copy(
  self : FrameWork,
  owner : @signal.Scope,
  text : String,
  done : (CommandResult) -> Unit,
) -> Bool {
  self.submit(owner, Copy(text), done)
}

///|
/// Scrolls the container `key` after the next layout. The horizontal offset
/// is kept unless `x` is given.
pub fn FrameWork::scroll_to(
  self : FrameWork,
  owner : @signal.Scope,
  key : UInt64,
  y : Double,
  done : (CommandResult) -> Unit,
  x? : Double,
) -> Bool {
  self.submit(owner, Scroll(key, x, y), done)
}

///|
pub fn FrameWork::append(
  self : FrameWork,
  owner : @signal.Scope,
  stream : AppendStream?,
  epoch : UInt64,
  seq : UInt64,
  text : String,
  done : (CommandResult) -> Unit,
) -> Bool {
  guard stream is None ||
    (
      stream is Some(binding) &&
      physical_equal(binding.owner, owner) &&
      physical_equal(binding.work, self)
    ) else {
    return false
  }
  self.submit(owner, Append(stream, epoch, seq, text), done)
}

///|
pub fn FrameWork::cancel_through(
  self : FrameWork,
  owner : @signal.Scope,
  stream : AppendStream?,
  epoch : UInt64,
  done : (CommandResult) -> Unit,
) -> Bool {
  guard stream is None ||
    (
      stream is Some(binding) &&
      physical_equal(binding.owner, owner) &&
      physical_equal(binding.work, self)
    ) else {
    return false
  }
  self.submit(owner, Cancel(stream, epoch), done)
}

///|
fn FrameWork::deliver_replies(self : FrameWork) -> Bool {
  let ready = self.replies.copy()
  for reply in ready {
    let (command, result) = reply
    if !command.lifetime.is_disposed() {
      guard self.finish(command, result) else { return false }
    }
  }
  true
}

///|
fn FrameWork::finish(
  self : FrameWork,
  command : PendingCommand,
  result : CommandResult,
) -> Bool {
  guard self.driver.owns_scope(command.owner) && !command.lifetime.is_disposed() else {
    return false
  }
  command.lifetime.dispose()
  self.driver.invoke_app(() => (command.done)(result))
  self.driver.owns_scope(command.owner)
}

///|
fn FrameWork::start_copy(
  self : FrameWork,
  command : PendingCommand,
  text : String,
) -> Bool {
  command.state = Dormant
  let sync : Ref[Bool] = { val: true, }
  let finish : Ref[((@signal.ClipboardResult) -> Unit)?] = {
    val: Some(status => {
      let result : CommandResult = match status {
        Done => Done
        Denied => Denied
        Unavailable => Unavailable
      }
      if sync.val {
        self.finish(command, result) |> ignore
      } else {
        command.state = Dormant
        self.replies.push((command, result))
      }
    }),
  }
  command.lifetime.on_cleanup(() => finish.val = None)
  self.driver.request_copy(text, status => {
    if finish.val is Some(deliver) {
      finish.val = None
      deliver(status)
    }
  })
  sync.val = false
  self.driver.owns_scope(command.owner)
}

///|
fn FrameWork::run_commands(self : FrameWork) -> Bool {
  for command in self.commands.copy() {
    if self.driver.owns_scope(command.owner) &&
      !command.lifetime.is_disposed() &&
      command.state is Queued(effect) {
      let keep_going = match effect {
        Copy(text) => self.start_copy(command, text)
        Scroll(key, x, y) => {
          command.state = AfterLayout(key, x, y)
          true
        }
        Append(stream, epoch, seq, text) => {
          let result = match stream {
            Some(binding) => binding.post(epoch, seq, text)
            None => Unavailable
          }
          self.finish(command, result)
        }
        Cancel(stream, epoch) => {
          let result = match stream {
            Some(binding) if !binding.lifetime.is_disposed() => {
              binding.cancel(epoch)
              Done
            }
            _ => Unavailable
          }
          self.finish(command, result)
        }
      }
      guard keep_going else { return false }
    }
  }
  true
}
