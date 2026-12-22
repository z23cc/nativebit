///|
pub struct Panel {
  priv id : String
  priv title : String
  priv build : (@sg.Scope, @sg.NodeHandle) -> Unit
}

///|
pub fn Panel::new(
  id : String,
  title : String,
  build : (@sg.Scope, @sg.NodeHandle) -> Unit,
) -> Panel {
  { id, title, build, }
}

///|
priv struct PanelEntry {
  gen : UInt64
  panel : Panel
}

///|
priv struct PanelSlot {
  scope : @sg.Scope
  gen : @sg.Signal[UInt64]
}

///|
fn PanelSlot::new(owner : @sg.Scope, generation : UInt64) -> PanelSlot {
  let scope = owner.child()
  let gen = scope.signal(generation)
  // The slot dies before the registry. Wake external labels while they
  // are still subscribed, before Signal drops its observers.
  scope.on_cleanup(() => gen.set_if_changed(0UL) |> ignore)
  { scope, gen, }
}

///|
priv struct MountInstance {
  mut child_scope : @sg.Scope?
  mut mounted_gen : UInt64
}

///|
fn MountInstance::release_child(self : MountInstance) -> Unit {
  if self.child_scope is Some(child) {
    self.child_scope = None
    self.mounted_gen = 0UL
    child.dispose()
  } else {
    self.mounted_gen = 0UL
  }
}

///|
pub struct PanelRegistry {
  priv owner : @sg.Scope
  priv mut next_gen : UInt64
  priv mut next_mount_id : UInt64
  priv entries : Map[String, PanelEntry]
  priv order : Array[String]
  priv ids_sig : @sg.Signal[Array[String]]
  priv slots : Map[String, PanelSlot]
  priv mounts_by_id : Map[String, Map[UInt64, MountInstance]]
}

///|
pub fn PanelRegistry::new(owner : @sg.Scope) -> PanelRegistry {
  let registry : PanelRegistry = {
    owner,
    next_gen: 1UL,
    next_mount_id: 1UL,
    entries: Map([]),
    order: [],
    ids_sig: owner.signal([]),
    slots: Map([]),
    mounts_by_id: Map([]),
  }
  owner.on_cleanup(() => registry.teardown())
  registry
}

///|
fn PanelRegistry::teardown(self : PanelRegistry) -> Unit {
  let active : Array[MountInstance] = []
  for _, mounts in self.mounts_by_id {
    for _, inst in mounts {
      active.push(inst)
    }
  }
  self.mounts_by_id.clear()
  self.entries.clear()
  self.ids_sig.set([])
  self.order.clear()
  self.order.shrink_to_fit()
  self.slots.clear()
  for inst in active {
    inst.release_child()
  }
}

///|
fn PanelRegistry::maybe_prune_slot(self : PanelRegistry, id : String) -> Unit {
  if self.entries.contains(id) {
    return
  }
  if self.slots.get(id) is Some(slot) && slot.gen.subscriber_count() == 0 {
    self.slots.remove(id)
    slot.scope.dispose()
  }
}

///|
fn PanelRegistry::maybe_sweep_slots(self : PanelRegistry) -> Unit {
  let limit = self.entries.length() * 2 + 16
  if self.slots.length() <= limit {
    return
  }
  let stale : Array[String] = []
  for id, slot in self.slots {
    if !self.entries.contains(id) && slot.gen.subscriber_count() == 0 {
      stale.push(id)
    }
  }
  for id in stale {
    if self.slots.get(id) is Some(slot) {
      self.slots.remove(id)
      slot.scope.dispose()
    }
  }
}

///|
fn PanelRegistry::detach_mount(
  self : PanelRegistry,
  id : String,
  mount_id : UInt64,
) -> Unit {
  if self.mounts_by_id.get(id) is Some(mounts) {
    mounts.remove(mount_id)
    if mounts.is_empty() {
      self.mounts_by_id.remove(id)
    }
  }
}

///|
fn PanelRegistry::release_mounts_for(self : PanelRegistry, id : String) -> Unit {
  guard self.mounts_by_id.get(id) is Some(mounts) else { return }
  let active : Array[MountInstance] = []
  for _, inst in mounts {
    active.push(inst)
  }
  for inst in active {
    inst.release_child()
  }
}

///|
fn PanelRegistry::unregister(
  self : PanelRegistry,
  registered : Array[(String, UInt64)],
) -> Unit {
  if self.owner.is_disposed() {
    return
  }
  let removed : Array[String] = []
  for item in registered {
    let (id, gen) = item
    if self.entries.get(id) is Some(current) && current.gen == gen {
      self.entries.remove(id)
      removed.push(id)
    }
  }
  if removed.is_empty() {
    return
  }
  let removed_set : Map[String, Bool] = Map([])
  for id in removed {
    removed_set[id] = true
  }
  self.order.retain(id => !removed_set.contains(id))
  if self.order.is_empty() {
    self.order.shrink_to_fit()
  }
  self.ids_sig.set(self.order.copy())
  for id in removed {
    if self.slots.get(id) is Some(slot) {
      slot.gen.set(0UL)
    }
  }
  for id in removed {
    self.release_mounts_for(id)
  }
  for id in removed {
    self.maybe_prune_slot(id)
  }
  self.maybe_sweep_slots()
}

///|
/// Check a batch without publishing it or subscribing the caller to registry changes.
pub fn PanelRegistry::can_register(
  self : PanelRegistry,
  sc : @sg.Scope,
  panels : Array[Panel],
) -> Bool {
  if self.owner.is_disposed() || sc.is_disposed() {
    return false
  }
  if !physical_equal(sc.graph(), self.owner.graph()) {
    return false
  }
  if panels.is_empty() {
    return true
  }
  let seen : Map[String, Bool] = Map([])
  for panel in panels {
    if panel.id.is_empty() ||
      self.entries.contains(panel.id) ||
      seen.contains(panel.id) {
      return false
    }
    seen[panel.id] = true
  }
  true
}

///|
pub fn PanelRegistry::register(
  self : PanelRegistry,
  sc : @sg.Scope,
  panels : Array[Panel],
) -> Bool {
  guard self.can_register(sc, panels) else { return false }
  if panels.is_empty() {
    return true
  }
  let registered : Array[(String, UInt64)] = []
  for panel in panels {
    let gen = self.next_gen
    self.next_gen = self.next_gen + 1UL
    self.entries[panel.id] = { gen, panel, }
    self.order.push(panel.id)
    registered.push((panel.id, gen))
    match self.slots.get(panel.id) {
      Some(slot) => slot.gen.set(gen)
      None => self.slots[panel.id] = PanelSlot::new(self.owner, gen)
    }
  }
  self.ids_sig.set(self.order.copy())
  self.maybe_sweep_slots()
  sc.on_cleanup(() => self.unregister(registered))
  true
}

///|
pub fn PanelRegistry::ids(self : PanelRegistry) -> Array[String] {
  if self.owner.is_disposed() {
    return []
  }
  self.ids_sig.get().copy()
}

///|
pub fn PanelRegistry::title(self : PanelRegistry, id : String) -> String {
  if self.owner.is_disposed() {
    return id
  }
  match self.slots.get(id) {
    Some(slot) => slot.gen.get() |> ignore
    None => {
      let slot = PanelSlot::new(self.owner, 0UL)
      slot.gen.get() |> ignore
      if slot.gen.subscriber_count() > 0 {
        self.slots[id] = slot
        self.maybe_sweep_slots()
      } else {
        slot.scope.dispose()
      }
    }
  }
  match self.entries.get(id) {
    Some(entry) if !entry.panel.title.is_empty() => entry.panel.title
    _ => id
  }
}

///|
pub fn PanelRegistry::mount(
  self : PanelRegistry,
  sc : @sg.Scope,
  parent : @sg.NodeHandle,
  id : String,
) -> Bool {
  if self.owner.is_disposed() || sc.is_disposed() {
    return false
  }
  if !physical_equal(sc.graph(), self.owner.graph()) {
    return false
  }
  if !parent.is_alive() || parent.is_virtual_list() {
    return false
  }
  if !physical_equal(parent.scope().graph(), self.owner.graph()) {
    return false
  }
  if id.is_empty() {
    return false
  }
  guard self.entries.contains(id) && self.slots.get(id) is Some(slot) else {
    return false
  }
  let mount_id = self.next_mount_id
  self.next_mount_id = self.next_mount_id + 1UL
  let inst : MountInstance = { child_scope: None, mounted_gen: 0UL, }
  match self.mounts_by_id.get(id) {
    Some(mounts) => mounts[mount_id] = inst
    None => {
      let mounts : Map[UInt64, MountInstance] = Map([])
      mounts[mount_id] = inst
      self.mounts_by_id[id] = mounts
    }
  }
  sc.on_cleanup(() => {
    inst.release_child()
    self.detach_mount(id, mount_id)
    self.maybe_prune_slot(id)
  })
  sc.effect(() => {
    if self.owner.is_disposed() || sc.is_disposed() {
      inst.release_child()
      return
    }
    let gen = slot.gen.get()
    if gen == inst.mounted_gen {
      return
    }
    inst.release_child()
    if gen == 0UL || !parent.is_alive() {
      return
    }
    guard self.entries.get(id) is Some(entry) && entry.gen == gen else {
      return
    }
    let child = sc.child()
    inst.child_scope = Some(child)
    inst.mounted_gen = gen
    sc.graph().untrack(() => (entry.panel.build)(child, parent))
  })
  true
}
