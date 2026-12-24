///|
priv struct View {
  ui : @widgets.Ui
  state : @sg.Signal[DockState]
  tab_label : (String) -> String
  group_label : (String) -> String
  content : (@sg.Scope, @sg.NodeHandle, String) -> Unit
  focus : @sg.Signal[String?]
  zones : Array[
    (() -> @engine.ShownNode?, @sg.NodeHandle, String, () -> Array[String]),
  ]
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
  for (read, strip, id, items) in self.zones {
    guard read() is Some(zone) && zone.contains(ev.window_x, ev.window_y) else {
      continue
    }
    let (x, y) = zone.local_point(ev.window_x, ev.window_y)
    let tabs = items()
    let n = tabs.length()
    let { w, h, .. } = zone.layout_rect
    if y < tab_bar_height && n > 0 {
      let offset = strip.scene().scroll_offset(strip.id()).unwrap_or((0.0, 0.0)).0
      let mut pos = 0
      for child in strip.scene().children_ids(strip.id()) {
        if strip.scene().layout_rect(child) is Some(r) &&
          x + offset >= r.x + r.w / 2 {
          pos += 1
        }
      }
      pos = pos.min(n)
      if ev.phase is Up {
        return Some(self.slot(id, tabs, pos))
      }
      return Some(At(id, pos))
    }
    let x = x / w
    let y = (y - tab_bar_height) / (h - tab_bar_height).max(1.0)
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
  self.state.update(s => s.with_layout(f(s.layout)) catch { _ => s })
}

///|
fn View::close_tab(self : View, tab : String, group : String) -> Unit {
  if (self.locked)() || !(self.policy)(tab).close || !(self.close)(tab) {
    return
  }
  self.change(l => l.close(tab))
  let mut next = None
  for tree in self.state.peek().layout.trees() {
    if tree.visible(t => (self.policy)(t).hidden, center=true) is Some(shown) {
      shown.visit((g, _, a) => {
        if next is None || g == group {
          next = Some(a.unwrap_or(""))
        }
      })
    }
  }
  self.focus.set(Some(next.unwrap_or("")))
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
  open : (String) -> Unit,
) -> @sg.NodeHandle {
  let ui = self.ui
  let node = box(ui, sc, strip, () => {
    ..@engine.LayoutStyle::default().with_h(Pt(tab_bar_height - 1)),
    direction: Column,
    flex_shrink: 0,
  })
  interactive(ui, node, extra=() => {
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
      let target = self.target(ev)
      self.state.update(s => s.drag_tab(tab, ev, target))
      if release && target is Some(_) {
        self.focus.set(Some(tab))
      }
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
  let closable = () => !(self.locked)() && (self.policy)(tab).close
  let face = box(ui, sc, node, () => {
    let pad = ui.metrics.get().space(Md)
    {
      ..@engine.LayoutStyle::default().with_h(Pt(tab_bar_height - 3)),
      direction: Row,
      align_items: Center,
      pad_l: pad,
      pad_r: if closable() {
        0
      } else {
        pad
      },
      flex_shrink: 0,
    }
  })
  let text = ui.text(
    sc,
    face,
    () => (self.tab_label)(tab),
    size=ui.metrics.get().font_size_pt,
    wrap=false,
    color=p => if selected() { p.text_primary } else { p.text_muted },
  )
  ui.driver.set_ax_hidden(text, true) |> ignore
  let marker = box(ui, sc, node, () => {
    @engine.LayoutStyle::default().with_h(Pt(2))
  })
  marker.bind_paint(() => {
    if selected() {
      Some({ ..@engine.PaintStyle::default(), bg: ui.palette.get().accent, })
    } else {
      None
    }
  })
  let close = () => self.close_tab(tab, group)
  mount(sc, closable, (c, show) => {
    if show {
      let label = "Close " + (self.tab_label)(tab)
      icon(ui, c, face, 0UL, "M4 4L12 12M12 4L4 12", label, close)
    }
  })
  ui.driver.on_aux_press(node, close) |> ignore
  ui.driver.on_action(node, () => self.send(Select(tab)), keys=() => {
    [(@engine.chord_key(@engine.mod_shift, @engine.vk_f10), () => open(tab))]
  })
  |> ignore
  ui.driver.on_context_menu(node, (_, _) => open(tab)) |> ignore
  let size = ui.driver.watch_layout(node)
  let mark = box(ui, sc, node, () => {
    let x : Float = match self.state.get().drag {
      Some({ target: Some(At(g, i)), .. }) if g == group && i == index => 0
      Some({ target: Some(At(g, i)), .. }) if g == group &&
        i == count &&
        i == index + 1 => size().w - 2
      _ => -3
    }
    {
      ..fixed(2, if x < 0 { 0 } else { tab_bar_height - 1 }),
      margin_l: x,
      margin_t: 1 - tab_bar_height,
    }
  })
  mark.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: ui.palette.get().accent, })
  })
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
    ..fixed(strip_rect().w, (strip_rect().h - 1).max(0), row=true),
    align_items: Center,
  })
  let strip = box(ui, sc, bar, () => {
    ..fixed(0, (strip_rect().h - 1).max(0), row=true),
    gap: 2,
    flex_grow: 1.0,
  })
  self.zones.push((ui.driver.track_window_bounds(root), strip, group, tabs))
  let port = ui.driver.watch_layout(strip)
  let open = self.menu(sc, bar, group, tabs, active)
  let border = box(ui, sc, root, () => {
    fixed(strip_rect().w, strip_rect().h.min(1))
  })
  border.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: ui.palette.get().border, })
  })
  @widgets.roving_horizontal(strip) |> ignore
  ui.driver.set_ax_role(strip, Some(TabList)) |> ignore
  ui.driver.set_ax_label(strip, (self.group_label)(group)) |> ignore
  let body = box(ui, sc, root, () => {
    let r = tab_rects(bounds()).1
    fixed(r.w, r.h)
  })
  ui.driver.set_ax_role(body, Some(TabPanel)) |> ignore
  strip.bind_control_flags(() => {
    if tabs().is_empty() {
      @engine.ctrl_focusable
    } else {
      0U
    }
  })
  mount(sc, tabs, (child, list) => {
    let nodes = list.mapi((i, tab) => {
      let selected = () => active() == Some(tab)
      self.tab(child, strip, group, tab, i, list.length(), selected, open)
    })
    let cells = nodes.map(n => ui.driver.watch_layout(n))
    child.effect(() => {
      let owner = if active() is Some(tab) && list.search(tab) is Some(i) {
        let r = cells[i]()
        let width = port().w.to_double()
        let at = strip.scene().scroll_offset_d(strip.id()).unwrap_or((0.0, 0.0)).0
        let left = r.x.to_double()
        if width > 0 && r.w > 0 {
          let next = at.max(left + r.w.to_double() - width).min(left)
          strip.scene().apply_scroll_request(strip.id(), next, 0) |> ignore
        }
        Some(nodes[i])
      } else {
        None
      }
      ui.driver.set_ax_owner(body, owner) |> ignore
    })
    child.effect(() => {
      guard self.focus.get() is Some(tab) else { return }
      let target = if tab == "" && list.is_empty() {
        strip
      } else if list.search(tab) is Some(i) {
        nodes[i]
      } else {
        return
      }
      if ui.driver.focus_id(target.id()) {
        self.focus.set(None)
      }
    })
  })
  mount(sc, active, (child, id) => {
    guard id is Some(tab) else {
      let empty = () => (self.group_label)(group) + " · No tabs"
      ui.text(child, body, empty, size=13, color=p => p.text_muted) |> ignore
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
    { ..fixed(a, b), margin_l: x, margin_t: y - h, }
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
fn View::node(
  self : View,
  sc : @sg.Scope,
  parent : @sg.NodeHandle,
  tree : DockNode,
  read : () -> DockNode,
  bounds : () -> @nb.Rect,
) -> Unit {
  match tree {
    Tabs(group, _, _) => {
      let data = () => {
        match read() {
          Tabs(_, tabs, a) => (tabs, a)
          _ => ([], None)
        }
      }
      self.group(sc, parent, group, () => data().0, () => data().1, bounds)
    }
    Split(id, axis, _, a, b) => {
      let parts = () => {
        match read() {
          Split(_, _, v, l, r) => (v, l, r)
          n => (0.5, n, n)
        }
      }
      let ratio = () => parts().0
      let edge = edges.search_by(pair => pair.1 == id).map(i => edges[i].0)
      let outer = edge is Some(_)
      let label = if outer { id + " dock" } else { id[1:].to_owned() }
      let resize = (v : Double) => {
        guard edge is Some(k) else {
          self.send(Resize(label, v))
          return
        }
        if v == ratio() {
          return
        }
        let span = if k == Bottom { bounds().h } else { bounds().w }
        let size = (span.to_double() - 14) * (if k == Left { v } else { 1 - v })
        self.change(l => {
          if size < 48 {
            l.set_edge(k, open=false)
          } else {
            l.set_edge(k, size=size.max(96))
          }
        })
      }
      let title = label + " pane divider"
      let panes = split(
        self.ui,
        sc,
        parent,
        0UL,
        axis,
        ratio,
        bounds,
        resize,
        title,
        outer,
      )
      let boxes = () => split_rects(bounds(), axis, ratio())
      self.node(sc, panes.start, a, () => parts().1, () => boxes().0)
      self.node(sc, panes.end, b, () => parts().2, () => boxes().2)
    }
  }
}

///|
fn structure(tree : DockNode) -> DockNode {
  match tree {
    Tabs(group, _, _) => Tabs(group, [], None)
    Split(id, axis, _, a, b) => Split(id, axis, 0.5, structure(a), structure(b))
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
  let focus : @sg.Signal[String?] = sc.signal(None)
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
    mount(owner, () => structure(tree.get()), (child, shape) => {
      let view : View = {
        ui,
        state,
        tab_label,
        group_label,
        content: show,
        focus,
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
          // The host's origin wins over nothing: an app override still comes first.
          let origin = match screen_origin() {
            Some(o) => Some(o)
            None => ui.driver.screen_origin()
          }
          if on_tear_out is Some(send) &&
            (x < 0 || y < 0 || x >= w || y >= h) &&
            origin is Some((a, b)) {
            let (sx, sy) = @sg.screen_point((a, b), x, y)
            if sx.is_finite() && sy.is_finite() {
              send(tab, sx, sy)
            }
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
          state.get().layout.edge(k) is Some(v) &&
          v.root.visible(hidden) is Some(_)
        },
        name + " dock",
        (c, body) => {
          let area = ui.driver.watch_layout(body)
          build(
            c,
            body,
            () => {
              match state.get().layout.edge(k) {
                Some(v) => v.root.visible(hidden).unwrap_or(Tabs("", [], None))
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
  bar : @sg.NodeHandle,
  group : String,
  tabs : () -> Array[String],
  active : () -> String?,
) -> (String) -> Unit {
  let key = @widgets.part_key(self.key, group.hash().to_uint64())
  let model = sc.signal(@widgets.MenuModel::closed())
  let target = sc.signal("")
  let zoomed = () => self.state.get().zoomed == Some(group)
  let can_zoom = (id : String) => {
    zoomed() || (id != "" && (self.policy)(id).zoom)
  }
  let zoom = (id : String) => {
    self.state.update(s => s.zoom(if zoomed() { None } else { Some(group) }))
    self.focus.set(Some(id))
  }
  let commands = () => {
    let tab = target.get()
    let list = tabs()
    let i = list.search(tab).unwrap_or(-1)
    let movable = i >= 0 && !(self.locked)()
    let rows : Array[(@widgets.MenuItem, () -> Unit)] = []
    let add = (name : String, enabled : Bool, run : () -> Unit) => {
      let n = rows.length() + 1
      let id = n.reinterpret_as_uint()
      let key = n.to_uint64()
      let item = @widgets.menu_action(key, name, id, disabled=!enabled)
      rows.push((item, run))
    }
    let sep = () => {
      let key = rows.length().to_uint64() + 1UL
      rows.push((@widgets.menu_separator(key), () => ()))
    }
    let place = (dest : Placement) => {
      self.state.update(s => s.place(tab, dest))
      self.focus.set(Some(tab))
    }
    add("Move left", movable && i > 0, () => {
      place(self.slot(group, list, i - 1))
    })
    add("Move right", movable && i + 1 < list.length(), () => {
      place(self.slot(group, list, i + 2))
    })
    sep()
    for j, name in ["left", "right", "above", "below"] {
      let axis : SplitAxis = if j < 2 { Horizontal } else { Vertical }
      add("Split " + name, movable && list.length() > 1, () => {
        place(Beside(group, axis, j % 2 == 0))
      })
    }
    sep()
    let layout = self.state.get().layout
    let groups = (tree : DockNode, edge : Edge?) => {
      tree.visit((id, _, _) => {
        if id != group {
          add("Move to " + (self.group_label)(id), movable, () => {
            place(Join(id))
            if (self.narrow)() {
              self.sheet.set(edge)
            } else if edge is Some(k) {
              self.change(l => l.set_edge(k, open=true))
            }
          })
        }
      })
    }
    groups(layout.root(), None)
    for (k, name) in edges {
      let mut same = false
      if layout.edge(k) is Some(v) {
        groups(v.root, Some(k))
        v.root.visit((_, ids, _) => if ids.contains(tab) { same = true })
      }
      add("Move to " + name + " dock", movable && !same, () => {
        place(ToEdge(k))
        if (self.narrow)() {
          self.sheet.set(Some(k))
        }
      })
    }
    sep()
    add(if zoomed() { "Restore" } else { "Zoom" }, can_zoom(tab), () => {
      zoom(tab)
    })
    for (k, name) in edges {
      guard layout.edge(k) is Some(v) &&
        v.root.visible(t => (self.policy)(t).hidden) is Some(_) else {
        continue
      }
      let narrow = (self.narrow)()
      let open = if narrow { self.sheet.get() == Some(k) } else { v.open }
      let verb = if open { "Hide " } else { "Show " }
      add(verb + name + " dock", true, () => {
        self.state.update(s => s.zoom(None))
        if narrow {
          self.sheet.set(if open { None } else { Some(k) })
        } else {
          self.change(l => l.set_edge(k, open=!open))
        }
      })
    }
    sep()
    add("Close", movable && (self.policy)(tab).close, () => {
      self.close_tab(tab, group)
    })
    rows
  }
  let items = (_ : UInt64) => commands().map(c => c.0)
  let menu_id = @widgets.part_key(key, 1UL)
  let open = (id : String) => {
    target.set(id)
    model.set(@widgets.menu_update(model.peek(), Open(menu_id), items).0)
  }
  self.ui.menu(
    sc,
    model,
    items,
    id => {
      if commands().get(id.reinterpret_as_int() - 1) is Some((item, run)) &&
        !item.disabled {
        run()
      }
    },
    anchor_key=key,
  )
  mount(
    sc,
    () => (active().unwrap_or(""), can_zoom(active().unwrap_or("")), zoomed()),
    (c, info) => {
      let (id, show, restore) = info
      if id != "" {
        (self.actions)(c, bar, id)
      }
      if show {
        let path = if restore {
          "M2 6H6V2M10 2V6H14M14 10H10V14M6 14V10H2"
        } else {
          "M2 6V2H6M10 2H14V6M14 10V14H10M6 14H2V10"
        }
        let label = if restore { "Restore" } else { "Zoom " + group }
        icon(self.ui, c, bar, 0UL, path, label, () => zoom(id))
      }
      icon(self.ui, c, bar, key, "M3 8h.5M8 8h.5M13 8h.5", "More " + group, () => {
        open(id)
      })
    },
  )
  open
}
