///|
/// A button that opens the menu `menu_id` below it. The caller owns `model` and the rows, as in
/// `Ui::menu`; the menu goes with `sc`. Pointer, Space, Return and Down open it, a second press
/// closes it, and closing gives focus back to the button. Disabled, it does not open, and a menu
/// that is open when it becomes disabled closes. `CommandRegistry::menu_item` makes rows that follow a
/// command.
///
/// NBAX v5 carries the expanded state on combo boxes only, so AX reads a button named `label()`
/// that takes the expand and collapse actions, and "expanded" in its name while it is open.
pub fn Ui::menu_button(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  menu_id : UInt64,
  model : @signal.Signal[MenuModel],
  items : (UInt64) -> Array[MenuItem],
  on_pick : (UInt32) -> Unit,
  enabled~ : () -> Bool = always,
  variant~ : ControlVariant = Outline,
  placement~ : @engine.Placement = BottomStart,
  width~ : Float = 220.0,
  on_close? : () -> Unit,
) -> @signal.NodeHandle {
  let open = sc.memo(() => menu_root(model.get()) == menu_id)
  let set_open = (want : Bool) => {
    if want == open.peek() || (want && !enabled()) {
      return
    }
    if want {
      model.set(menu_update(model.peek(), Open(menu_id), items).0)
    } else {
      model.set(MenuModel::closed())
      if on_close is Some(f) {
        f()
      }
    }
  }
  let node = self.menu_trigger(
    sc,
    parent,
    key,
    label,
    () => open.get(),
    enabled,
    variant,
    () => set_open(!open.peek()),
    keys=() => [(@engine.chord_key(0U, @engine.vk_down), () => set_open(true))],
    mark=true,
  )
  self.driver.on_ax_expand(node, set_open) |> ignore
  sc.effect(() => if open.get() && !enabled() { set_open(false) })
  self.menu(
    sc,
    model,
    items,
    on_pick,
    anchor_key=key,
    placement~,
    width~,
    on_close?,
  )
  node
}

///|
/// The menu at the root of `model`, `0` when it is closed.
fn menu_root(model : MenuModel) -> UInt64 {
  if model.levels.is_empty() {
    0UL
  } else {
    model.levels[0].menu_id
  }
}

///|
fn Ui::menu_trigger(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  open : () -> Bool,
  enabled : () -> Bool,
  variant : ControlVariant,
  on_press : () -> Unit,
  keys~ : () -> Array[(UInt32, () -> Unit)],
  mark~ : Bool,
  flags~ : () -> UInt32 = () => 0U,
  focusable~ : () -> Bool = always,
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key)
  let border : Float = if variant is (Ghost | Soft) { 0.0 } else { 1.0 }
  node.bind_layout(() => {
    let m = self.metrics.get()
    {
      ..@engine.LayoutStyle::default().with_h(Pt(m.control_h())),
      direction: Row,
      align_items: Center,
      justify_content: Center,
      flex_shrink: 0.0,
      border_width: border,
      gap: m.space(Xs),
      pad_l: m.space(Md) - border,
      pad_r: m.space(Md) - border,
    }
  })
  let style = (p : Palette) => {
    let base = p.control_style(variant, disabled=!enabled())
    if open() && enabled() {
      { ..base, background: Some(base.active), hover: base.active, }
    } else {
      base
    }
  }
  node.bind_paint(() => {
    Some(style(self.palette.get()).paint(self.metrics.get().radius(Md)))
  })
  node.bind_style_deltas(() => {
    // The bar's buttons touch, so an outer ring would be cut by the next one.
    style(self.palette.get()).deltas(if border > 0.0 { 2.0 } else { 0.0 })
  })
  node.bind_control_flags(() => {
    control_flags(enabled(), flags(), focusable=focusable())
  })
  let text = self.add_text(
    sc,
    node,
    part_key(key, 0x4C41424CUL),
    label,
    size=m => m.font_size_pt,
    color=p => style(p).foreground,
  )
  self.driver.set_ax_hidden(text, true) |> ignore
  if mark {
    let arrow = self.add_text(
      sc,
      node,
      part_key(key, 0x4152524FUL),
      () => "▾",
      size=m => m.font_size_pt,
      color=p => if enabled() { p.text_muted } else { p.text_disabled },
    )
    self.driver.set_ax_hidden(arrow, true) |> ignore
  }
  self.driver.on_action(node, on_press, keys=() => {
    [(return_chord(), on_press), ..keys()]
  })
  |> ignore
  self.driver.set_ax_role(node, Some(Button)) |> ignore
  self.bind_ax_label(sc, node, () => {
    if open() {
      "\{label()}, expanded"
    } else {
      label()
    }
  })
  node
}

///|
/// What `Ui::menu_bar` returns: the bar's node and the chords that reach it.
pub struct MenuBar {
  node : @signal.NodeHandle
  priv focus : () -> Unit
}

///|
/// F10, which moves focus into the bar, or back out of it. A menu or popover that is open closes
/// first, and what had focus before it gets focus back in the end.
///
/// Add it to the `SceneDriver::on_keys` handler of the window's root, next to
/// `CommandRegistry::bindings`; the bar cannot take that handler, since a node has only one. On a
/// node further in, the chord is not heard while nothing has focus or while focus is in a menu.
/// Hosts send no key for Alt alone, so Alt does not do the same.
pub fn MenuBar::bindings(self : MenuBar) -> Array[(UInt32, () -> Unit)] {
  [(@engine.chord_key(0U, @engine.vk_f10), self.focus)]
}

///|
/// A menu bar inside the window, for a host without one of its own. Each entry of `menus` is a
/// root menu: its key is the menu id `items` is asked for, unique in the window as every menu id
/// is. The caller owns `model`; one menu is open at a time.
///
/// A press opens a menu; with one open the pointer opens the others by moving over their names.
/// Left and Right move between names, and from an open menu to the next one except where they open
/// or close a submenu; they go round, past disabled entries. Down, Space or Return opens the
/// focused name, and an ASCII letter or digit moves to the next that starts with it.
///
/// The bar leaves focus where it is when the pointer uses it, so a command picked from it acts on
/// the control that was focused. The keyboard reaches it through `MenuBar::bindings`; picking a
/// command, Escape or the same chord then gives focus back. Until then its names are not in the Tab
/// order. NBAX v5 has no menu bar role: AX reads a group named `label` of buttons.
pub fn Ui::menu_bar(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  menus : Array[Choice],
  model : @signal.Signal[MenuModel],
  items : (UInt64) -> Array[MenuItem],
  on_pick : (UInt32) -> Unit,
  label~ : String = "Menu bar",
  width~ : Float = 220.0,
) -> MenuBar {
  let scene = self.scene()
  let menus = menus.copy()
  let node_key = (menu_id : UInt64) => {
    part_key(part_key(key, 0x4D424152UL), menu_id)
  }
  // Whether the keyboard is in the bar or in a menu it opened from there.
  let keyboard = sc.signal(false)
  let mut before = @engine.StableId::invalid()
  let leave = () => {
    if keyboard.peek() {
      keyboard.set(false)
      if scene.is_valid(before) {
        self.driver.focus_id(before) |> ignore
      }
      before = @engine.StableId::invalid()
    }
  }
  let current = sc.memo(() => {
    let root = menu_root(model.get())
    if menus.iter().any(menu => menu.key == root) {
      root
    } else {
      0UL
    }
  })
  let mut last = 0UL
  sc.effect(() => if current.get() != 0UL { last = current.get() })
  let show = (menu_id : UInt64) => {
    model.set(menu_update(model.peek(), Open(menu_id), items).0)
  }
  let bar = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    flex_shrink: 0.0,
    overflow: Clip,
  })
  roving_horizontal(bar) |> ignore
  self.driver.set_ax_role(bar, Some(Group)) |> ignore
  self.driver.set_ax_label(bar, label) |> ignore
  let nodes : Array[@signal.NodeHandle] = []
  let chords = menus.map(menu => {
    if menu.disabled {
      0U
    } else {
      first_letter_chord(menu.label)
    }
  })
  let type_ahead = (from : Int32) => {
    let out : Array[(UInt32, () -> Unit)] = []
    for chord in chords {
      if chord != 0U && !out.iter().any(k => k.0 == chord) {
        out.push(
          (
            chord,
            () => {
              let next = type_ahead_next(chords, from, chord)
              if next >= 0 {
                self.driver.focus_id(nodes[next].id()) |> ignore
              }
            },
          ),
        )
      }
    }
    out
  }
  for i, menu in menus {
    let id = menu.key
    let is_open = () => current.get() == id
    let node = self.menu_trigger(
      sc,
      bar,
      node_key(id),
      () => menu.label,
      is_open,
      () => !menu.disabled,
      Ghost,
      () => {
        if current.peek() == id {
          model.set(MenuModel::closed())
        } else {
          show(id)
        }
      },
      keys=() => {
        [
          (@engine.chord_key(0U, @engine.vk_down), () => show(id)),
          (@engine.chord_key(0U, @engine.vk_escape), leave),
          ..type_ahead(i),
        ]
      },
      mark=false,
      flags=() => if is_open() { @engine.ctrl_roving_selected } else { 0U },
      focusable=() => keyboard.get(),
    )
    self.driver.on_ax_expand(node, want => {
      if want && !menu.disabled {
        show(id)
      } else if !want && current.peek() == id {
        model.set(MenuModel::closed())
      }
    })
    |> ignore
    let hover = self.driver.watch_hover(node)
    sc.effect(() => {
      if hover() && !menu.disabled {
        sc
        .graph()
        .untrack(() => {
          if current.peek() != 0UL && current.peek() != id {
            show(id)
          }
        })
      }
    })
    nodes.push(node)
  }
  let step = (by : Int32) => {
    guard menus.search_by(menu => menu.key == current.peek()) is Some(from) else {
      return
    }
    let n = menus.length()
    for i in 1..<n {
      let at = (from + by * i + n * n) % n
      if !menus[at].disabled {
        show(menus[at].key)
        return
      }
    }
  }
  let inside = self.driver.watch_focus(bar)
  let mut was_inside = false
  sc.effect(() => {
    // Focus that went neither into a menu nor back is somewhere else for good. A menu that just
    // closed is still on its way back here, so closing is no reason to look.
    let here = inside()
    if was_inside && !here && current.peek() == 0UL && keyboard.peek() {
      keyboard.set(false)
      before = @engine.StableId::invalid()
    }
    was_inside = here
  })
  if self.driver.layer_scope(sc) is Some(layers) {
    self.menu_layers(
      layers,
      model,
      items,
      command => {
        leave()
        on_pick(command)
      },
      Some(() => {
        // The menu gives focus back to the name it was first opened from, not to the last one.
        guard keyboard.peek() else { return }
        if menus.search_by(menu => menu.key == last) is Some(i) {
          self.driver.focus_id(nodes[i].id()) |> ignore
        }
      }),
      () => node_key(current.get()),
      () => BottomStart,
      width,
      false,
      on_edge=step,
    )
  }
  let mut first = 0
  let enter = () => {
    guard !keyboard.peek() else { return }
    before = scene.focused_id()
    keyboard.set(true)
    self.focus_soon(nodes[first])
  }
  // For when the menus closed on the way in have given focus back: that is where it returns to.
  let enter_soon = self.driver.timer(sc, enter)
  {
    node: bar,
    focus: () => {
      if keyboard.peek() {
        model.set_if_changed(MenuModel::closed()) |> ignore
        leave()
        return
      }
      guard menus.search_by(menu => !menu.disabled) is Some(at) else { return }
      first = menus.search_by(menu => menu.key == current.peek()).unwrap_or(at)
      if self.driver.dismiss_popups() {
        enter_soon.start(0)
      } else {
        enter()
      }
    },
  }
}
