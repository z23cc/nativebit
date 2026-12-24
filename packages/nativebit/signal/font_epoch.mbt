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
  choose : ((UInt32) -> Unit)?
  missing : ((UInt32, UInt32) -> Bool)?
  mut current : UInt32
}

///|
pub fn FontHost::new(
  book : @engine.FontBook,
  choose? : (UInt32) -> Unit,
  missing? : (UInt32, UInt32) -> Bool,
) -> FontHost {
  { book, drivers: [], choose, missing, current: 0U, }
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

///|
/// Ui restores the system face. Never invalidate an active composition.
pub fn SceneDriver::set_default_font(
  self : SceneDriver,
  family : @engine.FontFamily,
) -> Bool {
  guard self.surface_host() is Some(h) &&
    h.fonts is Some(f) &&
    f.choose is Some(choose) &&
    f.book.published_slot(family) is Some(slot) else {
    return false
  }
  if f.current == slot {
    return true
  }
  guard !f.drivers.any(d => d.ime_model() is Some(m) && m.marked_len > 0) else {
    return false
  }
  choose(slot)
  f.current = slot
  for d in f.drivers {
    d.scene.mark_dirty(@engine.dirty_layout | @engine.dirty_paint)
  }
  true
}

///|
/// Report a transition to missing once, even if a download changes the
/// epoch but provides no additional coverage. Canvas lacks glyph IDs.
pub fn WorkbenchExt::on_missing_glyphs(
  self : WorkbenchExt,
  node : NodeHandle,
  report : (String) -> Unit,
) -> Result[Unit, @engine.FontError] {
  let d = self.driver()
  guard d.surface_host() is Some(h) &&
    h.fonts is Some(f) &&
    f.missing is Some(missing) else {
    return Err(Unavailable)
  }
  let mut last = None
  let mut absent = None
  let mut pending = None
  self.attach(
    ExtPart::new(
      on_submit=res => {
        guard res is Accepted &&
          node.is_alive() &&
          d.scene().shaped_of(node.id()) is Some(p) &&
          d.scene().text_of(node.id()) is Some((text, _)) else {
          return
        }
        let key = (p.shape_id, p.font_epoch, text)
        if last == Some(key) {
          return
        }
        last = Some(key)
        if missing(d.window_id(), p.shape_id) {
          if absent != Some(text) {
            pending = Some(text)
          }
          absent = Some(text)
        } else {
          absent = None
        }
      },
      needs_frame=() => pending is Some(_),
      before_layout=_ => {
        if pending is Some(text) {
          pending = None
          if node.is_alive() {
            d.invoke_app(() => report(text))
          }
        }
      },
    ),
    owner=node.scope(),
  )
  Ok(())
}
