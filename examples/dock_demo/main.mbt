///|
priv struct Demo {
  dock : @dock.DockState
  bounds : @nb.Rect
  checkpoint : String?
  status : String
}

///|
priv enum Msg {
  Dock(@dock.DockEvent)
  Viewport(Float, Float)
  Save
  Restore
}

///|
let initial_width : Int32 = 1000

///|
let initial_height : Int32 = 650

///|
let header_height : Float = 72.0

///|
let theme : @base.Theme = @base.Theme::dark()

///|
fn initial_layout() -> @dock.DockLayout raise @dock.DockError {
  @dock.DockLayout::new(
    Split(
      "Workbench",
      Horizontal,
      0.58,
      Tabs("Documents", ["overview", "changelog"], Some("overview")),
      Split(
        "Utilities",
        Vertical,
        0.54,
        Tabs("Inspector", ["properties"], Some("properties")),
        Tabs("Activity", ["output", "tasks"], Some("output")),
      ),
    ),
  )
}

///|
fn update(state : Demo, msg : Msg) -> Demo {
  match msg {
    Viewport(w, h) => { ..state, bounds: @nb.Rect::new(0.0, 0.0, w, h), }
    Dock(event) => { ..state, dock: state.dock.update(event), }
    Save =>
      {
        ..state,
        checkpoint: Some(state.dock.layout().to_json().stringify()),
        status: "Snapshot saved for this session",
      }
    Restore =>
      if state.checkpoint is Some(snapshot) {
        try {
          let layout = @dock.DockLayout::from_json(@json.parse(snapshot))
          {
            ..state,
            dock: @dock.DockState::new(layout),
            status: "Snapshot restored",
          }
        } catch {
          _ => { ..state, status: "Snapshot could not be restored", }
        }
      } else {
        state
      }
  }
}

///|
fn tab_label(tab : String) -> String {
  match tab {
    "overview" => "Overview"
    "changelog" => "Changelog"
    "properties" => "Properties"
    "output" => "Output"
    "tasks" => "Tasks"
    _ => tab
  }
}

///|
fn content(tab : String) -> @element.Element[Msg] {
  let (section, title, description) = match tab {
    "overview" =>
      (
        "PROJECT NOTES", "Arrange your workspace", "Drag a tab to another pane or drop it between tabs to reorder it. Use the buttons below the pane to move its selected tab with the keyboard.",
      )
    "changelog" =>
      (
        "PROJECT NOTES", "Layout history", "Save a snapshot, then move a tab or resize a pane. Restore brings back the saved tab order, selections and divider positions.",
      )
    "properties" =>
      (
        "PANE INSPECTOR", "Divider controls", "Drag a grip to resize. On a focused grip, use the axis arrows to nudge, Home and End to reach the limits, or Return to center it.",
      )
    "output" =>
      (
        "ACTIVITY", "Ready", "Output follows its tab when you move it to another pane.",
      )
    "tasks" =>
      (
        "ACTIVITY", "No running tasks", "This pane stays available after its last tab moves.",
      )
    _ => ("DOCUMENT", tab, "")
  }
  @element.div()
  .w(Pct(100.0))
  .h(Pct(100.0))
  .padding(24.0)
  .col()
  .gap(12.0)
  .bg(theme.bg_elevated)
  .children([
    @element.text(section, size_pt=11.0, color=theme.accent),
    @element.text(title, size_pt=24.0, color=theme.text_primary),
    @element.text(description, size_pt=14.0, color=theme.text_muted),
  ])
}

///|
fn view(state : Demo, snapshot : Bool) -> @element.Element[Msg] {
  let header = header_height.min(state.bounds.h)
  let bounds = @nb.Rect::new(
    0.0,
    header,
    state.bounds.w,
    state.bounds.h - header,
  )
  let header = @element.div()
    .row()
    .h_pt(header)
    .flex_shrink(0.0)
    .align_items(Center)
    .padding_xy(20.0, 0.0)
    .gap(12.0)
    .overflow(Clip)
    .children([
      @element.div()
      .col()
      .flex_grow(1.0)
      .gap(5.0)
      .children([
        @element.text(
          "Dock workspace",
          size_pt=20.0,
          color=theme.text_primary,
          wrap=false,
        ),
        @element.text(
          state.status,
          size_pt=12.0,
          color=theme.text_muted,
          wrap=false,
        ).ax(role=Status, label=state.status),
      ]),
    ])
  let header = if snapshot {
    header
    .child(@base.button("Save layout", Save, theme, 1UL, primary=true))
    .child(
      @base.button(
        "Restore",
        Restore,
        theme,
        2UL,
        disabled=state.checkpoint is None,
      ),
    )
  } else {
    header
  }
  @element.div()
  .col()
  .w_pt(state.bounds.w)
  .h_pt(state.bounds.h)
  .bg(theme.bg_surface)
  .children([
    header,
    @dock.dock_view(
      state.dock,
      event => Dock(event),
      bounds,
      theme,
      3UL,
      tab_label,
      content,
    ),
  ])
}

///|
fn on_host(signal : @engine.HostSignal) -> Msg? {
  match signal {
    ViewportChanged(w, h, scale) => {
      let scale : Float = if scale > 0.0 { scale } else { 1.0 }
      Some(Viewport(Float::from_int(w) / scale, Float::from_int(h) / scale))
    }
    _ => None
  }
}

///|
fn run() -> Unit raise {
  let dock = @dock.DockState::new(initial_layout())
  let bounds = @nb.Rect::new(
    0.0,
    0.0,
    Float::from_int(initial_width),
    Float::from_int(initial_height),
  )
  let snapshot = @env.args().get(1) == Some("--nb-snapshot")
  @host.run(
    { view: state => view(state, snapshot), update, on_host, },
    { dock, bounds, checkpoint: None, status: "Drag tabs or divider grips", },
    toolbar=@host.Toolbar::new(
      [
        {
          label: "Save layout",
          symbol: "square.and.arrow.down",
          action: _ => Some(Save),
        },
        {
          label: "Restore layout",
          symbol: "arrow.counterclockwise",
          action: state => {
            if state.checkpoint is Some(_) {
              Some(Restore)
            } else {
              None
            }
          },
        },
      ],
      dark=true,
    ),
    title="NativeBit Dock Demo",
    width=initial_width,
    height=initial_height,
    nbax_v4=true,
  )
}

///|
fn main {
  run() catch {
    error => {
      println(@debug.to_string(error))
      @env.exit(1)
    }
  }
}
