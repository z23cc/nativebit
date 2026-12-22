///|
test "window geometry requires each dimension to be between 1 and 16384 points" {
  let min_width = @workspace.WindowGeometry::new(width_pt=1, height_pt=16384)
  assert_eq(min_width.width_pt, 1)
  assert_eq(min_width.height_pt, 16384)
  let max_width = @workspace.WindowGeometry::new(width_pt=16384, height_pt=1)
  assert_eq(max_width.width_pt, 16384)
  assert_eq(max_width.height_pt, 1)
  for invalid in [-1, 0, 16385] {
    let bad_width = Ok(
      @workspace.WindowGeometry::new(width_pt=invalid, height_pt=600),
    ) catch {
      error => Err(error)
    }
    let bad_height = Ok(
      @workspace.WindowGeometry::new(width_pt=800, height_pt=invalid),
    ) catch {
      error => Err(error)
    }
    assert_true(
      bad_width is Err(@workspace.WorkspaceError::InvalidGeometry),
      msg="width_pt=\{invalid}",
    )
    assert_true(
      bad_height is Err(@workspace.WorkspaceError::InvalidGeometry),
      msg="height_pt=\{invalid}",
    )
  }
}

///|
test "workspace snapshot round trips split layout and point dimensions" {
  let root = @dock.DockNode::Split(
    "main",
    Vertical,
    0.625,
    Tabs("editors", ["notes", "草稿"], Some("草稿")),
    Tabs("tools", ["output"], Some("output")),
  )
  let layout = @dock.DockLayout::new(root)
  let geometry = @workspace.WindowGeometry::new(width_pt=1024, height_pt=768)
  let snapshot = @workspace.WorkspaceSnapshot::new(layout, geometry)
  let decoded = @workspace.WorkspaceSnapshot::decode(snapshot.encode())
  assert_eq(decoded.layout().root(), root)
  assert_eq(decoded.geometry().width_pt, 1024)
  assert_eq(decoded.geometry().height_pt, 768)
}

///|
test "workspace snapshot rejects malformed JSON, unsupported versions and invalid dimensions" {
  let layout = @dock.DockLayout::new(Tabs("editors", ["notes"], Some("notes")))
  let geometry = @workspace.WindowGeometry::new(width_pt=1024, height_pt=768)
  let snapshot = @workspace.WorkspaceSnapshot::new(layout, geometry)
  guard @json.parse(snapshot.encode()) is Object(fields) else {
    fail("expected a workspace JSON object")
  }
  for text in ["{", "[]", "{}"] {
    let result = Ok(@workspace.WorkspaceSnapshot::decode(text)) catch {
      error => Err(error)
    }
    assert_true(
      result is Err(@workspace.WorkspaceError::InvalidSnapshot),
      msg=text,
    )
  }
  let unsupported = fields.copy()
  unsupported["version"] = Json(999)
  let result = Ok(
    @workspace.WorkspaceSnapshot::decode(Json::object(unsupported).stringify()),
  ) catch {
    error => Err(error)
  }
  assert_true(result is Err(@workspace.WorkspaceError::UnsupportedVersion))
  let malformed = fields.copy()
  malformed["dock"] = Json::null()
  let result = Ok(
    @workspace.WorkspaceSnapshot::decode(Json::object(malformed).stringify()),
  ) catch {
    error => Err(error)
  }
  assert_true(result is Err(@workspace.WorkspaceError::InvalidSnapshot))
  let invalid_windows : Array[(String, Json)] = [
    ("zero width", { "width_pt": Json(0), "height_pt": Json(768) }),
    ("oversize height", { "width_pt": Json(1024), "height_pt": Json(16385) }),
    ("fractional width", { "width_pt": Json(1024.5), "height_pt": Json(768) }),
  ]
  for (label, window) in invalid_windows {
    let modified = fields.copy()
    modified["window"] = window
    let result = Ok(
      @workspace.WorkspaceSnapshot::decode(Json::object(modified).stringify()),
    ) catch {
      error => Err(error)
    }
    assert_true(
      result is Err(@workspace.WorkspaceError::InvalidGeometry),
      msg=label,
    )
  }
}

///|
test "workspace snapshot decoding caps the UTF-8 byte count at one MiB" {
  let layout = @dock.DockLayout::new(
    Tabs("editors", ["草稿"], Some("草稿")),
  )
  let geometry = @workspace.WindowGeometry::new(width_pt=1024, height_pt=768)
  let snapshot = @workspace.WorkspaceSnapshot::new(layout, geometry)
  let encoded = snapshot.encode()
  let padded = encoded + " ".repeat(1048576 - @utf8.encode(encoded).length())
  let decoded = @workspace.WorkspaceSnapshot::decode(padded)
  assert_eq(decoded.layout().root(), layout.root())
  let oversized = Ok(@workspace.WorkspaceSnapshot::decode(padded + " ")) catch {
    error => Err(error)
  }
  assert_true(oversized is Err(@workspace.WorkspaceError::SnapshotTooLarge))
}

///|
test "workspace restore reconciles registered tabs while retaining saved layout and geometry" {
  let saved_layout = @dock.DockLayout::new(
    Split(
      "saved-split",
      Horizontal,
      0.375,
      Tabs("saved-editors", ["removed", "notes", "outline"], Some("removed")),
      Tabs("saved-tools", ["output", "terminal"], Some("terminal")),
    ),
  )
  let default_layout = @dock.DockLayout::new(
    Split(
      "default-split",
      Vertical,
      0.5,
      Tabs("default-tools", ["output", "new-z", "terminal"], Some("output")),
      Tabs("default-editors", ["outline", "new-a", "notes"], Some("outline")),
    ),
  )
  let saved_geometry = @workspace.WindowGeometry::new(
    width_pt=1120,
    height_pt=720,
  )
  let default_geometry = @workspace.WindowGeometry::new(
    width_pt=800,
    height_pt=600,
  )
  let saved = @workspace.WorkspaceSnapshot::new(saved_layout, saved_geometry)
  let defaults = @workspace.WorkspaceSnapshot::new(
    default_layout, default_geometry,
  )
  let restored = @workspace.WorkspaceSnapshot::restore(saved, defaults)
  assert_eq(
    restored.layout().root(),
    Split(
      "saved-split",
      Horizontal,
      0.375,
      Tabs(
        "saved-editors",
        ["notes", "outline", "new-z", "new-a"],
        Some("notes"),
      ),
      Tabs("saved-tools", ["output", "terminal"], Some("terminal")),
    ),
  )
  assert_eq(restored.geometry().width_pt, 1120)
  assert_eq(restored.geometry().height_pt, 720)
}
