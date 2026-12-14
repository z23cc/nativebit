///|
priv struct Peer[S, M] {
  view : RunWindow[S, M]
  ax : WindowAxSync
  source : @element.WindowSource[S, M]?
  on_close : (S) -> Unit
}

///|
fn[S, M] Peer::destroy(self : Peer[S, M]) -> Unit {
  let view = self.view
  let win = view.host.win
  let rt = view.session.runtime()
  let state = rt.state()
  win.set_frame_demand(false)
  rt.dispose(view.shaper, view.icons)
  win.destroy()
  (self.on_close)(state)
}

///|
fn[S, M] Peer::render(self : Peer[S, M], tracking : Bool) -> Unit raise {
  let win = self.view.host.win
  self.view.render(tracking, (packet, ext) => win.submit_packet_ext(packet, ext))
}

///|
/// The main thread owns this manager. Mutations are available only inside
/// start and on_turn, outside native event delivery, rendering and teardown.
pub struct WindowManager[S, M] {
  priv ctx : AppContext
  priv app : @element.App[S, M]
  priv group : @element.WindowGroup[Peer[S, M]]
  priv task : ((S) -> M?)?
  priv nbax : (Bool, Bool, Bool)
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
  let win = NativeWindow::new(
    self.ctx,
    string_to_utf8_bytes(title),
    width,
    height,
  )
  let id = win.window_id()
  let (nbax_v2, nbax_v3, nbax_v4) = self.nbax
  let caps = @element.shell_cap_multi_window |
    run_nbax_cap(nbax_v2, nbax_v3, nbax_v4)
  let view = RunWindow::attach(
    self.ctx,
    win,
    self.app,
    init,
    width,
    height,
    self.task,
    caps,
  )
  let ax = WindowAxSync::new(nbax_v2~, nbax_v3~, nbax_v4~)
  let peer : Peer[S, M] = { view, ax, source, on_close, }
  if !self.group.add(id, peer) {
    peer.destroy()
    raise InvalidWindowId
  }
  errdefer ignore(self.group.close(id))
  peer.render(false)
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
    let session = peer.view.session
    session.runtime().dispatch_msg(msg)
    session.request_frame()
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
fn[S, M] WindowManager::dispatch(
  self : WindowManager[S, M],
  batch : @element.DispatchBatch,
) -> Unit raise {
  let now = host_now_ns()
  self.group.dispatch(
    batch,
    (peer, item) => {
      let { session, shaper, icons, host, clipboard, .. } = peer.view
      ignore(
        session.process(
          { items: [item], max_barrier_serial: 0UL, },
          now,
          shaper,
          icons,
          host,
          clipboard,
        ),
      )
    },
    serial => self.ctx.ack_barrier(serial),
  )
}

///|
fn[S, M] WindowManager::wait_ms(self : WindowManager[S, M]) -> Int32 {
  let now = host_now_ns()
  let mut earliest = -1
  for id in self.ids() {
    guard self.group.get(id) is Some(peer) else { continue }
    let { session, clock, host, .. } = peer.view
    if peer.ax.sync(host.win, session.runtime(), now) {
      session.request_frame()
    }
    let wants = session.wants_frame()
    host.win.set_frame_demand(wants)
    let wait = peer.ax.next_wait_ms(
      now,
      run_wait_ms(wants, now, clock.next_due_ns, clock.frame_ns),
    )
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
  tracking : Bool,
) -> Unit raise {
  for id in self.ids() {
    guard self.group.get(id) is Some(peer) else { continue }
    let { session, clock, host, .. } = peer.view
    if session.wants_frame() && (tracking || clock.due(host.win)) {
      peer.render(tracking)
    }
  }
}

///|
/// Run peers on one AppKit ledger until the last window closes or Cmd+Q.
/// Each turn delivers input before pumping sources and calling on_turn.
/// An idle app can sleep indefinitely. Supply a source for periodic work.
pub fn[S, M] run_windows(
  app : @element.App[S, M],
  start : (WindowManager[S, M]) -> Unit raise,
  on_turn? : (WindowManager[S, M]) -> Unit raise,
  frame_task? : (S) -> M?,
  nbax_v2~ : Bool = false,
  nbax_v3~ : Bool = false,
  nbax_v4~ : Bool = false,
) -> Unit raise {
  @element.check_host_protocol(host_protocol_versions())
  let ctx = AppContext::new()
  defer ctx.destroy()
  check_run_nbax(ctx, nbax_v2, nbax_v3, nbax_v4)
  let group = @element.WindowGroup::new(Peer::destroy)
  let manager : WindowManager[S, M] = {
    ctx,
    app,
    group,
    task: frame_task,
    nbax: (nbax_v2, nbax_v3, nbax_v4),
    active: false,
  }
  defer group.dispose()
  defer {
    let token = group.quit_token()
    if token != 0UL {
      ignore(ctx.cancel_quit(token))
    }
  }
  manager.turn(start)
  group.flush()
  let resize_error : Ref[Error?] = Ref(None)
  let on_live_resize = fn() -> Unit {
    if resize_error.val is Some(_) || manager.ids().is_empty() {
      return
    }
    try {
      for i = 0; i < live_resize_max_batches; i = i + 1 {
        let batch = ctx.poll_dispatch(wait_ms=0)
        if batch.items.is_empty() && batch.max_barrier_serial == 0UL {
          break
        }
        manager.dispatch(batch)
      }
      manager.paint(true)
    } catch {
      err => resize_error.val = Some(err)
    }
  }
  while !manager.ids().is_empty() {
    let batch = ctx.poll_dispatch(wait_ms=manager.wait_ms(), on_live_resize~)
    if resize_error.val is Some(err) {
      ctx.ack_barrier(batch.max_barrier_serial)
      raise err
    }
    manager.dispatch(batch)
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
