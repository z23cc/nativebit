///|
/// The fine-grained desktop host loop: a `@signal.SceneDriver` and a
/// `@runtime_abi.RuntimeHost` behind one native window. Each platform supplies
/// the window as a `SignalWindowPort` (`platform/macos`, `platform/windows/signal`)
/// and its own `run_signal`; the whole event and frame path also runs headless
/// against a recorder.

///|
/// What `SignalHost` needs from a window.
pub(open) trait SignalWindowPort {
  fn submit(Self, FixedArray[Byte]) -> @engine.SubmitResult
  fn sync_ime_model(
    Self,
    Bool,
    UInt32,
    UInt64,
    String,
    Int32,
    Int32,
    Int32,
    Int32,
  ) -> Unit
  fn sync_ime_geometry(Self, UInt32, Int32, @nb.Rect) -> Unit
  fn discard_ime(Self, UInt32) -> Unit
  fn write_clipboard(Self, String) -> Unit
  fn request_copy(Self, String, (@signal.ClipboardResult) -> Unit) -> Unit = _
  /// The system clipboard's text, read synchronously for primary-mod `V`.
  fn read_clipboard(Self) -> String
  /// Puts text and its HTML there as one. Without it only the text goes.
  fn write_clip(Self, @signal.Clip) -> Unit = _
  /// The text there and its HTML as one read, for a field that takes both. Without it only the text
  /// comes.
  fn read_clip(Self) -> @signal.Clip = _
  fn read_clip_data(Self) -> @signal.ClipData? = _
  fn transfer(Self, Int32, Bytes, String, String) -> Int32 = _
  fn drag_picker(Self) -> ((Int32, Float, Float) -> (
    Int32,
    UInt32,
    Float,
    Float,
  ))? = _
  /// Whether an assistive client is reading the window's AX tree. A query
  /// with no side effect.
  fn ax_active(Self) -> Bool
  /// Lets the window expire an AX client gone quiet; `true` when it just
  /// dropped its AX cache, which must then be published again in full.
  fn ax_expire(Self, UInt64) -> Bool
  /// Replaces the window's AX tree with an NBAX v7 packet stamped `rev`;
  /// `false` when the window refused it.
  fn publish_ax(Self, FixedArray[Byte], UInt32) -> Bool
  fn encode_ax(Self, @signal.SceneDriver, UInt32, Bool) -> FixedArray[Byte]? = _
  /// The monotonic clock AX publishing is paced by.
  fn now_ns(Self) -> UInt64
  /// The id the window's dispatch ledger stamps on its commands; `0` for none.
  fn window_id(Self) -> UInt32 = _
  /// Accept or refuse files dropped on the window.
  fn set_file_drop(Self, Bool) -> Unit = _
  fn set_file_hover(Self, ((Float, Float, String) -> Bool)?) -> Unit = _
  /// Whether the window takes extended packets (`submit_ext`).
  fn supports_ext(Self) -> Bool = _
  /// Submits an extended packet: the base NBFP bytes, the sidecar, the capabilities it needs
  /// and the metrics generation it was encoded against.
  fn submit_ext(Self, FixedArray[Byte], FixedArray[Byte], UInt32, UInt32) -> @engine.SubmitResult = _
  /// The generation of the window's text metrics, which an extended packet is encoded against.
  fn metrics_gen(Self) -> UInt32 = _
  /// Sets the logical mouse cursor shape on this window.
  fn set_cursor(Self, @host.CursorKind) -> Unit = _
  fn minimize_window(Self) -> Bool = _
  fn toggle_maximize_window(Self) -> Bool = _
  fn close_window(Self) -> Bool = _
  fn draws_window_controls(Self) -> Bool = _
  fn window_maximized(Self) -> Bool = _
  fn set_window_controls(Self, UInt32, Array[(@signal.WindowControl, @nb.Rect)]) -> Unit = _
  fn set_resize_regions(Self, UInt32, Array[(@signal.ResizeEdge, @nb.Rect)]) -> Unit = _
  fn titlebar_insets(Self) -> @signal.TitlebarInsets = _
  fn set_unified_titlebar(Self, Bool) -> Unit = _
  /// Publishes versioned titlebar drag rectangles in flipped view `pt`, carrying `metrics_gen`.
  fn set_drag_rects(Self, UInt32, Array[@nb.Rect]) -> Unit = _
  /// Installs or updates the window's native menu bar from encoded `NBMN` bytes and `revision`.
  fn set_menu(Self, FixedArray[Byte], UInt64) -> Bool = _
  /// Presents a native context popup menu from encoded `NBMN` bytes at `(x_pt, y_pt)`,
  /// suppressing late Secondary `Up` for `trigger_seq_id`.
  fn popup_context_menu(Self, FixedArray[Byte], UInt32, Float, Float) -> Bool = _
}

///|
impl SignalWindowPort with fn encode_ax(_, driver, rev, baseline) {
  driver.encode_ax_publish_packet_v7(rev, baseline~).map(p => p.bytes)
}

///|
impl SignalWindowPort with fn supports_ext(_) {
  false
}

///|
impl SignalWindowPort with fn submit_ext(_, _, _, _, _) {
  UnsupportedFeature
}

///|
impl SignalWindowPort with fn write_clip(self, clip) {
  self.write_clipboard(clip.text)
}

///|
impl SignalWindowPort with fn read_clip(self) {
  @signal.Clip::text(self.read_clipboard())
}

///|
impl SignalWindowPort with fn read_clip_data(_) {
  None
}

///|
impl SignalWindowPort with fn transfer(_, _, _, _, _) {
  -1
}

///|
impl SignalWindowPort with fn drag_picker(_) {
  None
}

///|
impl SignalWindowPort with fn metrics_gen(_) {
  0U
}

///|
impl SignalWindowPort with fn set_cursor(_, _) {
  ()
}

///|
impl SignalWindowPort with fn set_unified_titlebar(_, _) {
  ()
}

///|
impl SignalWindowPort with fn minimize_window(_) {
  false
}

///|
impl SignalWindowPort with fn toggle_maximize_window(_) {
  false
}

///|
impl SignalWindowPort with fn close_window(_) {
  false
}

///|
impl SignalWindowPort with fn draws_window_controls(_) {
  false
}

///|
impl SignalWindowPort with fn window_maximized(_) {
  false
}

///|
impl SignalWindowPort with fn set_window_controls(_, _, _) {
  ()
}

///|
impl SignalWindowPort with fn set_resize_regions(_, _, _) {
  ()
}

///|
impl SignalWindowPort with fn titlebar_insets(_) {
  { height: 0.0, safe_left: 0.0, safe_right: 0.0, }
}

///|
impl SignalWindowPort with fn set_drag_rects(_, _, _) {
  ()
}

///|
impl SignalWindowPort with fn set_menu(_, _, _) {
  false
}

///|
impl SignalWindowPort with fn popup_context_menu(_, _, _, _, _) {
  false
}

///|
impl SignalWindowPort with fn request_copy(_, _, done) {
  done(Unavailable)
}

///|
impl SignalWindowPort with fn window_id(_) {
  0U
}

///|
impl SignalWindowPort with fn set_file_drop(_, _) {
  ()
}

///|
impl SignalWindowPort with fn set_file_hover(_, _) {
  ()
}

///|
struct SignalHost {
  host : @runtime_abi.RuntimeHost
  window : &SignalWindowPort
  mut in_step : Bool
  mut exit_requested : Bool
  /// A window signal (resize, expose) that owes a frame the driver cannot
  /// see yet.
  mut window_dirty : Bool
  /// The error of a failed `mount`, so a broken bundle is not remounted on
  /// every step.
  mut mount_error : Int32
  /// The last error a `dispatch` returned, `0` when none has.
  mut dispatch_error : Int32
  mut accepted_frames : Int32
  mut discards : Int32
  mut last_ime : @signal.ImeModel?
  /// What the window was last told besides the model: `(active, session, confirmed edit)`.
  mut last_ime_sync : (Bool, UInt32, UInt64)?
  /// How the driver reads this host's key sessions.
  keys : @signal.KeySource
  /// The dispatch batch `handle_events` is feeding, numbered from `1`.
  mut batch : UInt64
  mut vw : Float
  mut vh : Float
  mut scale : Float
  /// The last flush was refused: the host's own frame demand cannot be met
  /// until new input or a window signal arrives, so it stops pacing the loop.
  mut refused : Bool
  /// The `AppQuitRequested` token seen, `0` for none.
  mut quit_token : UInt64
  /// Revision stamped on the last NBAX packet sent to the window.
  mut ax_rev : UInt32
  /// Whether the window holds a tree published since its client arrived,
  /// and what that tree was built from.
  mut ax_synced : Bool
  mut ax_synced_revision : Int32
  mut ax_synced_frame : UInt32
  mut ax_synced_focus : UInt64
  mut ax_last_push_ns : UInt64
  /// No publish before this, after a refusal or an unencodable tree.
  mut ax_not_before_ns : UInt64
  mut ax_publishes : Int32
  mut ax_refusals : Int32
  /// What the window was last told about file drops.
  mut file_drop : Bool
  /// The driver's window session this host opened (`SceneDriver::attach_window`).
  files : UInt64
  /// Consecutive submits the window did not accept, and the last answer among them.
  mut unaccepted : Int32
  mut last_unaccepted : @engine.SubmitResult
  /// The drawable size generation and earliest time of the next resubmit (`step_paced`).
  mut attempt_generation : UInt32
  mut retry_not_before_ns : UInt64
  /// Asked before a window close or an app quit ends the run; `false` keeps the window open.
  on_close : (() -> Bool)?
  /// Hands a quit request `on_close` refused back to the platform.
  cancel_quit : ((UInt64) -> Unit)?
  /// Gets the index of a native toolbar item pressed in this window.
  on_toolbar_action : ((UInt32) -> Unit)?
  /// Gets `(window_id, revision, item_id)` of a native menu command routed to this window.
  on_menu_command : ((UInt32, UInt64, UInt32) -> Unit)?
  /// Last menu snapshot revision accepted by `window.set_menu`.
  mut last_menu_revision : UInt64
  /// The app's own cursor (`SignalHost::set_cursor`), for where nothing under the pointer has one.
  mut app_cursor : @host.CursorKind?
  /// The one last pushed to `window.set_cursor`.
  mut shown_cursor : @host.CursorKind?
  unified_titlebar : Bool
  mut published_controls : (UInt32, Array[(@signal.WindowControl, @nb.Rect)])?
  mut published_resize : (UInt32, Array[(@signal.ResizeEdge, @nb.Rect)])?
  mut published_drag : (UInt32, Array[@nb.Rect])?
  /// Window `metrics_gen` observed on the last same-generation `Accepted` frame.
  mut accepted_metrics_gen : UInt32
  /// Window `metrics_gen` frozen when the current in-flight frame was first staged.
  mut staged_metrics_gen : UInt32?
  /// Input not applied yet, in arrival order: from the first app decision that waits for the
  /// input ahead of it (`decision_ready`) to the newest item.
  pending : Array[Pending]
  /// `shutdown` ran.
  mut shut_down : Bool
  mut backdrop : ((Float, Float, Bool) -> Unit)?
  /// Staged extended packets go to `submit_ext` (`enable_extended_packets`).
  mut ext_packets : Bool
  mut viewport_seq : UInt32
}

///|
/// One entry of `SignalHost::pending`.
priv enum Pending {
  Hover(Float, Float, String)
  Item(@host.DispatchItem)
  /// The rest of an `Events` item, from the close request that stopped it: no new input batch.
  Rest(Array[@engine.HostEvent])
}

///|
/// Consecutive submits without an `Accepted` before a desktop run gives up (`check_stall`).
const MAX_UNACCEPTED_SUBMITS : Int32 = 120

///|
/// Publishes at most every 100 ms; a new client or a focus move goes out at
/// once.
const AX_THROTTLE_NS : UInt64 = 100_000_000UL

///|
const AX_REFUSAL_BACKOFF_NS : UInt64 = 500_000_000UL

///|
/// Wraps a configured host and a window. The caller loads the bundle through
/// `host()`; the first `step` mounts it if that has not happened yet. `keys`
/// says how the driver reads the IME sessions keys quote: a desktop window's,
/// or a replay script's. A driver with a `@signal.SurfaceHost` attached sends
/// its window extended packets, as `enable_extended_packets` does.
///
/// Without `on_close` a `CloseRequested` or an `AppQuitRequested` ends the run at once. With it,
/// the app is asked first, as app code: `false` keeps the window open, and a refused quit request
/// goes straight to `cancel_quit` so the platform can issue the next one; a host whose quit
/// requests carry tokens must pass `cancel_quit` with `on_close`. The app ends the run later with
/// `request_exit`. `on_toolbar_action` gets the item index of a `ToolbarAction` this window sent.
///
/// Both run after every input ahead of them (rule H): the keys and pointer events the driver
/// applied, and the actions they produced, already dispatched to the bundle. While earlier input
/// still waits for a frame in flight, the decision and everything after it wait in arrival order;
/// `step` takes them up once the frame settled. After an accepted close nothing else runs.
pub fn SignalHost::new(
  host : @runtime_abi.RuntimeHost,
  window : &SignalWindowPort,
  unified_titlebar~ : Bool = false,
  width_pt~ : Float = 900.0,
  height_pt~ : Float = 600.0,
  scale~ : Float = 1.0,
  keys~ : @signal.KeySource = Window,
  on_close? : () -> Bool,
  cancel_quit? : (UInt64) -> Unit,
  on_toolbar_action? : (UInt32) -> Unit,
  on_menu_command? : (UInt32, UInt64, UInt32) -> Unit,
) -> SignalHost {
  host
  .driver()
  .set_clipboard_reader(
    Some(() => window.read_clipboard()),
    rich=() => window.read_clip(),
    data=() => window.read_clip_data(),
  )
  // The window's file events live in its own session (rule K). A driver drives one window at
  // a time: `bind_window` before the window shows reports a second one as an error.
  let files = match host.driver().attach_window(window.window_id()) {
    Some(serial) => serial
    None => abort("SignalHost: the driver already drives another open window")
  }
  host
  .driver()
  .set_window_action(
    Some(kind => {
      match kind {
        Minimize => window.minimize_window()
        Maximize => window.toggle_maximize_window()
        Close => window.close_window()
      }
    }),
  )
  host
  .driver()
  .set_draws_window_controls(unified_titlebar && window.draws_window_controls())
  host.driver().set_window_maximized(window.window_maximized())
  if unified_titlebar {
    window.set_unified_titlebar(true)
    update_titlebar(host.driver(), window)
  }
  host
  .driver()
  .set_clipboard_writer(Some((text, done) => window.request_copy(text, done)))
  host
  .driver()
  .set_data_writer(
    Some((png, paths, text, done) => {
      done(
        match window.transfer(0, png, paths, text) {
          1 => Done
          0 => Denied
          -1 => Unsupported
          _ => Invalid
        },
      )
    }),
  )
  host
  .driver()
  .set_drag_writer(Some((k, p, f, s) => window.transfer(k, p, f, s)))
  host.driver().set_drag_picker(window.drag_picker())
  {
    host,
    window,
    in_step: false,
    exit_requested: false,
    window_dirty: true,
    mount_error: 0,
    dispatch_error: 0,
    accepted_frames: 0,
    discards: 0,
    last_ime: None,
    last_ime_sync: None,
    keys,
    batch: 0UL,
    vw: width_pt,
    vh: height_pt,
    scale,
    refused: false,
    quit_token: 0UL,
    ax_rev: 0U,
    ax_synced: false,
    ax_synced_revision: 0,
    ax_synced_frame: 0U,
    ax_synced_focus: 0UL,
    ax_last_push_ns: 0UL,
    ax_not_before_ns: 0UL,
    ax_publishes: 0,
    ax_refusals: 0,
    file_drop: false,
    files,
    unaccepted: 0,
    last_unaccepted: Retry,
    attempt_generation: 0U,
    retry_not_before_ns: 0UL,
    on_close,
    cancel_quit,
    on_toolbar_action,
    on_menu_command,
    last_menu_revision: 0UL,
    app_cursor: None,
    shown_cursor: None,
    unified_titlebar,
    published_controls: None,
    published_resize: None,
    published_drag: None,
    accepted_metrics_gen: 0U,
    staged_metrics_gen: None,
    pending: [],
    shut_down: false,
    backdrop: None,
    // Before the first step, which may already show a picture.
    ext_packets: window.supports_ext() &&
    host.driver().surface_host() is Some(_),
    viewport_seq: 0U,
  }
}

///|
/// The `AppQuitRequested` token that ended the run, `0` for none.
pub fn SignalHost::quit_token(self : SignalHost) -> UInt64 {
  self.quit_token
}

///|
pub fn SignalHost::host(self : SignalHost) -> @runtime_abi.RuntimeHost {
  self.host
}

///|
pub fn SignalHost::exit_requested(self : SignalHost) -> Bool {
  self.exit_requested
}

///|
/// Ends the run: the loop stops after the current turn and `shutdown` runs as for a close.
pub fn SignalHost::request_exit(self : SignalHost) -> Unit {
  self.exit_requested = true
}

///|
/// Whether an app callback may run now, after all input ahead of it: nothing waits for a frame
/// in flight. Then it brings the bundle up to date with that input first: commands, the actions
/// the input produced (form edits included) and the platform actions they left.
fn SignalHost::decision_ready(self : SignalHost) -> Bool {
  let d = self.host.driver()
  if d.graph().is_write_gate_closed() || d.pending_input() > 0 {
    return false
  }
  self.bring_up_to_date() |> ignore
  true
}

///|
/// Commands, then the actions input produced, then the platform actions they left. Returns the
/// `dispatch` error, `0` when none.
fn SignalHost::bring_up_to_date(self : SignalHost) -> Int32 {
  self.host.driver().flush_commands() |> ignore
  let rc = self.host.dispatch_pending()
  if rc < 0 {
    self.dispatch_error = rc
  }
  self.apply_platform_actions()
  if rc < 0 {
    rc
  } else {
    0
  }
}

///|
/// Whether this window asks the app before it closes (`on_close`). A window group polls only such
/// windows before an app quit.
pub fn SignalHost::has_close_guard(self : SignalHost) -> Bool {
  self.on_close is Some(_)
}

///|
/// Whether an app decision could be made now, with no side effect: no frame in flight, no input
/// waiting for one, and nothing queued in this host ahead of it.
pub fn SignalHost::quit_ready(self : SignalHost) -> Bool {
  let d = self.host.driver()
  !d.graph().is_write_gate_closed() &&
  d.pending_input() == 0 &&
  self.pending.is_empty()
}

///|
/// Brings the bundle up to date before a group asks this window about a quit, as a close
/// decision does (`SignalHost::new`): commands, the actions input produced (form edits included)
/// and the platform actions they left. Returns the `dispatch` error, `0` when none, and
/// `@runtime_abi.ERR_WRITE_GATE_CLOSED` without doing anything unless `quit_ready`.
pub fn SignalHost::prepare_decision(self : SignalHost) -> Int32 {
  guard self.quit_ready() else { return @runtime_abi.ERR_WRITE_GATE_CLOSED }
  self.bring_up_to_date()
}

///|
/// Asks `on_close` whether this window may close, as app code; `true` without one. It only
/// answers: ending the run is the group's call (`request_exit`), once every window agreed.
pub fn SignalHost::ask_close(self : SignalHost) -> Bool {
  self.allow_close()
}

///|
/// The answer to the last submit the window did not accept, `None` while the last one was
/// accepted (`unaccepted_submits` is `0`).
pub fn SignalHost::last_unaccepted(self : SignalHost) -> @engine.SubmitResult? {
  if self.unaccepted > 0 {
    Some(self.last_unaccepted)
  } else {
    None
  }
}

///|
/// Sends staged extended packets (`SceneDriver::staged_ext_packet`) to `submit_ext`. `false`, and
/// nothing changes, when the window takes none: a sidecar is never dropped to send the base alone.
pub fn SignalHost::enable_extended_packets(self : SignalHost) -> Bool {
  guard self.window.supports_ext() else { return false }
  self.ext_packets = true
  true
}

///|
/// Synchronize native backdrops with a submitted frame, undoing placement on refusal.
pub fn SignalHost::set_backdrop_sync(
  self : SignalHost,
  sync : ((Float, Float, Bool) -> Unit)?,
) -> Unit {
  self.backdrop = sync
}

///|
/// Submits the staged packet. A `Retry` resend sends the same frozen packet: the driver keeps it
/// until the frame settles.
fn SignalHost::submit(
  self : SignalHost,
  bytes : FixedArray[Byte],
) -> @engine.SubmitResult {
  let prior_stage = @signal.turn_stage(Submit)
  defer @signal.turn_stage(prior_stage) |> ignore
  if self.backdrop is Some(sync) {
    sync(self.vw, self.vh, false)
  }
  let result = match self.host.driver().staged_ext_packet() {
    Some({ sidecar: Some(sidecar), base, required_caps, metrics_gen, }) =>
      // A sidecar is never dropped to send the base alone: without extended
      // packets the frame is refused as the window would refuse it.
      if self.ext_packets {
        self.window.submit_ext(base, sidecar, required_caps, metrics_gen)
      } else {
        UnsupportedFeature
      }
    _ => self.window.submit(bytes)
  }
  if !(result is Accepted) && self.backdrop is Some(sync) {
    sync(self.vw, self.vh, true)
  }
  result
}

///|
pub fn SignalHost::set_content_bounds(
  self : SignalHost,
  bounds : (Float, Float)?,
) -> Unit {
  self.host.driver().scene().set_content_cap(bounds)
}

///|
pub fn SignalHost::measured_content(self : SignalHost) -> (Float, Float)? {
  self.host.driver().scene().content_size()
}

///|
pub fn SignalHost::viewport_pt(self : SignalHost) -> (Float, Float) {
  (self.vw, self.vh)
}

///|
pub fn SignalHost::viewport_seq(self : SignalHost) -> UInt32 {
  self.viewport_seq
}

///|
/// Sets the cursor the window has where nothing under the pointer asks for one of its own
/// (`SceneDriver::bind_cursor`, a text field, an inline link).
pub fn SignalHost::set_cursor(
  self : SignalHost,
  cursor : @host.CursorKind,
) -> Unit {
  self.app_cursor = Some(cursor)
  self.sync_cursor()
}

///|
/// Shows the cursor of what is under the pointer, or the app's own.
fn SignalHost::sync_cursor(self : SignalHost) -> Unit {
  let cursor = match self.host.driver().cursor() {
    Some(c) => c
    None =>
      match self.app_cursor {
        Some(c) => c
        None => {
          guard self.shown_cursor is Some(_) else { return }
          Arrow
        }
      }
  }
  if self.shown_cursor != Some(cursor) {
    self.shown_cursor = Some(cursor)
    self.window.set_cursor(cursor)
  }
}

///|
/// Queries the window's unified titlebar insets `(titlebar_h_pt, safe_left_pt)`.
pub fn SignalHost::titlebar_insets(self : SignalHost) -> (Float, Float) {
  let bar = self.window.titlebar_insets()
  (bar.height, bar.safe_left)
}

///|
/// The window's current `metrics_gen`.
pub fn SignalHost::metrics_gen(self : SignalHost) -> UInt32 {
  self.window.metrics_gen()
}

///|
/// The `metrics_gen` observed across the last same-generation `Accepted` frame.
pub fn SignalHost::accepted_metrics_gen(self : SignalHost) -> UInt32 {
  self.accepted_metrics_gen
}

///|
/// Publishes versioned titlebar drag rectangles for `metrics_gen`.
pub fn SignalHost::set_drag_rects(
  self : SignalHost,
  metrics_gen : UInt32,
  rects : Array[@nb.Rect],
) -> Unit {
  self.window.set_drag_rects(metrics_gen, rects)
}

///|
/// Installs or updates the window's native menu bar from encoded `NBMN` bytes and `revision`.
/// Deduplicates non-zero revisions already accepted by the window.
pub fn SignalHost::set_menu(
  self : SignalHost,
  bytes : FixedArray[Byte],
  revision : UInt64,
) -> Bool {
  if revision != 0UL && revision == self.last_menu_revision {
    return true
  }
  if self.window.set_menu(bytes, revision) {
    self.last_menu_revision = revision
    true
  } else {
    false
  }
}

///|
/// Presents a native context popup menu at a safe turn point (outside any frame in flight),
/// cancelling active pointer capture first. Never assumes a `ContextMenuDismissed` event.
pub fn SignalHost::popup_context_menu(
  self : SignalHost,
  bytes : FixedArray[Byte],
  trigger_seq_id : UInt32,
  x_pt : Float,
  y_pt : Float,
) -> Bool {
  guard !self.exit_requested &&
    !self.host.driver().graph().is_write_gate_closed() else {
    return false
  }
  self.host.driver().cancel_pointer_capture() |> ignore
  let prior_stage = @signal.turn_stage(Idle)
  defer @signal.turn_stage(prior_stage) |> ignore
  let ok = self.window.popup_context_menu(bytes, trigger_seq_id, x_pt, y_pt)
  if ok {
    self.window_dirty = true
    self.refused = false
  }
  ok
}

///|
fn SignalHost::drain_context_menu(self : SignalHost) -> Unit {
  guard !self.exit_requested &&
    !self.host.driver().is_occluded() &&
    self.files_open() else {
    return
  }
  if self.host.driver().take_context_menu_request() is Some(req) {
    let prior_stage = @signal.turn_stage(Idle)
    defer @signal.turn_stage(prior_stage) |> ignore
    if self.window.popup_context_menu(
        req.bytes,
        req.trigger_seq_id,
        req.x_pt,
        req.y_pt,
      ) {
      self.window_dirty = true
      self.refused = false
    }
  }
}

///|
/// Whether `ev` asks the app before it can be applied.
fn SignalHost::asks_app(self : SignalHost, ev : @engine.HostEvent) -> Bool {
  ev is Signal(_, _, CloseRequested) &&
  self.on_close is Some(_) &&
  !self.exit_requested
}

///|
/// Whether `item` asks the app before it can be applied.
fn SignalHost::item_asks_app(
  self : SignalHost,
  item : @host.DispatchItem,
) -> Bool {
  match item {
    Command(AppQuitRequested(token)) =>
      token != 0UL &&
      self.quit_token == 0UL &&
      self.on_close is Some(_) &&
      !self.exit_requested
    Command(ToolbarAction(_, _)) => self.on_toolbar_action is Some(_)
    Command(MenuCommand(_, _, _)) => self.on_menu_command is Some(_)
    _ => false
  }
}

///|
/// Whether the app lets a close or a quit end the run. `on_close` runs as app code, so the
/// writes it makes (a confirmation dialog it opens) settle before the next input.
fn SignalHost::allow_close(self : SignalHost) -> Bool {
  guard self.on_close is Some(ask) else { return true }
  let allowed = Ref(true)
  self.host.driver().invoke_app(() => allowed.val = ask())
  // Whatever the app changed owes a frame, even after a refused flush.
  self.refused = false
  allowed.val
}

///|
/// Applies queued input in order until a decision has to wait for a frame in flight.
fn SignalHost::drain_pending(self : SignalHost) -> Unit {
  while !self.pending.is_empty() {
    let waits = match self.pending[0] {
      Hover(x, y, types) => {
        self.pending.remove(0) |> ignore
        if !self.exit_requested && self.files_open() {
          self.refused = false
          self.host.driver().push_file_drag(x, y, types) |> ignore
        }
        false
      }
      Item(Events(_, events)) =>
        match self.feed_events(events, true) {
          None => {
            self.pending.remove(0) |> ignore
            false
          }
          Some(rest) => {
            self.pending[0] = Rest(rest)
            true
          }
        }
      Rest(events) =>
        match self.feed_events(events, false) {
          None => {
            self.pending.remove(0) |> ignore
            false
          }
          Some(rest) => {
            self.pending[0] = Rest(rest)
            true
          }
        }
      Item(item) =>
        if self.item_asks_app(item) && !self.decision_ready() {
          true
        } else {
          self.pending.remove(0) |> ignore
          self.apply_item(item)
          false
        }
    }
    if waits && !self.retire_before_queued_hide() {
      return
    }
  }
}

///|
/// The decision at the head of the queue waits for the frame in flight, and a hide queued
/// behind it would retire that frame (`SceneDriver::set_occluded`): waiting would never end.
/// When the window is hidden by the last visibility signal queued, the frame is retired now;
/// the hide itself still applies in its turn, so the decision sees the window as it was.
fn SignalHost::retire_before_queued_hide(self : SignalHost) -> Bool {
  let d = self.host.driver()
  if d.phase() is InFlight && self.hide_queued() && d.retire_in_flight() {
    self.staged_metrics_gen = None
    true
  } else {
    false
  }
}

///|
/// Whether the last visibility signal queued hides the window.
fn SignalHost::hide_queued(self : SignalHost) -> Bool {
  for i = self.pending.length() - 1; i >= 0; i = i - 1 {
    let events = match self.pending[i] {
      Item(Events(_, events)) | Rest(events) => events
      _ => continue
    }
    for j = events.length() - 1; j >= 0; j = j - 1 {
      match events[j] {
        Signal(_, _, WindowOccluded) => return true
        Signal(_, _, WindowExposed) => return false
        _ => ()
      }
    }
  }
  false
}

///|
/// Applies one non-event item.
fn SignalHost::apply_item(self : SignalHost, item : @host.DispatchItem) -> Unit {
  let d = self.host.driver()
  // Still acknowledge the quit token after close.
  if self.exit_requested && !(item is Command(AppQuitRequested(_))) {
    return
  }
  match item {
    // `drain_pending` feeds events itself, as they may stop at a close request.
    Events(_, _) => ()
    Command(AppQuitRequested(token)) =>
      if token != 0UL && self.quit_token == 0UL {
        if self.exit_requested || self.allow_close() {
          self.quit_token = token
          self.exit_requested = true
        } else if self.cancel_quit is Some(cancel) {
          // The platform issues no new quit request while this one is pending.
          cancel(token)
        }
      }
    Command(DialogCompleted(id, result)) if self.files_open() => {
      self.refused = false
      d.push_dialog_completed(id, result) |> ignore
    }
    Command(TextDropped(wid, x, y, text)) if wid != 0U &&
      wid == self.window.window_id() &&
      self.files_open() => {
      self.refused = false
      d.push_file_drag(x, y, "text/plain", paths=[text]) |> ignore
    }
    Command(FilesDropped(wid, x, y, paths)) if wid != 0U &&
      wid == self.window.window_id() &&
      self.files_open() => {
      self.refused = false
      d.push_file_drag(x, y, "", paths~) |> ignore
    }
    Command(ToolbarAction(wid, index)) if wid != 0U &&
      wid == self.window.window_id() &&
      self.files_open() &&
      self.on_toolbar_action is Some(run) => {
      self.refused = false
      d.invoke_app(() => run(index))
    }
    Command(MenuCommand(wid, rev, item_id)) if (
        wid == 0U || wid == self.window.window_id()
      ) &&
      self.files_open() &&
      self.on_menu_command is Some(run) => {
      self.refused = false
      d.invoke_app(() => run(wid, rev, item_id))
    }
    Command(_) => ()
    AxAction(_, action, rev~) => {
      self.refused = false
      match action {
        Press(pk) => d.push_ax_action_packed(1, pk, rev~) |> ignore
        Focus(pk) => d.push_ax_action_packed(2, pk, rev~) |> ignore
        SetValue(pk, value) =>
          d.push_ax_action_packed(3, pk, rev~, value~) |> ignore
        Expand(pk) => d.push_ax_action_packed(4, pk, rev~) |> ignore
        Collapse(pk) => d.push_ax_action_packed(5, pk, rev~) |> ignore
        Increment(pk) => d.push_ax_action_packed(6, pk, rev~) |> ignore
        Decrement(pk) => d.push_ax_action_packed(7, pk, rev~) |> ignore
        SetRange(pk, position) =>
          d.push_ax_action_packed(8, pk, rev~, position~) |> ignore
        TextRange(pk, kind, a, b) =>
          d.push_ax_action_packed(kind, pk, rev~, span=(a, b)) |> ignore
      }
    }
  }
}

///|
/// Quit requests still queued when the run ends go back to the platform, so none stays pending.
fn SignalHost::release_pending_quits(self : SignalHost) -> Unit {
  for entry in self.pending {
    if entry is Item(Command(AppQuitRequested(token))) && token != 0UL {
      match self.cancel_quit {
        Some(cancel) => cancel(token)
        None => if self.quit_token == 0UL { self.quit_token = token }
      }
    }
  }
  self.pending.clear()
}

///|
/// Why a Signal run ended without the app.
pub(all) suberror SignalRunError {
  /// The bundle's `mount` failed with this code; the window has nothing to draw.
  MountFailed(Int32)
  /// The last answer of a run of consecutive submits the window did not accept, and their count.
  SubmitStalled(@engine.SubmitResult, Int32)
}

///|
/// A host refused to open a window for a driver that still drives another open window.
pub(all) suberror WindowBindError {
  DriverInUse
}

///|
#derive(Eq, Debug)
pub(all) suberror WindowSizeError {
  /// The requested logical content size `(width, height)` is not positive.
  InvalidWindowSize(Int32, Int32)
}

///|
/// Rejects a non-positive logical content size before a host creates any window resource.
pub fn validate_window_size(
  width : Int32,
  height : Int32,
) -> Unit raise WindowSizeError {
  if width <= 0 || height <= 0 {
    raise InvalidWindowSize(width, height)
  }
}

///|
/// Raise `MountFailed` once a `step` has seen the bundle fail to mount. A host loop calls it
/// after each step so a failed app ends the run with its code instead of leaving an empty
/// window open.
pub fn SignalHost::check_mount(self : SignalHost) -> Unit raise SignalRunError {
  if self.host.state() is Loaded && self.mount_error != 0 {
    raise MountFailed(self.mount_error)
  }
}

///|
/// Consecutive submits the window answered with anything but `Accepted`. A step that sends
/// nothing (no work, a hidden window, a refused flush) leaves the count as it was.
pub fn SignalHost::unaccepted_submits(self : SignalHost) -> Int32 {
  self.unaccepted
}

///|
/// Raise `SubmitStalled` once 120 consecutive submits went unaccepted. A desktop host loop calls
/// it after each step so a window that never takes a frame ends the run instead of spinning.
pub fn SignalHost::check_stall(self : SignalHost) -> Unit raise SignalRunError {
  if self.unaccepted >= MAX_UNACCEPTED_SUBMITS {
    raise SubmitStalled(self.last_unaccepted, self.unaccepted)
  }
}

///|
/// Whether the next `step` has work: a window signal, anything the host
/// reports (`RuntimeHost::needs_frame` — a frame to resend, queued input or
/// actions, effects, a dirty scene, a bundle to mount) unless its last flush
/// was refused, or an AX tree due now. A bundle whose mount failed has
/// nothing to draw, so it owes no frame at all.
pub fn SignalHost::needs_frame(self : SignalHost) -> Bool {
  self.needs_frame_at(self.window.now_ns())
}

///|
fn SignalHost::needs_frame_at(self : SignalHost, now : UInt64) -> Bool {
  self.host.driver().set_frame_time_ns(now)
  !self.exit_requested &&
  !(self.host.state() is Loaded && self.mount_error != 0) &&
  (
    self.window_dirty ||
    self.host.driver().drag_pending() ||
    self.host.driver().fonts_ready() ||
    !self.pending.is_empty() ||
    (
      !self.refused &&
      (self.host.needs_frame() || self.host.driver().ext_needs_frame())
    ) ||
    self.ax_wait_ns(now) == Some(0UL)
  )
}

///|
pub const IDLE_WAIT_MS : Int32 = 250

///|
/// How long the run loop may sleep: briefly with work pending, until the
/// next AX publish is due, else a bounded idle wake so the bundle can drain
/// asynchronous work.
pub fn SignalHost::wait_ms(self : SignalHost) -> Int32 {
  let now = self.window.now_ns()
  let wait = if self.needs_frame_at(now) {
    8
  } else {
    match self.ax_wait_ns(now) {
      Some(ns) => (ns / 1_000_000UL).to_int().clamp(min=1, max=IDLE_WAIT_MS)
      None => IDLE_WAIT_MS
    }
  }
  if self.refused || self.exit_requested {
    wait
  } else {
    let d = self.host.driver()
    d.picture_wait_ms(d.work_wait_ms(now / 1_000_000UL, wait))
  }
}

///|
fn SignalHost::ax_focus(self : SignalHost) -> UInt64 {
  let id = self.host.driver().scene().focused_id()
  if id.is_present() {
    (id.gen.to_uint64() << 32) | id.idx.reinterpret_as_uint().to_uint64()
  } else {
    0UL
  }
}

///|
/// Nanoseconds until the window is owed a new AX tree, `None` when it holds
/// the current one or has no client.
fn SignalHost::ax_wait_ns(self : SignalHost, now : UInt64) -> UInt64? {
  guard self.window.ax_active() else { return None }
  let d = self.host.driver()
  let focus = self.ax_focus()
  let focus_moved = focus != self.ax_synced_focus
  guard !self.ax_synced ||
    focus_moved ||
    d.ax_revision() != self.ax_synced_revision ||
    d.scene().accepted_frame_id() != self.ax_synced_frame else {
    return None
  }
  let due = if !self.ax_synced || focus_moved {
    self.ax_not_before_ns
  } else {
    let paced = self.ax_last_push_ns + AX_THROTTLE_NS
    if paced > self.ax_not_before_ns {
      paced
    } else {
      self.ax_not_before_ns
    }
  }
  Some(if now >= due { 0UL } else { due - now })
}

///|
/// Hands the window the AX tree of the last accepted frame when it is owed
/// one (`ax_wait_ns`). A `Retry` or a failed submit keeps the window's tree
/// as it was. The window is marked in sync only once it took a packet; a
/// refusal backs off 500 ms and an unencodable tree (a frame on its way)
/// 100 ms, so neither spins the loop.
fn SignalHost::sync_ax(self : SignalHost, code : Int32) -> Unit {
  guard !(code is (1 | 2)) else { return }
  let now = self.window.now_ns()
  if self.window.ax_expire(now) {
    self.host.driver().ax_expired()
    self.ax_synced = false
  }
  if !self.window.ax_active() {
    self.ax_synced = false
    return
  }
  guard self.ax_wait_ns(now) == Some(0UL) else { return }
  let d = self.host.driver()
  // Staging can fail partway. Never reuse a revision with uncommitted chunks.
  self.ax_rev = (self.ax_rev + 1U) & 0x3fffffffU
  if self.ax_rev == 0U {
    self.ax_rev = 1U
  }
  guard self.window.encode_ax(d, self.ax_rev, !self.ax_synced) is Some(bytes) else {
    self.ax_not_before_ns = now + AX_THROTTLE_NS
    return
  }
  if self.window.publish_ax(bytes, self.ax_rev) {
    // The window holds this tree now: its ids are the ones a request may name.
    d.ax_published()
    self.ax_synced = true
    self.ax_synced_revision = d.ax_revision()
    self.ax_synced_frame = d.scene().accepted_frame_id()
    self.ax_synced_focus = self.ax_focus()
    self.ax_last_push_ns = now
    self.ax_not_before_ns = 0UL
    self.ax_publishes = self.ax_publishes + 1
  } else {
    self.ax_not_before_ns = now + AX_REFUSAL_BACKOFF_NS
    self.ax_refusals = self.ax_refusals + 1
  }
}

///|
/// Feeds one dispatch batch through the host in order: window events, the
/// quit request, toolbar presses and assistive-technology actions, which name
/// nodes by NBAX `packed_id`. An app decision that has to wait for a frame in
/// flight keeps itself and everything after it queued (`SignalHost::new`).
/// Returns the barrier serial the caller acknowledges once the batch is
/// processed.
///
/// A window group owns `AppQuitRequested`: it asks each guarded window
/// (`has_close_guard`, `prepare_decision`, `ask_close`) and does not pass the
/// request to any window's `process`. Only a single-window run hands it here.
pub fn SignalHost::process(
  self : SignalHost,
  batch : @host.DispatchBatch,
) -> UInt64 {
  let prior_stage = @signal.turn_stage(Input)
  defer @signal.turn_stage(prior_stage) |> ignore
  for item in batch.items {
    self.pending.push(Item(item))
  }
  self.drain_pending()
  if !self.exit_requested {
    self.host.driver().flush_commands() |> ignore
  }
  self.sync_file_drop()
  self.drain_context_menu()
  batch.max_barrier_serial
}

///|
/// The window takes drops exactly while the app has a live file target.
fn SignalHost::sync_file_drop(self : SignalHost) -> Unit {
  let want = !self.exit_requested &&
    self.files_open() &&
    self.host.driver().accepts_file_drops()
  if want != self.file_drop {
    self.file_drop = want
    // Answer the cursor query against the accepted scene. User code waits for drain_pending.
    self.window.set_file_hover(
      if want {
        Some((x, y, types) => {
          self.pending.push(Hover(x, y, types))
          self.host.driver().can_drop_files(x, y, types)
        })
      } else {
        None
      },
    )
    self.window.set_file_drop(want)
  }
}

///|
/// Ends the run: drops the input no longer delivered and retires a frame in flight, so the
/// write gate is open and every cleanup of the teardown runs now, even behind a `Retry`. Then
/// it stops taking drops, closes the window's file session (no file event reaches the app from
/// it any more, pending dialogs are cancelled and the port is released), removes the frame
/// extension, gives the surfaces of its pictures back and closes the host. Call it while the window and its context are still alive; the
/// driver may then drive a new window. Only the first call does anything; later ones return `0`.
pub fn SignalHost::shutdown(self : SignalHost) -> Int32 {
  guard !self.shut_down else { return 0 }
  self.shut_down = true
  self.exit_requested = true
  let d = self.host.driver()
  d.discard_pending_input() |> ignore
  d.retire_in_flight(replay_input=false) |> ignore
  self.staged_metrics_gen = None
  d.take_context_menu_request() |> ignore
  d.set_frame_ext(None) |> ignore
  d.set_surface_host(None)
  self.release_pending_quits()
  self.sync_file_drop()
  d.set_draws_window_controls(false)
  d.set_window_action(None)
  d.set_data_writer(None)
  d.detach_window(self.files) |> ignore
  d.set_drag_writer(None)
  let rc = self.host.close()
  d.graph().drain_deferred() |> ignore
  rc
}

///|
/// Whether this host's window session is still the driver's open one.
fn SignalHost::files_open(self : SignalHost) -> Bool {
  self.host.driver().window_serial() == self.files
}

///|
/// Feeds one batch of host events through the driver. Pointer, wheel, keys
/// and IME go to the `SceneDriver`; window signals update the viewport or ask
/// to exit. Queued behind input `process` still holds, as one dispatch item.
pub fn SignalHost::handle_events(
  self : SignalHost,
  events : Array[@engine.HostEvent],
) -> Unit {
  self.pending.push(Item(Events(self.window.window_id(), events)))
  self.drain_pending()
}

///|
/// Feeds `events` in order; `fresh` starts a new input batch. Stops at a close request that has
/// to wait for a frame in flight and returns the events from it on.
fn SignalHost::feed_events(
  self : SignalHost,
  events : Array[@engine.HostEvent],
  fresh : Bool,
) -> Array[@engine.HostEvent]? {
  let d = self.host.driver()
  if !events.is_empty() {
    self.refused = false
    if fresh {
      self.batch = self.batch + 1UL
    }
  }
  for i, ev in events {
    if self.exit_requested {
      break
    }
    if self.asks_app(ev) && !self.decision_ready() {
      self.write_clipboard()
      return Some(events[i:].to_owned())
    }
    match ev {
      Pointer(_, now_ns, seq_id, phase, button, mods, x, y) =>
        d.push_pointer(x, y, phase, button~, now_ns~, seq_id~, mods~)
      Scroll(_, ts, phase, momentum, precise, mods, x, y, dx, dy) =>
        d.push_scroll(
          x,
          y,
          dx,
          dy,
          now_ns=ts,
          phase~,
          momentum~,
          precise~,
          mods~,
        )
        |> ignore
      Key(
        _,
        time,
        code,
        mods,
        phase,
        composing,
        synthetic,
        session,
        edit_seq,
        chars,
        interps,
      ) =>
        // The driver reads the key's session, its edit sequence and what it
        // types when it runs, after the input ahead of it.
        if phase is Up &&
          code == 0x3AU &&
          mods == 0U &&
          !composing &&
          !synthetic {
          d.push_alt_release()
        } else if !(phase is Up) {
          if time != 0UL {
            d.set_frame_time_ns(time)
          }
          d.push_host_key(
            self.keys,
            code,
            mods,
            repeat=phase is Repeat,
            ime=composing || synthetic,
            session~,
            seq=edit_seq,
            chars~,
            interps~,
            batch=self.batch,
          )
        }
      Signal(_, _, sig) =>
        match sig {
          CloseRequested => if self.allow_close() { self.exit_requested = true }
          ViewportChanged(w_px, h_px, s) =>
            if w_px > 0 && h_px > 0 && s > 0.0 {
              self.vw = Float::from_int(w_px) / s
              self.vh = Float::from_int(h_px) / s
              self.scale = s
              self.viewport_seq = self.viewport_seq + 1U
              self.window_dirty = true
            }
          WindowOccluded => {
            d.set_occluded(true)
            self.staged_metrics_gen = None
          }
          WindowExposed => {
            d.set_occluded(false)
            self.window_dirty = true
          }
          WindowFocusChanged(focused) => d.push_window_focus(focused)
          WindowMoved(x, y) => d.set_screen_origin(Some((x, y)))
          AppearanceChanged(dark) => d.push_appearance(dark)
        }
    }
  }
  self.write_clipboard()
  self.sync_cursor()
  None
}

///|
fn SignalHost::apply_platform_actions(self : SignalHost) -> Unit {
  for a in self.host.take_platform_actions() {
    match a {
      DiscardIme(session) => {
        self.discards = self.discards + 1
        self.window.discard_ime(session)
      }
      ClipboardWrite(text) => self.window.write_clipboard(text)
      ClipboardWriteRich(clip) => self.window.write_clip(clip)
      _ => ()
    }
  }
  self.write_clipboard()
}

///|
/// A cut or copy reaches the system clipboard before the next batch's paste
/// reads it, even when it ran behind a frame in flight.
fn SignalHost::write_clipboard(self : SignalHost) -> Unit {
  for clip in self.host.driver().take_clipboard_writes() {
    if clip.html.is_empty() {
      self.window.write_clipboard(clip.text)
    } else {
      self.window.write_clip(clip)
    }
  }
}

///|
fn SignalHost::sync_ime_model(self : SignalHost) -> Unit {
  let d = self.host.driver()
  let model = d.ime_model()
  let (acked_session, acked_seq) = d.confirmed_edit()
  // Without a field the window still hears the driver's current session: sessions only grow,
  // and the window ignores a deactivation that quotes an older one.
  let sync = match model {
    Some(m) =>
      (
        m.active,
        m.session,
        if m.session == acked_session {
          acked_seq
        } else {
          0UL
        },
      )
    None => (false, d.ime_session(), 0UL)
  }
  if model == self.last_ime && self.last_ime_sync == Some(sync) {
    return
  }
  self.last_ime = model
  self.last_ime_sync = Some(sync)
  let (active, session, seq) = sync
  match model {
    Some(m) =>
      self.window.sync_ime_model(
        active,
        session,
        seq,
        m.text,
        m.sel_start,
        m.sel_len,
        m.marked_start,
        m.marked_len,
      )
    None => self.window.sync_ime_model(false, session, 0UL, "", 0, 0, -1, 0)
  }
}

///|
/// What one `step` did, for a caller that must tell a failed frame from one
/// with nothing to draw.
pub(all) struct StepReport {
  /// What `step` returns.
  code : Int32
  /// The window's answer to the packet sent this step, `None` when none was.
  submitted : @engine.SubmitResult?
  /// The step's first error, `0` when none: the code a failed mount,
  /// dispatch, drain or refused flush returned, `-2` for a frame that could
  /// not be encoded, `-1` when re-entered.
  error : Int32
}

///|
/// One frame step: mount if needed, dispatch the actions resolved from the
/// last accepted frame, let the bundle drain, sync the IME model, then flush
/// and submit. While a `Retry` holds the frame in flight, dispatch and drain
/// wait (the host defers them) and only the packet is resent. Returns the
/// submit code of the frame (`0` accepted, `1` retry, `2`+ other results),
/// `-1` when re-entered, `-2` when nothing was staged, or the error of a
/// failed `mount`.
pub fn[T : @engine.TextLayoutPort] SignalHost::step(
  self : SignalHost,
  shaper : T,
) -> Int32 {
  self.step_report(shaper).code
}

///|
/// `step`, reporting what it did. While the window is hidden the driver
/// sends nothing, a `Retry` resend included, and still runs commands and
/// streams (`SceneDriver::is_occluded`).
pub fn[T : @engine.TextLayoutPort] SignalHost::step_report(
  self : SignalHost,
  shaper : T,
) -> StepReport {
  let prior_stage = @signal.turn_stage(App)
  defer @signal.turn_stage(prior_stage) |> ignore
  guard !self.in_step else { return { code: -1, submitted: None, error: -1, } }
  if self.host.state() is Loaded && self.mount_error != 0 {
    return { code: self.mount_error, submitted: None, error: self.mount_error, }
  }
  self.in_step = true
  self.host.driver().poll_drag()
  if self.host.state() is Loaded {
    let rc = self.host.mount()
    if rc != 0 {
      self.mount_error = rc
      self.in_step = false
      return { code: rc, submitted: None, error: rc, }
    }
  }
  self.host.driver().set_window_maximized(self.window.window_maximized())
  if self.unified_titlebar {
    update_titlebar(self.host.driver(), self.window)
  }
  let mut error = self.host.dispatch_pending()
  if error < 0 {
    self.dispatch_error = error
  } else {
    error = 0
  }
  self.apply_platform_actions()
  let drained = self.host.drain(4)
  if error == 0 && drained < 0 {
    error = drained
  }
  self.host.driver().publish_fonts()
  self.sync_ime_model()
  self.host.driver().set_frame_time_ns(self.window.now_ns())
  let gen_before = self.window.metrics_gen()
  let outcome = self.host.flush_ext(
    shaper,
    submit=bytes => self.submit(bytes),
    viewport_w=self.vw,
    viewport_h=self.vh,
    scale=self.scale,
  )
  let code = match outcome {
    Frame(frame_res, Some(Accepted)) => {
      self.accepted_frames = self.accepted_frames + 1
      let gen_after = self.window.metrics_gen()
      match frame_res {
        Staged(_) =>
          if gen_before == gen_after {
            self.accepted_metrics_gen = gen_after
          }
        HeldForRetry =>
          if self.staged_metrics_gen == Some(gen_after) {
            self.accepted_metrics_gen = gen_after
          }
        _ => ()
      }
      self.staged_metrics_gen = None
      if gen_after == self.accepted_metrics_gen {
        self.publish_drag_regions(gen_after)
      }
      if self.host.driver().ime_caret_rect() is Some((caret, rect)) {
        let session = match self.last_ime {
          Some(m) => m.session
          None => 0U
        }
        self.window.sync_ime_geometry(session, caret, rect)
      }
      0
    }
    Frame(Staged(_), Some(Retry)) => {
      self.staged_metrics_gen = Some(gen_before)
      1
    }
    Frame(HeldForRetry, Some(Retry)) => 1
    Frame(_, Some(Retry)) => 1
    Frame(_, Some(_)) => {
      self.staged_metrics_gen = None
      2
    }
    Frame(_, None) => {
      self.staged_metrics_gen = None
      -2
    }
    Refused(c) => {
      self.staged_metrics_gen = None
      c
    }
  }
  if error == 0 {
    error = match outcome {
      Refused(c) => c
      Frame(EncodeFailed, _) => -2
      _ => 0
    }
  }
  self.refused = outcome is Refused(_)
  self.sync_ax(code)
  self.window_dirty = false
  // Input replayed when the frame settled may have produced work.
  self.apply_platform_actions()
  // A decision that waited for the frame runs now, after that input.
  self.drain_pending()
  self.sync_ime_model()
  self.sync_file_drop()
  self.sync_cursor()
  self.in_step = false
  self.drain_context_menu()
  let submitted = match outcome {
    Frame(_, r) => r
    Refused(_) => None
  }
  match submitted {
    Some(Accepted) => self.unaccepted = 0
    Some(r) => {
      self.unaccepted = self.unaccepted + 1
      self.last_unaccepted = r
    }
    None => ()
  }
  { code, submitted, error, }
}

///|
/// `step_report` for a desktop window, paced like a display: after a submit the window did not
/// accept, the next attempt waits `frame_ns` unless the drawable size `generation` moved on.
/// `None` when it waited; nothing ran. A loop woken every few milliseconds, or AppKit's 8 ms
/// live-resize timer, then counts stalled submits per frame period, not per wake.
pub fn[T : @engine.TextLayoutPort] SignalHost::step_paced(
  self : SignalHost,
  shaper : T,
  generation~ : UInt32,
  frame_ns~ : UInt64,
) -> StepReport? {
  let now = self.window.now_ns()
  if self.unaccepted > 0 &&
    generation == self.attempt_generation &&
    now < self.retry_not_before_ns {
    return None
  }
  let report = self.step_report(shaper)
  if report.code != -1 {
    self.attempt_generation = generation
    self.retry_not_before_ns = now + frame_ns
  }
  Some(report)
}

///|
/// `0` accepted frames, `1` IME discards the host carried out, `2` queued
/// input, `3` bundle calls, `4` live handles, `5` bundle calls that failed,
/// `6` the last `dispatch` error, `7` the `mount` error, `8` AX packets the
/// window took, `9` AX packets it refused. Unknown kinds read `0`.
pub fn SignalHost::stat(self : SignalHost, kind : Int32) -> Int32 {
  match kind {
    0 => self.accepted_frames
    1 => self.discards
    2 => self.host.driver().pending_input()
    3 => self.host.bundle_calls()
    4 => self.host.live_handles()
    5 => self.host.bundle_errors().0
    6 => self.dispatch_error
    7 => self.mount_error
    8 => self.ax_publishes
    9 => self.ax_refusals
    _ => 0
  }
}

///|
fn update_titlebar(
  driver : @signal.SceneDriver,
  window : &SignalWindowPort,
) -> Unit {
  driver.set_titlebar_insets(window.titlebar_insets())
}

///|
fn SignalHost::publish_drag_regions(self : SignalHost, gen : UInt32) -> Unit {
  guard self.host.driver().window_hit_regions() is Some((rects, controls)) else {
    return
  }
  if (!controls.is_empty() || self.published_controls is Some(_)) &&
    self.published_controls != Some((gen, controls)) {
    self.window.set_window_controls(gen, controls)
    self.published_controls = Some((gen, controls))
  }
  if self.host.driver().window_resize_regions() is Some(edges) &&
    (!edges.is_empty() || self.published_resize is Some(_)) &&
    self.published_resize != Some((gen, edges)) {
    self.window.set_resize_regions(gen, edges)
    self.published_resize = Some((gen, edges))
  }
  if self.published_drag == Some((gen, rects)) {
    return
  }
  self.window.set_drag_rects(gen, rects)
  self.published_drag = Some((gen, rects))
}

///|
/// Whether a window still has a deadline when the platform can wake the loop for external work.
pub fn SignalHost::has_deadline(self : SignalHost) -> Bool {
  let now = self.window.now_ns()
  if self.needs_frame_at(now) || self.ax_wait_ns(now) is Some(_) {
    return true
  }
  let d = self.host.driver()
  d.picture_wait_ms(d.work_wait_ms(now / 1_000_000UL, -1)) >= 0
}
