///|
/// Stable within one control, independent of position and translation.
struct AxAction {
  id : UInt64
  name : String
  run : () -> Unit
}

///|
pub fn AxAction::new(id : UInt64, name : String, run : () -> Unit) -> AxAction {
  { id, name, run, }
}

///|
/// Nonvisual buttons reuse the same accepted-frame offer and stale-generation
/// checks as a primary press. The app's id keys their lifetime, not their index.
pub fn SceneDriver::on_ax_actions(
  self : SceneDriver,
  node : NodeHandle,
  read : () -> Array[AxAction],
) -> Bool {
  guard self.ax_note(node) is Some(n) && !n.actions else { return false }
  let sc = node.scope()
  let layout = @engine.LayoutStyle::default()
    .with_absolute(left=Pt(0), top=Pt(0))
    .with_w(Pt(0))
    .with_h(Pt(0))
  let group = NodeHandle::box(sc, self.scene, 0UL, layout~)
  guard node.append(group) else { return false }
  n.actions = true
  let valid = () => {
    let a = read()
    if a.length() > 16 {
      return []
    }
    let seen : Map[UInt64, Bool] = Map([])
    for item in a {
      if item.name.is_empty() || seen.contains(item.id) {
        return []
      }
      seen[item.id] = true
    }
    a
  }
  for_each_in(sc, group, () => valid().map(a => a.id), (s, key) => {
    let child = NodeHandle::box(s, self.scene, 0UL, layout~)
    let find = () => {
      let a = valid()
      a.search_by(item => item.id == key).map(i => a[i])
    }
    let note = self.ax_note(child).unwrap()
    let record = () => {
      match self.publish_hook().keys.get(pack_id(node.id())) {
        Some(key) => key()
        None => None
      }
    }
    note.named = Some(() => {
      find() is Some(_) &&
      record() == self.ax_binding(node.id()).record &&
      !self.control_disabled(node.id())
    })
    ignore(self.set_ax_role(child, Some(Button)))
    s.effect(() => {
      if find() is Some(action) {
        ignore(self.set_ax_label(child, action.name))
      }
    })
    ignore(self.bind_record_key(child, record))
    ignore(
      self.on_action(child, () => if find() is Some(action) { (action.run)() }),
    )
    child
  })
  true
}

///|
/// Advertise the active chords of on_action or on_keys using the host-neutral key spelling.
pub fn SceneDriver::expose_shortcuts(
  self : SceneDriver,
  node : NodeHandle,
  format : (UInt32) -> String,
) -> Bool {
  guard self.native is Some(h) &&
    h.keys.contains(pack_id(node.id())) &&
    self.ax_note(node) is Some(n) else {
    return false
  }
  node
  .scope()
  .effect(() => {
    let names : Array[String] = []
    let mut space = NBAX_MAX_LABEL_CU
    if h.keys.get(pack_id(node.id())) is Some(binding) {
      for entry in (binding.keys)() {
        let name = format(entry.0)
        if !name.is_empty() && !names.contains(name) {
          if name.length() > space {
            break
          }
          space -= name.length() + 1
          names.push(name)
        }
      }
    }
    let text = names.join(" ")
    if text != n.shortcut {
      n.shortcut = text
      self.ax_revision += 1
    }
  })
  true
}
