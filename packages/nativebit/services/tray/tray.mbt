///|
pub(all) struct Icon {
  image : @engine.PixelBuffer
  template : Bool
  tooltip : String
  title : String
  menu : Array[@menu.MenuRow]
}

///|
pub(all) enum Event {
  Click(@nb.Rect)
  Secondary(@nb.Rect)
  Pick(UInt32)
}

///|
pub struct Item {
  update : (Icon) -> Result[Unit, @services.Failure]
  remove : () -> Unit
}

///|
struct Source {
  mut active : ((Event) -> Unit)?
  mut write : ((Icon, FixedArray[Byte]) -> Bool)?
  mut clear : () -> Unit
  mut closed : Bool
}

///|
pub fn Source::new() -> Source {
  { active: None, write: None, clear: () => (), closed: false, }
}

///|
/// Attach the desktop port or a recording fake.
pub fn Source::connect(
  self : Source,
  write : (Icon, FixedArray[Byte]) -> Bool,
  clear : () -> Unit,
) -> Unit {
  guard !self.closed && self.write is None else { return }
  self.write = Some(write)
  self.clear = clear
}

///|
pub fn Source::send(self : Source, event : Event) -> Unit {
  if self.active is Some(f) {
    f(event)
  }
}

///|
pub fn Source::close(self : Source) -> Unit {
  self.closed = true
  if self.active is Some(_) {
    self.active = None
    (self.clear)()
  }
}

///|
pub fn Source::show(
  self : Source,
  sc : @signal.Scope,
  icon : Icon,
  on_event : (Event) -> Unit,
) -> Result[Item, @services.Failure] {
  guard !self.closed && !sc.is_disposed() else { return Err(Closed) }
  guard self.active is None else { return Err(Busy) }
  guard self.write is Some(write) else { return Err(Absent(Unsupported)) }
  let mut live = true
  fn update(i : Icon) -> Result[Unit, @services.Failure] {
    guard live && !self.closed else { return Err(Closed) }
    guard i.image.width_px == i.image.height_px &&
      i.image.width_px <= 512 &&
      i.tooltip.length() < 128 &&
      !i.tooltip.contains("\u0000") &&
      i.title.length() <= 256 &&
      !i.title.contains("\u0000") else {
      return Err(Invalid)
    }
    let bytes = @menu.encode_menu_snapshot({ revision: 1UL, items: i.menu, }) catch {
      _ => return Err(Invalid)
    }
    if write(i, bytes) {
      Ok(())
    } else {
      Err(Blocked)
    }
  }
  if update(icon) is Err(e) {
    return Err(e)
  }
  self.active = Some(on_event)
  let remove = () => {
    if live && !self.closed {
      live = false
      self.active = None
      (self.clear)()
    }
  }
  sc.on_cleanup(remove)
  Ok({ update, remove, })
}
