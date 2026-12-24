///|
/// What one open menu level is declared as. A level whose identity changes is declared again,
/// so the layer it had closes and a new instance opens; its active row is not part of it.
#derive(Eq)
priv struct MenuDecl {
  depth : Int32
  menu_id : UInt64
  parent_menu : UInt64
  anchor_key : UInt64
  placement : @engine.Placement
  /// The first level whose opening row is gone: an empty layer on the missing anchor, whose
  /// `AnchorLost` truncates the model there for good.
  orphan : Bool
}

///|
/// A controlled menu with nested submenus. The caller owns `model`; `items(menu_id)` gives the
/// rows of a menu, read as they are now; `on_pick` gets the command of a chosen action, after
/// the menu has closed, and `on_close` hears the menu close without a pick.
///
/// Each open level is a layer. The root opens on `anchor_key` at `placement` (`anchor_key = 0`
/// with `ViewportOffset` places it in the window); a submenu opens to the right of the row that
/// opened it. Opening moves focus into the level and closing gives it back.
///
/// Up and Down move the active row and Home and End jump to the ends, skipping separators and
/// disabled rows; typing finds the next matching label; Return runs the active row or opens its submenu; Right opens the active row's
/// submenu and Left closes a submenu. Escape (or the primary modifier with `.`) closes the
/// topmost level only, a press outside every level closes them all, and a press on a row of a
/// lower level acts on that row. A disabled row is drawn as one and takes no pointer or AX Press.
/// A submenu whose row is removed, disabled or pointed elsewhere closes, and stays closed.
///
/// AX: each level is a `Menu`, each row other than a separator a `MenuItem` named by its label.
/// NBAX has no checked state for one, so the name of a checked row says it.
pub fn Ui::menu(
  self : Ui,
  sc : @signal.Scope,
  model : @signal.Signal[MenuModel],
  items : (UInt64) -> Array[MenuItem],
  on_pick : (UInt32) -> Unit,
  anchor_key~ : UInt64 = 0UL,
  placement~ : @engine.Placement = BottomStart,
  width~ : Float = 220.0,
  topmost~ : Bool = false,
  on_close? : () -> Unit,
) -> Unit {
  // Bound to the layered root mounted now (rule J1): nothing without one.
  guard self.driver.layer_scope(sc) is Some(sc) else { return }
  self.menu_layers(
    sc,
    model,
    items,
    on_pick,
    on_close,
    () => anchor_key,
    () => placement,
    width,
    topmost,
  )
}

///|
/// A menu that opens on a Secondary press on `target`, or inside it, at the pointer: the
/// root menu `menu_id` placed in the window at the press point, otherwise as `Ui::menu`. The
/// press first ends the primary pointer's session, so a press held through it clicks nothing.
/// `on_open` runs before the menu opens, so focus moved there is where closing returns it.
/// `accepts` is `SceneDriver::on_context_menu`'s: a press it refuses is for what is around `target`.
///
/// The menu lives no longer than `sc`, `target` and the layered root mounted now (rule J2):
/// when any of them goes, the handler is unregistered and an open menu with its submenus is taken
/// down without `on_pick` or `on_close`; `model` is left as it is. Returns `false` without a
/// layered root or when the handler cannot be registered.
pub fn Ui::context_menu(
  self : Ui,
  sc : @signal.Scope,
  target : @signal.NodeHandle,
  menu_id : UInt64,
  model : @signal.Signal[MenuModel],
  items : (UInt64) -> Array[MenuItem],
  on_pick : (UInt32) -> Unit,
  width~ : Float = 220.0,
  on_close? : () -> Unit,
  on_open? : () -> Unit,
  accepts? : (Float, Float) -> Bool,
) -> Bool {
  guard self.driver.layer_scope(sc) is Some(sc) else { return false }
  // The target's scope takes the declaration down with it; the link goes with whichever is
  // disposed first, so a long-lived target keeps nothing of a menu that went before it.
  if !target.is_alive() {
    sc.dispose()
    return false
  }
  let link = target.scope().child()
  link.on_cleanup(() => sc.dispose())
  sc.on_cleanup(() => link.dispose())
  let origin : (Float, Float) = (0.0, 0.0)
  let at = sc.signal(origin)
  let lookup : Ref[((Bool) -> Unit)?] = Ref(None)
  let rows = items
  let lookup_key = 0x4C4F4F4BU
  let items = id => {
    let entries = rows(id)
    if id == menu_id &&
      lookup.val is Some(_) &&
      !entries.any(e => {
        e.id == lookup_key.to_uint64() || e.kind == Action(lookup_key)
      }) {
      let entries = entries.copy()
      entries.push(
        menu_action(
          lookup_key.to_uint64(),
          self.word(LookUp, "Look Up"),
          lookup_key,
        ),
      )
      return entries
    }
    entries
  }
  let pick = on_pick
  let on_pick = cmd => {
    if cmd == lookup_key &&
      lookup.val is Some(f) &&
      !rows(menu_id).any(e => e.kind == Action(cmd)) {
      f(false)
    } else {
      pick(cmd)
    }
  }
  self.menu_layers(
    sc,
    model,
    items,
    on_pick,
    on_close,
    () => 0UL,
    () => {
      let (x, y) = at.get()
      ViewportOffset(x, y)
    },
    width,
    true,
  )
  let registered = self.driver.on_context_menu(
    target,
    (x, y) => {
      if on_open is Some(f) {
        f()
      }
      lookup.val = self.driver.dictionary_action(x, y)
      at.set((x, y))
      let (next, _) = menu_update(model.peek(), Open(menu_id), items)
      model.set_if_changed(next) |> ignore
    },
    owner=sc,
    accepts?,
  )
  if !registered {
    sc.dispose()
  }
  registered
}

///|
/// `anchor_key` and `placement` are the root's, read again when `model` changes. `on_edge` hears
/// Left on the root menu (`-1`) and Right on a row that opens nothing (`1`).
fn Ui::menu_layers(
  self : Ui,
  sc : @signal.Scope,
  model : @signal.Signal[MenuModel],
  items : (UInt64) -> Array[MenuItem],
  on_pick : (UInt32) -> Unit,
  on_close : (() -> Unit)?,
  anchor_key : () -> UInt64,
  placement : () -> @engine.Placement,
  width : Float,
  topmost : Bool,
  on_edge? : (Int32) -> Unit,
) -> Unit {
  let dispatch = (ev : MenuEvent) => {
    // A declaration that is gone runs no application callback (rule J1).
    guard !sc.is_disposed() else { return }
    let (next, outcome) = menu_update(model.peek(), ev, items)
    model.set_if_changed(next) |> ignore
    match outcome {
      Picked(cmd) => on_pick(cmd)
      Closed => if on_close is Some(f) { f() }
      Idle => ()
    }
  }
  keyed_scopes(
    sc,
    () => {
      let levels = model.get().levels
      let live = menu_live_count(levels, items)
      let out : Array[MenuDecl] = []
      for d = 0; d < levels.length() && d <= live; d = d + 1 {
        let lvl = levels[d]
        let parent_menu = if d == 0 { 0UL } else { levels[d - 1].menu_id }
        out.push({
          depth: d,
          menu_id: lvl.menu_id,
          parent_menu,
          anchor_key: if d == 0 {
            anchor_key()
          } else {
            menu_submenu_anchor_key(
              parent_menu,
              lvl.parent_item_id,
              lvl.menu_id,
            )
          },
          placement: if d == 0 {
            placement()
          } else {
            RightStart
          },
          orphan: d == live,
        })
      }
      out
    },
    (s, decl) => {
      let spec = @signal.LayerSpec::new(
        decl.menu_id,
        topmost~,
        dismiss_on_outside=decl.depth == 0,
        autofocus=!decl.orphan,
        restore_focus=!decl.orphan,
        logical_parent=decl.parent_menu,
        anchor_key=decl.anchor_key,
        placement=decl.placement,
        gap_pt=4.0,
        margin_pt=8.0,
      )
      self.driver.show_layer(
        s,
        () => true,
        spec,
        (ls, mount) => {
          if decl.orphan {
            self.add_box(
              ls,
              mount,
              part_key(decl.menu_id, 0x4F525048414E5F53UL),
              layout=@engine.LayoutStyle::default()
                .with_w(Pt(0.0))
                .with_h(Pt(0.0)),
            )
            |> ignore
          } else {
            self.menu_panel(
              ls, mount, decl, items, model, dispatch, width, on_edge,
            )
          }
        },
        on_dismiss=reason => dispatch(Dismiss(decl.depth, reason)),
      )
      |> ignore
    },
  )
}

///|
/// The active row of level `depth` showing `menu_id`, `-1` when that level is gone.
fn menu_active(m : MenuModel, depth : Int32, menu_id : UInt64) -> Int32 {
  if depth < m.levels.length() && m.levels[depth].menu_id == menu_id {
    m.levels[depth].active
  } else {
    -1
  }
}

///|
/// The row a level's active index means against its `n` rows now, read where it is used (rule D,
/// as Elm's `menu_view`): an index past a menu that shrank is its last row, none is `-1`. The
/// highlight, the keyboard steps and Return all read this, so they always agree.
fn menu_effective(
  m : MenuModel,
  depth : Int32,
  menu_id : UInt64,
  n : Int32,
) -> Int32 {
  let a = menu_active(m, depth, menu_id)
  if n <= 0 || a < 0 {
    -1
  } else if a >= n {
    n - 1
  } else {
    a
  }
}

///|
fn Ui::menu_panel(
  self : Ui,
  sc : @signal.Scope,
  mount : @signal.NodeHandle,
  decl : MenuDecl,
  items : (UInt64) -> Array[MenuItem],
  model : @signal.Signal[MenuModel],
  dispatch : (MenuEvent) -> Unit,
  width : Float,
  on_edge : ((Int32) -> Unit)?,
) -> Unit {
  let d = decl.depth
  let menu_id = decl.menu_id
  let panel = self.add_box(sc, mount, menu_id ^ 0x4D454E555F424F58UL, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(width)),
    direction: Column,
    flex_shrink: 0.0,
    border_width: 1.0,
    pad_l: 4.0,
    pad_r: 4.0,
    pad_t: 4.0,
    pad_b: 4.0,
    overflow: Clip,
  })
  panel.bind_paint(() => {
    let p = self.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: p.bg_elevated,
      border_color: p.border,
      radius: @nb.Corners::all(self.metrics.get().radius_pt),
    })
  })
  panel.bind_style_deltas(() => {
    [
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(
          2.0,
          self.palette.get().focus_ring,
          offset_pt=1.0,
        ),
      },
    ]
  })
  panel.bind_control_flags(() => @engine.ctrl_focusable)
  // A dialog traps focus in its own subtree, and a menu opened from it is a layer beside it.
  if self.scene().active_focus_trap().is_present() {
    panel.bind_focus_scope(() => @engine.scope_trap)
  }
  self.driver.set_ax_role(panel, Some(Menu)) |> ignore
  // The keyboard drives the active row of this level; the rows themselves take no focus.
  // Elm's active-descendant keys: steps start from the effective row and clamp to the rows.
  let step = (delta : Int32) => {
    let n = items(menu_id).length()
    guard n > 0 else { return }
    let cur = menu_effective(model.peek(), d, menu_id, n)
    let next = if cur < 0 { 0 } else { (cur + delta).clamp(min=0, max=n - 1) }
    dispatch(SetActive(d, next))
  }
  // A page is the rows the panel shows, as Elm's `ad_page_step`.
  let page = () => {
    let row_h = self.metrics.get().row_h_pt
    match self.driver.scene().layout_rect(panel.id()) {
      Some(r) if r.h > 0.0 && row_h > 0.0 =>
        (r.h.to_double() / row_h).floor().to_int().max(1)
      _ => 10
    }
  }
  let chord = (code : UInt32) => @engine.chord_key(0U, code)
  let activate = () => {
    let n = items(menu_id).length()
    let cur = menu_effective(model.peek(), d, menu_id, n)
    if cur >= 0 {
      dispatch(Activate(d, cur))
    }
  }
  let keys : Array[(UInt32, () -> Unit)] = [
    (chord(@engine.vk_up), () => step(-1)),
    (chord(@engine.vk_down), () => step(1)),
    (chord(@engine.vk_page_up), () => step(-page())),
    (chord(@engine.vk_page_down), () => step(page())),
    (chord(@engine.vk_home), () => dispatch(SetActive(d, 0))),
    (
      chord(@engine.vk_end),
      () => dispatch(SetActive(d, items(menu_id).length() - 1)),
    ),
    (chord(@engine.vk_return), activate),
    (chord(@engine.vk_keypad_enter), activate),
    (
      chord(@engine.vk_right),
      () => {
        let rows = items(menu_id)
        let cur = menu_effective(model.peek(), d, menu_id, rows.length())
        let opens = cur >= 0 &&
          menu_selectable(rows[cur]) &&
          rows[cur].kind is Submenu(_)
        match on_edge {
          Some(f) if !opens => f(1)
          _ => dispatch(OpenSub(d))
        }
      },
    ),
  ]
  if d > 0 {
    keys.push((chord(@engine.vk_left), () => dispatch(Back(d))))
  } else if on_edge is Some(f) {
    keys.push((chord(@engine.vk_left), () => f(-1)))
  }
  let repeats = [
    chord(@engine.vk_up),
    chord(@engine.vk_down),
    chord(@engine.vk_page_up),
    chord(@engine.vk_page_down),
  ]
  self.driver.on_keys(
    panel,
    () => {
      guard self.driver.direction(sc) is Rtl else { return keys }
      let left = chord(@engine.vk_left)
      let right = chord(@engine.vk_right)
      keys.map(pair => {
        let (key, act) = pair
        (
          if key == left {
            right
          } else if key == right {
            left
          } else {
            key
          },
          act,
        )
      })
    },
    repeat=c => repeats.contains(c),
  )
  |> ignore
  let find = TypeAhead::new()
  self.driver.on_typed(panel, text => {
    let rows = items(menu_id)
    find.find(
      self.driver.frame_ms(),
      text,
      rows.length(),
      menu_effective(model.peek(), d, menu_id, rows.length()),
      i => if menu_selectable(rows[i]) { rows[i].label } else { "" },
      i => dispatch(SetActive(d, i)),
    )
  })
  |> ignore
  @signal.for_each_in(
    sc,
    panel,
    () => items(menu_id).map(item => menu_row_key(menu_id, item)),
    (rs, k) => {
      let item_id = match
        items(menu_id).search_by(item => menu_row_key(menu_id, item) == k) {
        Some(i) => items(menu_id)[i].id
        None => 0UL
      }
      self.menu_row(rs, k, decl, item_id, items, model, dispatch)
    },
  )
}

///|
fn Ui::menu_row(
  self : Ui,
  sc : @signal.Scope,
  key : UInt64,
  decl : MenuDecl,
  item_id : UInt64,
  items : (UInt64) -> Array[MenuItem],
  model : @signal.Signal[MenuModel],
  dispatch : (MenuEvent) -> Unit,
) -> @signal.NodeHandle {
  let menu_id = decl.menu_id
  let index = () => items(menu_id).search_by(item => item.id == item_id)
  let item = () => {
    match index() {
      Some(i) => items(menu_id)[i]
      None => menu_separator(item_id)
    }
  }
  let separator = () => item().kind is Separator
  let disabled = () => item().disabled
  let active = () => {
    match index() {
      Some(i) =>
        menu_effective(
          model.get(),
          decl.depth,
          menu_id,
          items(menu_id).length(),
        ) ==
        i
      None => false
    }
  }
  let row = self.new_box(sc, key)
  row.bind_layout(() => {
    let h = Float::from_double(self.metrics.get().row_h_pt)
    {
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(h)),
      direction: Row,
      align_items: Center,
      justify_content: if separator() {
        Center
      } else {
        Start
      },
      flex_shrink: 0.0,
      gap: 8.0,
      pad_l: 6.0,
      pad_r: 6.0,
      pad_t: 6.0,
      pad_b: 6.0,
    }
  })
  row.bind_paint(() => {
    let p = self.palette.get()
    Some({
      ..@engine.PaintStyle::default(),
      bg: if separator() {
        @nb.Color::transparent()
      } else if active() && !disabled() {
        p.bg_selected
      } else {
        p.bg_elevated
      },
      radius: @nb.Corners::all(4.0),
    })
  })
  row.bind_style_deltas(() => {
    if disabled() || active() {
      []
    } else {
      [
        {
          mask: @engine.StateMask::hover(),
          patch: @engine.patch().bg(self.palette.get().bg_hover),
        },
      ]
    }
  })
  row.bind_control_flags(() => {
    if disabled() {
      @engine.ctrl_disabled
    } else {
      0U
    }
  })
  self.driver.on_action(row, () => dispatch(ActivateItem(menu_id, item_id)))
  |> ignore
  sc.effect(() => {
    let it = item()
    let sep = it.kind is Separator
    self.driver.set_ax_role(
      row,
      if sep {
        Some(Separator)
      } else {
        let entries = items(menu_id).filter(x => !(x.kind is Separator))
        let pos = @signal.AxPosition::new(
          entries.search_by(x => x.id == item_id).unwrap() + 1,
          entries.length(),
        ).unwrap()
        match it.checked {
          Some(Check(c)) => Some(MenuCheck(c, pos))
          Some(Radio(b)) => Some(MenuRadio(b, pos))
          None => Some(MenuEntry(pos))
        }
      },
    )
    |> ignore
    self.driver.set_ax_label(row, if sep { "" } else { it.label }) |> ignore
  })
  let ink = (p : Palette) => {
    if disabled() {
      p.text_disabled
    } else if active() {
      p.text_selected(under=p.bg_elevated)
    } else {
      p.text_primary
    }
  }
  let checkable = sc.memo(() => {
    items(menu_id).iter().any(it => it.checked is Some(_))
  })
  @signal.show_in(sc, row, separator, ssc => {
    let line = self.new_box(
      ssc,
      0UL,
      layout=@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(1.0)),
    )
    line.bind_paint(() => {
      Some({ ..@engine.PaintStyle::default(), bg: self.palette.get().border, })
    })
    line
  })
  @signal.show_in(sc, row, () => !separator(), lsc => {
    let body = self.new_box(lsc, 0UL, layout={
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)),
      direction: Row,
      align_items: Center,
      gap: 8.0,
    })
    @signal.show_in(lsc, body, () => checkable.get(), csc => {
      let mark = self.new_text(
        csc,
        0UL,
        () => {
          match item().checked {
            Some(Check(On)) => "✓"
            Some(Radio(true)) => "●"
            Some(Check(Mixed)) => "–"
            _ => ""
          }
        },
        size=m => m.font_size_pt,
        color=ink,
        layout={
          ..@engine.LayoutStyle::default().with_w(Pt(12.0)),
          flex_shrink: 0.0,
        },
      )
      self.driver.set_ax_hidden(mark, true) |> ignore
      mark
    })
    let label = self.add_text(
      lsc,
      body,
      0UL,
      () => item().label,
      size=m => m.font_size_pt,
      color=ink,
      layout={
        ..@engine.LayoutStyle::default(),
        flex_grow: 1.0,
        flex_shrink: 1.0,
        overflow: Clip,
      },
    )
    let shortcut = self.add_text(
      lsc,
      body,
      0UL,
      () => {
        if self.driver.direction(lsc) is Rtl && item().kind is Submenu(_) {
          "◂"
        } else {
          item().shortcut_label
        }
      },
      size=m => m.label_size_pt,
      color=p => if disabled() || active() { ink(p) } else { p.text_muted },
      layout={ ..@engine.LayoutStyle::default(), flex_shrink: 0.0, },
    )
    self.driver.set_ax_hidden(label, true) |> ignore
    self.driver.physical_scope(lsc, shortcut) |> ignore
    self.driver.set_ax_hidden(shortcut, true) |> ignore
    body
  })
  row
}
