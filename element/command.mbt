///|
/// Verdict reported back to the application for one `AppCommand` (`docs/phase5-spec.md` §2.1).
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
/// Side effect requested by the application.
/// - `Copy(text)` writes `text` to the clipboard.
/// - `ScrollTo(key, y_pt)` scrolls the unique scroll container keyed `key` to `y_pt` after layout.
/// - `Append(epoch, seq, chunk)` posts to the bound append stream; `seq` starts at 1 per epoch.
/// - `CancelThrough(epoch)` cancels every append epoch `<= epoch` on the bound stream.
#derive(Eq, Debug)
pub(all) enum AppEffect {
  Copy(String)
  ScrollTo(UInt64, Double)
  Append(UInt64, UInt64, String)
  CancelThrough(UInt64)
}

///|
/// One queued command. `id` is `>= 1` and strictly increasing in queue order.
#derive(Eq, Debug)
pub(all) struct AppCommand {
  id : UInt64
  effect : AppEffect
}

///|
/// Application-side projection of its command queue.
/// - `pending` reads the queue of not-yet-acknowledged commands from the state; the runtime
///   consumes each id once, so an app deletes a command when its result arrives.
/// - `on_result` turns a verdict into a message.
/// - `append` binds `Append` / `CancelThrough` to the runtime-owned append stream `stream_id`.
pub(all) struct CommandBindings[S, M] {
  pending : (S) -> Array[AppCommand]
  on_result : (UInt64, CommandResult) -> M
  append : (UInt32, (AppendBatch) -> M)?
}

///|
/// Non-generic driver state. The generic work lives in the drive function that `enable_commands`
/// stores beside it, so apps that never enable commands do not link it.
priv struct CommandDriver {
  mut append_sid : UInt32?
  mut consumed : UInt64
  copy_waiting : Map[UInt64, Unit]
  results : Array[(UInt64, CommandResult)]
  mut scan_due : Bool
}

///|
/// Install the command driver. `copy` returns the verdict synchronously, or `None` when the
/// clipboard write completes later through `finish_copy`. Calling it again replaces the bindings
/// and keeps the consumed-id watermark. Ignored after `dispose`.
pub fn[S, M] Runtime::enable_commands(
  self : Runtime[S, M],
  bindings : CommandBindings[S, M],
  copy~ : (UInt64, String) -> CommandResult?,
) -> Unit {
  if self.disposed {
    return
  }
  let d : CommandDriver = match self.commands {
    Some((d, _)) => {
      if d.append_sid is Some(old_sid) {
        self.close_stream(old_sid)
      }
      d
    }
    None =>
      {
        append_sid: None,
        consumed: 0UL,
        copy_waiting: Map([]),
        results: [],
        scan_due: true,
      }
  }
  d.append_sid = match bindings.append {
    Some((sid, handler)) => {
      // Commands number chunks from 1; the gate numbers them from 0.
      self.open_append_stream(sid, fn(b) {
        handler({
          ..b,
          first_seq: b.first_seq + 1UL,
          last_seq: b.last_seq + 1UL,
        })
      })
      Some(sid)
    }
    None => None
  }
  d.scan_due = true
  // Captures only the application's callbacks; the runtime and state arrive as arguments.
  self.commands = Some((d, fn(rt, st) { rt.run_commands(st, bindings, copy) }))
}

///|
/// Complete an asynchronous `Copy`. The verdict reaches the application on the next processed
/// batch or frame. Unknown, already finished and post-`dispose` ids are ignored.
pub fn[S, M] Runtime::finish_copy(
  self : Runtime[S, M],
  id : UInt64,
  result : CommandResult,
) -> Unit {
  guard !self.disposed && self.commands is Some((d, _)) else { return }
  if d.copy_waiting.contains(id) {
    d.copy_waiting.remove(id)
    d.results.push((id, result))
  }
}

///|
fn[S, M] Runtime::disable_commands(self : Runtime[S, M]) -> Unit {
  if self.commands is Some((d, _)) {
    self.commands = None
    if d.append_sid is Some(sid) {
      self.close_stream(sid)
    }
  }
}

///|
/// Waiting copies do not count: they resolve through `finish_copy`, which sets `results`.
fn[S, M] Runtime::commands_due(self : Runtime[S, M]) -> Bool {
  match self.commands {
    Some((d, _)) => d.scan_due || !d.results.is_empty()
    None => false
  }
}

///|
fn[S, M] Runtime::finish_command(
  self : Runtime[S, M],
  id : UInt64,
  result : CommandResult,
) -> Unit {
  if self.commands is Some((d, _)) {
    d.results.push((id, result))
  }
}

///|
/// Called at the end of every input batch and before every render, never during paint.
fn[S, M] Runtime::drive_commands(self : Runtime[S, M]) -> Unit {
  if self.commands is Some((d, drive)) {
    drive(self, d)
  }
}

///|
/// Deliver buffered verdicts, then consume newly queued commands once, in queue order.
fn[S, M] Runtime::run_commands(
  self : Runtime[S, M],
  d : CommandDriver,
  bindings : CommandBindings[S, M],
  copy : (UInt64, String) -> CommandResult?,
) -> Unit {
  if !d.results.is_empty() {
    let ready = d.results.copy()
    d.results.clear()
    for item in ready {
      let (id, result) = item
      self.dispatch_msg((bindings.on_result)(id, result))
    }
  }
  guard d.scan_due else { return }
  d.scan_due = false
  let fresh : Array[AppCommand] = []
  for cmd in (bindings.pending)(self.state) {
    if cmd.id > d.consumed {
      d.consumed = cmd.id
      fresh.push(cmd)
    }
  }
  for cmd in fresh {
    let result : CommandResult = match cmd.effect {
      Copy(text) => {
        d.copy_waiting[cmd.id] = ()
        let verdict = copy(cmd.id, text)
        // The host callback may dispose the runtime; callers stop at the same check.
        guard !self.disposed else { return }
        guard verdict is Some(r) && d.copy_waiting.contains(cmd.id) else {
          continue
        }
        d.copy_waiting.remove(cmd.id)
        r
      }
      ScrollTo(key, y_pt) => {
        self.pending_scroll_requests.push((ByCommand(cmd.id, key), 0.0, y_pt))
        self.scene.mark_dirty(@engine.dirty_scroll | @engine.dirty_paint)
        continue
      }
      Append(epoch, seq, chunk) =>
        match d.append_sid {
          Some(_) if seq == 0UL => Dropped
          Some(sid) =>
            match self.post_stream_append_status(sid, epoch, seq - 1UL, chunk) {
              Accepted => Done
              Dropped => Dropped
              Backpressured => Backpressured
            }
          None => Unavailable
        }
      CancelThrough(epoch) =>
        match d.append_sid {
          Some(sid) => {
            self.cancel_stream(sid, epoch)
            Done
          }
          None => Unavailable
        }
    }
    self.dispatch_msg((bindings.on_result)(cmd.id, result))
  }
}
