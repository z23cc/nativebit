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
  /// Whether an assistive client is reading the window's AX tree. A query
  /// with no side effect.
  fn ax_active(Self) -> Bool
  /// Lets the window expire an AX client gone quiet; `true` when it just
  /// dropped its AX cache, which must then be published again in full.
  fn ax_expire(Self, UInt64) -> Bool
  /// Replaces the window's AX tree with an NBAX v5 packet stamped `rev`;
  /// `false` when the window refused it.
  fn publish_ax(Self, FixedArray[Byte], UInt32) -> Bool
  /// The monotonic clock AX publishing is paced by.
  fn now_ns(Self) -> UInt64
}

///|
impl SignalWindowPort with fn request_copy(_, _, done) {
  done(Unavailable)
}

///|
pub struct SignalHost {
  priv host : @runtime_abi.RuntimeHost
  priv window : &SignalWindowPort
  priv mut in_step : Bool
  priv mut exit_requested : Bool
  /// A window signal (resize, expose) that owes a frame the driver cannot
  /// see yet.
  priv mut window_dirty : Bool
  /// The error of a failed `mount`, so a broken bundle is not remounted on
  /// every step.
  priv mut mount_error : Int32
  /// The last error a `dispatch` returned, `0` when none has.
  priv mut dispatch_error : Int32
  priv mut accepted_frames : Int32
  priv mut discards : Int32
  priv mut last_ime : @signal.ImeModel?
  /// What the window was last told besides the model: `(active, session, confirmed edit)`.
  priv mut last_ime_sync : (Bool, UInt32, UInt64)?
  /// The IME session whose host edits `confirmed_seq` counts, and the highest host edit
  /// sequence (a key's `edit_seq`) the driver has applied in it. The window keeps its own text
  /// mirror while this lags its edits, so it is confirmed only once the driver applied the edit.
  priv mut confirmed_session : UInt32
  priv mut confirmed_seq : UInt64
  /// A host edit the driver queued behind a frame in flight, confirmed once it is applied.
  priv mut queued_session : UInt32
  priv mut queued_seq : UInt64
  priv mut vw : Float
  priv mut vh : Float
  priv mut scale : Float
  /// The last flush was refused: the host's own frame demand cannot be met
  /// until new input or a window signal arrives, so it stops pacing the loop.
  priv mut refused : Bool
  /// The `AppQuitRequested` token seen, `0` for none.
  priv mut quit_token : UInt64
  /// Revision stamped on the last NBAX packet sent to the window.
  priv mut ax_rev : UInt32
  /// Whether the window holds a tree published since its client arrived,
  /// and what that tree was built from.
  priv mut ax_synced : Bool
  priv mut ax_synced_revision : Int32
  priv mut ax_synced_frame : UInt32
  priv mut ax_synced_focus : UInt64
  priv mut ax_last_push_ns : UInt64
  /// No publish before this, after a refusal or an unencodable tree.
  priv mut ax_not_before_ns : UInt64
  priv mut ax_publishes : Int32
  priv mut ax_refusals : Int32
  /// Whether the window has key focus; keys reaching it otherwise are dropped.
  priv mut window_focused : Bool
}

///|
/// Publishes at most every 100 ms; a new client or a focus move goes out at
/// once.
const AX_THROTTLE_NS : UInt64 = 100_000_000UL

///|
const AX_REFUSAL_BACKOFF_NS : UInt64 = 500_000_000UL

///|
/// Wraps a configured host and a window. The caller loads the bundle through
/// `host()`; the first `step` mounts it if that has not happened yet.
pub fn SignalHost::new(
  host : @runtime_abi.RuntimeHost,
  window : &SignalWindowPort,
  width_pt~ : Float = 900.0,
  height_pt~ : Float = 600.0,
  scale~ : Float = 1.0,
) -> SignalHost {
  host.driver().set_clipboard_reader(Some(() => window.read_clipboard()))
  host
  .driver()
  .set_clipboard_writer(Some((text, done) => window.request_copy(text, done)))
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
    confirmed_session: 0U,
    confirmed_seq: 0UL,
    queued_session: 0U,
    queued_seq: 0UL,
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
    window_focused: true,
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
/// Why a Signal run ended without the app.
pub(all) suberror SignalRunError {
  /// The bundle's `mount` failed with this code; the window has nothing to draw.
  MountFailed(Int32)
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
  self.host.driver().set_frame_time(now / 1_000_000UL)
  !self.exit_requested &&
  !(self.host.state() is Loaded && self.mount_error != 0) &&
  (
    self.window_dirty ||
    (!self.refused && self.host.needs_frame()) ||
    self.ax_wait_ns(now) == Some(0UL)
  )
}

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
      Some(ns) => (ns / 1_000_000UL).to_int().clamp(min=1, max=250)
      None => 250
    }
  }
  if self.refused || self.exit_requested {
    wait
  } else {
    self.host.driver().work_wait_ms(now / 1_000_000UL, wait)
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
    self.ax_synced = false
  }
  if !self.window.ax_active() {
    self.ax_synced = false
    return
  }
  guard self.ax_wait_ns(now) == Some(0UL) else { return }
  let d = self.host.driver()
  guard d.encode_ax_publish_packet_v5(self.ax_rev + 1U) is Some({ bytes, .. }) else {
    self.ax_not_before_ns = now + AX_THROTTLE_NS
    return
  }
  self.ax_rev = self.ax_rev + 1U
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
/// quit request, and assistive-technology actions, which name nodes by NBAX
/// `packed_id`. Returns the barrier serial the caller acknowledges once the
/// batch is processed.
pub fn SignalHost::process(
  self : SignalHost,
  batch : @host.DispatchBatch,
) -> UInt64 {
  let d = self.host.driver()
  for item in batch.items {
    match item {
      Events(_, events) => self.handle_events(events)
      Command(AppQuitRequested(token)) =>
        if token != 0UL && self.quit_token == 0UL {
          self.quit_token = token
          self.exit_requested = true
        }
      Command(DialogCompleted(id, result)) =>
        d.push_dialog_completed(id, result) |> ignore
      Command(_) => ()
      AxAction(_, action) => {
        self.refused = false
        match action {
          Press(pk) => d.push_ax_action_packed(1, pk) |> ignore
          Focus(pk) => d.push_ax_action_packed(2, pk) |> ignore
          SetValue(pk, value) =>
            d.push_ax_action_packed(3, pk, value~) |> ignore
          Expand(pk) => d.push_ax_action_packed(4, pk) |> ignore
          Collapse(pk) => d.push_ax_action_packed(5, pk) |> ignore
        }
      }
    }
  }
  if !self.exit_requested {
    d.flush_commands() |> ignore
  }
  batch.max_barrier_serial
}

///|
/// Feeds one batch of host events through the driver. Pointer, wheel, keys
/// and IME go to the `SceneDriver`; window signals update the viewport or ask
/// to exit.
pub fn SignalHost::handle_events(
  self : SignalHost,
  events : Array[@engine.HostEvent],
) -> Unit {
  let d = self.host.driver()
  if !events.is_empty() {
    self.refused = false
  }
  for ev in events {
    match ev {
      Pointer(_, _, _, phase, button, _, x, y) =>
        d.push_pointer(x, y, phase, button~)
      Scroll(_, ts, phase, momentum, precise, _, x, y, dx, dy) =>
        d.push_scroll(x, y, dx, dy, now_ns=ts, phase~, momentum~, precise~)
        |> ignore
      Key(
        _,
        _,
        code,
        mods,
        phase,
        composing,
        synthetic,
        session,
        edit_seq,
        chars,
        interps,
      ) => {
        if phase is Up || !self.admits_key(session, edit_seq) {
          continue
        }
        // Every key and IME interp quotes the session the window had when it
        // produced them; the driver drops whatever belongs to an earlier one.
        let ime = composing || synthetic
        let repeat = phase is Repeat
        let key = (chars : String, sel : UInt32, synthetic_ime : Bool, mods) => {
          d.push_key({
            key_code: code,
            mods,
            chars,
            selector: sel,
            synthetic_ime,
            repeat,
            ime_session: session,
          })
          |> ignore
        }
        if interps.is_empty() {
          key(key_chars(session, chars, mods), 0U, ime, mods)
        }
        for interp in interps {
          match interp {
            // A replacement range (a TSF SetText over existing text) is kept; -1 targets the
            // composition or selection.
            InsertText(start, len, text) =>
              if ime || start >= 0 {
                d.push_ime_commit(
                  text,
                  session~,
                  replace_start=start,
                  replace_len=len,
                )
                |> ignore
              } else {
                // The platform already decided this is text, e.g. AltGr arrives as Ctrl+Alt.
                // Chords without text never carry InsertText, so they keep their modifiers.
                key(text, 0U, false, mods & text_mods_mask)
              }
            Selector(sel) => key(chars, sel, ime, mods)
            SetMarkedText(start, len, sel_start, sel_len, text, clauses) =>
              d.push_ime_marked(
                text,
                session~,
                sel_start~,
                sel_len~,
                clauses~,
                replace_start=start,
                replace_len=len,
              )
              |> ignore
            UnmarkText => d.push_ime_unmark(session~) |> ignore
            SpillRef(_) => ()
          }
        }
        self.note_edit(session, edit_seq)
      }
      Signal(_, _, sig) =>
        match sig {
          CloseRequested => self.exit_requested = true
          ViewportChanged(w_px, h_px, s) =>
            if w_px > 0 && h_px > 0 && s > 0.0 {
              self.vw = Float::from_int(w_px) / s
              self.vh = Float::from_int(h_px) / s
              self.scale = s
              self.window_dirty = true
            }
          WindowOccluded => d.set_occluded(true)
          WindowExposed => {
            d.set_occluded(false)
            self.window_dirty = true
          }
          WindowFocusChanged(focused) => self.window_focused = focused
          AppearanceChanged(dark) => d.push_appearance(dark)
        }
    }
  }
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
      _ => ()
    }
  }
}

///|
/// Modifiers kept on text the platform inserted: Ctrl and Command make a chord, not text.
let text_mods_mask : UInt32 = (@engine.mod_ctrl | @engine.mod_meta) ^
  0xFFFF_FFFFU

///|
/// Records the host edit a key carried: confirmed now if the driver applied it, else once the
/// queued input is replayed.
fn SignalHost::note_edit(
  self : SignalHost,
  session : UInt32,
  seq : UInt64,
) -> Unit {
  if seq == 0UL {
    return
  }
  if self.host.driver().pending_input() > 0 {
    if self.queued_session != session {
      self.queued_session = session
      self.queued_seq = 0UL
    }
    if seq > self.queued_seq {
      self.queued_seq = seq
    }
  } else {
    self.confirm_edit(session, seq)
  }
}

///|
fn SignalHost::confirm_edit(
  self : SignalHost,
  session : UInt32,
  seq : UInt64,
) -> Unit {
  // An edit quoting an older session was dropped by the driver.
  let current = self.host.driver().ime_session()
  if session != current {
    return
  }
  if self.confirmed_session != current {
    self.confirmed_session = current
    self.confirmed_seq = 0UL
  }
  if seq > self.confirmed_seq {
    self.confirmed_seq = seq
  }
}

///|
fn SignalHost::sync_ime_model(self : SignalHost) -> Unit {
  let d = self.host.driver()
  if self.queued_seq > 0UL && d.pending_input() == 0 {
    self.confirm_edit(self.queued_session, self.queued_seq)
    self.queued_seq = 0UL
  }
  let model = d.ime_model()
  // Without a field the window still hears the driver's current session: sessions only grow,
  // and the window ignores a deactivation that quotes an older one.
  let sync = match model {
    Some(m) =>
      (
        m.active,
        m.session,
        if m.session == self.confirmed_session {
          self.confirmed_seq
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
/// `step`, reporting what it did. With `present=false` the step does all of
/// its work but the flush: nothing is encoded or submitted, as for a window
/// that is not being shown.
pub fn[T : @engine.TextLayoutPort] SignalHost::step_report(
  self : SignalHost,
  shaper : T,
  present~ : Bool = true,
) -> StepReport {
  guard !self.in_step else { return { code: -1, submitted: None, error: -1, } }
  if self.host.state() is Loaded && self.mount_error != 0 {
    return { code: self.mount_error, submitted: None, error: self.mount_error, }
  }
  self.in_step = true
  if self.host.state() is Loaded {
    let rc = self.host.mount()
    if rc != 0 {
      self.mount_error = rc
      self.in_step = false
      return { code: rc, submitted: None, error: rc, }
    }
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
  self.sync_ime_model()
  guard present else {
    self.apply_platform_actions()
    self.sync_ime_model()
    self.in_step = false
    return { code: -2, submitted: None, error, }
  }
  self.host.driver().set_frame_time(self.window.now_ns() / 1_000_000UL)
  let outcome = self.host.flush(
    shaper,
    submit=bytes => self.window.submit(bytes),
    viewport_w=self.vw,
    viewport_h=self.vh,
    scale=self.scale,
  )
  let code = match outcome {
    Frame(_, Some(Accepted)) => {
      self.accepted_frames = self.accepted_frames + 1
      if self.host.driver().ime_caret_rect() is Some((caret, rect)) {
        let session = match self.last_ime {
          Some(m) => m.session
          None => 0U
        }
        self.window.sync_ime_geometry(session, caret, rect)
      }
      0
    }
    Frame(_, Some(Retry)) => 1
    Frame(_, Some(_)) => 2
    Frame(_, None) => -2
    Refused(c) => c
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
  self.sync_ime_model()
  self.in_step = false
  let submitted = match outcome {
    Frame(_, r) => r
    Refused(_) => None
  }
  { code, submitted, error, }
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
