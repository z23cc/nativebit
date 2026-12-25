///|
pub(all) enum State {
  Nothing
  Checking
  Available(Offer)
  Downloading(Int32, Int32)
  Ready(Offer)
  Failed(Failure)
}

///|
/// A private download, discarded on cancel, error or owner disposal.
/// Finish verifies the archive before reporting the embedded configuration.
pub(all) struct Stage {
  write : (Bytes) -> Bool
  finish : ((Result[Package, Failure]) -> Unit) -> Unit
  discard : () -> Unit
}

///|
pub(all) struct Source {
  pkg : Package
  send : @http.Send
  verify : Verify
  now : () -> Int64
  stage : (@signal.Scope, Offer) -> Result[Stage, Failure]
  rollback : String?
}

///|
struct Client {
  owner : @signal.Scope
  source : Source?
  value : @signal.Signal[State]
  mut active : @signal.Scope?
  prepare : ((Offer, Bool) -> (Bool) -> Unit)?
  mut disarm : (() -> Unit)?
}

///|
/// Simulate an available release without I/O.
pub fn fake(owner : @signal.Scope) -> Client {
  {
    owner,
    source: None,
    value: owner.signal(Nothing),
    active: None,
    prepare: None,
    disarm: None,
  }
}

///|
/// Use the higher of floor and source.rollback. The optional installer reserves
/// the current stage for (offer, restart) and returns a single-use callback.
/// True commits after normal teardown, false releases the reservation.
pub fn connect(
  owner : @signal.Scope,
  source : Source,
  floor? : String,
  prepare? : (Offer, Bool) -> (Bool) -> Unit,
) -> Client {
  let rollback = match (floor, source.rollback) {
    (Some(a), Some(b)) =>
      if version(a) > version(b) {
        Some(a)
      } else {
        Some(b)
      }
    (Some(a), None) => Some(a)
    _ => source.rollback
  }
  { ..fake(owner), source: Some({ ..source, rollback, }), prepare, }
}

///|
pub fn Client::state(self : Client) -> State {
  self.value.get()
}

///|
fn Client::reset(self : Client, state : State) -> Unit {
  if self.disarm is Some(stop) {
    stop()
  }
  if self.active is Some(life) {
    self.active = None
    life.dispose()
  }
  if !self.owner.is_disposed() {
    self.value.set(state)
  }
}

///|
/// Also discard a staged release that has not been installed.
pub fn Client::cancel(self : Client) -> Unit {
  self.reset(Nothing)
}

///|
fn Client::fetch(
  self : Client,
  life : @signal.Scope,
  url : String,
  limit : Int32,
  write : (Bytes) -> Failure?,
  done : () -> Unit,
) -> Unit {
  let call = @http.Call::new(
    @http.Method::get(),
    url,
    headers=[("Accept-Encoding", "identity")],
    redirects=0,
    max_download=limit,
    total_ms=600000,
  )
  let mut headed = false
  let mut ended = false
  let receive = (update : @http.Update) => {
    guard !life.is_disposed() && !ended else { return }
    match update {
      Data(_, Head(200, fields)) if !headed &&
        !fields.iter().any(h => h.0.to_lower() == "content-encoding") =>
        headed = true
      Data(_, Chunk(data)) if headed =>
        if write(data) is Some(e) {
          self.reset(Failed(e))
        }
      Progress(_) => ()
      End(Err(e)) => self.reset(Failed(Transport(e)))
      End(Ok(_)) if headed => {
        ended = true
        done()
      }
      _ => self.reset(Failed(Response))
    }
  }
  guard !life.is_disposed() else { return }
  match (self.source.unwrap().send)(life, call, receive) {
    Err(e) => self.reset(Failed(Transport(e)))
    Ok(stop) => life.on_cleanup(stop)
  }
}

///|
/// Rechecking cancels any earlier transfer and discards its staging directory.
pub fn Client::check(self : Client) -> Unit {
  guard !self.owner.is_disposed() else { return }
  self.cancel()
  guard self.source is Some(src) else {
    let demo : Offer = {
      version: "1.1.0",
      archive: "demo.zip",
      size: 1,
      sha256: b"",
      expires: None,
    }
    return self.value.set(Available(demo))
  }
  let life = self.owner.child()
  self.active = Some(life)
  self.value.set(Checking)
  let buf = Buffer()
  let verify = src.verify
  let now = src.now
  let rolled_back = src.rollback
  self.fetch(
    life,
    src.pkg.feed,
    16384,
    b => {
      if b.length() > 16384 - buf.length() {
        return Some(BadManifest)
      }
      buf.write_bytesview(b[:])
      None
    },
    () => {
      self.reset(
        match src.pkg.check(buf.to_bytes(), verify~, now=now(), rolled_back?) {
          Ok(None) => Nothing
          Ok(Some(offer)) => Available(offer)
          Err(e) => Failed(e)
        },
      )
    },
  )
}

///|
pub fn Client::download(self : Client) -> Unit {
  guard !self.owner.is_disposed() && self.state() is Available(offer) else {
    return
  }
  guard self.source is Some(src) else { return self.value.set(Ready(offer)) }
  let expired = () => offer.expires is Some(end) && (src.now)() >= end
  if expired() {
    return self.reset(Failed(Expired))
  }
  let life = self.owner.child()
  self.active = Some(life)
  let stage = match (src.stage)(life, offer) {
    Err(e) => return self.reset(Failed(e))
    Ok(s) => s
  }
  life.on_cleanup(stage.discard)
  let mut count = 0
  self.value.set(Downloading(0, offer.size))
  let (dir, _) = src.pkg.feed.rev_split_once("/").unwrap()
  self.fetch(
    life,
    dir.to_owned() + "/" + offer.archive,
    offer.size,
    b => {
      if b.length() > offer.size - count {
        return Some(Integrity)
      }
      if !(stage.write)(b) {
        return Some(Storage)
      }
      count += b.length()
      self.value.set(Downloading(count, offer.size))
      None
    },
    () => {
      guard count == offer.size else { return self.reset(Failed(Integrity)) }
      (stage.finish)(result => {
        guard !life.is_disposed() else { return }
        match result {
          Err(e) => self.reset(Failed(e))
          Ok(p) if p.identifier != src.pkg.identifier ||
            p.target != src.pkg.target ||
            p.version != offer.version => self.reset(Failed(WrongApp))
          Ok(_) if expired() => self.reset(Failed(Expired))
          Ok(_) => self.value.set(Ready(offer))
        }
      })
    },
  )
}

///|
/// Schedule a verified release for normal app exit. The reservation outlives
/// window teardown. Cancel or a new check withdraws it. False if unavailable.
pub fn Client::install_on_quit(
  self : Client,
  manager : @signal_desktop.SignalWindowManager,
) -> Bool {
  self.schedule(manager, false)
}

///|
/// Request a guarded quit in a manager turn. A veto leaves the release ready.
/// True means voting started, not that every window agreed.
pub fn Client::install_and_restart(
  self : Client,
  manager : @signal_desktop.SignalWindowManager,
) -> Bool {
  guard self.prepare is Some(_) &&
    self.disarm is None &&
    self.active is Some(life) &&
    !life.is_disposed() &&
    self.state() is Ready(_) else {
    return false
  }
  manager.request_guarded_quit(() => {
    !life.is_disposed() && self.schedule(manager, true)
  })
}

///|
/// The `install` of `updates/prompt`. A button is pressed outside a manager turn, where
/// `install_and_restart` always refuses, so the restart waits for the next one.
pub fn Client::installer(
  self : Client,
  manager : @signal_desktop.SignalWindowManager,
) -> (Bool, (Bool) -> Unit) -> Unit {
  (restart, answer) => {
    if restart {
      manager.next_turn(() => answer(self.install_and_restart(manager)))
    } else {
      answer(self.install_on_quit(manager))
    }
  }
}

///|
fn Client::schedule(
  self : Client,
  manager : @signal_desktop.SignalWindowManager,
  restart : Bool,
) -> Bool {
  guard self.prepare is Some(prepare) &&
    self.disarm is None &&
    !self.owner.is_disposed() &&
    self.state() is Ready(offer) else {
    return false
  }
  let now = self.source.unwrap().now
  let expired = () => offer.expires is Some(end) && now() >= end
  if expired() {
    self.reset(Failed(Expired))
    return false
  }
  let perform = prepare(offer, restart)
  let mut armed = true
  let settle = (normal : Bool) => {
    if armed {
      armed = false
      self.disarm = None
      // The installer must reopen the original app even if expiry prevents a swap.
      perform(normal)
    }
  }
  self.disarm = Some(() => settle(false))
  manager.on_exit(settle)
  armed
}
