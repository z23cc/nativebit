///|
/// What a window is to the group.
#derive(Eq, Debug)
pub(all) enum WindowRole {
  /// A top-level window that lives on its own.
  Peer
  /// A panel owned by the window with this id. It never outlives its owner: closing the owner
  /// closes the panel first.
  AuxPanel(UInt32)
}

///|
/// Which text and resource domain a window shapes in.
#derive(Eq, Debug)
pub(all) enum WindowDomain {
  /// The application's shared domain (main and peer windows).
  Shared
  /// A domain of its own, e.g. an Inspector panel. A platform without isolated domains uses the
  /// shared one.
  Isolated
}

///|
/// A native toolbar button. `enabled` reads the app's Signals: it sets the button's state after
/// each step and is checked again when a press arrives.
pub(all) struct ToolbarItem {
  label : String
  symbol : String
  enabled : () -> Bool
  on_click : () -> Unit
}

///|
/// A native toolbar, as `@macos.SignalToolbar::grouped` lays it out: navigation next to the
/// title, then the groups. Item indices count navigation first. Windows draws none.
pub(all) struct ToolbarSpec {
  groups : Array[Array[ToolbarItem]]
  navigation : Array[ToolbarItem]
  dark : Bool
}

///|
pub fn ToolbarSpec::new(
  groups : Array[Array[ToolbarItem]],
  navigation~ : Array[ToolbarItem] = [],
  dark~ : Bool = false,
) -> ToolbarSpec {
  { groups, navigation, dark, }
}

///|
/// What a platform needs to create one native window. The window is created hidden; the group
/// shows it once the driver is bound.
pub(all) struct WindowRequest {
  /// The window's host, from the `open` factory. A platform sets the primary modifier on its
  /// driver before the first step mounts the bundle.
  host : @runtime_abi.RuntimeHost
  title : String
  width : Int32
  height : Int32
  role : WindowRole
  domain : WindowDomain
  toolbar : ToolbarSpec?
}

///|
/// One native window, as the platform's factory hands it to the group. The group calls these in
/// a fixed order: `bind_window` with `dialogs`, `show`, `metrics`, then `step` each turn; on the
/// way out `set_frame_demand(false)`, `release_shapes` and `destroy`. A native shaper stays inside
/// `step` and `release_shapes`, so the group is not instantiated per shaper.
pub(all) struct NativeWindowOps {
  /// Strictly increasing and nonzero across the run, as the native ledger stamps it.
  window_id : UInt32
  port : &@signal_host.SignalWindowPort
  /// The window's own file dialog port; the group wraps it to route completions back here.
  dialogs : &@host.DialogPort
  show : () -> Unit
  /// `(width_pt, height_pt, scale)` of the shown window.
  metrics : () -> (Float, Float, Float)
  /// One paced step with the window's shaper (`SignalHost::step_paced`).
  step : (@signal_host.SignalHost) -> @signal_host.StepReport?
  set_frame_demand : (Bool) -> Unit
  /// Releases the scene's shaped text with the window's shaper (`Scene::release_all_shapes`).
  release_shapes : (@engine.Scene) -> Unit
  destroy : () -> Unit
  /// Runs the toolbar item at an index, when the window has a toolbar.
  toolbar_action : ((UInt32) -> Unit)?
  /// Brings native chrome (the toolbar's enabled state) up to date after a step.
  sync_chrome : () -> Unit
}

///|
/// Who owns the app's quit request.
#derive(Eq, Debug)
pub(all) enum QuitState {
  Idle
  /// Waiting for every guarded window to be ready to answer.
  Pending(UInt64)
  /// Every guarded window allowed it; the group is closing.
  Accepted(UInt64)
}

///|
/// Why a window manager call was refused.
#derive(Debug)
pub(all) suberror WindowManagerError {
  /// Windows open only in `start` and `on_turn`, outside dispatch, steps, live resize and
  /// window callbacks.
  OutsideTurn
  /// The group stopped: it is quitting or its last window went.
  GroupStopped
  /// The native window id is zero or not above every earlier one.
  InvalidWindowId(UInt32)
  /// An `AuxPanel` names no open window.
  UnknownOwner(UInt32)
}
