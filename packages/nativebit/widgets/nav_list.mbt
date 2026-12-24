///|
/// The pages of an app down its side: one row per item, the current one tinted. It is one Tab
/// stop, entered on the current item; Up, Down, Home and End move and select. AX reads vertical
/// tabs, so name the page region after the item. `items` need stable, non-zero keys.
pub fn Ui::nav_list(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  items : Array[Choice],
  selected : () -> UInt64,
  on_select : (UInt64) -> Unit,
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  let list = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    gap: 2.0,
    flex_shrink: 0.0,
  })
  roving_vertical(list) |> ignore
  list.bind_control_flags(() => {
    if enabled() {
      0U
    } else {
      @engine.ctrl_disabled
    }
  })
  self.driver.set_ax_role(list, Some(TabList)) |> ignore
  self.driver.set_ax_label(list, label) |> ignore
  for ax_index, item in items {
    let item_on = () => enabled() && !item.disabled
    let is_selected = () => selected() == item.key
    let style = (p : Palette) => {
      p.control_style(
        if is_selected() {
          Soft
        } else {
          Ghost
        },
        disabled=!item_on(),
      )
    }
    let row = self.add_box(sc, list, item.key)
    row.bind_layout(() => {
      let m = self.metrics.get()
      {
        ..@engine.LayoutStyle::default().with_h(Pt(m.control_h())),
        direction: Row,
        align_items: Center,
        flex_shrink: 0.0,
        pad_l: m.space(Md),
        pad_r: m.space(Md),
      }
    })
    row.bind_paint(() => {
      Some(style(self.palette.get()).paint(self.metrics.get().radius(Md)))
    })
    row.bind_style_deltas(() => style(self.palette.get()).deltas(0.0))
    row.bind_control_flags(() => {
      control_flags(
        item_on(),
        if is_selected() {
          @engine.ctrl_roving_choice | @engine.ctrl_roving_selected
        } else {
          @engine.ctrl_roving_choice
        },
      )
    })
    let text = self.add_text(
      sc,
      row,
      part_key(item.key, 0x4C41424CUL),
      () => item.label,
      size=m => m.font_size_pt,
      color=p => style(p).foreground,
      layout={
        ..@engine.LayoutStyle::default(),
        flex_grow: 1.0,
        flex_shrink: 1.0,
        overflow: Clip,
      },
    )
    self.driver.set_ax_hidden(text, true) |> ignore
    self.driver.on_action(row, () => on_select(item.key)) |> ignore
    self.driver.set_ax_label(row, item.label) |> ignore
    sc.effect(() => {
      self.driver.set_ax_role(
        row,
        Some(
          NavItem(
            is_selected(),
            @signal.AxPosition::new(ax_index + 1, items.length()).unwrap(),
          ),
        ),
      )
      |> ignore
    })
  }
  list
}
