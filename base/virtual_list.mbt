///|
/// Thin controlled VirtualList primitive over `@element.virtual_list` (`docs/phase2-batch2-spec.md` §2.5).
/// Zero `Runtime` or `request_scroll` dependency; scrolling active rows into view happens strictly
/// via `element::ActiveDescendant` (`RevealActive`).
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct VirtualListModel {
  active : Int32
  bucket : Int32
  selected : Int32
}

///|
pub fn VirtualListModel::new(
  active~ : Int32 = -1,
  bucket~ : Int32 = 0,
  selected~ : Int32 = -1,
) -> VirtualListModel {
  { active, bucket: if bucket > 0 { bucket } else { 0 }, selected, }
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum VirtualListEvent {
  SetBucket(Int32)
  SetActive(Int32)
  Activate(Int32)
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum VirtualListOutcome {
  Idle
  Activated(Int32)
}

///|
pub fn virtual_list_update(
  model : VirtualListModel,
  ev : VirtualListEvent,
  total_rows : Int32,
) -> (VirtualListModel, VirtualListOutcome) {
  let safe_total = if total_rows > 0 { total_rows } else { 0 }
  match ev {
    SetBucket(b) => ({ ..model, bucket: if b > 0 { b } else { 0 }, }, Idle)
    SetActive(row) => {
      let clamped = if safe_total == 0 {
        -1
      } else {
        row.clamp(min=0, max=safe_total - 1)
      }
      ({ ..model, active: clamped, }, Idle)
    }
    Activate(row) =>
      if safe_total > 0 && row >= 0 && row < safe_total {
        ({ ..model, active: row, selected: row, }, Activated(row))
      } else {
        (model, Idle)
      }
  }
}

///|
/// Render a thin controlled VirtualList using `theme.row_h_pt` as the single pitch source.
pub fn[Msg] virtual_list_view(
  model : VirtualListModel,
  lift : (VirtualListEvent) -> Msg,
  theme : Theme,
  list_key : UInt64,
  total_rows : Int32,
  viewport_h_pt : Double,
  render_row : (Int32, Bool, Bool) -> @element.Element[Msg],
  overscan~ : Int32 = 8,
  stride~ : Int32 = 4,
  width_pt~ : Float = 280.0,
) -> @element.Element[Msg] {
  let safe_total = if total_rows > 0 { total_rows } else { 0 }
  let eff_active = if safe_total == 0 || model.active < 0 {
    -1
  } else if model.active >= safe_total {
    safe_total - 1
  } else {
    model.active
  }
  let eff_selected = if safe_total == 0 || model.selected < 0 {
    -1
  } else if model.selected >= safe_total {
    -1
  } else {
    model.selected
  }
  @element.virtual_list(
    list_key,
    safe_total,
    theme.row_h_pt,
    viewport_h_pt,
    model.bucket,
    fn(b) { lift(SetBucket(b)) },
    fn(row) {
      let is_active = row == eff_active
      let is_selected = row == eff_selected
      render_row(row, is_active, is_selected).on_click(lift(Activate(row)))
    },
    overscan~,
    stride~,
    active_row=eff_active,
    on_active=fn(r) { lift(SetActive(r)) },
    on_activate=fn(r) { lift(Activate(r)) },
  )
  .w_pt(width_pt)
  .focus_outline(2.0, theme.focus_ring, offset_pt=2.0)
}
