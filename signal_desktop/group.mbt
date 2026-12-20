///|
/// One open window of a group.
priv struct Entry {
  id : UInt32
  role : WindowRole
  domain : WindowDomain
  primary : Bool
  native : NativeWindowOps
  sig : @signal_host.SignalHost
  on_menu_command : ((UInt64, UInt32) -> Unit)?
  after_step : ((@signal_host.SignalHost) -> Unit)?
  on_closing : (() -> Unit)?
  on_close_done : (() -> Unit)?
  /// This window's items behind a menu command that waits for the input ahead of it, in
  /// arrival order (rule H: `SignalHost` takes no menu commands itself).
  held : Array[@host.DispatchItem]
  /// Closed: no input, steps or frame demand any more; `flush` tears it down.
  mut closing : Bool
  mut torn_down : Bool
}

///|
/// The windows of one native dispatch ledger. Each owns its `Graph`, `SceneDriver`,
/// `RuntimeHost` and `SignalHost`. The group routes ledger items to windows by id, file dialog
/// completions by request id and menu commands by window id (`0` for the app); it alone answers
/// `AppQuitRequested`. A window that asks to close stops at once and is torn down by `flush`,
/// outside dispatch, steps and native tracking.
pub struct SignalWindowGroup {
  priv create : (WindowRequest) -> NativeWindowOps raise
  priv cancel_quit : (UInt64) -> Unit
  priv confirm_quit : (UInt64) -> Unit
  priv on_app_menu : ((UInt64, UInt32) -> Unit)?
  priv on_window_error : ((UInt32, @signal_host.SignalRunError) -> Unit)?
  priv mut entries : Array[Entry]
  priv mut highest : UInt32
  /// Open file dialogs: request id to `(window id, the window's file session serial)`.
  priv dialogs : Map[UInt64, (UInt32, UInt64)]
  priv mut quit : QuitState
  priv mut last_quit : UInt64
  /// Items after the pending quit request, in arrival order.
  priv queue : Array[@host.DispatchItem]
  /// Inside dispatch, a step or a teardown: `flush` waits.
  priv mut depth : Int32
  /// Inside `start` or `on_turn`: windows may open and close.
  priv mut active : Bool
  /// Quitting, or finished: no window opens any more.
  priv mut stopped : Bool
}

///|
/// The app's handle on a group, passed to `start` and `on_turn`.
pub struct SignalWindowManager {
  priv group : SignalWindowGroup
}

///|
/// `create` makes a hidden native window for a request. `cancel_quit` hands a refused or
/// superseded quit token back to the platform; `confirm_quit` honours the accepted one once
/// every window is gone. `on_app_menu` gets `MenuCommand(0, rev, item)`; without it they go to
/// the primary window. `on_window_error` hears a window closed alone because it stalled.
pub fn SignalWindowGroup::new(
  create~ : (WindowRequest) -> NativeWindowOps raise,
  cancel_quit~ : (UInt64) -> Unit,
  confirm_quit~ : (UInt64) -> Unit = cancel_quit,
  on_app_menu? : (UInt64, UInt32) -> Unit,
  on_window_error? : (UInt32, @signal_host.SignalRunError) -> Unit,
) -> SignalWindowGroup {
  {
    create,
    cancel_quit,
    confirm_quit,
    on_app_menu,
    on_window_error,
    entries: [],
    highest: 0U,
    dialogs: {},
    quit: Idle,
    last_quit: 0UL,
    queue: [],
    depth: 0,
    active: false,
    stopped: false,
  }
}

///|
pub fn SignalWindowGroup::manager(
  self : SignalWindowGroup,
) -> SignalWindowManager {
  { group: self, }
}

///|
pub fn SignalWindowGroup::quit_state(self : SignalWindowGroup) -> QuitState {
  self.quit
}

///|
/// Open windows, in opening order.
pub fn SignalWindowGroup::ids(self : SignalWindowGroup) -> Array[UInt32] {
  [
    for e in self.entries if !e.closing => e.id
  ]
}

///|
pub fn SignalWindowGroup::live_count(self : SignalWindowGroup) -> Int32 {
  self.entries.filter(e => !e.closing).length()
}

///|
/// File dialogs the group still routes, for tests and diagnostics.
pub fn SignalWindowGroup::open_dialogs(self : SignalWindowGroup) -> Int32 {
  self.dialogs.length()
}

///|
fn SignalWindowGroup::live(self : SignalWindowGroup, id : UInt32) -> Entry? {
  for e in self.entries {
    if e.id == id && !e.closing {
      return Some(e)
    }
  }
  None
}

///|
fn SignalWindowGroup::primary_entry(self : SignalWindowGroup) -> Entry? {
  for e in self.entries {
    if e.primary && !e.closing {
      return Some(e)
    }
  }
  None
}

///|
/// Runs `f` as a turn: windows may open and close until it returns.
pub fn SignalWindowGroup::turn(
  self : SignalWindowGroup,
  f : (SignalWindowManager) -> Unit raise,
) -> Unit raise {
  guard !self.active && self.depth == 0 else { raise OutsideTurn }
  self.active = true
  defer {
    self.active = false
  }
  f(self.manager())
}

///|
/// Whether `x` is `owner` or one of its panels, however deep.
fn SignalWindowGroup::owned_by(
  self : SignalWindowGroup,
  x : Entry,
  owner : UInt32,
) -> Bool {
  let mut cur = x
  for _ in 0..<self.entries.length() {
    if cur.id == owner {
      return true
    }
    guard cur.role is AuxPanel(o) else { return false }
    match self.entries.search_by(e => e.id == o) {
      Some(i) => cur = self.entries[i]
      None => return false
    }
  }
  false
}

///|
/// Closes `e` now: it takes no input, steps or frame demand any more. Its panels close with it;
/// the primary window takes every window with it. `flush` tears them down.
fn SignalWindowGroup::mark_closing(self : SignalWindowGroup, e : Entry) -> Unit {
  guard !e.closing else { return }
  e.closing = true
  (e.native.set_frame_demand)(false)
  for c in self.entries {
    if c.role is AuxPanel(owner) && owner == e.id {
      self.mark_closing(c)
    }
  }
  if e.primary {
    for x in self.entries {
      self.mark_closing(x)
    }
  }
}

///|
/// A window whose host asked to exit closes at once (MW-4).
fn SignalWindowGroup::sweep(self : SignalWindowGroup, e : Entry) -> Unit {
  if !e.closing && e.sig.exit_requested() {
    self.mark_closing(e)
  }
}

///|
fn SignalWindowGroup::sweep_all(self : SignalWindowGroup) -> Unit {
  for e in self.entries.copy() {
    self.sweep(e)
  }
}

///|
/// `true` when the last visibility signal for `wid` in `items` hides the window, `false` when it
/// shows it, `None` when there is none.
fn last_visibility(items : Array[@host.DispatchItem], wid : UInt32) -> Bool? {
  for i = items.length() - 1; i >= 0; i = i - 1 {
    guard items[i] is Events(id, events) && id == wid else { continue }
    for j = events.length() - 1; j >= 0; j = j - 1 {
      match events[j] {
        Signal(_, _, WindowOccluded) => return Some(true)
        Signal(_, _, WindowExposed) => return Some(false)
        _ => ()
      }
    }
  }
  None
}

///|
/// A decision of `e` waits for its frame in flight while a hide for it waits behind the decision
/// in the group: a hidden window never accepts that frame. Retire it now, as `SignalHost` does
/// for a hide in its own queue, and let the host apply what waited for it. The hide still
/// applies in its turn.
fn SignalWindowGroup::unblock_hidden(
  self : SignalWindowGroup,
  e : Entry,
) -> Unit {
  let hidden = match last_visibility(self.queue, e.id) {
    Some(h) => h
    None => last_visibility(e.held, e.id).unwrap_or(false)
  }
  let d = e.sig.host().driver()
  if hidden && d.phase() is InFlight && d.retire_in_flight() {
    e.sig.process({ items: [], max_barrier_serial: 0UL, }) |> ignore
    self.sweep(e)
  }
}

///|
/// Hands one item to the window, behind anything it holds.
fn SignalWindowGroup::deliver(
  self : SignalWindowGroup,
  e : Entry,
  item : @host.DispatchItem,
) -> Unit {
  if !e.held.is_empty() {
    e.held.push(item)
    return
  }
  e.sig.process({ items: [item], max_barrier_serial: 0UL, }) |> ignore
  self.sweep(e)
}

///|
/// A menu command runs as app code once every input ahead of it reached the bundle.
fn SignalWindowGroup::deliver_menu(
  self : SignalWindowGroup,
  e : Entry,
  rev : UInt64,
  item : UInt32,
) -> Unit {
  guard e.on_menu_command is Some(_) else { return }
  if !e.held.is_empty() || !e.sig.quit_ready() {
    e.held.push(Command(MenuCommand(e.id, rev, item)))
    return
  }
  self.run_menu(e, rev, item)
}

///|
fn SignalWindowGroup::run_menu(
  self : SignalWindowGroup,
  e : Entry,
  rev : UInt64,
  item : UInt32,
) -> Unit {
  guard e.on_menu_command is Some(f) else { return }
  e.sig.prepare_decision() |> ignore
  e.sig.host().driver().invoke_app(() => f(rev, item))
  self.sweep(e)
}

///|
/// Hands on what `e` holds, up to a menu command that still waits.
fn SignalWindowGroup::drain_held(self : SignalWindowGroup, e : Entry) -> Unit {
  while !e.held.is_empty() && !e.closing {
    match e.held[0] {
      Command(MenuCommand(_, rev, item)) => {
        if !e.sig.quit_ready() {
          self.unblock_hidden(e)
        }
        guard e.sig.quit_ready() else { return }
        e.held.remove(0) |> ignore
        self.run_menu(e, rev, item)
      }
      item => {
        e.held.remove(0) |> ignore
        e.sig.process({ items: [item], max_barrier_serial: 0UL, }) |> ignore
        self.sweep(e)
      }
    }
  }
}

///|
/// Routes one ledger item.
fn SignalWindowGroup::route(
  self : SignalWindowGroup,
  item : @host.DispatchItem,
) -> Unit {
  match item {
    Command(AppQuitRequested(token)) => self.request_app_quit(token)
    _ if self.quit is Pending(_) => self.queue.push(item)
    _ if self.stopped => ()
    Command(DialogCompleted(req, _)) =>
      if self.dialogs.get(req) is Some((wid, serial)) {
        self.dialogs.remove(req)
        if self.live(wid) is Some(e) &&
          e.sig.host().driver().window_serial() == serial {
          self.deliver(e, item)
        }
      }
    Command(MenuCommand(0U, rev, menu_item)) =>
      match self.on_app_menu {
        Some(f) => f(rev, menu_item)
        None =>
          if self.primary_entry() is Some(e) {
            self.deliver_menu(e, rev, menu_item)
          }
      }
    Command(MenuCommand(wid, rev, menu_item)) =>
      if self.live(wid) is Some(e) {
        self.deliver_menu(e, rev, menu_item)
      }
    Command(ToolbarAction(wid, _)) | Command(FilesDropped(wid, _, _, _)) =>
      if self.live(wid) is Some(e) {
        self.deliver(e, item)
      }
    Command(_) => ()
    Events(wid, _) | AxAction(wid, _) =>
      if self.live(wid) is Some(e) {
        self.deliver(e, item)
      }
  }
}

///|
/// The group alone answers a quit request (MW-6). Another token while one is pending or
/// accepted, or a stale one, goes straight back to the platform.
fn SignalWindowGroup::request_app_quit(
  self : SignalWindowGroup,
  token : UInt64,
) -> Unit {
  guard token != 0UL else { return }
  match self.quit {
    Pending(t) | Accepted(t) => if token != t { (self.cancel_quit)(token) }
    Idle =>
      if token <= self.last_quit {
        (self.cancel_quit)(token)
      } else if self.stopped {
        // The app is already closing every window.
        self.last_quit = token
        self.quit = Accepted(token)
      } else {
        self.last_quit = token
        self.quit = Pending(token)
        self.advance_quit()
      }
  }
}

///|
/// Whether a guarded window can answer a quit now: nothing ahead of the decision waits.
fn ready(e : Entry) -> Bool {
  e.held.is_empty() && e.sig.quit_ready()
}

///|
/// Decides a pending quit once every guarded window is ready: each brings its bundle up to
/// date, then each is asked in order, all of them. All allow: the group closes. One refuses:
/// the token goes back, every window stays and the items queued behind the request replay.
fn SignalWindowGroup::advance_quit(self : SignalWindowGroup) -> Unit {
  guard self.quit is Pending(token) else { return }
  for e in self.entries.copy() {
    if !e.closing && e.sig.has_close_guard() && !ready(e) {
      self.drain_held(e)
      if !e.closing && !ready(e) {
        self.unblock_hidden(e)
      }
    }
  }
  let voters = self.entries.filter(e => !e.closing && e.sig.has_close_guard())
  guard voters.all(ready) else { return }
  for e in voters {
    e.sig.prepare_decision() |> ignore
  }
  let mut allowed = true
  for e in voters {
    if !e.sig.ask_close() {
      allowed = false
    }
  }
  if allowed {
    self.accept_quit(token)
  } else {
    (self.cancel_quit)(token)
    self.quit = Idle
    let items = self.queue.copy()
    self.queue.clear()
    for item in items {
      self.route(item)
    }
  }
  self.sweep_all()
}

///|
fn SignalWindowGroup::accept_quit(
  self : SignalWindowGroup,
  token : UInt64,
) -> Unit {
  self.quit = Accepted(token)
  self.queue.clear()
  self.stop()
}

///|
fn SignalWindowGroup::stop(self : SignalWindowGroup) -> Unit {
  self.stopped = true
  for e in self.entries.copy() {
    self.mark_closing(e)
  }
}

///|
/// Consumes one ledger batch in order and acknowledges its barrier exactly once, whatever
/// happens. Items after a quit request wait in the group until it is decided.
pub fn SignalWindowGroup::dispatch(
  self : SignalWindowGroup,
  batch : @host.DispatchBatch,
  ack : (UInt64) -> Unit,
) -> Unit {
  self.depth += 1
  defer {
    self.depth -= 1
  }
  defer ack(batch.max_barrier_serial)
  for item in batch.items {
    self.route(item)
  }
}

///|
/// Moves held menu commands and a pending quit on, after dispatch or a step settled frames.
pub fn SignalWindowGroup::advance(self : SignalWindowGroup) -> Unit {
  self.depth += 1
  defer {
    self.depth -= 1
  }
  for e in self.entries.copy() {
    if !e.closing {
      self.drain_held(e)
    }
  }
  self.advance_quit()
  self.sweep_all()
}

///|
/// While a quit is pending, only guarded windows that are not ready yet step: a ready one keeps
/// its frame so it stays ready.
fn SignalWindowGroup::may_step(self : SignalWindowGroup, e : Entry) -> Bool {
  match self.quit {
    Idle => !self.stopped
    Pending(_) => e.sig.has_close_guard() && !ready(e)
    Accepted(_) => false
  }
}

///|
fn SignalWindowGroup::step_entry(
  self : SignalWindowGroup,
  e : Entry,
) -> Unit raise @signal_host.SignalRunError {
  (e.native.step)(e.sig) |> ignore
  e.sig.check_mount()
  e.sig.check_stall()
  if e.after_step is Some(f) {
    f(e.sig)
  }
  (e.native.sync_chrome)()
  self.sweep(e)
}

///|
/// A stalled window closes alone and is reported, unless it is the primary window or nothing
/// but its own panels would be left: then the run ends with its error (MW-7).
fn SignalWindowGroup::isolate(
  self : SignalWindowGroup,
  e : Entry,
  err : @signal_host.SignalRunError,
) -> Unit raise @signal_host.SignalRunError {
  let others = self.entries.any(x => !x.closing && !self.owned_by(x, e.id))
  guard !e.primary && others else { raise err }
  self.mark_closing(e)
  if self.on_window_error is Some(report) {
    report(e.id, err)
  }
}

///|
/// Steps every open window once, live resize included, then runs its `after_step`.
pub fn SignalWindowGroup::step_all(
  self : SignalWindowGroup,
) -> Unit raise @signal_host.SignalRunError {
  self.depth += 1
  defer {
    self.depth -= 1
  }
  for e in self.entries.copy() {
    guard !e.closing && self.may_step(e) else { continue }
    self.step_entry(e) catch {
      err => self.isolate(e, err)
    }
  }
}

///|
/// How long the loop may sleep: the shortest wait of any open window, 8 ms while a quit or a
/// menu command waits for frames, `0` with no window left.
pub fn SignalWindowGroup::wait_ms(self : SignalWindowGroup) -> Int32 {
  let mut wait = -1
  for e in self.entries {
    guard !e.closing else { continue }
    let w = if !e.held.is_empty() { 8 } else { e.sig.wait_ms() }
    if wait < 0 || w < wait {
      wait = w
    }
  }
  if wait < 0 {
    0
  } else if self.quit is Pending(_) && wait > 8 {
    8
  } else {
    wait
  }
}

///|
/// Gives each open window the frame demand it has now; `true` when any has one.
pub fn SignalWindowGroup::pace_frame_demand(self : SignalWindowGroup) -> Bool {
  let mut any = false
  for e in self.entries {
    guard !e.closing else { continue }
    let demand = self.may_step(e) && e.sig.needs_frame()
    (e.native.set_frame_demand)(demand)
    any = any || demand
  }
  any
}

///|
pub fn SignalWindowGroup::clear_frame_demand(self : SignalWindowGroup) -> Unit {
  for e in self.entries {
    if !e.closing {
      (e.native.set_frame_demand)(false)
    }
  }
}

///|
/// Tears one window down, in this order: the closing hook, `SignalHost::shutdown` (pending
/// input dropped, the frame in flight retired, dialogs cancelled, host closed), frame demand
/// off, shapes released, the native window destroyed, then `on_close_done`.
fn SignalWindowGroup::teardown(self : SignalWindowGroup, e : Entry) -> Unit {
  guard !e.torn_down else { return }
  e.torn_down = true
  e.closing = true
  if e.on_closing is Some(f) {
    f()
  }
  e.sig.shutdown() |> ignore
  (e.native.set_frame_demand)(false)
  (e.native.release_shapes)(e.sig.host().driver().scene())
  (e.native.destroy)()
  e.held.clear()
  let stale = [ for req, route in self.dialogs if route.0 == e.id => req ]
  for req in stale {
    self.dialogs.remove(req)
  }
  if e.on_close_done is Some(f) {
    f()
  }
}

///|
/// Tears down every closed window, panels before their owners. Called inside dispatch, a step
/// or a teardown, it waits for the next call outside them.
pub fn SignalWindowGroup::flush(self : SignalWindowGroup) -> Unit {
  guard self.depth == 0 else { return }
  self.depth += 1
  defer {
    self.depth -= 1
  }
  while self.entries.any(e => e.closing) {
    let closing = self.entries.filter(e => e.closing)
    self.entries = self.entries.filter(e => !e.closing)
    // Panels open after their owners, so the newest goes first.
    for i = closing.length() - 1; i >= 0; i = i - 1 {
      self.teardown(closing[i])
    }
  }
  if !self.stopped && self.entries.is_empty() && self.quit is Pending(_) {
    // The app closed its last window while the quit waited: nothing refuses it any more. A run
    // ending on an error (`finish`) hands the token back instead.
    self.quit = Accepted(self.last_quit)
    self.stopped = true
  }
}

///|
/// Ends the run: closes and tears down every window, then gives the quit token back
/// (`cancel_quit` while still pending) or honours it (`confirm_quit` once accepted). The caller
/// acknowledged its batch first and destroys its context after.
pub fn SignalWindowGroup::finish(self : SignalWindowGroup) -> Unit {
  self.stopped = true
  self.active = false
  for e in self.entries.copy() {
    self.mark_closing(e)
  }
  self.flush()
  self.queue.clear()
  match self.quit {
    Pending(t) => (self.cancel_quit)(t)
    Accepted(t) => (self.confirm_quit)(t)
    Idle => ()
  }
  self.quit = Idle
}

///|
/// The native window for `req`; the host is closed when there is none.
fn SignalWindowGroup::create_native(
  self : SignalWindowGroup,
  req : WindowRequest,
) -> NativeWindowOps raise {
  errdefer req.host.close() |> ignore
  (self.create)(req)
}

///|
/// Opens a window for the host `host` makes and paints its first frame, in this order: the
/// native window (hidden, its toolbar installed), `bind_window` with the group's dialog port,
/// `show`, the `SignalHost`, then the first step with the run's mount and stall checks. The id
/// counts only once the group holds the window: anything failing on the way releases what was
/// made, a window torn down exactly once.
///
/// `on_close` is asked before a native close or an app quit closes the window (`SignalHost`).
/// `on_menu_command` gets `(rev, item)` of the window's menu commands as app code, after the
/// input ahead of them. `after_step` runs after each step, live resize included, and may only
/// read (MW-3). `on_closing` runs before teardown, `on_close_done` after the native window went.
/// A `primary` window takes every window with it when it closes, and its stall ends the run.
pub fn SignalWindowManager::open(
  self : SignalWindowManager,
  host : () -> @runtime_abi.RuntimeHost raise,
  title~ : String = "NativeBit",
  width~ : Int32 = 900,
  height~ : Int32 = 600,
  role~ : WindowRole = Peer,
  domain~ : WindowDomain = Shared,
  primary~ : Bool = false,
  toolbar? : ToolbarSpec,
  on_close? : () -> Bool,
  on_menu_command? : (UInt64, UInt32) -> Unit,
  after_step? : (@signal_host.SignalHost) -> Unit,
  on_closing? : () -> Unit,
  on_close_done? : () -> Unit,
) -> UInt32 raise {
  let g = self.group
  guard g.active else { raise OutsideTurn }
  guard !g.stopped else { raise GroupStopped }
  @signal_host.validate_window_size(width, height)
  if role is AuxPanel(owner) && g.live(owner) is None {
    raise UnknownOwner(owner)
  }
  // Nothing this open runs may open or close windows.
  g.active = false
  defer {
    g.active = true
  }
  let rt = host()
  let native = g.create_native({
    host: rt,
    title,
    width,
    height,
    role,
    domain,
    toolbar,
  })
  let d = rt.driver()
  let id = native.window_id
  if d.window_serial() != 0UL {
    // Another open window drives this host; it stays with that window.
    (native.destroy)()
    raise @signal_host.DriverInUse
  }
  guard id != 0U && id > g.highest else {
    rt.close() |> ignore
    (native.destroy)()
    raise InvalidWindowId(id)
  }
  let dialogs = GroupDialogPort::{
    routes: g.dialogs,
    wid: id,
    driver: d,
    inner: native.dialogs,
  }
  guard d.bind_window(id, dialogs~) else {
    rt.close() |> ignore
    (native.destroy)()
    raise @signal_host.DriverInUse
  }
  (native.show)()
  let (width_pt, height_pt, scale) = (native.metrics)()
  let sig = @signal_host.SignalHost::new(
    rt,
    native.port,
    width_pt~,
    height_pt~,
    scale~,
    on_close?,
    cancel_quit=g.cancel_quit,
    on_toolbar_action?=native.toolbar_action,
  )
  let entry : Entry = {
    id,
    role,
    domain,
    primary,
    native,
    sig,
    on_menu_command,
    after_step,
    on_closing,
    on_close_done,
    held: [],
    closing: false,
    torn_down: false,
  }
  g.entries.push(entry)
  g.highest = id
  g.depth += 1
  let first = try g.step_entry(entry) catch {
    err => Some(err)
  } noraise {
    _ => None
  }
  g.depth -= 1
  if first is Some(err) {
    g.entries = g.entries.filter(e => e.id != id)
    g.teardown(entry)
    raise err
  }
  id
}

///|
pub fn SignalWindowManager::ids(self : SignalWindowManager) -> Array[UInt32] {
  self.group.ids()
}

///|
/// The window's host, `None` once it closed.
pub fn SignalWindowManager::host(
  self : SignalWindowManager,
  id : UInt32,
) -> @signal_host.SignalHost? {
  self.group.live(id).map(e => e.sig)
}

///|
pub fn SignalWindowManager::role(
  self : SignalWindowManager,
  id : UInt32,
) -> WindowRole? {
  self.group.live(id).map(e => e.role)
}

///|
pub fn SignalWindowManager::domain(
  self : SignalWindowManager,
  id : UInt32,
) -> WindowDomain? {
  self.group.live(id).map(e => e.domain)
}

///|
pub fn SignalWindowManager::quit_state(self : SignalWindowManager) -> QuitState {
  self.group.quit
}

///|
/// Closes an open window and its panels without asking `on_close`. `false` outside a turn or
/// for a window that is not open.
pub fn SignalWindowManager::close(
  self : SignalWindowManager,
  id : UInt32,
) -> Bool {
  guard self.group.active && self.group.live(id) is Some(e) else {
    return false
  }
  self.group.mark_closing(e)
  true
}

///|
/// Closes every window without asking `on_close`, e.g. once the user confirmed a quit a window
/// refused; a quit request still pending is accepted. `false` outside a turn.
pub fn SignalWindowManager::request_quit(self : SignalWindowManager) -> Bool {
  let g = self.group
  guard g.active else { return false }
  match g.quit {
    Pending(t) => g.accept_quit(t)
    _ => g.stop()
  }
  true
}
