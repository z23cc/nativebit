///|
priv struct View {
  ui : @widgets.Ui
  state : @sg.Signal[DockState]
  tab_label : (String) -> String
  group_label : (String) -> String
  content : (@sg.Scope, @sg.NodeHandle, String) -> Unit
  pill_tabs : Bool
  groups : Array[(String, Int32)]
  zones : Array[() -> @nb.Rect?]
}

///|
fn View::send(self : View, event : DockEvent) -> Unit {
  self.state.update(s => s.update(event))
}

///|
fn View::target(self : View, ev : @sg.DragEvent) -> DropTarget? {
  for i, read in self.zones {
    if read() is Some(r) &&
      ev.x >= r.x &&
      ev.y >= r.y &&
      ev.x < r.x + r.w &&
      ev.y < r.y + r.h {
      let (group, count) = self.groups[i]
      let slot = if ev.y < r.y + tab_bar_height && count > 0 {
        ((ev.x - r.x) / tab_width(r.w, count) + 0.5).to_int().min(count)
      } else {
        count
      }
      return Some({ group, slot, })
    }
  }
  None
}

///|
fn View::slot(self : View, group : String) -> Int32? {
  match self.state.get().drag {
    Some({ target: Some(t), .. }) if t.group == group => Some(t.slot)
    _ => None
  }
}

///|
fn View::tab(
  self : View,
  sc : @sg.Scope,
  strip : @sg.NodeHandle,
  group : String,
  tab : String,
  index : Int32,
  count : Int32,
  selected : () -> Bool,
  bounds : () -> @nb.Rect,
) -> @sg.NodeHandle {
  let ui = self.ui
  let width = () => tab_width(bounds().w, count)
  let node = box(ui, sc, strip, () => fixed(width(), bounds().h, row=true))
  interactive(ui, node, () => true, extra=() => {
    if selected() {
      @engine.ctrl_roving_choice | @engine.ctrl_roving_selected
    } else {
      @engine.ctrl_roving_choice
    }
  })
  ui.driver.on_action(node, () => self.send(Select(tab))) |> ignore
  ui.driver.on_drag(node, ev => self.send(DragTab(tab, ev, self.target(ev))))
  |> ignore
  sc.effect(() => {
    ui.driver.set_ax_label(node, (self.tab_label)(tab)) |> ignore
    ui.driver.set_ax_role(node, Some(Tab(selected()))) |> ignore
  })
  node.bind_paint(() => {
    if self.state.get().drag is Some(d) && d.tab == tab {
      Some({ ..@engine.PaintStyle::default(), bg: ui.palette.get().bg_active, })
    } else {
      None
    }
  })
  let edge = (slot : Int32) => {
    let mark = box(ui, sc, node, () => fixed(width().min(2.0) / 2.0, bounds().h))
    mark.bind_paint(() => {
      if slot >= 0 && self.slot(group) == Some(slot) {
        Some({ ..@engine.PaintStyle::default(), bg: ui.palette.get().accent, })
      } else {
        None
      }
    })
    ui.driver.set_ax_hidden(mark, true) |> ignore
  }
  edge(index)
  let face = box(ui, sc, node, () => {
    let pad : Float = if self.pill_tabs { 3.0 } else { 0.0 }
    {
      ..@engine.LayoutStyle::default(),
      direction: Column,
      flex_grow: 1.0,
      overflow: Clip,
      pad_l: pad,
      pad_r: pad,
      pad_t: pad,
      pad_b: pad,
    }
  })
  ui.driver.set_ax_hidden(face, true) |> ignore
  let label = box(ui, sc, face, () => {
    ..@engine.LayoutStyle::default(),
    flex_grow: 1.0,
    align_items: Center,
    justify_content: Center,
    overflow: Clip,
  })
  ui.text(sc, label, () => (self.tab_label)(tab), size=13.0, wrap=false, color=p => {
    if selected() {
      p.text_primary
    } else {
      p.text_muted
    }
  })
  |> ignore
  if self.pill_tabs {
    label.bind_paint(() => {
      if selected() {
        Some({
          ..@engine.PaintStyle::default(),
          bg: ui.palette.get().bg_hover,
          radius: @nb.Corners::all(bounds().h / 2.0),
        })
      } else {
        None
      }
    })
  } else {
    let bar = box(ui, sc, face, () => {
      ..@engine.LayoutStyle::default().with_h(Pt(bounds().h.min(2.0))),
      flex_shrink: 0.0,
    })
    bar.bind_paint(() => {
      if selected() {
        Some({ ..@engine.PaintStyle::default(), bg: ui.palette.get().accent, })
      } else {
        None
      }
    })
  }
  edge(if index + 1 == count { count } else { -1 })
  node
}

///|
/// Replace a subtree only when its identity changes. In particular, a
/// drag preview or a resize must leave the captured node mounted.
fn[T : Eq] mount(
  sc : @sg.Scope,
  read : () -> T,
  build : (@sg.Scope, T) -> Unit,
) -> Unit {
  let mut previous : (T, @sg.Scope)? = None
  sc.effect(() => {
    let value = read()
    if previous is Some((old, child)) {
      if value == old {
        return
      }
      child.dispose()
    }
    let child = sc.child()
    previous = Some((value, child))
    sc.graph().untrack(() => build(child, value))
  })
}

///|
fn View::toolbar(
  self : View,
  sc : @sg.Scope,
  parent : @sg.NodeHandle,
  group : String,
  tabs : Array[String],
  selected : String,
  bounds : () -> @nb.Rect,
) -> Unit {
  let group_index = self.groups.search_by(entry => entry.0 == group).unwrap()
  let tab_index = tabs.search(selected).unwrap()
  let tab_label = (self.tab_label)(selected)
  let actions = [
    (
      "←",
      "Move \{tab_label} one position left",
      Some((group, tab_index - 1)).filter(_ => tab_index > 0),
    ),
    (
      "→",
      "Move \{tab_label} one position right",
      Some((group, tab_index + 1)).filter(_ => tab_index + 1 < tabs.length()),
    ),
    ("⇤", "previous group", self.groups.get(group_index - 1)),
    ("⇥", "next group", self.groups.get(group_index + 1)),
  ]
  for index, action in actions {
    let (glyph, label, destination) = action
    let (destination_id, position) = destination.unwrap_or((group, tab_index))
    let label = if index < 2 {
      label
    } else {
      match destination {
        Some((id, _)) => "Move \{tab_label} to \{(self.group_label)(id)}"
        None => "Move \{tab_label} to \{label}"
      }
    }
    button(
      self.ui,
      sc,
      parent,
      () => fixed((bounds().w / 4.0).min(34.0), bounds().h, center=true),
      glyph,
      label,
      () => destination is Some(_),
      () => self.send(MoveTab(selected, destination_id, position)),
    )
  }
}

///|
fn View::group(
  self : View,
  sc : @sg.Scope,
  parent : @sg.NodeHandle,
  group : String,
  tabs : Array[String],
  active : () -> String?,
  bounds : () -> @nb.Rect,
) -> Unit {
  let ui = self.ui
  let root = box(ui, sc, parent, () => {
    fixed(bounds().w, bounds().h, center=tabs.is_empty())
  })
  self.zones.push(ui.driver.track_drag_bounds(root))
  root.bind_paint(() => {
    let p = ui.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: if self.slot(group) is Some(_) {
        p.bg_hover
      } else {
        p.bg_surface
      },
    })
  })
  if tabs.is_empty() {
    ui.text(
      sc,
      root,
      () => "\{(self.group_label)(group)} · No tabs",
      size=13.0,
      color=p => p.text_muted,
    )
    |> ignore
    return
  }
  let strip_rect = () => tab_rects(bounds()).0
  let strip = box(ui, sc, root, () => {
    fixed(strip_rect().w, strip_rect().h, row=true)
  })
  @widgets.roving_horizontal(strip) |> ignore
  ui.driver.set_ax_role(strip, Some(TabList)) |> ignore
  ui.driver.set_ax_label(strip, (self.group_label)(group)) |> ignore
  let nodes = tabs.mapi((i, tab) => {
    self.tab(
      sc,
      strip,
      group,
      tab,
      i,
      tabs.length(),
      () => active() == Some(tab),
      strip_rect,
    )
  })
  let body = box(ui, sc, root, () => {
    let r = tab_rects(bounds()).1
    fixed(r.w, r.h)
  })
  ui.driver.set_ax_role(body, Some(TabPanel)) |> ignore
  let actions = () => tab_rects(bounds()).2
  let row = box(ui, sc, root, () => fixed(actions().w, actions().h, row=true))
  mount(sc, active, (child, id) => {
    guard id is Some(tab) && tabs.search(tab) is Some(i) else { return }
    ui.driver.set_ax_owner(body, Some(nodes[i])) |> ignore
    child.effect(() => {
      ui.driver.set_ax_label(body, (self.tab_label)(tab)) |> ignore
    })
    (self.content)(child, body, tab)
    self.toolbar(child, row, group, tabs, tab, actions)
  })
}

///|
fn View::node(
  self : View,
  sc : @sg.Scope,
  parent : @sg.NodeHandle,
  tree : DockNode,
  read : () -> DockNode,
  bounds : () -> @nb.Rect,
) -> Unit {
  match tree {
    Tabs(group, tabs, _) =>
      self.group(
        sc,
        parent,
        group,
        tabs,
        () => {
          match read() {
            Tabs(_, _, active) => active
            _ => None
          }
        },
        bounds,
      )
    Split(id, axis, initial, a, b) => {
      let ratio = () => {
        match read() {
          Split(_, _, v, _, _) => v
          _ => initial
        }
      }
      let panes = split_view(
        self.ui,
        sc,
        parent,
        0UL,
        axis,
        ratio,
        bounds,
        v => self.send(Resize(id, v)),
        label="\{id} pane divider",
      )
      self.node(
        sc,
        panes.start,
        a,
        () => {
          match read() {
            Split(_, _, _, left, _) => left
            _ => a
          }
        },
        () => split_rects(bounds(), axis, ratio()).0,
      )
      self.node(
        sc,
        panes.end,
        b,
        () => {
          match read() {
            Split(_, _, _, _, right) => right
            _ => b
          }
        },
        () => split_rects(bounds(), axis, ratio()).2,
      )
    }
  }
}

///|
fn structure(tree : DockNode) -> DockNode {
  match tree {
    Tabs(group, tabs, _) => Tabs(group, tabs, None)
    Split(id, axis, _, a, b) => Split(id, axis, 0.0, structure(a), structure(b))
  }
}

///|
fn DockNode::collect_groups(
  self : DockNode,
  groups : Array[(String, Int32)],
) -> Unit {
  match self {
    Tabs(id, tabs, _) => groups.push((id, tabs.length()))
    Split(_, _, _, first, second) => {
      first.collect_groups(groups)
      second.collect_groups(groups)
    }
  }
}

///|
/// Mount an untransformed dock in logical window points. Append content
/// under the supplied panel using the selected tab's child scope.
pub fn dock_view(
  ui : @widgets.Ui,
  sc : @sg.Scope,
  parent : @sg.NodeHandle,
  key : UInt64,
  state : @sg.Signal[DockState],
  bounds : () -> @nb.Rect,
  tab_label : (String) -> String,
  content : (@sg.Scope, @sg.NodeHandle, String) -> Unit,
  group_label~ : (String) -> String = id => id,
  pill_tabs~ : Bool = false,
) -> @sg.NodeHandle {
  let rect = () => bounds().sanitize()
  let root = box(ui, sc, parent, () => fixed(rect().w, rect().h), key~)
  let tree = sc.memo(() => state.get().layout.root())
  mount(sc, () => structure(tree.get()), (child, shape) => {
    let groups = []
    shape.collect_groups(groups)
    let view : View = {
      ui,
      state,
      tab_label,
      group_label,
      content,
      pill_tabs,
      groups,
      zones: [],
    }
    view.node(child, root, shape, () => tree.get(), rect)
  })
  root
}
