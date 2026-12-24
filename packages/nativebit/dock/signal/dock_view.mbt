///|
priv struct View {
  ui : @widgets.Ui
  state : @sg.Signal[DockState]
  tab_label : (String) -> String
  group_label : (String) -> String
  content : (@sg.Scope, @sg.NodeHandle, String) -> Unit
  pill_tabs : Bool
  groups : @sg.Memo[Array[(String, Array[String])]]
  zones : Array[(() -> @engine.ShownNode?, @sg.NodeHandle)]
  locked : () -> Bool
  policy : (String) -> PanelPolicy
  close : (String) -> Bool
  actions : (@sg.Scope, @sg.NodeHandle, String) -> Unit
  sheet : @sg.Signal[Edge?]
  narrow : () -> Bool
  key : UInt64
  release : (String, Float, Float) -> Unit
}

///|
fn View::send(self : View, event : DockEvent) -> Unit {
  self.state.update(s => s.update(event))
}

///|
fn View::target(self : View, ev : @sg.DragEvent) -> Placement? {
  for i, (read, strip) in self.zones {
    guard read() is Some(zone) && zone.contains(ev.window_x, ev.window_y) else {
      continue
    }
    let (x, y) = zone.local_point(ev.window_x, ev.window_y)
    let (id, tabs) = self.groups.get()[i]
    let n = tabs.length()
    let { w, h, .. } = zone.layout_rect
    if y < tab_bar_height && n > 0 {
      let offset = strip.scene().scroll_offset(strip.id()).unwrap_or((0.0, 0.0)).0
      let pos = ((x + offset) / tab_width(w, n) + 0.5).to_int().min(n)
      if ev.phase is Up {
        return Some(self.slot(id, tabs, pos))
      }
      return Some(At(id, pos))
    }
    let x = x / w
    let y = (y - tab_bar_height) / (h - 62).max(1.0)
    if n == 0 || (x - 0.5).abs().max((y - 0.5).abs()) <= 1.0 / 6.0 {
      return Some(Join(id))
    }
    if (x - 0.5).abs() > (y - 0.5).abs() {
      return Some(Beside(id, Horizontal, x < 0.5))
    }
    return Some(Beside(id, Vertical, y < 0.5))
  }
  None
}

///|
// Resolve a visible insertion gap against the saved order, including hidden tabs.
fn View::slot(
  self : View,
  id : String,
  tabs : Array[String],
  pos : Int32,
) -> Placement {
  let mut result : Placement = At(id, pos)
  guard tabs.get(pos.min(tabs.length() - 1)) is Some(anchor) else {
    return result
  }
  for tree in self.state.peek().layout.trees() {
    tree.visit((group, all, _) => {
      if all.search(anchor) is Some(i) {
        result = At(group, if pos == tabs.length() { i + 1 } else { i })
      }
    })
  }
  result
}

///|
fn View::change(
  self : View,
  f : (DockLayout) -> DockLayout raise DockError,
) -> Unit {
  self.state.update(s => {
    { ..s, layout: f(s.layout), drag: None, } catch {
      _ => s
    }
  })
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
  let node = box(
    ui,
    sc,
    strip,
    () => fixed(width(), bounds().h, row=true),
    key=@widgets.part_key(self.key, tab.hash().to_uint64()),
  )
  interactive(ui, node, () => true, extra=() => {
    if selected() {
      @engine.ctrl_roving_choice | @engine.ctrl_roving_selected
    } else {
      @engine.ctrl_roving_choice
    }
  })
  let mut captured = false
  ui.driver.on_drag(node, ev => {
    captured = ev.phase is Move
    if !(self.locked)() {
      let release = ev.phase is Up &&
        (is_tab_drag(ev) || self.state.peek().drag is Some(_))
      self.state.update(s => s.drag_tab(tab, ev, self.target(ev)))
      if release {
        (self.release)(tab, ev.window_x, ev.window_y)
      }
    }
  })
  |> ignore
  // The driver drops capture silently when the source scope goes away.
  sc.on_cleanup(() => {
    let state = self.state.peek()
    if captured && state.drag is Some(d) && d.tab == tab {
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
      if slot >= 0 &&
        self.state.get().drag is Some({ target: Some(At(g, i)), .. }) &&
        g == group &&
        i == slot {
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
    ..fixed(0, 0, center=true).with_w(Auto),
    flex_grow: 1.0,
  })
  ui.text(sc, label, () => (self.tab_label)(tab), size=13.0, wrap=false, color=p => {
    if selected() {
      p.text_primary
    } else {
      p.text_muted
    }
  })
  |> ignore
  let marker = if self.pill_tabs {
    label
  } else {
    box(ui, sc, face, () => {
      ..@engine.LayoutStyle::default().with_h(Pt(bounds().h.min(2))),
      flex_shrink: 0,
    })
  }
  marker.bind_paint(() => {
    guard selected() else { return None }
    let p = ui.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: if self.pill_tabs {
        p.bg_hover
      } else {
        p.accent
      },
      radius: @nb.Corners::all(if self.pill_tabs { bounds().h / 2 } else { 0 }),
    })
  })
  let allowed = () => !(self.locked)() && (self.policy)(tab).close
  let close = () => {
    if allowed() && (self.close)(tab) {
      self.change(l => l.close(tab))
    }
  }
  mount(sc, allowed, (c, show) => {
    if show {
      button(
        ui,
        c,
        node,
        () => fixed(22, bounds().h, center=true),
        () => "×",
        () => "Close " + (self.tab_label)(tab),
        allowed,
        close,
      )
    }
  })
  ui.driver.on_aux_press(node, close) |> ignore
  self.menu(sc, node, tab, group)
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
  let group_index = self.zones.length() - 1
  let size = () => fixed((bounds().w / 8.0).min(30.0), bounds().h, center=true)
  for index, glyph in ["←", "→", "⇤", "⇥"] {
    let destination = () => {
      guard !(self.locked)() &&
        active() is Some(tab) &&
        tabs().search(tab) is Some(i) else {
        return None
      }
      let delta = if index % 2 == 0 { -1 } else { 1 }
      if index < 2 {
        guard tabs().get(i + delta) is Some(_) else { return None }
        return Some(
          self.slot(group, tabs(), if delta < 0 { i - 1 } else { i + 2 }),
        )
      }
      self.groups.get().get(group_index + delta).map(g => Join(g.0))
    }
    let label = () => {
      guard active() is Some(tab) else { return "" }
      let name = (self.tab_label)(tab)
      match index {
        0 => "Move \{name} one position left"
        1 => "Move \{name} one position right"
        _ => {
          let target = match destination() {
            Some(Join(id)) => (self.group_label)(id)
            _ => if index == 2 { "previous group" } else { "next group" }
          }
          "Move \{name} to \{target}"
        }
      }
    }
    button(
      self.ui,
      sc,
      parent,
      size,
      () => glyph,
      label,
      () => destination() is Some(_),
      () => {
        if active() is Some(tab) && destination() is Some(place) {
          self.state.update(s => s.place(tab, place))
        }
      },
    )
  }
  let zoom = () => self.state.get().zoomed == Some(group)
  button(
    self.ui,
    sc,
    parent,
    size,
    () => if zoom() { "⊟" } else { "⤢" },
    () => if zoom() { "Restore" } else { "Zoom " + group },
    () => zoom() || (active() is Some(tab) && (self.policy)(tab).zoom),
    () => {
      self.sheet.set(None)
      self.state.update(s => s.zoom(if zoom() { None } else { Some(group) }))
    },
  )
  for i, (k, name) in edges {
    let info = () => self.state.get().layout.edge(k)
    let open = () => {
      if (self.narrow)() {
        self.sheet.get() == Some(k)
      } else {
        info() is Some({ open: true, .. })
      }
    }
    mount(sc, () => info() is Some(_), (c, show) => {
      if show {
        button(
          self.ui,
          c,
          parent,
          size,
          () => ["◧", "◨", "⬒"][i],
          () => name + " dock",
          () => true,
          () => {
            let next = !open()
            if (self.narrow)() {
              self.sheet.set(if next { Some(k) } else { None })
            } else {
              self.change(l => l.set_edge(k, open=next))
            }
          },
          expanded=open,
        )
      }
    })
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
  let root = box(ui, sc, parent, () => fixed(bounds().w, bounds().h))
  root.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: ui.palette.get().bg_surface, })
  })
  let strip_rect = () => tab_rects(bounds()).0
  let bar = box(ui, sc, root, () => {
    fixed(strip_rect().w, strip_rect().h, row=true)
  })
  let strip = box(ui, sc, bar, () => {
    ..fixed(0, strip_rect().h, row=true),
    flex_grow: 1.0,
  })
  self.zones.push((ui.driver.track_window_bounds(root), strip))
  let port = ui.driver.watch_layout(strip)
  mount(sc, active, (child, id) => {
    if id is Some(tab) {
      (self.actions)(child, bar, tab)
    }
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
        let w = tab_width(bounds().w, tabs.length()).to_double()
        let width = port().w.to_double()
        let at = strip.scene().scroll_offset_d(strip.id()).unwrap_or((0.0, 0.0)).0
        let left = i.to_double() * w
        if width > 0 {
          let next = at.max(left + w - width).min(left)
          strip.scene().apply_scroll_request(strip.id(), next, 0) |> ignore
        }
        Some(nodes[i])
      } else {
        None
      }
      ui.driver.set_ax_owner(body, owner) |> ignore
    })
  })
  mount(sc, active, (child, id) => {
    guard id is Some(tab) else {
      ui.text(
        child,
        body,
        () => "\{(self.group_label)(group)} · No tabs",
        size=13.0,
        color=p => p.text_muted,
      )
      |> ignore
      return
    }
    child.effect(() => {
      ui.driver.set_ax_label(body, (self.tab_label)(tab)) |> ignore
    })
    (self.content)(child, body, tab)
  })
  let mark = box(ui, sc, root, () => {
    let { w, h, .. } = tab_rects(bounds()).1
    let (x, y, a, b) : (Float, Float, Float, Float) = match
      self.state.get().drag {
      Some({ target: Some(Beside(g, Horizontal, before)), .. }) if g == group =>
        (if before { 0 } else { w / 2 }, 0, w / 2, h)
      Some({ target: Some(Beside(g, Vertical, before)), .. }) if g == group =>
        (0, if before { 0 } else { h / 2 }, w, h / 2)
      Some({ target: Some(Join(g)), .. }) if g == group => (0, 0, w, h)
      _ => (0, 0, 0, 0)
    }
    { ..fixed(a, b), margin_l: x, margin_t: y - h - tab_rects(bounds()).2.h, }
  })
  mark.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: ui.palette.get().accent.with_opacity(0.32),
    })
  })
  ui.driver.set_ax_hidden(mark, true) |> ignore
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
    Group(group) => {
      let data = () => {
        match read() {
          Tabs(_, tabs, a) => (tabs, a)
          _ => ([], None)
        }
      }
      self.group(sc, parent, group, () => data().0, () => data().1, bounds)
    }
    Branch(id, axis, a, b) => {
      let ratio = () => {
        match read() {
          Split(_, _, v, _, _) => v
          _ => 0.5
        }
      }
      let edge = edges.search_by(pair => pair.1 == id).map(i => edges[i].0)
      let label = if edge is Some(_) { id + " dock" } else { id[1:].to_owned() }
      let panes = split(
        self.ui,
        sc,
        parent,
        0UL,
        axis,
        ratio,
        bounds,
        v => {
          guard edge is Some(k) else {
            self.send(Resize(label, v))
            return
          }
          if v == ratio() {
            return
          }
          let span = if k == Bottom { bounds().h } else { bounds().w }
          let size = (span.to_double() - 14) *
            (if k == Left { v } else { 1 - v })
          self.change(l => {
            if size < 48 {
              l.set_edge(k, open=false)
            } else {
              l.set_edge(k, size=size.max(96))
            }
          })
        },
        label + " pane divider",
        edge is Some(_),
      )
      let parts = () => {
        match read() {
          Split(_, _, _, l, r) => (l, r)
          n => (n, n)
        }
      }
      let boxes = () => split_rects(bounds(), axis, ratio())
      self.node(sc, panes.start, a, () => parts().0, () => boxes().0)
      self.node(sc, panes.end, b, () => parts().1, () => boxes().2)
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
  locked~ : () -> Bool = () => false,
  policy~ : (String) -> PanelPolicy = _ => {
    close: false,
    zoom: true,
    hidden: false,
  },
  on_close~ : (String) -> Bool = _ => true,
  actions~ : (@sg.Scope, @sg.NodeHandle, String) -> Unit = (_, _, _) => (),
  narrow_at~ : Float = 0,
  sheet? : @sg.Signal[Edge?],
  screen_origin~ : () -> (Float, Float)? = () => None,
  on_tear_out? : (String, Float, Float) -> Unit,
) -> @sg.NodeHandle {
  let rect = () => bounds().sanitize()
  let root = box(ui, sc, parent, () => fixed(rect().w, rect().h), key~)
  let narrow = () => rect().w < narrow_at
  let hidden = (t : String) => policy(t).hidden
  let sheet = sheet.unwrap_or_else(() => sc.signal(None))
  // Only the host belongs to the current group. Panel scopes live with the dock.
  let cache : Map[String, CachedPanel] = Map([])
  let show = (child : @sg.Scope, body : @sg.NodeHandle, tab : String) => {
    let panel = cache.get_or_init(tab, () => {
      let owner = sc.child()
      let node = ui.new_box(owner, 0UL)
      node.bind_layout(() => {
        ..@engine.LayoutStyle::default(),
        direction: Column,
        flex_grow: 1.0,
        overflow: Clip,
      })
      content(owner, node, tab)
      { node, host: None, }
    })
    panel.detach()
    panel.host = Some(body)
    // Keep the transient attachment out of NodeHandle’s permanent child slots.
    body.scene().append_child(body.id(), panel.node.id()) |> ignore
    ui.driver.set_hidden(panel.node, false) |> ignore
    child.on_cleanup(() => {
      if panel.host is Some(h) && h.id() == body.id() {
        ui.driver.set_hidden(panel.node, true) |> ignore
        panel.detach()
      }
    })
  }
  sc.effect(() => {
    let present = Set([])
    for tree in state.get().layout.trees() {
      tree.visit((_, tabs, _) => {
        for t in tabs {
          present.insert(t)
        }
      })
    }
    for t in cache.keys().to_array() {
      if !present.contains(t) && cache.get(t) is Some(panel) {
        cache.remove(t)
        panel.detach()
        panel.node.scope().dispose()
      }
    }
    if locked() && state.peek().drag is Some(_) {
      state.update(s => { ..s, drag: None, })
    }
  })
  let build = (
    owner : @sg.Scope,
    parent : @sg.NodeHandle,
    read : () -> DockNode,
    bounds : () -> @nb.Rect,
  ) => {
    let tree = owner.memo(read)
    let groups = owner.memo(() => {
      let result = []
      tree.get().visit((g, t, _) => result.push((g, t)))
      result
    })
    mount(owner, () => structure(tree.get()), (child, shape) => {
      let view : View = {
        ui,
        state,
        tab_label,
        group_label,
        content: show,
        pill_tabs,
        groups,
        zones: [],
        locked,
        policy,
        close: on_close,
        actions,
        sheet,
        narrow,
        key,
        release: (tab, x, y) => {
          let (w, h) = ui.driver.viewport()
          if on_tear_out is Some(send) &&
            (x < 0 || y < 0 || x >= w || y >= h) &&
            screen_origin() is Some((a, b)) &&
            (a + x).is_finite() &&
            (b + y).is_finite() {
            send(tab, a + x, b + y)
          }
        },
      }
      view.node(child, parent, shape, () => tree.get(), bounds)
    })
  }
  build(sc, root, () => state.get().display(rect(), narrow(), hidden), rect)
  if narrow_at > 0 {
    for i, (k, name) in edges {
      let side : @widgets.SheetSide = match k {
        Left => Left
        Right => Right
        Bottom => Bottom
      }
      ui.sheet(
        sc,
        @widgets.part_key(key, i.to_uint64() + 1UL),
        () => {
          narrow() &&
          sheet.get() == Some(k) &&
          state.get().zoomed is None &&
          state.get().layout.edge(k) is Some(_)
        },
        name + " dock",
        (c, body) => {
          let area = ui.driver.watch_layout(body)
          build(
            c,
            body,
            () => {
              match state.get().layout.edge(k) {
                Some(v) => v.root.visible(hidden)
                None => Tabs("", [], None)
              }
            },
            () => {
              let m = ui.metrics.get()
              @nb.Rect::new(
                0,
                0,
                area().w - 2 * m.space(Lg),
                area().h - m.space(Xs) - m.space(Lg),
              ).sanitize()
            },
          )
        },
        _ => sheet.set(None),
        side~,
        size=() => Fraction(0.82),
      )
      |> ignore
    }
  }
  root
}

///|
priv struct CachedPanel {
  node : @sg.NodeHandle
  mut host : @sg.NodeHandle?
}

///|
fn CachedPanel::detach(self : CachedPanel) -> Unit {
  if self.host is Some(host) {
    host.scene().detach_only_child(host.id(), self.node.id()) |> ignore
    self.host = None
  }
}

///|
fn View::menu(
  self : View,
  sc : @sg.Scope,
  node : @sg.NodeHandle,
  tab : String,
  group : String,
) -> Unit {
  let model = sc.signal(@widgets.MenuModel::closed())
  let destinations = () => {
    let result : Array[(String, Placement)] = []
    for i, name in ["Left", "Right", "Above", "Below"] {
      result.push(
        (
          "Split " + name,
          Beside(group, if i < 2 { Horizontal } else { Vertical }, i % 2 == 0),
        ),
      )
    }
    for (k, name) in edges {
      result.push(("Move to " + name + " dock", ToEdge(k)))
    }
    for tree in self.state.get().layout.trees() {
      tree.visit((id, _, _) => {
        if id != group {
          result.push(("Move to " + (self.group_label)(id), Join(id)))
        }
      })
    }
    result
  }
  let items = (_ : UInt64) => {
    destinations().mapi((i, d) => {
      @widgets.menu_action(
        i.to_uint64() + 1UL,
        d.0,
        i.reinterpret_as_uint() + 1U,
        disabled=(self.locked)(),
      )
    })
  }
  let open = () => {
    model.set(
      @widgets.menu_update(
        model.peek(),
        Open(@widgets.part_key(node.key(), 1UL)),
        items,
      ).0,
    )
  }
  self.ui.driver.on_action(node, () => self.send(Select(tab)), keys=() => {
    [(@engine.chord_key(@engine.mod_shift, @engine.vk_f10), open)]
  })
  |> ignore
  self.ui.driver.on_context_menu(node, (_, _) => open()) |> ignore
  self.ui.menu(
    sc,
    model,
    items,
    id => {
      if !(self.locked)() &&
        destinations().get(id.reinterpret_as_int() - 1) is Some((_, place)) {
        self.change(l => l.drop_tab(tab, place))
      }
    },
    anchor_key=node.key(),
  )
}
