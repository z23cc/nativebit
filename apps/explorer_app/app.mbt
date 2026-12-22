///|
pub let contract_version : String = "signal-explorer@1"

///|
/// Explorer in a Signal window: four pages over the same reducer as before.
/// `update` stays pure; the store reads the list cursor in before each update
/// and carries out what the new state asks for afterwards (scrolling the
/// cursor row into view, clipboard writes, opening or closing the menu).
pub struct Explorer {
  priv host : @runtime_abi.RuntimeHost
  priv initial : State
  priv now_ms : (() -> Double)?
  priv attach : ((Explorer) -> Unit)?
  priv mut store : Store?
}

///|
priv struct Store {
  owner : @signal.Scope
  ui : @widgets.Ui
  work : @signal_work.FrameWork
  state : @signal.Signal[State]
  /// The table's cursor and selection: one record, owned here so it outlives
  /// the table mounts. The reducer's `cursor` mirrors it.
  cursor : @signal.Signal[Int32]
  menu : @signal.Signal[@widgets.MenuModel]
  viewport : @signal.Signal[(Float, Float)]
  /// Messages sent while an update runs (a synchronous clipboard verdict).
  queue : Array[Msg]
  mut busy : Bool
  /// The highest clipboard request handed to the host.
  mut issued : UInt64
  /// The mounted table body, if the page shows one.
  mut table : @signal.VirtualListHandle?
  /// Run after every update, in the same input, before the next message.
  watchers : Array[() -> Unit]
}

///|
/// Runs `f` after every update, as part of the input that caused it, so an
/// adapter can answer a request before any later input sees the state (a
/// window's file reader starts its batch before the next key). Messages it
/// sends are applied in turn. `false` before the mount.
pub fn Explorer::on_update(self : Explorer, f : () -> Unit) -> Bool {
  guard self.store is Some(st) else { return false }
  st.watchers.push(f)
  st.owner.on_cleanup(() => {
    if st.watchers.search_by(w => physical_equal(w, f)) is Some(i) {
      st.watchers.remove(i) |> ignore
    }
  })
  true
}

///|
/// The mounted table body; `None` on Settings, Recent or an empty result.
pub fn Explorer::table(self : Explorer) -> @signal.VirtualListHandle? {
  match self.store {
    Some(st) => st.table
    None => None
  }
}

///|
/// A window-ready Explorer: the host mounts it on its first step. `initial`
/// replaces the sample workspace (the desktop entry restores preferences and
/// starts command-line imports through it); `now_ms` lets each task step
/// run several slices within its time budget; `attach` runs once mounted.
pub fn Explorer::load(
  platform~ : String,
  width~ : Float = 1100.0,
  height~ : Float = 740.0,
  initial? : State,
  now_ms? : () -> Double,
  attach? : (Explorer) -> Unit,
) -> Explorer raise {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(
      @signal.Graph::new(),
      viewport_w=width,
      viewport_h=height,
    ),
    // The context menu stacks above the page.
    @runtime_abi.HostConfig::new(contract_version~, platform~, mount_root=(
      d,
      owner,
      key,
      layout,
    ) => d.mount_layered_root_in(owner, key, layout~)),
  )
  let app : Explorer = {
    host,
    initial: initial.unwrap_or_else(initial_state),
    now_ms,
    attach,
    store: None,
  }
  let rc = host.load_static(app)
  guard rc == 0 else { fail("explorer: load failed with \{rc}") }
  app
}

///|
pub fn Explorer::host(self : Explorer) -> @runtime_abi.RuntimeHost {
  self.host
}

///|
pub fn Explorer::driver(self : Explorer) -> @signal.SceneDriver {
  self.host.driver()
}

///|
/// The current state; `initial` before the mount. Inside an effect or a
/// readiness check this read subscribes to every change.
pub fn Explorer::state(self : Explorer) -> State {
  match self.store {
    Some(st) => st.state.get()
    None => self.initial
  }
}

///|
/// The scope the page lives in; `None` before the mount.
pub fn Explorer::owner(self : Explorer) -> @signal.Scope? {
  self.store.map(st => st.owner)
}

///|
/// Applies `msg` as application code. Call it from a driver callback (an
/// action, a dialog result, a frame step); `false` before the mount.
pub fn Explorer::send(self : Explorer, msg : Msg) -> Bool {
  guard self.store is Some(st) else { return false }
  self.dispatch(st, msg)
  true
}

///|
/// Whether an update is being applied now: a message sent meanwhile waits
/// for it, and the watchers run again once that message is applied.
pub fn Explorer::updating(self : Explorer) -> Bool {
  match self.store {
    Some(st) => st.busy
    None => false
  }
}

///|
/// One step per displayed frame while `ready()` holds, for adapters that
/// poll outside work (the desktop file reader). `false` before the mount.
pub fn Explorer::on_frame(
  self : Explorer,
  ready : () -> Bool,
  step : () -> Unit,
) -> Bool {
  guard self.store is Some(st) else { return false }
  st.work.on_frame(st.owner, ready, step)
}

///|
/// The table cursor's display row, `-1` with no rows.
pub fn Explorer::cursor(self : Explorer) -> Int32 {
  match self.store {
    Some(st) =>
      @signal.normalize_list_cursor(
        st.cursor.peek(),
        st.state.peek().rows.length(),
      )
    None => -1
  }
}

///|
pub fn Explorer::menu_open(self : Explorer) -> Bool {
  match self.store {
    Some(st) => st.menu.peek().is_open()
    None => false
  }
}

///|
fn Explorer::dispatch(self : Explorer, st : Store, msg : Msg) -> Unit {
  st.queue.push(msg)
  if st.busy {
    return
  }
  st.busy = true
  while !st.queue.is_empty() {
    let next = st.queue.remove(0)
    let before = st.state.peek()
    let rows = before.rows.length()
    let cursor = @signal.normalize_list_cursor(st.cursor.peek(), rows)
    let synced = if cursor >= 0 && cursor != before.cursor {
      // The keyboard moved the cursor since the last update.
      let key = Some(row_key(before, cursor))
      {
        ..before,
        cursor,
        grid: { ..before.grid, active_key: key, selected_key: key, },
      }
    } else {
      before
    }
    let after = match self.now_ms {
      Some(clock) => timed_update(synced, next, clock)
      None => update(synced, next)
    }
    st.state.set(after)
    self.apply(st, synced, after)
    for watch in st.watchers.copy() {
      watch()
    }
  }
  st.busy = false
}

///|
/// Carries out what an update asked for.
fn Explorer::apply(
  self : Explorer,
  st : Store,
  before : State,
  after : State,
) -> Unit {
  if after.cursor != st.cursor.peek() || after.jump != before.jump {
    // A write, even of the same row, scrolls it into view (rule D2).
    st.cursor.set(after.cursor)
  }
  if after.menu_close != before.menu_close {
    st.menu.set_if_changed(@widgets.MenuModel::closed()) |> ignore
  }
  if after.menu_open != before.menu_open {
    let (model, _) = @widgets.menu_update(
      @widgets.MenuModel::closed(),
      Open(context_menu_id),
      menu_items,
    )
    st.menu.set(model)
  }
  for request in after.pending {
    let (id, text) = request
    if id > st.issued {
      st.issued = id
      let sent = st.work.copy(st.owner, text, result => {
        self.dispatch(st, Ack(id, result))
      })
      if !sent {
        self.dispatch(st, Ack(id, Unavailable))
      }
    }
  }
}

///|
fn Explorer::mount(
  self : Explorer,
  owner : @signal.Scope,
  root : @signal.NodeHandle,
) -> Bool {
  let d = self.host.driver()
  guard @signal_work.FrameWork::install(d) is Some(work) else { return false }
  let s0 = self.initial
  let ui = @widgets.Ui::new(
    d,
    owner,
    palette=palette(s0.dark),
    metrics=explorer_metrics,
  )
  let st : Store = {
    owner,
    ui,
    work,
    state: owner.signal(s0),
    cursor: owner.signal(s0.cursor),
    menu: owner.signal(@widgets.MenuModel::closed()),
    viewport: owner.signal(d.viewport()),
    queue: [],
    busy: false,
    issued: s0.last_id,
    table: None,
    watchers: [],
  }
  self.store = Some(st)
  owner.effect(() => ui.set_palette(palette(st.state.get().dark)))
  // The keyboard and pointer write the cursor directly; the reducer hears of
  // it like the Elm grid's SetActive, which also clears copy feedback.
  owner.effect(() => {
    let raw = st.cursor.get()
    owner
    .graph()
    .untrack(() => {
      let s = st.state.peek()
      let row = @signal.normalize_list_cursor(raw, s.rows.length())
      if row >= 0 && row != s.cursor {
        self.dispatch(st, Table(SetActive(row)))
      }
    })
  })
  // Without a clock each frame step processes one fixed unit of work.
  work.on_frame(owner, () => frame_task(st.state.get()) is Some(_), () => {
    if frame_task(st.state.peek()) is Some(msg) {
      self.dispatch(st, msg)
    }
  })
  |> ignore
  build_page(self, st, root)
  if self.attach is Some(f) {
    f(self)
  }
  true
}

///|
impl @runtime_abi.BundlePort for Explorer with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Explorer with fn mount(self, _, _) {
  guard self.host.driver().root() is Some(root) else { return -1 }
  if self.mount(root.scope(), root) {
    0
  } else {
    -1
  }
}

///|
impl @runtime_abi.BundlePort for Explorer with fn dispatch(_, _, _, _) {
  0
}

///|
/// Each frame reads the window size; only a change relays out the page.
impl @runtime_abi.BundlePort for Explorer with fn flush(self) {
  if self.store is Some(st) {
    st.viewport.set_if_changed(self.host.driver().viewport()) |> ignore
  }
  0
}

///|
impl @runtime_abi.BundlePort for Explorer with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Explorer with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for Explorer with fn close(_) {
  0
}
