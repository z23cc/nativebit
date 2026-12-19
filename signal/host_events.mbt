///|
/// Window events and the frame clock as the driver sees them: the
/// `UnsupportedFeature` halt, discrete-wheel inertia, the clipboard a paste
/// reads, and the window's appearance.

///|
/// Dirty bits that ask for a new frame. After `UnsupportedFeature` the refused
/// frame leaves hit-table work behind; that alone stages nothing, so a halted
/// window is sent a packet only once something changed.
fn SceneDriver::restage_mask(self : SceneDriver) -> UInt32 {
  if self.halted {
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
/// Any input, as in Elm, ends the halt: the refused frame is owed again even
/// when the input changes nothing.
fn SceneDriver::wake(self : SceneDriver) -> Unit {
  if self.halted {
    self.halted = false
    self.scene.mark_dirty(@engine.dirty_paint)
  }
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
  self.frame_time > 0UL &&
  !self.paused() &&
  self.scene.has_active_scroll_inertia()
}

///|
/// One inertia step per staged frame, after input and before layout, as Elm.
fn SceneDriver::tick_inertia(self : SceneDriver) -> Unit {
  if self.inertia_live() {
    self.scene.tick_scroll_inertia(self.frame_time * 1_000_000UL) |> ignore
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
