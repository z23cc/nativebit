///|
/// A window's trusted, compiled-in extensions. Actions stay in the application's
/// message type. Only stable panel IDs belong in the workspace snapshot.
pub struct ExtensionHost[A] {
  priv owner : @signal.Scope
  priv commands : @widgets.CommandRegistry[A]
  priv panels : @dock.PanelRegistry
  priv installed : Map[String, @signal.Scope]
  priv revision : @signal.Signal[Int32]
}

///|
pub fn[A] ExtensionHost::new(
  owner : @signal.Scope,
  send : (A) -> Unit,
) -> ExtensionHost[A] {
  {
    owner,
    commands: @widgets.CommandRegistry::new(owner, send),
    panels: @dock.PanelRegistry::new(owner),
    installed: {},
    revision: owner.signal(0),
  }
}

///|
/// The child scope owns both registrations. Nothing calls application code
/// until both succeed. An activation may register cleanup or dispose itself.
pub fn[A] ExtensionHost::install(
  self : ExtensionHost[A],
  id : String,
  commands~ : Array[@widgets.Command[A]] = [],
  panels~ : Array[@dock.Panel] = [],
  activate~ : (@signal.Scope) -> Unit = _ => (),
) -> Bool {
  guard id != "" &&
    !self.installed.contains(id) &&
    !self.owner.is_disposed() &&
    !self.owner.graph().is_write_gate_closed() else {
    return false
  }
  // A rollback after publishing commands would wake readers of items(),
  // including the effect attempting this installation. Check panels first.
  guard self.panels.can_register(self.owner, panels) else { return false }
  let sc = self.owner.child()
  guard self.commands.register(sc, commands) && self.panels.register(sc, panels) else {
    sc.dispose()
    return false
  }
  self.installed[id] = sc
  self.revision.update(n => n + 1)
  sc.on_cleanup(() => {
    self.installed.remove(id)
    self.revision.update(n => n + 1)
  })
  activate(sc)
  !sc.is_disposed()
}

///|
pub fn[A] ExtensionHost::uninstall(
  self : ExtensionHost[A],
  id : String,
) -> Bool {
  guard !self.owner.is_disposed() &&
    !self.owner.graph().is_write_gate_closed() &&
    self.installed.get(id) is Some(sc) &&
    !sc.is_disposed() else {
    return false
  }
  sc.dispose()
  true
}

///|
/// Tracked read in installation order.
pub fn[A] ExtensionHost::ids(self : ExtensionHost[A]) -> Array[String] {
  if self.owner.is_disposed() {
    return []
  }
  self.revision.get() |> ignore
  self.installed.keys().collect()
}

///|
pub fn[A] ExtensionHost::items(
  self : ExtensionHost[A],
) -> Array[@widgets.CommandItem] {
  self.commands.items()
}

///|
pub fn[A] ExtensionHost::bindings(
  self : ExtensionHost[A],
) -> Array[(UInt32, () -> Unit)] {
  self.commands.bindings()
}

///|
pub fn[A] ExtensionHost::run(self : ExtensionHost[A], id : UInt32) -> Bool {
  self.commands.run(id)
}

///|
pub fn[A] ExtensionHost::panel_ids(self : ExtensionHost[A]) -> Array[String] {
  self.panels.ids()
}

///|
pub fn[A] ExtensionHost::panel_title(
  self : ExtensionHost[A],
  id : String,
) -> String {
  self.panels.title(id)
}

///|
pub fn[A] ExtensionHost::mount_panel(
  self : ExtensionHost[A],
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  id : String,
) -> Bool {
  self.panels.mount(sc, parent, id)
}

///|
/// Bind once per Dock on the same graph. The host owns the complete set of
/// panel IDs. Install the initial panels before binding a restored layout.
pub fn[A] ExtensionHost::bind_dock(
  self : ExtensionHost[A],
  state : @signal.Signal[@dock.DockState],
) -> Unit {
  // Only a change in contributions should reconcile the live tree. Dragging
  // a tab must not cause a second layout write or cancel the current drag.
  self.owner.effect(() => {
    let current = state.peek().layout()
    let next = current.reconcile_panels(self.panel_ids()) catch { _ => return }
    if next.root() != current.root() {
      state.set(@dock.DockState::new(next))
    }
  })
}
