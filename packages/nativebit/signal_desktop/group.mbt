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
  regions : Array[RegionBinding?]
  /// This window's items behind a menu command that waits for the input ahead of it, in
  /// arrival order (rule H: `SignalHost` takes no menu commands itself). An application menu
  /// command held here is `MenuCommand(0, ..)`.
  held : Array[@host.DispatchItem]
  /// Closed: no input, steps or frame demand any more; `flush` tears it down.
  mut closing : Bool
  mut torn_down : Bool
  mut size_to_content : Bool
  mut auto_pending : ((Int32, Int32), UInt32)?
  mut auto_last_req : (Int32, Int32)?
  mut auto_settled : (Int32, Int32)?
}

///|
/// The windows of one native dispatch ledger. Each owns its `Graph`, `SceneDriver`,
/// `RuntimeHost` and `SignalHost`. The group routes ledger items to windows by id, file dialog
/// completions by request id and menu commands by window id (`0` for the app); it alone answers
/// `AppQuitRequested`, and a close that would take other guarded windows with it. A window that
/// asks to close stops at once and is torn down by `flush`, outside dispatch, steps and native
/// tracking.
///
/// Every piece of app code the group runs (a window's decision, a menu command, a vote) can
/// close windows, its own or others: the group re-reads which windows are open after each one
/// and acts only on those.
struct SignalWindowGroup {
  window_port : WindowPort?
  watchers : Array[() -> Bool]
  mut holds : Int32
  mut approval : ((Bool) -> Bool)?
  exits : Array[(Bool) -> Unit]
  /// What the next turn runs first.
  later : Array[() -> Unit]
  mut completed : Bool
  create : (WindowRequest) -> NativeWindowOps raise
  cancel_quit : (UInt64) -> Unit
  confirm_quit : (UInt64) -> Unit
  on_app_menu : ((UInt64, UInt32) -> Unit)?
  on_window_error : ((UInt32, @signal_host.SignalRunError) -> Unit)?
  mut entries : Array[Entry]
  mut highest : UInt32
  /// Open file dialogs: request id to `(window id, the window's file session serial)`.
  dialogs : Map[UInt64, (UInt32, UInt64)]
  /// Token zero denotes a window close or a local app quit (scope zero).
  mut quit : QuitState
  /// What a pending vote closes: `0` for the whole group (an app quit), else the window whose
  /// close takes its guarded panels, or every window for the primary one.
  mut scope : UInt32
  mut last_quit : UInt64
  /// A quit token that arrived during a window-close vote and waits in `queue`, `0` for none.
  mut queued_quit : UInt64
  /// Items after the request being voted on, in arrival order.
  queue : Array[@host.DispatchItem]
  /// Quit tokens of batches the group never consumed; handed back by `finish`.
  orphans : Array[UInt64]
  /// Inside dispatch, a step, an open or a teardown: `flush` waits and windows stay as they are.
  mut depth : Int32
  /// Inside `start` or `on_turn`: windows may open and close.
  mut active : Bool
  /// Quitting, or finished: no window opens any more.
  mut stopped : Bool
}

///|
/// The app's handle on a group, passed to `start` and `on_turn`.
struct SignalWindowManager {
  group : SignalWindowGroup
}

///|
/// `create` makes a hidden native window for a request. `cancel_quit` hands a refused or
/// superseded quit token back to the platform; `confirm_quit` honours the accepted one once
/// every window is gone. `on_app_menu` gets `MenuCommand(0, rev, item)` as app code of the
/// primary window (else the first open one), after its input; without it they go to the primary
/// window's `on_menu_command`. `on_window_error` hears a window closed alone because it stalled.
pub fn SignalWindowGroup::new(
  window_port? : WindowPort,
  create~ : (WindowRequest) -> NativeWindowOps raise,
  cancel_quit~ : (UInt64) -> Unit,
  confirm_quit~ : (UInt64) -> Unit = _ => (),
  on_app_menu? : (UInt64, UInt32) -> Unit,
  on_window_error? : (UInt32, @signal_host.SignalRunError) -> Unit,
) -> SignalWindowGroup {
  {
    window_port,
    watchers: [],
    holds: 0,
    approval: None,
    exits: [],
    later: [],
    completed: false,
    create,
    cancel_quit,
    confirm_quit,
    on_app_menu,
    on_window_error,
    entries: [],
    highest: 0U,
    dialogs: {},
    quit: Idle,
    scope: 0U,
    last_quit: 0UL,
    queued_quit: 0UL,
    queue: [],
    orphans: [],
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
/// The vote in progress: `Pending(t)` for an app quit with token `t`, `Pending(0)` for a window
/// close or a local guarded quit.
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
/// Whether the app may change which windows are open now: inside a turn, outside anything the
/// group runs.
fn SignalWindowGroup::in_turn(self : SignalWindowGroup) -> Bool {
  self.active && self.depth == 0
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
  let later = self.later.copy()
  self.later.clear()
  for job in later {
    job()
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
/// Whether closing `e` closes `x` too: `x` is `e`, one of its panels, or any window when `e`
/// is the primary one.
fn SignalWindowGroup::takes(
  self : SignalWindowGroup,
  e : Entry,
  x : Entry,
) -> Bool {
  e.primary || self.owned_by(x, e.id)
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
  self.rehome_app_menus()
}

///|
/// An application menu command is the app's, not its window's: one held by a window that closed
/// moves, in order, to the window application menus run in now. Dropped only with no window left
/// or once the group stops.
fn SignalWindowGroup::rehome_app_menus(self : SignalWindowGroup) -> Unit {
  for e in self.entries {
    guard e.closing &&
      !e.torn_down &&
      e.held.any(item => item is Command(MenuCommand(0U, _, _))) else {
      continue
    }
    let held = e.held.copy()
    e.held.clear()
    for item in held {
      match item {
        Command(MenuCommand(0U, rev, menu_item)) =>
          self.rehome_app_menu(rev, menu_item)
        _ => e.held.push(item)
      }
    }
  }
}

///|
fn SignalWindowGroup::rehome_app_menu(
  self : SignalWindowGroup,
  rev : UInt64,
  item : UInt32,
) -> Unit {
  guard !self.stopped && self.app_menu_window() is Some(target) else { return }
  target.held.push(Command(MenuCommand(0U, rev, item)))
}

///|
/// Every window whose host asked to exit closes at once (MW-4). Runs after anything that may
/// have run app code: that code can end any window's run, not only its own.
fn SignalWindowGroup::sweep_all(self : SignalWindowGroup) -> Unit {
  for e in self.entries.copy() {
    if !e.closing && e.sig.exit_requested() {
      self.mark_closing(e)
    }
  }
}

///|
/// Runs `f` as app code of `e` once the input ahead of it reached the bundle, then re-reads
/// which windows are open. Bringing the bundle up to date runs app code too, so the window is
/// checked again after it. `false`, and nothing ran, for a window that closed.
fn SignalWindowGroup::call_app(
  self : SignalWindowGroup,
  e : Entry,
  f : () -> Unit,
) -> Bool {
  guard !e.closing else { return false }
  e.sig.prepare_decision() |> ignore
  self.sweep_all()
  guard !e.closing else { return false }
  e.sig.host().driver().invoke_app(f)
  self.sweep_all()
  true
}

///|
/// Runs a menu command held by or delivered to `e`. An application one whose window closed on
/// the way runs in the next window instead.
fn SignalWindowGroup::run_menu(
  self : SignalWindowGroup,
  e : Entry,
  menu_wid : UInt32,
  rev : UInt64,
  item : UInt32,
) -> Unit {
  guard self.menu_callback(e, menu_wid) is Some(f) else { return }
  if !self.call_app(e, () => f(rev, item)) && menu_wid == 0U {
    self.rehome_app_menu(rev, item)
  }
}

///|
/// Hands `e` its host's `process` for one item, then re-reads which windows are open.
fn SignalWindowGroup::process(
  self : SignalWindowGroup,
  e : Entry,
  item : @host.DispatchItem?,
) -> Unit {
  guard !e.closing else { return }
  let items = match item {
    Some(i) => [i]
    None => []
  }
  e.sig.process({ items, max_barrier_serial: 0UL, }) |> ignore
  self.sweep_all()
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
  guard !e.closing else { return }
  let hidden = match last_visibility(self.queue, e.id) {
    Some(h) => h
    None => last_visibility(e.held, e.id).unwrap_or(false)
  }
  let d = e.sig.host().driver()
  if hidden && d.phase() is InFlight && d.retire_in_flight() {
    self.process(e, None)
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
  self.process(e, Some(item))
}

///|
/// The callback a menu command held by `e` runs: the app's for `menu_wid == 0`, else the
/// window's own.
fn SignalWindowGroup::menu_callback(
  self : SignalWindowGroup,
  e : Entry,
  menu_wid : UInt32,
) -> ((UInt64, UInt32) -> Unit)? {
  if menu_wid == 0U {
    self.on_app_menu
  } else {
    e.on_menu_command
  }
}

///|
/// A menu command runs as app code of `e` once every input ahead of it reached the bundle.
fn SignalWindowGroup::deliver_menu(
  self : SignalWindowGroup,
  e : Entry,
  menu_wid : UInt32,
  rev : UInt64,
  item : UInt32,
) -> Unit {
  guard self.menu_callback(e, menu_wid) is Some(_) else { return }
  if !e.held.is_empty() || !e.sig.quit_ready() {
    e.held.push(Command(MenuCommand(menu_wid, rev, item)))
    return
  }
  self.run_menu(e, menu_wid, rev, item)
}

///|
/// Hands on what `e` holds, up to a menu command that still waits.
fn SignalWindowGroup::drain_held(self : SignalWindowGroup, e : Entry) -> Unit {
  while !e.held.is_empty() && !e.closing {
    match e.held[0] {
      Command(MenuCommand(menu_wid, rev, item)) => {
        if !e.sig.quit_ready() {
          self.unblock_hidden(e)
        }
        guard !e.closing && e.sig.quit_ready() else { return }
        e.held.remove(0) |> ignore
        self.run_menu(e, menu_wid, rev, item)
      }
      item => {
        e.held.remove(0) |> ignore
        self.process(e, Some(item))
      }
    }
  }
}

///|
/// Where an application menu command runs: the primary window, else the first open one.
fn SignalWindowGroup::app_menu_window(self : SignalWindowGroup) -> Entry? {
  match self.primary_entry() {
    Some(e) => Some(e)
    None => self.entries.search_by(e => !e.closing).map(i => self.entries[i])
  }
}

///|
/// Whether a `CloseRequested` of `e` is the group's to decide: closing `e` would take another
/// window that asks before it closes.
fn SignalWindowGroup::close_takes_guarded(
  self : SignalWindowGroup,
  e : Entry,
) -> Bool {
  self.entries.any(x => {
    !x.closing && x.id != e.id && x.sig.has_close_guard() && self.takes(e, x)
  })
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
        Some(f) =>
          match self.app_menu_window() {
            Some(e) => self.deliver_menu(e, 0U, rev, menu_item)
            None => {
              f(rev, menu_item)
              self.sweep_all()
            }
          }
        None =>
          if self.primary_entry() is Some(e) {
            self.deliver_menu(e, e.id, rev, menu_item)
          }
      }
    Command(MenuCommand(wid, rev, menu_item)) =>
      if self.live(wid) is Some(e) {
        self.deliver_menu(e, wid, rev, menu_item)
      }
    Command(ToolbarAction(wid, _))
    | Command(FilesDropped(wid, _, _, _))
    | Command(TextDropped(wid, _, _, _)) =>
      if self.live(wid) is Some(e) {
        self.deliver(e, item)
      }
    Command(_) => ()
    AxAction(wid, _, ..) =>
      if self.live(wid) is Some(e) {
        self.deliver(e, item)
      }
    Events(wid, events) =>
      if self.live(wid) is Some(e) {
        self.route_events(e, events)
      }
  }
}

///|
/// A close that would take other guarded windows with it is not the window's own decision: the
/// events before it go to the window, the close becomes a group vote over every guarded window
/// it would take, and the events after it wait in the group behind the vote.
fn SignalWindowGroup::route_events(
  self : SignalWindowGroup,
  e : Entry,
  events : Array[@engine.HostEvent],
) -> Unit {
  let close = events.search_by(ev => ev is Signal(_, _, CloseRequested))
  guard close is Some(i) && self.close_takes_guarded(e) else {
    self.deliver(e, Events(e.id, events))
    return
  }
  if i > 0 {
    self.deliver(e, Events(e.id, events[:i].to_owned()))
  }
  guard !e.closing else { return }
  self.quit = Pending(0UL)
  self.scope = e.id
  if i + 1 < events.length() {
    self.queue.push(Events(e.id, events[i + 1:].to_owned()))
  }
  self.advance_quit()
}

///|
/// The group alone answers a quit request (MW-6). Another token while one is pending, accepted
/// or queued, or a stale one, goes straight back to the platform. A quit arriving during a
/// window-close vote waits behind the input ahead of it, in the group's queue, until that vote
/// ended; the group holds its token meanwhile (`queued_quit`).
fn SignalWindowGroup::request_app_quit(
  self : SignalWindowGroup,
  token : UInt64,
) -> Unit {
  guard token != 0UL else { return }
  match self.quit {
    Pending(t) | Accepted(t) if t != 0UL =>
      if token != t {
        (self.cancel_quit)(token)
      }
    Pending(_) =>
      if token == self.queued_quit {
        // Replayed behind a new window-close vote: it keeps its place.
        self.queue.push(Command(AppQuitRequested(token)))
      } else if self.queued_quit != 0UL || token <= self.last_quit {
        (self.cancel_quit)(token)
      } else {
        self.queued_quit = token
        self.queue.push(Command(AppQuitRequested(token)))
      }
    _ =>
      if token == self.queued_quit {
        // Its turn came: the queue behind it is the queue behind the new vote.
        self.queued_quit = 0UL
        self.take_quit(token)
      } else if token <= self.last_quit {
        (self.cancel_quit)(token)
      } else {
        self.take_quit(token)
      }
  }
}

///|
/// The group takes `token` as its quit request.
fn SignalWindowGroup::take_quit(
  self : SignalWindowGroup,
  token : UInt64,
) -> Unit {
  self.last_quit = token
  self.scope = 0U
  if self.stopped || self.live_count() == 0 {
    // The app is already closing every window.
    self.quit = Accepted(token)
    self.stopped = true
  } else {
    self.quit = Pending(token)
    self.advance_quit()
  }
}

///|
/// Whether a guarded window can answer now: nothing ahead of the decision waits.
fn ready(e : Entry) -> Bool {
  e.held.is_empty() && e.sig.quit_ready()
}

///|
/// Whether the pending request would close `x`, an open window. Every such window settles what
/// arrived before the request (its held commands, its host's queue, its frame in flight) before
/// the request is decided, guarded or not: closing it must not lose them.
fn SignalWindowGroup::in_scope(self : SignalWindowGroup, x : Entry) -> Bool {
  guard !x.closing else { return false }
  self.scope == 0U ||
  (match self.live(self.scope) {
    Some(e) => self.takes(e, x)
    None => false
  })
}

///|
/// Whether `x` is asked about the pending request: in scope, with a close guard.
fn SignalWindowGroup::votes(self : SignalWindowGroup, x : Entry) -> Bool {
  x.sig.has_close_guard() && self.in_scope(x)
}

///|
/// Ends the vote in progress without closing anything more: the items queued behind it replay
/// in order.
fn SignalWindowGroup::end_vote(self : SignalWindowGroup) -> Unit {
  self.quit = Idle
  self.scope = 0U
  let items = self.queue.copy()
  self.queue.clear()
  for item in items {
    self.route(item)
  }
}

///|
/// Decides the pending request once every window it would close is ready: each brings its
/// bundle up to date, then each voter still open is asked in order, all of them. All allow: an app quit closes the group,
/// a window close its window and what it takes. One refuses: an app quit's token goes back, and
/// the items queued behind the request replay.
fn SignalWindowGroup::advance_quit(self : SignalWindowGroup) -> Unit {
  guard self.quit is Pending(token) else { return }
  if self.scope != 0U && self.live(self.scope) is None {
    // The window being closed went another way; what it took went with it.
    self.end_vote()
    return
  }
  for e in self.entries.copy() {
    if self.in_scope(e) && !ready(e) {
      self.drain_held(e)
      if self.in_scope(e) && !ready(e) {
        self.unblock_hidden(e)
      }
    }
  }
  guard self.quit is Pending(t) && t == token else { return }
  guard self.entries.filter(e => self.in_scope(e)).all(ready) else { return }
  for e in self.entries.filter(e => self.in_scope(e)) {
    e.sig.prepare_decision() |> ignore
  }
  self.sweep_all()
  let mut allowed = true
  for e in self.entries.copy() {
    // A decision may close windows: each is asked only while it is still open.
    if self.votes(e) && !e.sig.exit_requested() {
      if !e.sig.ask_close() {
        allowed = false
      }
      self.sweep_all()
    }
  }
  if self.approval is Some(approve) {
    self.approval = None
    if approve(allowed) {
      self.accept_quit(0UL)
    } else {
      self.end_vote()
    }
    return
  }
  match (allowed, token) {
    (true, 0UL) => {
      if self.live(self.scope) is Some(e) {
        self.mark_closing(e)
      }
      self.end_vote()
    }
    (true, _) => self.accept_quit(token)
    (false, 0UL) => self.end_vote()
    (false, _) => {
      (self.cancel_quit)(token)
      self.end_vote()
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
  self.scope = 0U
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
/// happens. Items after a request being voted on wait in the group until it is decided.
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
/// Acknowledges a batch the run will not deliver, as it ends on an error. Its quit tokens go
/// back to the platform from `finish`, after the windows are torn down.
pub fn SignalWindowGroup::abandon(
  self : SignalWindowGroup,
  batch : @host.DispatchBatch,
  ack : (UInt64) -> Unit,
) -> Unit {
  defer ack(batch.max_barrier_serial)
  let held = match self.quit {
    Pending(t) | Accepted(t) => t
    Idle => 0UL
  }
  for item in batch.items {
    if item is Command(AppQuitRequested(t)) &&
      t != 0UL &&
      t != held &&
      t != self.queued_quit &&
      !self.orphans.contains(t) {
      self.orphans.push(t)
    }
  }
}

///|
/// Moves held menu commands and a pending vote on, after dispatch or a step settled frames.
pub fn SignalWindowGroup::advance(self : SignalWindowGroup) -> Unit {
  self.depth += 1
  defer {
    self.depth -= 1
  }
  for e in self.entries.copy() {
    self.drain_held(e)
  }
  self.advance_quit()
  self.sweep_all()
}

///|
/// While a vote is pending, only windows it would close that are not ready yet step: a ready one
/// keeps its frame so it stays ready.
fn SignalWindowGroup::may_step(self : SignalWindowGroup, e : Entry) -> Bool {
  match self.quit {
    Idle => !self.stopped
    Pending(_) => self.in_scope(e) && !ready(e)
    Accepted(_) => false
  }
}

///|
fn near_size(a : (Int32, Int32), b : (Int32, Int32)) -> Bool {
  (a.0 - b.0).abs() <= 1 && (a.1 - b.1).abs() <= 1
}

///|
fn SignalWindowGroup::content_limits(
  self : SignalWindowGroup,
  id : UInt32,
) -> (Float, Float, Float, Float) {
  let mgr = SignalWindowManager::{ group: self, }
  let st = mgr.state(id) catch {
    _ => return (1.0F, 1.0F, 1000000.0F, 1000000.0F)
  }
  let screens = mgr.displays() catch { _ => [] }
  let mut work = @nb.Rect::new(0, 0, 1000000, 1000000)
  if !screens.is_empty() {
    let mut best = screens[0]
    let mut area = -1.0F
    for d in screens {
      let overlap = match st.bounds.intersect(d.work) {
        Some(r) => r.w * r.h
        None => 0.0F
      }
      if overlap > area || (overlap == area && d.primary) {
        best = d
        area = overlap
      }
    }
    work = best.work
  }
  let scale = if st.pixel_scale > 0.0F { st.pixel_scale } else { 1.0F }
  let sw = (work.w / scale).max(1.0F)
  let sh = (work.h / scale).max(1.0F)
  let min_w = st.min.map(s => s.w).unwrap_or(1.0F).max(1.0F)
  let min_h = st.min.map(s => s.h).unwrap_or(1.0F).max(1.0F)
  let max_w = (match st.max {
    Some(s) => s.w.min(sw)
    None => sw
  }).max(min_w)
  let max_h = (match st.max {
    Some(s) => s.h.min(sh)
    None => sh
  }).max(min_h)
  (min_w, min_h, max_w, max_h)
}

///|
fn SignalWindowGroup::set_size_to_content(
  self : SignalWindowGroup,
  e : Entry,
  on : Bool,
) -> Unit {
  e.size_to_content = on
  e.auto_pending = None
  e.auto_last_req = None
  e.auto_settled = None
  if on {
    let (_, _, max_w, max_h) = self.content_limits(e.id)
    e.sig.set_content_bounds(Some((max_w, max_h)))
  } else {
    e.sig.set_content_bounds(None)
  }
}

///|
fn SignalWindowGroup::sync_content_size(
  self : SignalWindowGroup,
  e : Entry,
) -> Unit {
  guard e.size_to_content else { return }
  let mgr = SignalWindowManager::{ group: self, }
  let st = Some(mgr.state(e.id)) catch { _ => None }
  if st is Some(s) && (s.full_screen || s.minimized) {
    return
  }
  let (vw, vh) = e.sig.viewport_pt()
  let cur = ((vw + 0.5F).to_int(), (vh + 0.5F).to_int())
  let vp_seq = e.sig.viewport_seq()
  match e.auto_pending {
    Some((req, seq0)) =>
      if vp_seq != seq0 {
        e.auto_pending = None
        e.auto_last_req = Some(req)
        e.auto_settled = Some(cur)
      }
    None =>
      if e.auto_settled is Some(s) && !near_size(cur, s) {
        self.set_size_to_content(e, false)
        return
      }
  }
  let (min_w, min_h, max_w, max_h) = self.content_limits(e.id)
  e.sig.set_content_bounds(Some((max_w, max_h)))
  guard e.sig.measured_content() is Some((mw, mh)) else { return }
  let lo_w = min_w.ceil()
  let hi_w = max_w.floor().max(lo_w)
  let lo_h = min_h.ceil()
  let hi_h = max_h.floor().max(lo_h)
  let tw = mw.ceil().clamp(min=lo_w, max=hi_w).to_int().max(1)
  let th = mh.ceil().clamp(min=lo_h, max=hi_h).to_int().max(1)
  if e.auto_pending is Some((req, _)) && req == (tw, th) {
    return
  }
  if e.auto_pending is None &&
    (e.auto_last_req == Some((tw, th)) || near_size(cur, (tw, th))) {
    e.auto_settled = Some(cur)
    return
  }
  if self.window_port is Some(call) {
    let v = FixedArray::make(14, 0.0)
    v[0] = tw.to_double()
    v[1] = th.to_double()
    if call(e.id, 17, v, "") {
      e.auto_pending = Some(((tw, th), vp_seq))
    }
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
  if e.size_to_content {
    self.sync_content_size(e)
  }
  if e.after_step is Some(f) {
    f(e.sig)
  }
  (e.native.sync_chrome)()
  self.sweep_all()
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
  self.watchers.retain(refresh => refresh())
  for e in self.entries.copy() {
    guard !e.closing && self.may_step(e) else { continue }
    self.step_entry(e) catch {
      err => self.isolate(e, err)
    }
  }
}

///|
/// How long the loop may sleep: the shortest wait of the windows that step now, 8 ms while a
/// vote or a menu command waits for frames, -1 while held without a window.
pub fn SignalWindowGroup::wait_ms(self : SignalWindowGroup) -> Int32 {
  guard self.live_count() > 0 else {
    return if self.running() { -1 } else { 0 }
  }
  let pending = self.quit is Pending(_)
  let mut wait = if pending { 8 } else { -1 }
  for e in self.entries {
    // A window frozen for a vote has no work to wake for.
    guard !e.closing && (!pending || self.may_step(e)) else { continue }
    let w = if !e.held.is_empty() { 8 } else { e.sig.wait_ms() }
    if wait < 0 || w < wait {
      wait = w
    }
  }
  if wait < 0 {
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
/// off, shapes released, the native window destroyed, then `on_close_done`. A window the app
/// never got (its open failed) runs neither hook.
fn SignalWindowGroup::teardown(
  self : SignalWindowGroup,
  e : Entry,
  hooks~ : Bool = true,
) -> Unit {
  guard !e.torn_down else { return }
  e.torn_down = true
  e.closing = true
  if hooks && e.on_closing is Some(f) {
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
  if hooks && e.on_close_done is Some(f) {
    f()
  }
}

///|
/// Tears down every closed window, panels before their owners. Called inside dispatch, a step,
/// an open or a teardown, it waits for the next call outside them.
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
  if !self.stopped && self.entries.is_empty() && self.quit is Pending(t) {
    if self.approval is Some(_) {
      self.advance_quit()
    } else if t == 0UL {
      self.scope = 0U
      self.queue.clear()
      let queued = self.queued_quit
      self.queued_quit = 0UL
      if queued != 0UL {
        // A quit waited behind the vote: closing the last window left nothing to refuse it.
        self.last_quit = queued
        self.quit = Accepted(queued)
        self.stopped = true
      } else {
        self.quit = Idle
      }
    } else {
      // The app closed its last window while the quit waited: nothing refuses it any more. A
      // run ending on an error (`finish`) hands the token back instead.
      self.quit = Accepted(t)
      self.stopped = true
    }
  }
}

///|
/// Ends the run: closes and tears down every window, then gives quit tokens back (`cancel_quit`
/// while still pending, and those of abandoned batches) or honours the accepted one
/// (`confirm_quit`). The caller acknowledged its batch first and destroys its context after.
pub fn SignalWindowGroup::finish(self : SignalWindowGroup) -> Unit {
  self.stopped = true
  self.active = false
  for e in self.entries.copy() {
    self.mark_closing(e)
  }
  self.flush()
  self.watchers.clear()
  self.queue.clear()
  match self.quit {
    Pending(t) if t != 0UL => (self.cancel_quit)(t)
    Accepted(t) if t != 0UL => (self.confirm_quit)(t)
    _ => ()
  }
  if self.queued_quit != 0UL {
    (self.cancel_quit)(self.queued_quit)
    self.queued_quit = 0UL
  }
  for t in self.orphans {
    (self.cancel_quit)(t)
  }
  self.orphans.clear()
  if self.approval is Some(decide) {
    decide(false) |> ignore
  }
  self.approval = None
  for f in self.exits {
    f(self.completed)
  }
  self.exits.clear()
  self.quit = Idle
  self.scope = 0U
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
/// made, a window torn down exactly once and without its hooks. A host another open window
/// drives is refused before anything is made for it.
///
/// `on_close` is asked before a native close or an app quit closes the window (`SignalHost`);
/// a close that would take other guarded windows asks each of them. `on_menu_command` gets
/// `(rev, item)` of the window's menu commands as app code, after the input ahead of them.
/// `after_step` runs after each step, live resize included, and may only read (MW-3).
/// `on_closing` runs before teardown, `on_close_done` after the native window went. A `primary`
/// window takes every window with it when it closes, and its stall ends the run.
/// `extended_packets` sends the window extended packets from its first frame on, where the
/// window supports them (`SignalHost::enable_extended_packets`). A window whose platform lends
/// it surfaces does so without asking.
pub fn SignalWindowManager::open(
  self : SignalWindowManager,
  host : () -> @runtime_abi.RuntimeHost raise,
  title~ : String = "NativeBit",
  settings? : Array[WindowSetting],
  width~ : Int32 = 900,
  height~ : Int32 = 600,
  unified_titlebar~ : Bool = false,
  role~ : WindowRole = Peer,
  domain~ : WindowDomain = Shared,
  primary~ : Bool = false,
  activate~ : Bool = true,
  toolbar? : ToolbarSpec,
  on_close? : () -> Bool,
  on_menu_command? : (UInt64, UInt32) -> Unit,
  after_step? : (@signal_host.SignalHost) -> Unit,
  on_closing? : () -> Unit,
  on_close_done? : () -> Unit,
  extended_packets~ : Bool = false,
) -> UInt32 raise {
  let g = self.group
  guard g.in_turn() else { raise OutsideTurn }
  guard !g.stopped else { raise GroupStopped }
  @signal_host.validate_window_size(width, height)
  if role is AuxPanel(owner) && g.live(owner) is None {
    raise UnknownOwner(owner)
  }
  // Nothing this open runs may open, close or tear down windows, or start a turn.
  g.active = false
  g.depth += 1
  defer {
    g.depth -= 1
    g.active = true
  }
  let rt = host()
  let d = rt.driver()
  if d.window_serial() != 0UL {
    // Another open window drives this host; it stays with that window, untouched.
    raise @signal_host.DriverInUse
  }
  let native = g.create_native({
    host: rt,
    title,
    width,
    height,
    role,
    domain,
    toolbar,
  })
  let id = native.window_id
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
  if !activate &&
    !(g.window_port is Some(call) && call(id, 31, FixedArray::make(14, 0.0), "")) {
    rt.close() |> ignore
    (native.destroy)()
    raise WindowError::Unsupported
  }
  if unified_titlebar {
    native.port.set_unified_titlebar(true)
  }
  let mut fit_content = false
  if settings is Some(options) {
    errdefer {
      rt.close() |> ignore
      (native.destroy)()
    }
    for option in options {
      if option is SizeToContent(on) {
        guard g.window_port is Some(_) else { raise WindowError::Unsupported }
        fit_content = on
      } else if !(option is (Minimized(_) | FullScreen(_) | Zoomed(_))) {
        self.apply(id, option)
      }
    }
    (native.show)()
    for option in options {
      if option is (Minimized(_) | FullScreen(_) | Zoomed(_)) {
        self.apply(id, option)
      }
    }
  } else {
    (native.show)()
  }
  let (width_pt, height_pt, scale) = (native.metrics)()
  let sig = @signal_host.SignalHost::new(
    rt,
    native.port,
    unified_titlebar~,
    width_pt~,
    height_pt~,
    scale~,
    on_close?,
    cancel_quit=g.cancel_quit,
    on_toolbar_action?=native.toolbar_action,
  )
  // Before the first step, which mounts and submits: an ext-only first frame would otherwise be
  // refused as unsupported.
  if extended_packets {
    sig.enable_extended_packets() |> ignore
  }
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
    regions: [],
    held: [],
    closing: false,
    torn_down: false,
    size_to_content: false,
    auto_pending: None,
    auto_last_req: None,
    auto_settled: None,
  }
  if fit_content {
    g.set_size_to_content(entry, true)
  }
  g.entries.push(entry)
  g.highest = id
  let first = try g.step_entry(entry) catch {
    err => Some(err)
  } noraise {
    _ => None
  }
  if first is Some(err) {
    g.entries = g.entries.filter(e => e.id != id)
    g.teardown(entry, hooks=false)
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
  guard self.group.in_turn() && self.group.live(id) is Some(e) else {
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
  guard g.in_turn() else { return false }
  if g.approval is Some(decide) {
    decide(false) |> ignore
  }
  g.approval = None
  match g.quit {
    Pending(t) if t != 0UL => g.accept_quit(t)
    Pending(_) =>
      // A window-close vote has no token: the group just closes, honouring a quit waiting
      // behind it.
      if g.queued_quit != 0UL {
        let queued = g.queued_quit
        g.queued_quit = 0UL
        g.last_quit = queued
        g.accept_quit(queued)
      } else {
        g.quit = Idle
        g.scope = 0U
        g.queue.clear()
        g.stop()
      }
    _ => g.stop()
  }
  true
}
