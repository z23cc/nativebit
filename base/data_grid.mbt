///|
/// Controlled multi-column DataGrid over `@element.virtual_list`.
///
/// - Rows are identified by an app-supplied stable primary key (`row_key`), so the active row,
///   the selection and the keyboard cursor survive re-sorting, filtering and appends. Element
///   node keys stay index-based (`@element.virtual_list_row_key`); only the model is keyed.
/// - Sorting is controlled: header buttons emit `ToggleSort(column_id)`, `data_grid_update`
///   flips the direction and reports `SortChanged`, and the app re-orders its own data.
/// - Accessibility reuses existing roles only: the body is the inferred `List`, rows are `Row`
///   (with absolute `row_index`), sortable headers are `Button`s whose label carries the sort
///   state, cells are `StaticText`.
/// - Keyboard: Up/Down/PageUp/PageDown move the active row and Return/Enter activates it via
///   `element::ActiveDescendant` (`RevealActive` scrolls; no `request_scroll`). Tab reaches the
///   sortable headers, then the body.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum DataGridSortDir {
  Ascending
  Descending
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct DataGridSort {
  column : UInt64
  dir : DataGridSortDir
}

///|
/// One grid column. `id` is a stable, app-chosen identifier (used for sorting and node keys).
/// `width_pt > 0` is a fixed width; `width_pt <= 0` shares the width left over by the fixed
/// columns equally with the other flexible columns.
#derive(Eq, Debug)
pub(all) struct DataGridColumn {
  id : UInt64
  title : String
  width_pt : Float
  sortable : Bool
}

///|
pub fn DataGridColumn::new(
  id : UInt64,
  title : String,
  width_pt~ : Float = 0.0,
  sortable~ : Bool = false,
) -> DataGridColumn {
  { id, title, width_pt, sortable, }
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct DataGridModel {
  bucket : Int32
  active_key : UInt64?
  selected_key : UInt64?
  sort : DataGridSort?
}

///|
pub fn DataGridModel::new(
  bucket~ : Int32 = 0,
  active_key~ : UInt64? = None,
  selected_key~ : UInt64? = None,
  sort~ : DataGridSort? = None,
) -> DataGridModel {
  {
    bucket: if bucket > 0 {
      bucket
    } else {
      0
    },
    active_key,
    selected_key,
    sort,
  }
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum DataGridEvent {
  SetBucket(Int32)
  /// Display row index of the new keyboard cursor.
  SetActive(Int32)
  /// Display row index activated with Return/Enter.
  Activate(Int32)
  /// Pointer click on `(row_key, display_row)` as rendered at press time. The runtime captures
  /// the click message on pointer-down, so a re-sort before release must not retarget it.
  Click(UInt64, Int32)
  /// Header click / Return / Space on a sortable column.
  ToggleSort(UInt64)
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum DataGridOutcome {
  Idle
  /// `(row_key, display_row)` of the activated row; it is now active and selected.
  Activated(UInt64, Int32)
  /// The app must re-order its rows to match; keyed selection is preserved.
  SortChanged(DataGridSort)
}

///|
/// Pure update. `row_key(i)` maps a display index in `[0, total_rows)` to its stable key.
/// A new sort column starts `Ascending`; toggling the current column flips the direction.
pub fn data_grid_update(
  model : DataGridModel,
  ev : DataGridEvent,
  total_rows : Int32,
  row_key : (Int32) -> UInt64,
) -> (DataGridModel, DataGridOutcome) {
  let safe_total = if total_rows > 0 { total_rows } else { 0 }
  match ev {
    SetBucket(b) => ({ ..model, bucket: if b > 0 { b } else { 0 }, }, Idle)
    SetActive(row) => {
      let active_key = if safe_total == 0 {
        None
      } else {
        Some(row_key(row.clamp(min=0, max=safe_total - 1)))
      }
      ({ ..model, active_key, }, Idle)
    }
    Activate(row) =>
      if row >= 0 && row < safe_total {
        let k = row_key(row)
        (
          { ..model, active_key: Some(k), selected_key: Some(k), },
          Activated(k, row),
        )
      } else {
        (model, Idle)
      }
    Click(k, row) =>
      if row >= 0 && row < safe_total && row_key(row) == k {
        (
          { ..model, active_key: Some(k), selected_key: Some(k), },
          Activated(k, row),
        )
      } else {
        (model, Idle)
      }
    ToggleSort(column) => {
      let dir : DataGridSortDir = match model.sort {
        Some({ column: c, dir: Ascending, }) if c == column => Descending
        _ => Ascending
      }
      let sort = { column, dir, }
      ({ ..model, sort: Some(sort), }, SortChanged(sort))
    }
  }
}

///|
/// Resolved fixed widths per column for a grid of `width_pt` (see `DataGridColumn`).
pub fn data_grid_column_widths(
  columns : Array[DataGridColumn],
  width_pt : Float,
) -> Array[Float] {
  let mut fixed : Float = 0.0
  let mut flex_count = 0
  for c in columns {
    if c.width_pt > 0.0 {
      fixed = fixed + c.width_pt
    } else {
      flex_count = flex_count + 1
    }
  }
  let rest = width_pt - fixed
  let flex_w : Float = if flex_count > 0 && rest > 0.0 {
    rest / Float::from_int(flex_count)
  } else {
    0.0
  }
  columns.map(fn(c) { if c.width_pt > 0.0 { c.width_pt } else { flex_w } })
}

///|
/// Single-line, clipped text cell styled for the grid's selected/unselected row colours.
pub fn[Msg] data_grid_text_cell(
  content : String,
  theme : Theme,
  selected~ : Bool = false,
  muted~ : Bool = false,
) -> @element.Element[Msg] {
  let color = if selected {
    @nb.Color::rgb(255, 255, 255)
  } else if muted {
    theme.text_muted
  } else {
    theme.text_primary
  }
  @element.text(content, size_pt=theme.font_size_pt, color~, wrap=false).overflow(
    Clip,
  )
}

///|
fn data_grid_mix(a : UInt64, b : UInt64) -> UInt64 {
  let mut h = (a ^ 0x9E3779B97F4A7C15UL) + (b + 1UL) * 0xBF58476D1CE4E5B9UL
  h = (h ^ (h >> 30)) * 0xBF58476D1CE4E5B9UL
  h = (h ^ (h >> 27)) * 0x94D049BB133111EBUL
  h = h ^ (h >> 31)
  if h == 0UL {
    1UL
  } else {
    h
  }
}

///|
let data_grid_list_salt : UInt64 = 0x44474C4953540000UL

///|
let data_grid_header_salt : UInt64 = 0x4447484541440000UL

///|
/// Node key of the grid body (`@element.virtual_list`) for a grid keyed `grid_key`.
pub fn data_grid_list_key(grid_key : UInt64) -> UInt64 {
  data_grid_mix(grid_key, data_grid_list_salt)
}

///|
/// Node key of the header cell for `column_id` in a grid keyed `grid_key`.
pub fn data_grid_header_key(grid_key : UInt64, column_id : UInt64) -> UInt64 {
  data_grid_mix(data_grid_mix(grid_key, data_grid_header_salt), column_id)
}

///|
let data_grid_header_enter_cmd : UInt32 = 1U

///|
fn[Msg] data_grid_header_cell(
  col : DataGridColumn,
  width : Float,
  sort : DataGridSort?,
  lift : (DataGridEvent) -> Msg,
  theme : Theme,
  grid_key : UInt64,
) -> @element.Element[Msg] {
  let dir : DataGridSortDir? = match sort {
    Some(s) if s.column == col.id => Some(s.dir)
    _ => None
  }
  let (glyph, ax_suffix) = match dir {
    Some(Ascending) => (" ↑", ", sorted ascending")
    Some(Descending) => (" ↓", ", sorted descending")
    None => ("", "")
  }
  let cell = @element.div()
    .key(data_grid_header_key(grid_key, col.id))
    .row()
    .w_pt(width)
    .h_pt(Float::from_double(theme.row_h_pt))
    .flex_shrink(0.0)
    .padding_xy(theme.padding_pt, 0.0)
    .align_items(Center)
    .overflow(Clip)
    .bg(theme.bg_elevated)
  let label = @element.text(
    col.title + glyph,
    size_pt=theme.label_size_pt,
    color=if dir is Some(_) { theme.text_primary } else { theme.text_muted },
    wrap=false,
  ).overflow(Clip)
  if !col.sortable {
    return cell.child(label)
  }
  let msg = lift(ToggleSort(col.id))
  cell
  .ax(role=Button, label=col.title + ax_suffix)
  .child(label.ax_hidden())
  .focusable()
  .focus_outline(2.0, theme.focus_ring, offset_pt=0.0)
  // State patches resolve first-match per property, so Active must precede Hover.
  .active_bg(theme.bg_active)
  .hover_bg(theme.bg_hover)
  .on_click(msg)
  .keymap(
    [(@engine.chord_key(0U, @engine.vk_return), data_grid_header_enter_cmd)],
    fn(_) { msg },
  )
}

///|
/// Render a controlled DataGrid: a header row above a fixed-pitch (`theme.row_h_pt`)
/// virtualized body.
///
/// - `row_key(i)` returns the stable key of display row `i`; `index_of(k)` is its inverse
///   (return `None` when the key is no longer shown). Both are called only for the active row
///   and the mounted window, never for all rows.
/// - `render_cell(row, column_index, selected)` builds one cell; widths, height and clipping are
///   applied by the grid. `data_grid_text_cell` is the default cell.
/// - `row_label`, when given, becomes the AX label of each `Row`.
/// - `on_row_context(row, x, y)`, when given, is bound on each row container for the
///   secondary-click context menu (window coordinates of the press).
/// - `viewport_h_pt` is the body height; the grid is `theme.row_h_pt + 1` taller.
pub fn[Msg] data_grid_view(
  model : DataGridModel,
  lift : (DataGridEvent) -> Msg,
  theme : Theme,
  grid_key : UInt64,
  columns : Array[DataGridColumn],
  total_rows : Int32,
  viewport_h_pt : Double,
  row_key : (Int32) -> UInt64,
  index_of : (UInt64) -> Int32?,
  render_cell : (Int32, Int32, Bool) -> @element.Element[Msg],
  row_label? : (Int32) -> String,
  on_row_context? : (Int32, Float, Float) -> Msg,
  overscan~ : Int32 = 8,
  stride~ : Int32 = 4,
  width_pt~ : Float = 480.0,
) -> @element.Element[Msg] {
  let safe_total = if total_rows > 0 { total_rows } else { 0 }
  let resolve = fn(k : UInt64?) -> Int32 {
    match k {
      Some(key) =>
        match index_of(key) {
          Some(i) if i >= 0 && i < safe_total => i
          _ => -1
        }
      None => -1
    }
  }
  let eff_active = resolve(model.active_key)
  let selected_key = model.selected_key
  let widths = data_grid_column_widths(columns, width_pt)
  let headers : Array[@element.Element[Msg]] = []
  for i, col in columns {
    headers.push(
      data_grid_header_cell(col, widths[i], model.sort, lift, theme, grid_key),
    )
  }
  let header = @element.div()
    .row()
    .w_pt(width_pt)
    .flex_shrink(0.0)
    // Fixed columns wider than the grid must not paint or hit-test past its edge.
    .overflow(Clip)
    .bg(theme.bg_elevated)
    .children(headers)
  let body = @element.virtual_list(
      data_grid_list_key(grid_key),
      safe_total,
      theme.row_h_pt,
      viewport_h_pt,
      model.bucket,
      fn(b) { lift(SetBucket(b)) },
      fn(row) {
        let is_active = row == eff_active
        let key = row_key(row)
        let is_selected = selected_key is Some(sk) && key == sk
        let row_bg = if is_selected {
          theme.bg_selected
        } else if is_active {
          theme.bg_hover
        } else {
          theme.bg_surface
        }
        let cells : Array[@element.Element[Msg]] = []
        for c = 0; c < columns.length(); c = c + 1 {
          cells.push(
            @element.div()
            .row()
            .w_pt(widths[c])
            .flex_shrink(0.0)
            .padding_xy(theme.padding_pt, 0.0)
            .align_items(Center)
            .overflow(Clip)
            .child(render_cell(row, c, is_selected)),
          )
        }
        let r = @element.div()
          .row()
          .bg(row_bg)
          .children(cells)
          .on_click(lift(Click(key, row)))
        if on_row_context is Some(cb) {
          r.on_context_menu(fn(x, y, _) { cb(row, x, y) }) |> ignore
        }
        if row_label is Some(f) {
          r.ax_label(f(row)) |> ignore
        }
        r
      },
      overscan~,
      stride~,
      active_row=eff_active,
      on_active=fn(r) { lift(SetActive(r)) },
      on_activate=fn(r) { lift(Activate(r)) },
    )
    .w_pt(width_pt)
    .focus_outline(2.0, theme.focus_ring, offset_pt=2.0)
  @element.div()
  .key(grid_key)
  .col()
  .w_pt(width_pt)
  .flex_shrink(0.0)
  .children([header, divider(theme), body])
}
