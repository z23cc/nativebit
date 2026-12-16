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
pub struct SignalMacHost {
  priv host : @runtime_abi.RuntimeHost
  priv window : &SignalWindowPort
  priv mut in_step : Bool
  priv mut exit_requested : Bool
  priv mut needs_frame : Bool
  priv mut accepted_frames : Int32
  priv mut discards : Int32
  priv mut last_ime : @signal.ImeModel?
  priv mut ime_seq : UInt64
  priv mut vw : Float
  priv mut vh : Float
  priv mut scale : Float
}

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
  {
    host,
    window,
    in_step: false,
    exit_requested: false,
    needs_frame: true,
    accepted_frames: 0,
    discards: 0,
    last_ime: None,
    ime_seq: 0UL,
    vw: width_pt,
    vh: height_pt,
    scale,
  }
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
/// Whether the next `step` has something to stage.
pub fn SignalMacHost::needs_frame(self : SignalMacHost) -> Bool {
  self.needs_frame || self.host.driver().pending_input() > 0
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
  for ev in events {
    match ev {
      Pointer(_, _, _, phase, button, _, x, y) => {
        d.push_pointer(x, y, phase, button~)
        if !(phase is Move) {
          self.needs_frame = true
        }
      }
      Scroll(_, ts, phase, momentum, precise, _, x, y, dx, dy) => {
        d.push_scroll(x, y, dx, dy, now_ns=ts, phase~, momentum~, precise~)
        |> ignore
        self.needs_frame = true
      }
      Key(_, _, code, mods, phase, composing, synthetic, _, _, chars, interps) => {
        if phase is Up {
          continue
        }
        let ime = composing || synthetic
        let repeat = phase is Repeat
        if interps.is_empty() {
          d.push_key({
            key_code: code,
            mods,
            chars,
            selector: 0U,
            synthetic_ime: ime,
            repeat,
          })
          |> ignore
        }
        for interp in interps {
          match interp {
            InsertText(_, _, text) =>
              if ime {
                d.push_ime_commit(text) |> ignore
              } else {
                d.push_key({
                  key_code: code,
                  mods,
                  chars: text,
                  selector: 0U,
                  synthetic_ime: false,
                  repeat,
                })
                |> ignore
              }
            Selector(sel) =>
              d.push_key({
                key_code: code,
                mods,
                chars: "",
                selector: sel,
                synthetic_ime: ime,
                repeat,
              })
              |> ignore
            SetMarkedText(_, _, sel_start, sel_len, text, clauses) =>
              d.push_ime_marked(text, sel_start~, sel_len~, clauses~) |> ignore
            UnmarkText => d.push_ime_unmark() |> ignore
            SpillRef(_) => ()
          }
        }
        self.needs_frame = true
      }
      Signal(_, _, sig) =>
        match sig {
          CloseRequested => self.exit_requested = true
          ViewportChanged(w_px, h_px, s) =>
            if w_px > 0 && h_px > 0 && s > 0.0 {
              self.vw = Float::from_int(w_px) / s
              self.vh = Float::from_int(h_px) / s
              self.scale = s
              self.needs_frame = true
            }
          WindowExposed => self.needs_frame = true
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
/// and submit. Returns the submit code of the frame (`0` accepted, `1`
/// retry, `2`+ other results), `-1` when re-entered and `-2` when nothing was
/// staged.
pub fn[T : @engine.TextLayoutPort] SignalMacHost::step(
  self : SignalMacHost,
  shaper : T,
) -> Int32 {
  guard !self.in_step else { return -1 }
  self.in_step = true
  if self.host.state() is Loaded {
    self.host.mount() |> ignore
  }
  self.host.dispatch_pending() |> ignore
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
  self.needs_frame = code == 1
  // Input replayed when the frame settled may have produced work.
  self.apply_platform_actions()
  self.sync_ime_model()
  self.in_step = false
  code
}

///|
/// `0` accepted frames, `1` IME discards the host carried out, `2` queued
/// input, `3` bundle calls, `4` live handles. Unknown kinds read `0`.
pub fn SignalMacHost::stat(self : SignalMacHost, kind : Int32) -> Int32 {
  match kind {
    0 => self.accepted_frames
    1 => self.discards
    2 => self.host.driver().pending_input()
    3 => self.host.bundle_calls()
    4 => self.host.live_handles()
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
  let win = NativeWindow::new(ctx, string_to_utf8_bytes(title), width, height)
  defer win.destroy()
  let shaper = MacosTextShaper::for_window(ctx, win)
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
  mac.step(shaper) |> ignore
  while !mac.exit_requested() {
    // Idle wakes still come at a bounded pace so the bundle can drain
    // asynchronous work.
    let wait_ms = if mac.needs_frame() { 8 } else { 250 }
    let events = ctx.poll_events(wait_ms~)
    mac.handle_events(events)
    if mac.exit_requested() {
      break
    }
    mac.step(shaper) |> ignore
  }
}
