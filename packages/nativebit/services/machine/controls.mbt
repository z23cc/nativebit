///|
pub(all) enum ShortcutError {
  Taken
  NeedsModifier
  Failure(@services.Failure)
}

///|
pub(all) enum LoginState {
  Off
  On
  NeedsApproval
  Unavailable
}

///|
pub(all) enum LoginAction {
  Read
  Set(Bool)
  OpenSettings
}

///|
/// Desktop adapter. A zero chord releases a ticket. Bind returns 0 on
/// success, 1 for a collision. Login operations are read, off, on, settings
/// (0–3), results follow LoginState order. Other results are OS errors.
pub fn Source::controls(
  self : Source,
  bind~ : (Int32, UInt32) -> Int32,
  login~ : (Int32) -> Int32,
  reason? : () -> Int32,
) -> Unit {
  self.bind = Some(bind)
  self.startup = Some(login)
  self.reason = reason
}

///|
pub fn Source::login(
  self : Source,
  action : LoginAction,
) -> Result[LoginState, @services.Failure] {
  guard !self.closed else { return Err(Closed) }
  guard self.startup is Some(call) else {
    return if action is Read {
      Ok(Unavailable)
    } else {
      Err(Absent(Unsupported))
    }
  }
  let op = match action {
    Read => 0
    Set(false) => 1
    Set(true) => 2
    OpenSettings => 3
  }
  match call(op) {
    0 => Ok(Off)
    1 => Ok(On)
    2 => Ok(NeedsApproval)
    3 => Ok(Unavailable)
    e => Err(Os(e))
  }
}

///|
pub fn Source::shortcut(
  self : Source,
  sc : @signal.Scope,
  id : UInt64,
  chord : UInt32,
) -> Result[() -> Unit, ShortcutError] {
  self.shortcut_hold(sc, id, chord, _ => ())
}

///|
pub fn Source::shortcut_hold(
  self : Source,
  sc : @signal.Scope,
  id : UInt64,
  chord : UInt32,
  edge : (Bool) -> Unit,
) -> Result[() -> Unit, ShortcutError] {
  self.register_shortcut(sc, id, chord, edge, false)
}

///|
pub(all) enum Modifier {
  Shift
  Control
  Alt
  Meta
}

///|
/// Deliver one Shortcut(id) on the second release. Never asks for permission.
pub fn Source::double_tap(
  self : Source,
  sc : @signal.Scope,
  id : UInt64,
  modifier : Modifier,
) -> Result[() -> Unit, ShortcutError] {
  let tag = match modifier {
    Shift => 0xf1U
    Control => 0xf2U
    Alt => 0xf3U
    Meta => 0xf4U
  }
  self.register_shortcut(sc, id, tag, _ => (), true)
}

///|
fn Source::register_shortcut(
  self : Source,
  sc : @signal.Scope,
  id : UInt64,
  chord : UInt32,
  edge : (Bool) -> Unit,
  pair : Bool,
) -> Result[() -> Unit, ShortcutError] {
  guard !self.closed && !sc.is_disposed() else { return Err(Failure(Closed)) }
  guard self.bind is Some(bind) else {
    return Err(Failure(Absent(Unsupported)))
  }
  if !pair {
    let key = chord >> 8
    let tag = (chord >> 4) & 15U
    guard (
        tag == @engine.chord_tag_key &&
        key < 128U &&
        @engine.chord_key(chord, key) == chord
      ) ||
      (
        tag == @engine.chord_tag_char &&
        key >= 33U &&
        key <= 126U &&
        !(65U <= key && key <= 90U)
      ) else {
      return Err(Failure(Invalid))
    }
    if (chord & 15U) == 0U {
      let keys = [
        @engine.vk_f1, @engine.vk_f2, @engine.vk_f3, @engine.vk_f4, @engine.vk_f5,
        @engine.vk_f6, @engine.vk_f7, @engine.vk_f8, @engine.vk_f9, @engine.vk_f10,
        @engine.vk_f11, @engine.vk_f12,
      ]
      guard tag == @engine.chord_tag_key && keys.contains(key) else {
        return Err(NeedsModifier)
      }
    }
  }
  for _, (other, registered) in self.shortcuts {
    if other == id || registered == chord {
      return Err(Taken)
    }
  }
  // Never reuse a ticket while a late key press could still be queued.
  guard self.ticket < 0xbfff else { return Err(Failure(Busy)) }
  let ticket = self.ticket + 1
  match bind(ticket, chord) {
    0 => ()
    1 => return Err(Taken)
    2 if pair => return Err(Failure(Blocked))
    3 if pair => return Err(Failure(Absent(Unsupported)))
    e => return Err(Failure(Os(e)))
  }
  self.ticket = ticket
  self.shortcuts[ticket] = (id, chord)
  self.serial += 1
  let listener = self.serial
  let mut down = false
  let send = value => {
    if down != value {
      down = value
      edge(value)
    }
  }
  self.holds[ticket] = send
  let release = () => {
    if self.shortcuts.contains(ticket) {
      self.shortcuts.remove(ticket)
      self.listeners.remove(listener)
      self.holds.remove(ticket)
      bind(ticket, 0U) |> ignore
      send(false)
    }
  }
  self.listeners[listener] = e => {
    if e is End {
      release()
    } else if e is (Sleep | Unavailable | Active(false)) {
      send(false)
    }
  }
  sc.on_cleanup(release)
  Ok(release)
}

///|
pub enum QuitReason {
  Interactive
  Logout
  Shutdown
  Restart
  SessionEnd
}

///|
/// Read during the quit vote. Some hosts only report that the session is ending.
pub fn Source::quit_reason(self : Source) -> QuitReason? {
  guard !self.closed && self.reason is Some(read) else { return None }
  Some(
    match read() {
      1 => Logout
      2 => Shutdown
      3 => Restart
      4 => SessionEnd
      _ => Interactive
    },
  )
}
