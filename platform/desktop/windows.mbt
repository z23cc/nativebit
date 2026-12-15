///|
/// Per-window operations supplied by the native adapter.
pub(all) struct Driver[S, M] {
  id : UInt32
  session : @element.WindowSession[S, M]
  release : () -> Unit
  render : (Bool) -> Unit raise
  process : (@element.DispatchItem) -> Unit raise
  wait_ms : () -> Int32
}

///|
priv struct Peer[S, M] {
  view : Driver[S, M]
  source : @element.WindowSource[S, M]?
  on_close : (S) -> Unit
}

///|
fn[S, M] Peer::destroy(self : Peer[S, M]) -> Unit {
  let state = self.view.session.runtime().state()
  (self.view.release)()
  (self.on_close)(state)
}

///|
fn[S, M] Peer::post(self : Peer[S, M], msg : M) -> Unit {
  let session = self.view.session
  session.runtime().dispatch_msg(msg)
  session.request_frame()
}

///|
/// The main thread owns this manager. Mutations are available only inside
/// start and on_turn, outside native event delivery, rendering and teardown.
pub struct WindowManager[S, M] {
  priv create : (S, String, Int32, Int32) -> Driver[S, M] raise
  priv group : @element.WindowGroup[Peer[S, M]]
  priv mut active : Bool
}

///|
priv suberror ManagerError {
  OutsideTurn
  InvalidWindowId
}

///|
/// Show an independent peer and paint its initial frame. The manager
/// releases its renderer and native window before notifying on_close.
pub fn[S, M] WindowManager::open(
  self : WindowManager[S, M],
  init : S,
  title~ : String,
  width~ : Int32,
  height~ : Int32,
  source? : @element.WindowSource[S, M],
  on_close~ : (S) -> Unit = _ => (),
) -> UInt32 raise {
  if !self.active {
    raise OutsideTurn
  }
  self.active = false
  defer {
    self.active = true
  }
  @element.validate_window_size(width, height)
  let view = (self.create)(init, title, width, height)
  let id = view.id
  let peer : Peer[S, M] = { view, source, on_close, }
  if !self.group.add(id, peer) {
    peer.destroy()
    raise InvalidWindowId
  }
  errdefer ignore(self.group.close(id))
  (view.render)(true)
  id
}

///|
pub fn[S, M] WindowManager::ids(self : WindowManager[S, M]) -> Array[UInt32] {
  self.group.ids()
}

///|
pub fn[S, M] WindowManager::state(
  self : WindowManager[S, M],
  id : UInt32,
) -> S? {
  self.group.get(id).map(p => p.view.session.runtime().state())
}

///|
/// Deliver synchronously to one live peer and request its next frame.
pub fn[S, M] WindowManager::post(
  self : WindowManager[S, M],
  id : UInt32,
  msg : M,
) -> Bool {
  if self.active && self.group.get(id) is Some(peer) {
    self.active = false
    peer.post(msg)
    self.active = true
    true
  } else {
    false
  }
}

///|
pub fn[S, M] WindowManager::close(
  self : WindowManager[S, M],
  id : UInt32,
) -> Bool {
  self.active && self.group.close(id)
}

///|
fn[S, M] WindowManager::turn(
  self : WindowManager[S, M],
  callback : (WindowManager[S, M]) -> Unit raise,
) -> Unit raise {
  self.active = true
  defer {
    self.active = false
  }
  callback(self)
}

///|
fn[S, M] WindowManager::wait_ms(self : WindowManager[S, M]) -> Int32 {
  let mut earliest = -1
  for id in self.ids() {
    guard self.group.get(id) is Some(peer) else { continue }
    let wait = (peer.view.wait_ms)()
    let wait = if peer.source is Some(src) {
      src.cap_wait_ms(wait)
    } else {
      wait
    }
    if wait >= 0 && (earliest < 0 || wait < earliest) {
      earliest = wait
    }
  }
  earliest
}

///|
fn[S, M] WindowManager::paint(
  self : WindowManager[S, M],
  force : Bool,
) -> Unit raise {
  for id in self.ids() {
    if self.group.get(id) is Some(peer) && peer.view.session.wants_frame() {
      (peer.view.render)(force)
    }
  }
}

///|
/// One ordered ledger for every peer. The optional tracking pump is used
/// only while AppKit owns the main loop during interactive resize. By default,
/// quit and cancel_quit use the same native acknowledgement callback.
pub fn[S, M] drive(
  start : (WindowManager[S, M]) -> Unit raise,
  on_turn? : (WindowManager[S, M]) -> Unit raise,
  on_close? : (S) -> M?,
  create~ : (S, String, Int32, Int32) -> Driver[S, M] raise,
  poll~ : (Int32, () -> Unit) -> @element.DispatchBatch raise,
  tracking_poll? : () -> @element.DispatchBatch raise,
  ack~ : (UInt64) -> Unit,
  quit~ : (UInt64) -> Unit,
  cancel_quit~ : (UInt64) -> Unit = quit,
) -> Unit raise {
  let group = @element.WindowGroup::new(Peer::destroy)
  let manager : WindowManager[S, M] = { create, group, active: false, }
  let dispatch = fn(batch : @element.DispatchBatch) -> Unit raise {
    match on_close {
      None =>
        group.dispatch(batch, (peer, item) => (peer.view.process)(item), ack)
      Some(intercept) =>
        group.dispatch(
          batch,
          (peer, item) => (peer.view.process)(item),
          ack,
          allow_close=peer => {
            if intercept(peer.view.session.runtime().state()) is Some(msg) {
              peer.post(msg)
              false
            } else {
              true
            }
          },
          allow_quit=token => {
            let refusals : Array[(Peer[S, M], M)] = []
            for id in group.ids() {
              if group.get(id) is Some(peer) &&
                intercept(peer.view.session.runtime().state()) is Some(msg) {
                refusals.push((peer, msg))
              }
            }
            if refusals.is_empty() {
              true
            } else {
              cancel_quit(token)
              for (peer, msg) in refusals {
                peer.post(msg)
              }
              false
            }
          },
        )
    }
  }
  defer group.dispose()
  defer {
    let token = group.quit_token()
    if token != 0UL {
      quit(token)
    }
  }
  manager.turn(start)
  group.flush()
  let resize_error : Ref[Error?] = Ref(None)
  let on_live_resize = fn() -> Unit {
    if resize_error.val is Some(_) || manager.ids().is_empty() {
      return
    }
    guard tracking_poll is Some(drain) else { return }
    try {
      for i = 0; i < 8; i = i + 1 {
        let batch = drain()
        if batch.items.is_empty() && batch.max_barrier_serial == 0UL {
          break
        }
        dispatch(batch)
      }
      manager.paint(true)
    } catch {
      err => resize_error.val = Some(err)
    }
  }
  while !manager.ids().is_empty() {
    let batch = poll(manager.wait_ms(), on_live_resize)
    if resize_error.val is Some(err) {
      ack(batch.max_barrier_serial)
      raise err
    }
    dispatch(batch)
    group.flush()
    if manager.ids().is_empty() {
      break
    }
    for id in manager.ids() {
      if group.get(id) is Some(peer) &&
        peer.source is Some(src) &&
        src.pump(peer.view.session.runtime()) {
        peer.view.session.request_frame()
      }
    }
    if on_turn is Some(callback) {
      manager.turn(callback)
    }
    group.flush()
    manager.paint(false)
  }
}
