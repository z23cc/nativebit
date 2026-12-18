///|
/// What a row builder reads to draw its row: both closures are reactive reads.
pub struct RowState {
  active : () -> Bool
  selected : () -> Bool
}

///|
/// A fixed-height list over the driver's virtual list. Only the visible window of rows is ever
/// mounted; `render_row` fills one row box whose pitch the list has already pinned to
/// `metrics.row_h_pt` at mount.
///
/// `active` is the keyboard cursor and `selected` the chosen row, both owned by the caller. Up and
/// Down move `active` and scroll it into view; Space, Return or a click on a row sets `selected`,
/// moves `active` to it and then calls `on_activate`; `accept_row` can turn a row's activation down
/// before any of that. A focused list shows the focus ring. A disabled list takes no focus and its rows are neither enabled nor pressable. `active` is the
/// list's cursor itself, as last written by the caller or the keyboard: a row written there is
/// scrolled into view, and the cursor row is that value held inside the list
/// (`normalize_list_cursor`), so `-1` means no row.
pub fn Ui::list(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  total : () -> Int32,
  viewport_h~ : Double,
  active~ : @signal.Signal[Int32],
  selected~ : @signal.Signal[Int32],
  render_row : (@signal.Scope, @signal.NodeHandle, Int32, RowState) -> Unit,
  on_activate? : (Int32) -> Unit,
  accept_row? : (Int32) -> Bool,
  enabled~ : () -> Bool = always,
  label~ : String = "",
  overscan~ : Int32 = 8,
  stride~ : Int32 = 4,
) -> @signal.VirtualListHandle {
  let holder : Array[@signal.VirtualListHandle] = []
  // `active` is the driver's cursor record for this list; the row it names is read normalized.
  let current = () => @signal.normalize_list_cursor(active.get(), total())
  // Choosing a row, by pointer or by Return on the cursor row.
  let pick = (index : Int32) => {
    if !enabled() || (accept_row is Some(accept) && !accept(index)) {
      return
    }
    selected.set(index)
    self.driver.set_list_cursor(holder[0], index)
    if on_activate is Some(f) {
      f(index)
    }
  }
  let list = @signal.mount_virtual_list(
    sc,
    parent,
    key,
    row_h=self.metrics.peek().row_h_pt,
    viewport_h~,
    total,
    (row_scope, row, index) => {
      row.bind_control_flags(() => {
        if enabled() {
          0U
        } else {
          @engine.ctrl_disabled
        }
      })
      self.driver.on_action(row, () => pick(index)) |> ignore
      render_row(row_scope, row, index, {
        active: () => current() == index,
        selected: () => selected.get() == index,
      })
    },
    overscan~,
    stride~,
  )
  holder.push(list)
  self.driver.track_virtual_list(list, cursor=active)
  self.driver.on_row(list, pick) |> ignore
  list
  .node()
  .bind_control_flags(() => control_flags(enabled(), @engine.ctrl_virtual_list))
  list
  .node()
  .bind_style_deltas(() => {
    [
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(
          2.0,
          self.palette.get().focus_ring,
          offset_pt=2.0,
        ),
      },
    ]
  })
  if label.length() > 0 {
    self.driver.set_ax_label(list.node(), label) |> ignore
  }
  list
}
