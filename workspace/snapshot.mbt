///|
#derive(Debug)
pub suberror WorkspaceError {
  InvalidGeometry
  InvalidSnapshot
  UnsupportedVersion
  SnapshotTooLarge
}

///|
#derive(Eq, Debug)
pub struct WindowGeometry {
  width_pt : Int32
  height_pt : Int32
}

///|
pub fn WindowGeometry::new(
  width_pt~ : Int32,
  height_pt~ : Int32,
) -> WindowGeometry raise WorkspaceError {
  if width_pt < 1 || width_pt > 16384 || height_pt < 1 || height_pt > 16384 {
    raise InvalidGeometry
  }
  { width_pt, height_pt, }
}

///|
pub struct WorkspaceSnapshot {
  priv dock : @dock.DockLayout
  priv window : WindowGeometry
}

///|
pub let max_snapshot_bytes : Int32 = 1048576

///|
const WORKSPACE_VERSION : Int32 = 1

///|
pub fn WorkspaceSnapshot::new(
  layout : @dock.DockLayout,
  geometry : WindowGeometry,
) -> WorkspaceSnapshot {
  { dock: layout, window: geometry, }
}

///|
pub fn WorkspaceSnapshot::layout(self : WorkspaceSnapshot) -> @dock.DockLayout {
  self.dock
}

///|
pub fn WorkspaceSnapshot::geometry(self : WorkspaceSnapshot) -> WindowGeometry {
  self.window
}

///|
pub fn WorkspaceSnapshot::encode(self : WorkspaceSnapshot) -> String {
  let json : Json = {
    "version": Json(WORKSPACE_VERSION),
    "dock": self.dock.to_json(),
    "window": {
      "width_pt": Json(self.window.width_pt),
      "height_pt": Json(self.window.height_pt),
    },
  }
  json.stringify()
}

///|
fn geometry_dimension(value : Json) -> Int32 raise WorkspaceError {
  guard value is Number(number, ..) &&
    number >= 1.0 &&
    number <= 16384.0 &&
    number == number.to_int().to_double() else {
    raise InvalidGeometry
  }
  number.to_int()
}

///|
pub fn WorkspaceSnapshot::decode(
  text : String,
) -> WorkspaceSnapshot raise WorkspaceError {
  if text.length() > max_snapshot_bytes ||
    @utf8.encode(text).length() > max_snapshot_bytes {
    raise SnapshotTooLarge
  }
  let json = @json.parse(text, reject_duplicate_keys=true) catch {
    _ => raise InvalidSnapshot
  }
  guard json is { "version": Number(version, ..), .. } else {
    raise InvalidSnapshot
  }
  if version != WORKSPACE_VERSION.to_double() {
    raise UnsupportedVersion
  }
  guard json
    is {
      "dock": dock,
      "window": { "width_pt": width, "height_pt": height, .. },
      ..
    } else {
    raise InvalidSnapshot
  }
  let geometry = WindowGeometry::new(
    width_pt=geometry_dimension(width),
    height_pt=geometry_dimension(height),
  )
  let layout = @dock.DockLayout::from_json(dock) catch {
    _ => raise InvalidSnapshot
  }
  WorkspaceSnapshot::new(layout, geometry)
}
