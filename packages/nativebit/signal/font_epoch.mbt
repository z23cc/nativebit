///|
/// The font epoch is the host's, and it is shared: one window's `NeedReshape`
/// resets the font table every window of the context shapes against, and a
/// shaper may move it in the middle of a pass. A pass that saw it move holds
/// shape ids of a font table that is gone, so it is never submitted: the scene
/// releases what it shaped since and forgets the rest
/// (`Scene::discard_if_font_epoch_moved`), and the pass runs again.

///|
/// Whether the font epoch moved away from `before` while this pass shaped, the
/// pass discarded if it did.
fn SceneDriver::epoch_moved(
  self : SceneDriver,
  shaper : &@engine.TextLayoutPort,
  before : UInt32,
) -> Bool {
  self.scene.discard_if_font_epoch_moved(shaper, before, self.vw, self.vh)
}

///|
/// A forced layout between frames, for an edit that moves by visual lines.
/// `false` when the font epoch moved meanwhile: the layout is discarded and the
/// next frame lays out again.
fn SceneDriver::layout_for_input(
  self : SceneDriver,
  shaper : &@engine.TextLayoutPort,
) -> Bool {
  let before = shaper.font_epoch()
  self.run_layout(shaper)
  !self.epoch_moved(shaper, before)
}

///|
/// Shared across the windows of one application.
struct FontHost {
  book : @engine.FontBook
  drivers : Array[SceneDriver]
}

///|
pub fn FontHost::new(book : @engine.FontBook) -> FontHost {
  { book, drivers: [], }
}

///|
/// Keep Ui while loading or on failure. Successful callbacks run before layout.
pub fn SceneDriver::register_font(
  self : SceneDriver,
  faces : Array[@engine.FontFace],
  done~ : (@engine.FontResult) -> Unit,
) -> Unit {
  guard self.surface_host() is Some(h) && h.fonts is Some(f) else {
    return done(Err(Unavailable))
  }
  f.book.register(faces, done~)
}

///|
pub fn SceneDriver::fonts_ready(self : SceneDriver) -> Bool {
  self.surface_host() is Some(h) &&
  h.fonts is Some(f) &&
  f.book.ready() &&
  !f.drivers.any(d => d.ime_model() is Some(m) && m.marked_len > 0)
}

///|
pub fn SceneDriver::publish_fonts(self : SceneDriver) -> Unit {
  if self.fonts_ready() &&
    self.surface_host() is Some(h) &&
    h.fonts is Some(f) &&
    f.book.flush() {
    for d in f.drivers {
      d.scene.mark_dirty(@engine.dirty_layout | @engine.dirty_paint)
    }
  }
}
