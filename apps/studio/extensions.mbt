///|
/// Document-specific actions stay on the editor so its generation check still
/// rejects queued shortcuts from a replaced buffer.
fn studio_extensions(
  ui : @widgets.Ui,
  s : Studio,
  sc : @signal.Scope,
) -> @extensions.ExtensionHost[Msg]? {
  let host = @extensions.ExtensionHost::new(sc, msg => s.send(msg))
  let area = (id : String) => {
    () => {
      s.watch()
      s.dock.get().content_bounds(id, s.bounds()).unwrap_or(@nb.Rect::zero())
    }
  }
  let has_buffers = () => {
    s.watch()
    !s.paths().is_empty()
  }
  guard host.install(
    "project",
    commands=[
      @widgets.Command::new(
        1U,
        "Search project",
        OpenSearch,
        shortcut=@widgets.Shortcut::primary(
          @engine.mod_meta,
          'f',
          1U,
          shift=true,
        ).unwrap(),
      ),
      @widgets.Command::new(2U, "Refresh files", Refresh),
      @widgets.Command::new(3U, "Show Files", ShowPanel("Files")),
    ],
    panels=[
      @dock.Panel::new("Files", "Files", (c, body) => {
        files_panel(ui, s, c, body, area("Files"))
      }),
    ],
  ) else {
    return None
  }
  guard host.install(
    "editor",
    commands=[
      @widgets.Command::new(4U, "Open buffers", OpenPicker, enabled=has_buffers),
      @widgets.Command::new(5U, "Next buffer", NextBuffer, enabled=has_buffers),
      @widgets.Command::new(
        6U,
        "Previous buffer",
        PreviousBuffer,
        enabled=has_buffers,
      ),
      @widgets.Command::new(7U, "Show Editor", ShowPanel("Editor")),
    ],
    panels=[
      @dock.Panel::new("Editor", "Editor", (c, body) => {
        editor_panel(ui, s, c, body, area("Editor"))
      }),
    ],
  ) else {
    return None
  }
  guard host.install(
    "console",
    commands=[
      @widgets.Command::new(8U, "Show Terminal", ShowPanel("Terminal")),
      @widgets.Command::new(9U, "Show Activity", ShowPanel("Activity")),
    ],
    panels=[
      @dock.Panel::new("Terminal", "Terminal", (c, body) => {
        terminal_panel(ui, s, c, body, area("Terminal"))
      }),
      @dock.Panel::new("Activity", "Activity", (c, body) => {
        activity_panel(ui, s, c, body)
      }),
    ],
  ) else {
    return None
  }
  host.bind_dock(s.dock)
  Some(host)
}
