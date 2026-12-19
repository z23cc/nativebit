///|
/// Window events and the frame clock as the driver sees them: the
/// `UnsupportedFeature` halt, discrete-wheel inertia, the clipboard a paste
/// reads, and the window's appearance.

///|
/// Rule I: three separate questions, each answered here.
///
/// - Writable: the write gate is open, so no `Retry` holds a packet. Callbacks
///   and stream delivery need it (I1).
/// - Scheduled: frame tasks and inertia run only while the window is neither
///   hidden nor halted (`paused`); commands and streams run either way (I2).
/// - Owed a packet: something the window shows changed (`restage_mask`), or the
///   window was shown again (`exposed`). Ending a halt is not one (I3).

///|
/// Dirty bits that ask for a new frame. A frame the window refused leaves
/// hit-table work behind; that alone stages nothing, so after a refusal a
/// packet is sent only once something changed.
fn SceneDriver::restage_mask(self : SceneDriver) -> UInt32 {
  if self.refused_hits {
    @engine.dirty_view |
    @engine.dirty_layout |
    @engine.dirty_paint |
    @engine.dirty_scroll
  } else {
    0xFFFF_FFFFU
  }
}

///|
/// Frame tasks wait while the window is hidden or halted; commands and
/// streams are still delivered.
fn SceneDriver::paused(self : SceneDriver) -> Bool {
  self.occluded || self.halted
}

///|
/// Any input, as in Elm, ends the halt. That only lets frame tasks and inertia
/// run again: a packet is sent once the input changes something.
fn SceneDriver::wake(self : SceneDriver) -> Unit {
  self.halted = false
}

///|
/// A window shown again has lost what it drew while hidden.
fn SceneDriver::exposed(self : SceneDriver) -> Unit {
  self.wake()
  self.scene.mark_dirty(@engine.dirty_paint)
}

///|
/// Discrete-wheel inertia runs on the host's frame clock: none before
/// `set_frame_time`, and none while hidden or halted.
fn SceneDriver::inertia_live(self : SceneDriver) -> Bool {
  self.frame_ns > 0UL &&
  !self.paused() &&
  self.scene.has_active_scroll_inertia()
}

///|
/// One inertia step per staged frame, after input and before layout, as Elm.
fn SceneDriver::tick_inertia(self : SceneDriver) -> Unit {
  if self.inertia_live() {
    self.scene.tick_scroll_inertia(self.frame_ns) |> ignore
    self.drop_scroll_settled()
  }
}

///|
/// Signal has no scroll-settled action: a click handler or host action on a
/// scroll node answers a press. What the engine reports when a scroll on such
/// a node comes to rest is dropped here, so it neither piles up nor fires the
/// click.
fn SceneDriver::drop_scroll_settled(self : SceneDriver) -> Unit {
  self.scene.take_scroll_settled() |> ignore
}

///|
/// The node window key focus reaches, as Elm's `active_ime_candidate`: none
/// while the window is blurred. The IME owner, the text overlay with its caret,
/// and the caret reveal all follow it, so a blurred window draws no caret and
/// scrolls no field back to one.
fn SceneDriver::window_text_focus(self : SceneDriver) -> @engine.StableId {
  if self.window_focused {
    self.owner_focus()
  } else {
    @engine.StableId::invalid()
  }
}

///|
/// What the clipboard holds once the host applies the writes still queued:
/// a paste after a cut or copy in the same batch reads that text.
fn SceneDriver::pending_clipboard(self : SceneDriver) -> String? {
  for i = self.outbox.length() - 1; i >= 0; i = i - 1 {
    if self.outbox[i] is ClipboardWrite(text) {
      return Some(text)
    }
  }
  None
}

///|
/// Whether the window shows a dark appearance, as the host last reported.
/// Read inside an effect or memo, it follows `AppearanceChanged`; a change no
/// one reads draws nothing.
pub fn SceneDriver::dark_appearance(self : SceneDriver) -> Bool {
  self.dark.get()
}

///|
/// The host's `AppearanceChanged`, applied in input order.
pub fn SceneDriver::push_appearance(self : SceneDriver, dark : Bool) -> Unit {
  let apply = () => {
    self.invoke_app(() => self.dark.set_if_changed(dark) |> ignore)
  }
  guard self.begin_consume(Deliver(apply)) else { return }
  apply()
  self.end_consume()
}

///|
/// The host's `WindowFocusChanged`, applied in input order.
pub fn SceneDriver::push_window_focus(
  self : SceneDriver,
  focused : Bool,
) -> Unit {
  let apply = () => self.apply_window_focus(focused)
  guard self.begin_consume(Deliver(apply)) else { return }
  apply()
  self.end_consume()
}

///|
/// Window key focus moves the IME owner the way a focus move does, through
/// `sync_ime_owner`: a blur ends the owner's session and a refocus opens a new
/// one. A blur keeps what was being composed, as Elm does: it is committed,
/// then the host's composition ends under its old session, so a late host
/// commit of the same text is stale and dropped.
fn SceneDriver::apply_window_focus(self : SceneDriver, focused : Bool) -> Unit {
  guard focused != self.window_focused else { return }
  self.window_focused = focused
  if !focused &&
    self.fields.get(self.ime_owner) is Some(Plain(b, key)) &&
    b.is_composing() {
    self.edit_field(Plain(b, key), _ => {
      b.unmark() |> ignore
      true
    })
    |> ignore
    self.outbox.push(DiscardIme(self.ime_session))
  }
  if self.sync_ime_owner() {
    self.scene.mark_dirty(@engine.dirty_paint)
  }
  if !focused {
    self.focus_floor = self.ime_session
  }
}

///|
/// Elm's `L0` for the window: no key reaches a window without key focus, and a
/// key stamped with a session that ended before the last blur was typed then.
/// An unstamped key (no IME session) and one stamped after a Tab or click
/// within the window still route.
fn SceneDriver::typed_while_focused(
  self : SceneDriver,
  session : UInt32,
) -> Bool {
  self.window_focused && (session == 0U || session >= self.focus_floor)
}
