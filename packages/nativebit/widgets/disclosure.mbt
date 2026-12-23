///|
/// The width of the open mark, which the content below it is indented by.
let disclosure_mark_pt : Float = 12.0

///|
fn no_keys() -> Array[(UInt32, () -> Unit)] {
  []
}

///|
/// The button that shows and hides a region: an open mark, then the label. `keys` adds chords to
/// its own Space and Return. While `stuck()` a press changes nothing, so AX is not told it would.
fn Ui::disclosure_header(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  open : () -> Bool,
  on_toggle : (Bool) -> Unit,
  enabled : () -> Bool,
  embedded~ : Bool = false,
  stuck~ : () -> Bool = () => false,
  keys~ : () -> Array[(UInt32, () -> Unit)] = no_keys,
) -> @signal.NodeHandle {
  let row = if embedded {
    self.surface(sc, parent, key~, layout={
      ..@engine.LayoutStyle::default().with_h(Pct(100.0)).with_w(Pct(100.0)),
      direction: Row,
      align_items: Center,
      gap: 4.0,
    })
  } else {
    self.check_row(sc, parent, key, enabled)
  }
  let color = (p : Palette) => {
    if enabled() {
      p.text_primary
    } else {
      p.text_disabled
    }
  }
  let mark = self.add_text(
    sc,
    row,
    part_key(key, 0x4D41524BUL),
    () => if open() { "▾" } else { "▸" },
    size=m => m.font_size_pt + 2.0,
    color=p => if enabled() { p.text_muted } else { p.text_disabled },
    layout={
      ..@engine.LayoutStyle::default().with_w(Pt(disclosure_mark_pt)),
      flex_shrink: 0.0,
    },
  )
  let text = self.add_text(
    sc,
    row,
    part_key(key, 0x4C41424CUL),
    label,
    size=m => m.font_size_pt,
    color~,
    layout={
      ..@engine.LayoutStyle::default(),
      flex_grow: 1.0,
      flex_shrink: 1.0,
      overflow: Clip,
    },
  )
  self.driver.set_ax_hidden(mark, true) |> ignore
  self.driver.set_ax_hidden(text, true) |> ignore
  row.bind_control_flags(() => control_flags(enabled(), 0U))
  let toggle = () => on_toggle(!open())
  self.driver.on_action(row, toggle, keys=() => {
    [(return_chord(), toggle), ..keys()]
  })
  |> ignore
  self.driver.on_ax_expand(row, want => if want != open() { on_toggle(want) })
  |> ignore
  self.driver.set_ax_role(row, Some(Button)) |> ignore
  // Only a combo box carries the expanded flag, so the name says what a press does.
  self.bind_ax_label(sc, row, () => {
    if stuck() {
      label()
    } else if open() {
      "Collapse \{label()}"
    } else {
      "Expand \{label()}"
    }
  })
  row
}

///|
/// The region under a disclosure header, mounted while `open()` holds.
fn Ui::disclosure_body(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  header : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  open : () -> Bool,
  build : (@signal.Scope, @signal.NodeHandle) -> Unit,
) -> Unit {
  let mut region : @signal.NodeHandle? = None
  // Effects run in the order they are made, so this one still finds the region it closes: focus
  // inside it goes to the header, whoever closed it.
  sc.effect(() => {
    if !open() && region is Some(body) {
      region = None
      sc
      .graph()
      .untrack(() => {
        if focus_inside(body) {
          self.driver.focus_id(header.id()) |> ignore
        }
      })
    }
  })
  @signal.show_in(sc, parent, open, child => {
    let body = self.new_box(child, key)
    region = Some(body)
    body.bind_layout(() => {
      let m = self.metrics.get()
      {
        ..@engine.LayoutStyle::default(),
        direction: Column,
        flex_shrink: 0.0,
        gap: m.space(Sm),
        pad_l: m.padding_pt * 2.0 + disclosure_mark_pt,
        pad_r: m.padding_pt,
        pad_t: m.space(Xs),
        pad_b: m.space(Md),
      }
    })
    self.driver.set_ax_role(body, Some(Group)) |> ignore
    self.bind_ax_label(child, body, label)
    build(child, body)
    body
  })
}

///|
/// A header that shows and hides the region below it. The caller owns `open`; `on_toggle` gets
/// the state asked for by a click, Space, Return or an assistive technology. `build` fills the
/// region when it opens and closing it disposes that scope, so state that must outlive a close
/// belongs to the caller. Returns the header, which is keyed `key`.
pub fn Ui::collapsible(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : () -> String,
  open : () -> Bool,
  on_toggle : (Bool) -> Unit,
  build : (@signal.Scope, @signal.NodeHandle) -> Unit,
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  let key = if key == 0UL { self.next_key() } else { key }
  let outer = self.add_box(sc, parent, part_key(key, 0x4F555445UL), layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_shrink: 0.0,
  })
  let shown = sc.memo(open)
  let header = self.disclosure_header(
    sc,
    outer,
    key,
    label,
    () => shown.get(),
    on_toggle,
    enabled,
  )
  self.disclosure_body(
    sc,
    outer,
    header,
    part_key(key, 0x424F4459UL),
    label,
    () => shown.get(),
    build,
  )
  header
}

///|
/// One section of an accordion. `key` must be non-zero and unique in the window: it also keys the
/// header.
pub struct AccordionItem {
  key : UInt64
  label : String
  disabled : Bool
  build : (@signal.Scope, @signal.NodeHandle) -> Unit
}

///|
pub fn AccordionItem::new(
  key : UInt64,
  label : String,
  build : (@signal.Scope, @signal.NodeHandle) -> Unit,
  disabled~ : Bool = false,
) -> AccordionItem {
  { key, label, disabled, build, }
}

///|
/// The sections open after a press on `key`. Without `multiple` opening one closes the rest.
/// Without `collapsible` the last open section stays open.
pub fn accordion_toggle(
  open : Array[UInt64],
  key : UInt64,
  multiple~ : Bool = false,
  collapsible~ : Bool = true,
) -> Array[UInt64] {
  if open.contains(key) {
    let rest = open.filter(k => k != key)
    if rest.is_empty() && !collapsible {
      open
    } else {
      rest
    }
  } else if multiple {
    [..open, key]
  } else {
    [key]
  }
}

///|
/// Stacked sections that open and close under their headers. The caller owns `open`, the keys of
/// the open sections; `on_change` gets the next set (see `accordion_toggle`) and is not called
/// when a press changes nothing. Up and Down move focus between the headers that can be used and
/// wrap, Home and End jump to the ends, and Tab goes through the open content on its way. `label` names
/// the whole for AX. A section's content lives while it is open, as in `Ui::collapsible`.
pub fn Ui::accordion(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  items : Array[AccordionItem],
  open : () -> Array[UInt64],
  on_change : (Array[UInt64]) -> Unit,
  multiple~ : Bool = false,
  collapsible~ : Bool = true,
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  // The headers are made once, so a later change to the caller's array must not reach them.
  let items = items.copy()
  let root = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_shrink: 0.0,
  })
  self.driver.set_ax_role(root, Some(Group)) |> ignore
  self.driver.set_ax_label(root, label) |> ignore
  let headers : Array[@signal.NodeHandle] = []
  let usable = (i : Int32) => enabled() && !items[i].disabled
  // Wraps at the ends, as a roving group does.
  let move_to = (from : Int32, step : Int32) => {
    let n = headers.length()
    for k in 0..<n {
      let i = (from + step * k + n * 2) % n
      if usable(i) {
        self.driver.focus_id(headers[i].id()) |> ignore
        break
      }
    }
  }
  for i, item in items {
    if i > 0 {
      self.divider(sc, root) |> ignore
    }
    let shown = sc.memo(() => open().contains(item.key))
    let toggle = (want : Bool) => {
      let now = open()
      guard now.contains(item.key) != want else { return }
      let next = accordion_toggle(now, item.key, multiple~, collapsible~)
      if next != now {
        on_change(next)
      }
    }
    let header = self.disclosure_header(
      sc,
      root,
      item.key,
      () => item.label,
      () => shown.get(),
      toggle,
      () => usable(i),
      stuck=() => !collapsible && shown.get() && open().length() == 1,
      keys=() => {
        [
          (@engine.chord_key(0U, @engine.vk_up), () => move_to(i - 1, -1)),
          (@engine.chord_key(0U, @engine.vk_down), () => move_to(i + 1, 1)),
          (@engine.chord_key(0U, @engine.vk_home), () => move_to(0, 1)),
          (
            @engine.chord_key(0U, @engine.vk_end),
            () => move_to(headers.length() - 1, -1),
          ),
        ]
      },
    )
    headers.push(header)
    self.disclosure_body(
      sc,
      root,
      header,
      part_key(item.key, 0x424F4459UL),
      () => item.label,
      () => shown.get(),
      item.build,
    )
  }
  root
}
