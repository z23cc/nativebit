///|
/// What a row builder reads to draw its row: both closures are reactive reads.
pub struct RowState {
  active : () -> Bool
  selected : () -> Bool
}

///|
/// A fixed-height list over the driver's virtual list. The window also keeps a focused row
/// mounted; `render_row` fills one row box whose pitch the list has already pinned to
/// `metrics.row_h_pt` at mount.
///
/// `active` is the keyboard cursor and `selected` the chosen row, both owned by the caller. Up and
/// Down move `active` by one row and PageUp/PageDown by the rows the list shows, each scrolling it
/// into view (a chord with modifiers moves nothing); Space, Return or a click on a row sets `selected`,
/// moves `active` to it and then calls `on_activate`. A focused list shows the focus ring. A
/// disabled list takes no focus and its rows are neither enabled nor pressable.
///
/// Set focusable=false for a pointer-only auxiliary panel.
/// With `row_key` and `index_of` the rows show keyed records (rule G): a click or AX Press acts on
/// the record the row showed in the accepted frame, at the row that record is at now, and does
/// nothing when the record has left the list. Keyboard activation acts on the cursor row as it is.
/// `active` is the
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
  row_key? : (Int32) -> UInt64,
  index_of? : (UInt64) -> Int32?,
  enabled~ : () -> Bool = always,
  focusable~ : Bool = true,
  label~ : String = "",
  overscan~ : Int32 = 8,
  stride~ : Int32 = 4,
) -> @signal.VirtualListHandle {
  let holder : Ref[@signal.VirtualListHandle?] = Ref(None)
  // `active` is the driver's cursor record for this list; the row it names is read normalized.
  let current = () => @signal.normalize_list_cursor(active.get(), total())
  // Choosing a row, by pointer or by Return on the cursor row.
  let pick = (index : Int32) => {
    if !enabled() {
      return
    }
    guard holder.val is Some(list) else { return }
    selected.set(index)
    self.driver.set_list_cursor(list, index)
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
      self.bind_list_row(row, index, total, enabled, row_key, index_of, pick)
      render_row(row_scope, row, index, {
        active: () => current() == index,
        selected: () => selected.get() == index,
      })
    },
    overscan~,
    stride~,
  )
  // The list retains the row renderer, which captures pick and its holder.
  holder.val = Some(list)
  sc.on_cleanup(() => holder.val = None)
  list.keep_focus(self.driver)
  self.driver.track_virtual_list(list, cursor=active)
  self.driver.on_row(list, pick) |> ignore
  list
  .node()
  .bind_control_flags(() => {
    control_flags(enabled(), @engine.ctrl_virtual_list, focusable~)
  })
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

///|
fn Ui::bind_list_row(
  self : Ui,
  row : @signal.NodeHandle,
  index : Int32,
  total : () -> Int32,
  enabled : () -> Bool,
  row_key : ((Int32) -> UInt64)?,
  index_of : ((UInt64) -> Int32?)?,
  pick : (Int32) -> Unit,
) -> Unit {
  row.bind_control_flags(() => {
    if enabled() {
      0U
    } else {
      @engine.ctrl_disabled
    }
  })
  if row_key is Some(f) {
    self.driver.bind_record_key(row, () => {
      if index < total() {
        Some(f(index))
      } else {
        None
      }
    })
    |> ignore
  }
  self.driver.on_action(row, () => {
    match (index_of, self.driver.input_record()) {
      (Some(find), Some(k)) => if find(k) is Some(i) { pick(i) }
      _ => pick(index)
    }
  })
  |> ignore
}
