///|
fn InspectorPanel::findings(
  self : InspectorPanel,
  snap : @engine.InspectorSnapshot?,
) -> Array[@engine.AuditIssue] {
  match (self.source, snap) {
    (Some(src), Some(frame)) => src.issues(frame.accepted_frame_id)
    _ => []
  }
}

///|
/// Keep a paused view independent of the capture ring, even after eviction.
fn InspectorPanel::display(
  self : InspectorPanel,
  s : PanelState,
  snap : @engine.InspectorSnapshot?,
  pinned : Bool,
) -> Unit {
  let mut index = 0
  if s.snapshot.peek() is Some(old) && snap is Some(next) {
    let i = s.selected.peek()
    if i >= 0 && i < old.nodes.length() {
      let id = old.nodes[i].id
      if i < next.nodes.length() && next.nodes[i].id == id {
        index = i
      } else {
        for j, n in next.nodes {
          if n.id == id {
            index = j
            break
          }
        }
      }
    }
  }
  s.selected.set_if_changed(index) |> ignore
  s.snapshot.set(snap)
  s.issues.set(self.findings(snap))
  s.pinned.set_if_changed(pinned) |> ignore
}

///|
fn PanelState::step(self : PanelState, delta : Int32) -> UInt32? {
  let ids = self.frames.get()
  guard self.snapshot.get() is Some(snap) else { return None }
  for i, id in ids {
    if id == snap.accepted_frame_id {
      let j = i + delta
      return if j >= 0 && j < ids.length() { Some(ids[j]) } else { None }
    }
  }
  // A paused frame may have rolled off the front.
  if delta > 0 && ids.length() > 0 {
    Some(ids[0])
  } else {
    None
  }
}

///|
fn InspectorPanel::mount_controls(
  self : InspectorPanel,
  ui : @widgets.Ui,
  owner : @signal.Scope,
  root : @signal.NodeHandle,
  s : PanelState,
  src : @signal_inspector.SignalInspector,
) -> Unit {
  let bar = ui.new_box(owner, wb_key("inspector-history"), layout={
    ..@engine.LayoutStyle::default().with_h(Pt(40.0)),
    direction: Row,
    gap: 6.0,
    pad_l: 15.0,
    pad_t: 5.0,
    align_items: Center,
    flex_shrink: 0.0,
  })
  root.append(bar) |> ignore
  for
    (key, label, delta) in [
      ("inspector-previous", "Previous", -1),
      ("inspector-next", "Next", 1),
    ] {
    ui.button(
      owner,
      bar,
      wb_key(key),
      () => label,
      () => {
        if s.step(delta) is Some(id) && src.frame(id) is Some(snap) {
          self.display(s, Some(snap), true)
        }
      },
      enabled=() => s.step(delta) is Some(_),
      focusable=false,
    )
    |> ignore
  }
  ui.button(
    owner,
    bar,
    wb_key("inspector-live"),
    () => "Live",
    () => self.display(s, self.snapshot, false),
    enabled=() => s.pinned.get(),
    primary=true,
    focusable=false,
  )
  |> ignore
  ui.text(
    owner,
    bar,
    () => if s.pinned.get() { "Paused" } else { "Following" },
    size=11.0,
    color=p => p.text_muted,
  )
  |> ignore
}
