///|
/// One button of a toolbar. `key` is its node key, unique in the window. `glyph`, when given, is
/// what it shows, with `label` as its tooltip and name; in the "more" menu it is the label either
/// way. `checked` makes it a toggle that shows whether it is on.
pub struct ToolbarItem {
  key : UInt64
  label : String
  glyph : String
  priv on_press : () -> Unit
  priv enabled : () -> Bool
  priv separator_before : Bool
  priv checked : (() -> Bool)?
}

///|
pub fn ToolbarItem::new(
  key : UInt64,
  label : String,
  on_press : () -> Unit,
  glyph~ : String = "",
  enabled~ : () -> Bool = always,
  separator_before~ : Bool = false,
  checked? : () -> Bool,
) -> ToolbarItem {
  { key, label, glyph, on_press, enabled, checked, separator_before, }
}

///|
/// How many of `widths`, from the front, fit in `room`: all of them, or as many as leave `more`
/// for the button that holds the rest.
pub fn overflow_count(
  widths : Array[Float],
  room : Float,
  more : Float,
) -> Int32 {
  let mut used : Float = 0.0
  let mut with_more = 0
  for i, w in widths {
    used = used + w
    if used + more <= room {
      with_more = i + 1
    }
  }
  if used <= room {
    widths.length()
  } else {
    with_more
  }
}

///|
/// Groups and `separator_before` place lines. With `vertical`, Up and Down move focus. Overflow moves,
/// last first, into a "more" menu at the end, and come back when there is room. The toolbar is as
/// wide as the column it is in, or as wide as all its items in a row, and gives way there; what it
/// shows never changes the width it asks for. The menu needs a layered root.
///
/// The row is one Tab stop: Left, Right, Home and End move between the buttons, Space and Return
/// press one, and Tab comes back to the last one used. Focus on a button that moves into the menu
/// goes to the "more" button. AX exposes the toolbar and pressed states.
pub fn Ui::toolbar(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  groups : Array[Array[ToolbarItem]],
  enabled~ : () -> Bool = always,
  vertical~ : Bool = false,
  more_label? : String,
) -> @signal.NodeHandle {
  let items : Array[ToolbarItem] = []
  // Whether the item opens a group, and so has a line before it.
  let opens : Array[Bool] = []
  for group in groups {
    for i, item in group {
      opens.push((i == 0 || item.separator_before) && !items.is_empty())
      items.push(item)
    }
  }
  let count = items.length()
  let fold = self.fold_row(sc, parent, key, vertical~)
  let { node: root, row, room, .. } = fold
  (if vertical { roving_vertical(row) } else { roving_horizontal(row) })
  |> ignore
  self.driver.set_ax_role(root, Some(Toolbar)) |> ignore
  self.driver.set_ax_label(root, label) |> ignore
  let widths : Array[() -> Float] = []
  // The slots read the count as they are made, before there is a width to count.
  let measured = sc.signal(false)
  let shown = sc.memo(() => {
    match room() {
      Some(w) if measured.get() =>
        // Half a point for the rounding of a width that is just what the row asked for.
        overflow_count(
          Array::makei(count, i => widths[i]()),
          w + 0.5,
          widths[count](),
        )
      _ => {
        measured.get() |> ignore
        count
      }
    }
  })
  let entry = sc.signal(0)
  let focused : Array[() -> Bool] = []
  let contents : Array[@signal.NodeHandle] = []
  let on = (item : ToolbarItem) => enabled() && (item.enabled)()
  for i, item in items {
    let slot = self.fold_slot(
      sc,
      part_key(item.key, 0x54424C53UL),
      () => i < shown.get(),
      vertical~,
    )
    row.append(slot.node) |> ignore
    widths.push(slot.width)
    contents.push(slot.content)
    if opens[i] {
      self.toolbar_line(sc, slot.content, vertical)
    }
    let checked = () => item.checked is Some(f) && f()
    let node = self.glyph_button(
      sc,
      slot.content,
      item.key,
      () => if item.glyph.is_empty() { item.label } else { item.glyph },
      () => item.label,
      item.on_press,
      enabled=() => on(item),
      lit=checked,
      pad=m => m.space(if item.glyph.is_empty() { Sm } else { Xs }),
      flags=() => {
        if entry.get() == i {
          @engine.ctrl_roving_selected
        } else {
          0U
        }
      },
    )
    if item.checked is Some(_) {
      sc.effect(() => {
        self.driver.set_ax_role(node, Some(ToggleButton(checked()))) |> ignore
      })
    }
    if !item.glyph.is_empty() {
      self.tooltip(sc, part_key(item.key, 0x54424C54UL), node, () => item.label)
    }
    let focus = self.driver.watch_focus(node)
    focused.push(focus)
    sc.effect(() => if focus() { entry.set_if_changed(i) |> ignore })
  }
  let more_slot = self.fold_slot(
    sc,
    part_key(key, 0x54424D53UL),
    () => shown.get() < count,
    vertical~,
  )
  row.append(more_slot.node) |> ignore
  let total = () => {
    widths[:count].fold(init=(0 : Float), (sum, read) => sum + read())
  }
  fold.ask(total, vertical~)
  widths.push(more_slot.width)
  let menu_id = part_key(key, 0x54424D4EUL)
  let model = sc.signal(MenuModel::closed())
  let rows = (_ : UInt64) => {
    let out : Array[MenuItem] = []
    for i in shown.get()..<count {
      let item = items[i]
      if opens[i] && !out.is_empty() {
        out.push(menu_separator(part_key(item.key, 0x53455041UL)))
      }
      out.push({
        ..menu_action(
          item.key,
          item.label,
          i.reinterpret_as_uint(),
          disabled=!on(item),
        ),
        checked: item.checked.map(f => Check(if f() { On } else { Off })),
      })
    }
    out
  }
  self.menu_button_glyph(
    sc,
    more_slot,
    part_key(key, 0x54424D42UL),
    () => more_label.unwrap_or_else(() => self.word(MoreTools, "More")),
    menu_id,
    model,
    rows,
    i => (items[i.reinterpret_as_int()].on_press)(),
    enabled,
    () => shown.get() < count,
    () => {
      let last = entry.peek()
      let to = if items.get(last) is Some(item) && on(item) {
        last
      } else {
        items.search_by(on).unwrap_or(0)
      }
      contents.get(to).unwrap_or(row)
    },
  )
  sc.effect(() => {
    let n = shown.get()
    for i in n..<count {
      if focused[i]() {
        self.focus_soon(more_slot.content)
      }
    }
  })
  measured.set(true)
  root
}

///|
/// The line before a group, with the room around it.
fn Ui::toolbar_line(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  vertical : Bool,
) -> Unit {
  let line = self.add_box(sc, parent, 0UL)
  self.driver.set_ax_role(line, Some(Separator)) |> ignore
  line.bind_layout(() => {
    let m = self.metrics.get()
    let base = along_axis(@engine.LayoutStyle::default(), vertical, Pt(1))
    let gap = m.space(Xs)
    let line = {
      ..along_axis(base, !vertical, Pt(m.control_h() * 0.6)),
      flex_shrink: 0,
    }
    if vertical {
      { ..line, margin_t: gap, margin_b: gap, }
    } else {
      { ..line, margin_l: gap, margin_r: gap, }
    }
  })
  line.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: self.palette.get().border, })
  })
}

///|
/// The "…" button of a row whose overflow is a menu. The menu closes when `needed` stops holding,
/// since its button is gone with it; focus that was on the button or in the menu goes into
/// `refuge()`.
fn Ui::menu_button_glyph(
  self : Ui,
  sc : @signal.Scope,
  slot : FoldSlot,
  key : UInt64,
  label : () -> String,
  menu_id : UInt64,
  model : @signal.Signal[MenuModel],
  rows : (UInt64) -> Array[MenuItem],
  on_pick : (UInt32) -> Unit,
  enabled : () -> Bool,
  needed : () -> Bool,
  refuge : () -> @signal.NodeHandle,
  before_open~ : () -> Unit = () => (),
) -> Unit {
  let open = sc.memo(() => model.get().is_open())
  let set_open = (want : Bool) => {
    if want == open.peek() || (want && !enabled()) {
      return
    }
    if want {
      before_open()
    }
    model.set(
      if want {
        menu_update(model.peek(), Open(menu_id), rows).0
      } else {
        MenuModel::closed()
      },
    )
  }
  let node = self.glyph_button(
    sc,
    slot.content,
    key,
    () => "…",
    label,
    () => set_open(!open.peek()),
    enabled~,
    lit=() => open.get(),
    keys=() => [(@engine.chord_key(0U, @engine.vk_down), () => set_open(true))],
  )
  sc.effect(() => {
    self.driver.set_ax_role(node, Some(Disclosure(open.get()))) |> ignore
  })
  self.driver.on_ax_expand(node, set_open) |> ignore
  let focus = self.driver.watch_focus(node)
  sc.effect(() => {
    // An open menu holds focus and would give it back to the button.
    let lost = !needed() && (focus() || open.peek())
    if !needed() || !enabled() {
      set_open(false)
    }
    if lost {
      self.focus_soon(sc.graph().untrack(refuge))
    }
  })
  self.menu(sc, model, rows, on_pick, anchor_key=key)
}
