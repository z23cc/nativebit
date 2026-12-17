///|
/// The fine-grained macOS host: a `@signal.SceneDriver` and a
/// `@runtime_abi.RuntimeHost` behind the same native window the Elm `run`
/// uses — `AppContext`, `NativeWindow`, `MacosTextShaper` and its IME model,
/// geometry and discard channels.
///
/// Strictly additive and parallel to `run`: no existing entry reaches it.
/// The window side sits behind `SignalWindowPort`, so the whole event and
/// frame path also runs headless against a recorder.

///|
/// What `SignalMacHost` needs from a window.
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
pub impl SignalWindowPort for NativeWindow with fn submit(self, bytes) {
  self.submit_packet(bytes)
}

///|
pub impl SignalWindowPort for NativeWindow with fn sync_ime_model(
  self,
  active,
  session,
  seq,
  text,
  sel_start,
  sel_len,
  marked_start,
  marked_len,
) {
  NativeWindow::sync_ime_model(
    self, active, session, seq, text, sel_start, sel_len, marked_start, marked_len,
  )
}

///|
pub impl SignalWindowPort for NativeWindow with fn sync_ime_geometry(
  self,
  session,
  caret,
  rect,
) {
  NativeWindow::sync_ime_geometry(self, session, caret, rect)
}

///|
pub impl SignalWindowPort for NativeWindow with fn discard_ime(self, session) {
  NativeWindow::discard_ime(self, session)
}

///|
pub impl SignalWindowPort for NativeWindow with fn write_clipboard(_, text) {
  clipboard_set_text(text) |> ignore
}

///|
pub impl SignalWindowPort for NativeWindow with fn read_clipboard(_) {
  clipboard_get_text()
}

///|
pub impl SignalWindowPort for NativeWindow with fn ax_active(self) {
  self.ax_is_active()
}

///|
pub impl SignalWindowPort for NativeWindow with fn ax_expire(self, now_ns) {
  NativeWindow::ax_check_inactivity(self, now_ns)
}

///|
pub impl SignalWindowPort for NativeWindow with fn now_ns(_) {
  host_now_ns()
}

///|
pub impl SignalWindowPort for NativeWindow with fn publish_ax(self, bytes, rev) {
  let flags = bytes[28].to_uint() |
    (bytes[29].to_uint() << 8) |
    (bytes[30].to_uint() << 16) |
    (bytes[31].to_uint() << 24)
  self.publish_ax_packet({
    bytes,
    rev,
    external_values: [],
    next_published_values: Map([]),
    tree_truncated: (flags & 0x80000000U) != 0U,
    str_truncated: (flags & 0x40000000U) != 0U,
  })
}

///|
pub struct SignalMacHost {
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
  priv mut ime_seq : UInt64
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
pub fn SignalMacHost::new(
  host : @runtime_abi.RuntimeHost,
  window : &SignalWindowPort,
  width_pt~ : Float = 900.0,
  height_pt~ : Float = 600.0,
  scale~ : Float = 1.0,
) -> SignalMacHost {
  host.driver().set_clipboard_reader(Some(() => window.read_clipboard()))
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
    ime_seq: 0UL,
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
  }
}

///|
/// The `AppQuitRequested` token that ended the run, `0` for none.
pub fn SignalMacHost::quit_token(self : SignalMacHost) -> UInt64 {
  self.quit_token
}

///|
pub fn SignalMacHost::host(self : SignalMacHost) -> @runtime_abi.RuntimeHost {
  self.host
}

///|
pub fn SignalMacHost::exit_requested(self : SignalMacHost) -> Bool {
  self.exit_requested
}

///|
/// Whether the next `step` has work: a window signal, anything the host
/// reports (`RuntimeHost::needs_frame` — a frame to resend, queued input or
/// actions, effects, a dirty scene, a bundle to mount) unless its last flush
/// was refused, or an AX tree due now. A bundle whose mount failed has
/// nothing to draw, so it owes no frame at all.
pub fn SignalMacHost::needs_frame(self : SignalMacHost) -> Bool {
  !self.exit_requested &&
  !(self.host.state() is Loaded && self.mount_error != 0) &&
  (
    self.window_dirty ||
    (!self.refused && self.host.needs_frame()) ||
    self.ax_wait_ns(self.window.now_ns()) == Some(0UL)
  )
}

///|
/// How long the run loop may sleep: briefly with work pending, until the
/// next AX publish is due, else a bounded idle wake so the bundle can drain
/// asynchronous work.
pub fn SignalMacHost::wait_ms(self : SignalMacHost) -> Int32 {
  if self.needs_frame() {
    return 8
  }
  match self.ax_wait_ns(self.window.now_ns()) {
    Some(ns) => (ns / 1_000_000UL).to_int().clamp(min=1, max=250)
    None => 250
  }
}

///|
fn SignalMacHost::ax_focus(self : SignalMacHost) -> UInt64 {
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
fn SignalMacHost::ax_wait_ns(self : SignalMacHost, now : UInt64) -> UInt64? {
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
fn SignalMacHost::sync_ax(self : SignalMacHost, code : Int32) -> Unit {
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
  guard d.encode_ax_packet_v5(self.ax_rev + 1U) is Some(bytes) else {
    self.ax_not_before_ns = now + AX_THROTTLE_NS
    return
  }
  self.ax_rev = self.ax_rev + 1U
  if self.window.publish_ax(bytes, self.ax_rev) {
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
pub fn SignalMacHost::process(
  self : SignalMacHost,
  batch : @host_protocol.DispatchBatch,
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
      Command(_) => ()
      AxAction(_, action) => {
        self.refused = false
        match action {
          Press(pk) => d.push_ax_action_packed(1, pk) |> ignore
          Focus(pk) => d.push_ax_action_packed(2, pk) |> ignore
          SetValue(pk, value) =>
            d.push_ax_action_packed(3, pk, value~) |> ignore
          Expand(_) | Collapse(_) => ()
        }
      }
    }
  }
  batch.max_barrier_serial
}

///|
/// Feeds one batch of host events through the driver. Pointer, wheel, keys
/// and IME go to the `SceneDriver`; window signals update the viewport or ask
/// to exit.
pub fn SignalMacHost::handle_events(
  self : SignalMacHost,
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
        _,
        chars,
        interps,
      ) => {
        if phase is Up {
          continue
        }
        // Every key and IME interp quotes the session the window had when it
        // produced them; the driver drops whatever belongs to an earlier one.
        let ime = composing || synthetic
        let repeat = phase is Repeat
        let key = (chars : String, sel : UInt32, synthetic_ime : Bool) => {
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
          key(chars, 0U, ime)
        }
        for interp in interps {
          match interp {
            InsertText(_, _, text) =>
              if ime {
                d.push_ime_commit(text, session~) |> ignore
              } else {
                key(text, 0U, false)
              }
            Selector(sel) => key(chars, sel, ime)
            SetMarkedText(_, _, sel_start, sel_len, text, clauses) =>
              d.push_ime_marked(text, session~, sel_start~, sel_len~, clauses~)
              |> ignore
            UnmarkText => d.push_ime_unmark(session~) |> ignore
            SpillRef(_) => ()
          }
        }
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
          WindowExposed => self.window_dirty = true
          _ => ()
        }
    }
  }
}

///|
fn SignalMacHost::apply_platform_actions(self : SignalMacHost) -> Unit {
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
fn SignalMacHost::sync_ime_model(self : SignalMacHost) -> Unit {
  let model = self.host.driver().ime_model()
  if model == self.last_ime {
    return
  }
  self.last_ime = model
  self.ime_seq = self.ime_seq + 1UL
  match model {
    Some(m) =>
      self.window.sync_ime_model(
        m.active,
        m.session,
        self.ime_seq,
        m.text,
        m.sel_start,
        m.sel_len,
        m.marked_start,
        m.marked_len,
      )
    None => self.window.sync_ime_model(false, 0U, self.ime_seq, "", 0, 0, -1, 0)
  }
}

///|
/// One frame step: mount if needed, dispatch the actions resolved from the
/// last accepted frame, let the bundle drain, sync the IME model, then flush
/// and submit. While a `Retry` holds the frame in flight, dispatch and drain
/// wait (the host defers them) and only the packet is resent. Returns the
/// submit code of the frame (`0` accepted, `1` retry, `2`+ other results),
/// `-1` when re-entered, `-2` when nothing was staged, or the error of a
/// failed `mount`.
pub fn[T : @engine.TextLayoutPort] SignalMacHost::step(
  self : SignalMacHost,
  shaper : T,
) -> Int32 {
  guard !self.in_step else { return -1 }
  if self.host.state() is Loaded && self.mount_error != 0 {
    return self.mount_error
  }
  self.in_step = true
  if self.host.state() is Loaded {
    let rc = self.host.mount()
    if rc != 0 {
      self.mount_error = rc
      self.in_step = false
      return rc
    }
  }
  let rc = self.host.dispatch_pending()
  if rc < 0 {
    self.dispatch_error = rc
  }
  self.apply_platform_actions()
  self.host.drain(4) |> ignore
  self.sync_ime_model()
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
  self.refused = outcome is Refused(_)
  self.sync_ax(code)
  self.window_dirty = false
  // Input replayed when the frame settled may have produced work.
  self.apply_platform_actions()
  self.sync_ime_model()
  self.in_step = false
  code
}

///|
/// `0` accepted frames, `1` IME discards the host carried out, `2` queued
/// input, `3` bundle calls, `4` live handles, `5` bundle calls that failed,
/// `6` the last `dispatch` error, `7` the `mount` error, `8` AX packets the
/// window took, `9` AX packets it refused. Unknown kinds read `0`.
pub fn SignalMacHost::stat(self : SignalMacHost, kind : Int32) -> Int32 {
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
/// Opens one window and runs `host` in it until the window closes, then
/// closes the host and releases the window. The bundle must already be
/// loaded; it is mounted on the first step.
pub fn run_signal(
  host : @runtime_abi.RuntimeHost,
  title~ : String = "NativeBit",
  width~ : Int32 = 900,
  height~ : Int32 = 600,
) -> Unit raise {
  let ctx = AppContext::new()
  defer ctx.destroy()
  // `SignalMacHost` publishes NBAX v5 packets and takes AX actions by their
  // `packed_id` from the dispatch ledger.
  @host_protocol.check_nbax_v5(ctx.shell_caps())
  let win = NativeWindow::new(ctx, string_to_utf8_bytes(title), width, height)
  defer win.destroy()
  let shaper = MacosTextShaper::for_window(ctx, win)
  // Keymaps resolve `Mod` when they are bound, so this precedes the mount.
  host.driver().set_primary_mod(ctx.primary_mod())
  win.show()
  let (w_px, h_px, s) = win.metrics()
  let mac = if w_px > 0 && h_px > 0 && s > 0.0 {
    SignalMacHost::new(
      host,
      win,
      width_pt=Float::from_int(w_px) / s,
      height_pt=Float::from_int(h_px) / s,
      scale=s,
    )
  } else {
    SignalMacHost::new(
      host,
      win,
      width_pt=Float::from_int(width),
      height_pt=Float::from_int(height),
    )
  }
  defer host.close() |> ignore
  defer {
    let token = mac.quit_token()
    if token != 0UL {
      // The window closes itself; `confirm_quit` would end the process here.
      ctx.cancel_quit(token) |> ignore
    }
  }
  mac.step(shaper) |> ignore
  while !mac.exit_requested() {
    // Commands and AX actions arrive through the same ordered ledger as
    // events; a plain event poll would fail on the first one.
    let batch = ctx.poll_dispatch(wait_ms=mac.wait_ms())
    ctx.ack_barrier(mac.process(batch))
    if mac.exit_requested() {
      break
    }
    mac.step(shaper) |> ignore
  }
}
