///|
struct Recents {
  record : (String) -> Bool
  menu : (FixedArray[Byte]) -> Bool
}

///|
pub fn Recents::new(
  record~ : (String) -> Bool,
  menu~ : (FixedArray[Byte]) -> Bool,
) -> Recents {
  { record, menu, }
}

///|
pub fn Recents::add(
  self : Recents,
  path : String,
) -> Result[Unit, @services.Failure] {
  guard @links.valid_target(path) &&
    (
      path.has_prefix("/") ||
      path.has_prefix("\\\\") ||
      (
        path.length() > 2 &&
        path[1] == 58 &&
        path[2] is (47 | 92) &&
        path[0] is (65..<=90 | 97..<=122)
      )
    ) else {
    return Err(Invalid)
  }
  if (self.record)(path) {
    Ok(())
  } else {
    Err(Blocked)
  }
}

///|
pub fn Recents::clear(self : Recents) -> Result[Unit, @services.Failure] {
  if (self.record)("") {
    Ok(())
  } else {
    Err(Blocked)
  }
}

///|
/// Dock on macOS. Windows tasks require enabled top-level actions.
pub fn Recents::tasks(
  self : Recents,
  rows : Array[@menu.MenuRow],
) -> Result[Unit, @services.Failure] {
  let bytes = @menu.encode_menu_snapshot({ revision: 1UL, items: rows, }) catch {
    _ => return Err(Invalid)
  }
  if (self.menu)(bytes) {
    Ok(())
  } else {
    Err(Blocked)
  }
}
