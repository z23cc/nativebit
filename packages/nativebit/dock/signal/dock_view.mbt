///|
priv struct View {
  ui : @widgets.Ui
  state : @sg.Signal[DockState]
  tab_label : (String) -> String
  group_label : (String) -> String
  content : (@sg.Scope, @sg.NodeHandle, String) -> Unit
  pill_tabs : Bool
  groups : @sg.Memo[Array[(String, Int32)]]
  zones : Array[() -> @engine.ShownNode?]
}

///|
fn View::send(self : View, event : DockEvent) -> Unit {
  self.state.update(s => s.update(event))
}

///|
fn View::target(self : View, ev : @sg.DragEvent) -> DropTarget? {
  for i, read in self.zones {
    guard read() is Some(zone) else { continue }
    let (x, y) = zone.local_point(ev.window_x, ev.window_y)
    let { w, h, .. } = zone.layout_rect
    if x >= 0.0 && y >= 0.0 && x < w && y < h {
      let (group, count) = self.groups.get()[i]
      let slot = if y < tab_bar_height && count > 0 {
        (x / tab_width(w, count) + 0.5).to_int().min(count)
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
  // The driver drops capture silently when the source scope goes away.
  sc.on_cleanup(() => {
    let state = self.state.peek()
    if state.drag is Some(d) && d.tab == tab {
      self.state.set({ ..state, drag: None, })
    }
  })
  sc.effect(() => {
    ui.driver.set_ax_label(node, (self.tab_label)(tab)) |> ignore
    ui.driver.set_ax_role(
      node,
      Some(TabItem(selected(), @sg.AxPosition::new(index + 1, count).unwrap())),
    )
    |> ignore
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
  tabs : () -> Array[String],
  active : () -> String?,
  bounds : () -> @nb.Rect,
) -> Unit {
  let group_index = self.groups
    .get()
    .search_by(entry => entry.0 == group)
    .unwrap()
  for index, glyph in ["←", "→", "⇤", "⇥"] {
    let destination = () => {
      guard active() is Some(tab) && tabs().search(tab) is Some(i) else {
        return None
      }
      match index {
        0 => if i > 0 { Some((group, i - 1)) } else { None }
        1 => if i + 1 < tabs().length() { Some((group, i + 1)) } else { None }
        2 => self.groups.get().get(group_index - 1)
        _ => self.groups.get().get(group_index + 1)
      }
    }
    let label = () => {
      guard active() is Some(tab) else { return "" }
      let name = (self.tab_label)(tab)
      match index {
        0 => "Move \{name} one position left"
        1 => "Move \{name} one position right"
        _ => {
          let target = match destination() {
            Some((id, _)) => (self.group_label)(id)
            None => if index == 2 { "previous group" } else { "next group" }
          }
          "Move \{name} to \{target}"
        }
      }
    }
    button(
      self.ui,
      sc,
      parent,
      () => fixed((bounds().w / 4.0).min(34.0), bounds().h, center=true),
      glyph,
      label,
      () => destination() is Some(_),
      () => {
        if active() is Some(tab) && destination() is Some((id, pos)) {
          self.send(MoveTab(tab, id, pos))
        }
      },
    )
  }
}

///|
fn View::group(
  self : View,
  sc : @sg.Scope,
  parent : @sg.NodeHandle,
  group : String,
  tabs : () -> Array[String],
  active : () -> String?,
  bounds : () -> @nb.Rect,
) -> Unit {
  let ui = self.ui
  let root = box(ui, sc, parent, () => {
    fixed(bounds().w, bounds().h, center=tabs().is_empty())
  })
  self.zones.push(ui.driver.track_window_bounds(root))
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
  mount(sc, () => tabs().is_empty(), (sc, empty) => {
    if empty {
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
    let body = box(ui, sc, root, () => {
      let r = tab_rects(bounds()).1
      fixed(r.w, r.h)
    })
    ui.driver.set_ax_role(body, Some(TabPanel)) |> ignore
    let actions = () => tab_rects(bounds()).2
    let row = box(ui, sc, root, () => fixed(actions().w, actions().h, row=true))
    self.toolbar(sc, row, group, tabs, active, actions)
    mount(sc, tabs, (sc, tabs) => {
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
      sc.effect(() => {
        let owner = if active() is Some(tab) && tabs.search(tab) is Some(i) {
          Some(nodes[i])
        } else {
          None
        }
        ui.driver.set_ax_owner(body, owner) |> ignore
      })
    })
    mount(sc, active, (child, id) => {
      guard id is Some(tab) else { return }
      child.effect(() => {
        ui.driver.set_ax_label(body, (self.tab_label)(tab)) |> ignore
      })
      (self.content)(child, body, tab)
    })
  })
}

///|
#derive(Eq)
priv enum Shape {
  Group(String)
  Branch(String, SplitAxis, Shape, Shape)
}

///|
fn View::node(
  self : View,
  sc : @sg.Scope,
  parent : @sg.NodeHandle,
  tree : Shape,
  read : () -> DockNode,
  bounds : () -> @nb.Rect,
) -> Unit {
  match tree {
    Group(group) =>
      self.group(
        sc,
        parent,
        group,
        () => {
          match read() {
            Tabs(_, tabs, _) => tabs
            _ => []
          }
        },
        () => {
          match read() {
            Tabs(_, _, active) => active
            _ => None
          }
        },
        bounds,
      )
    Branch(id, axis, a, b) => {
      let ratio = () => {
        match read() {
          Split(_, _, v, _, _) => v
          _ => 0.5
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
            other => other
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
            other => other
          }
        },
        () => split_rects(bounds(), axis, ratio()).2,
      )
    }
  }
}

///|
fn structure(tree : DockNode) -> Shape {
  match tree {
    Tabs(group, _, _) => Group(group)
    Split(id, axis, _, a, b) => Branch(id, axis, structure(a), structure(b))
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
  let groups = sc.memo(() => {
    let result = []
    tree.get().collect_groups(result)
    result
  })
  mount(sc, () => structure(tree.get()), (child, shape) => {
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
