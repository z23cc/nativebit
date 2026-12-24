///|
/// Controlled multi-column data grid over the fixed-height virtual list.
///
/// - Rows are identified by an app-supplied stable key (`row_key`), so the active row, the
///   selection and the keyboard cursor survive re-sorting, filtering and appends.
/// - Sorting is controlled: a sortable header toggles through `data_grid_update` and reports
///   `on_sort`; the app re-orders its own data.
/// - AX: the body is the inferred `List`, rows are `Row` (with absolute `row_index`), sortable
///   headers are `Button`s whose label carries the sort state, cells are `StaticText`.
/// - Keyboard: Up/Down/PageUp/PageDown move the active row and Return/Space activates it;
///   Tab reaches the sortable headers, then the body.

///|
#derive(Eq, Debug)
pub(all) enum DataGridSortDir {
  Ascending
  Descending
}

///|
#derive(Eq, Debug)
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
  ascending_label : String
  descending_label : String
}

///|
pub fn DataGridColumn::new(
  id : UInt64,
  title : String,
  width_pt~ : Float = 0.0,
  sortable~ : Bool = false,
  ascending_label~ : String = "",
  descending_label~ : String = "",
) -> DataGridColumn {
  { id, title, width_pt, sortable, ascending_label, descending_label, }
}

///|
#derive(Eq, Debug)
pub(all) struct DataGridModel {
  active_key : UInt64?
  selected_key : UInt64?
  sort : DataGridSort?
}

///|
pub fn DataGridModel::new(
  active_key~ : UInt64? = None,
  selected_key~ : UInt64? = None,
  sort~ : DataGridSort? = None,
) -> DataGridModel {
  { active_key, selected_key, sort, }
}

///|
#derive(Eq, Debug)
pub(all) enum DataGridEvent {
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
#derive(Eq, Debug)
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
/// Node key of the grid body for a grid keyed `grid_key`.
pub fn data_grid_list_key(grid_key : UInt64) -> UInt64 {
  data_grid_mix(grid_key, 0x44474C4953540000UL)
}

///|
/// Node key of the header cell for `column_id` in a grid keyed `grid_key`.
pub fn data_grid_header_key(grid_key : UInt64, column_id : UInt64) -> UInt64 {
  data_grid_mix(data_grid_mix(grid_key, 0x4447484541440000UL), column_id)
}

///|
/// The parts of a grid: `root` holds the header and the body.
pub struct DataGrid {
  root : @signal.NodeHandle
  header : @signal.NodeHandle
  body : @signal.VirtualListHandle
}

///|
fn ignore_activation(_ : UInt64, _ : Int32) -> Unit {

}

///|
fn ignore_sort(_ : DataGridSort) -> Unit {

}

///|
/// A single-line, clipped text cell in the grid's row colours.
pub fn Ui::data_grid_text(
  self : Ui,
  sc : @signal.Scope,
  cell : @signal.NodeHandle,
  content : () -> String,
  state : RowState,
  muted~ : Bool = false,
) -> @signal.NodeHandle {
  self.add_text(
    sc,
    cell,
    0UL,
    content,
    size=m => m.font_size_pt,
    color=p => {
      if (state.selected)() {
        p.text_selected()
      } else if muted {
        p.text_muted
      } else {
        p.text_primary
      }
    },
    layout={ ..@engine.LayoutStyle::default(), overflow: Clip, },
  )
}

///|
fn estimate_text_pt(s : String, pt : Float) -> Float {
  let mut w : Float = 0.0
  for ch in s.iter().take(256) {
    w += if ch.to_int() >= 0x2E80 { 1.1 } else { 0.62 }
  }
  w * pt
}

///|
fn shaped_content_w(scene : @engine.Scene, box_id : @engine.StableId) -> Float {
  guard scene.is_valid(box_id) else { return 0.0 }
  let stack = [box_id]
  let mut best : Float = 0.0
  let mut budget = 32
  while budget > 0 && stack.pop() is Some(id) {
    budget -= 1
    if scene.shaped_of(id) is Some(sp) {
      sp.lines.each(ln => best = best.max(ln.width_pt))
    }
    scene.children_ids(id).each(ch => stack.push(ch))
  }
  best
}

///|
/// Column identity is fixed. Width, per-column overrides and viewport height can
/// follow reactive reads. Pass `column_sizes` to resize initially fixed columns.
/// Release writes overrides by column id, Escape cancels and Home removes one override.
/// Cursor and selection hold stable keys, including while
/// filtered out. A direct body cursor move in the same batch takes precedence.
/// `render_cell(scope, cell, row, column, state)` fills one cell box whose width, height and
/// clipping the grid has set. `index_of` is the inverse of `row_key` (`None` when the key is no
/// longer shown). A click on a row that moved under the pointer since the press does not
/// activate the row that took its place.
pub fn Ui::data_grid(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  columns : Array[DataGridColumn],
  total : () -> Int32,
  viewport_h~ : Double,
  row_key : (Int32) -> UInt64,
  index_of : (UInt64) -> Int32?,
  render_cell : (@signal.Scope, @signal.NodeHandle, Int32, Int32, RowState) -> Unit,
  sort : () -> DataGridSort?,
  on_sort~ : (DataGridSort) -> Unit = ignore_sort,
  on_activate~ : (UInt64, Int32) -> Unit = ignore_activation,
  row_label? : (Int32) -> String,
  width_pt~ : Float = 480.0,
  width? : () -> Float,
  column_width? : (UInt64) -> Float?,
  column_sizes? : @signal.Signal[Map[UInt64, Float]],
  min_column_width? : (UInt64) -> Float,
  resize_limit? : (UInt64) -> Float,
  fit_width? : (UInt64) -> Float?,
  height? : () -> Double,
  selection? : @signal.Signal[UInt64?],
  cursor? : @signal.Signal[UInt64?],
  overscan~ : Int32 = 8,
  stride~ : Int32 = 4,
  features? : GridFeatures,
) -> DataGrid {
  let layout = DataGridLayout::new(
    sc,
    columns,
    width.unwrap_or(() => width_pt),
    column_width?,
    column_sizes?,
    min_column_width?,
    resize_limit=resize_limit.unwrap_or(_ => 4096.0),
    fit_width?,
  )
  let active_key = cursor.unwrap_or_else(() => sc.signal(None))
  let selected_key = selection.unwrap_or_else(() => sc.signal(None))
  let (active_idx, selected_idx) = (sc.signal(-1), sc.signal(-1))
  let resolve = (k : UInt64?) => {
    let n = total()
    match k.bind(index_of) {
      Some(i) if i >= 0 && i < n => i
      _ => -1
    }
  }
  // The selection is keyed: data that moves under the selected key moves its index.
  sc.effect(() => {
    selected_idx.set_if_changed(resolve(selected_key.get())) |> ignore
  })
  // The cursor (`active_idx`, the body's cursor record) and its key, rule D2: the last write
  // wins. A run that finds the cursor changed since it last looked saw a write, by the keyboard,
  // a click or the app, so the key follows the row that write names now (read normalized; `-1`
  // clears the key). A run that finds the cursor unchanged saw only the data move, so the cursor
  // follows the key to its new row; a key filtered out leaves the cursor empty but the key kept,
  // and the row comes back with it. Both run in one effect, so a data change and a write in the
  // same batch cannot overwrite each other in effect order.
  let seen_idx = Ref(-1)
  sc.effect(() => {
    let (i, n, follow) = (active_idx.get(), total(), resolve(active_key.get()))
    let norm = @signal.normalize_list_cursor(i, n)
    if i != seen_idx.val {
      seen_idx.val = i
      let next_k = if norm >= 0 {
        Some(sc.graph().untrack(() => row_key(norm)))
      } else {
        None
      }
      active_key.set_if_changed(next_k) |> ignore
    } else if follow != norm {
      seen_idx.val = follow
      active_idx.set(follow)
    }
  })
  // Virtual lists own the vertical axis only. A single outer clip scrolls the
  // header and all mounted cells together when columns exceed the viewport.
  let root = self.add_box(sc, parent, key)
  root.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(layout.width.get())),
    direction: Column,
    flex_shrink: 0.0,
    overflow: Clip,
  })
  let activate = (index : Int32) => {
    let k = row_key(index)
    selected_key.set(Some(k))
    on_activate(k, index)
  }
  let toggle_plain = (id : UInt64) => {
    let model = DataGridModel::new(sort=sort())
    if data_grid_update(model, ToggleSort(id), 0, _ => 0UL).1
      is SortChanged(next) {
      on_sort(next)
    }
  }
  let scroll = self.driver.watch_scroll(root)
  let auto_f = if features is None && columns.length() > 64 {
    let f = GridFeatures::new(sc, columns, (_, _) => "")
    sc.effect(() => {
      f.sorts.set_if_changed(sort().map_or([], s => [s])) |> ignore
    })
    Some(f)
  } else {
    features
  }
  let plain_t = if features is None { Some(toggle_plain) } else { None }
  let view = auto_f.map(f => {
    GridView::new(
      sc,
      self,
      f,
      layout,
      scroll,
      row_key,
      total,
      index_of,
      activate,
      on_toggle=plain_t,
    )
  })
  let plan = view.map_or(layout.plan, v => v.plan)
  let sheet = self.add_box(sc, root, 0UL)
  sheet.bind_layout(() => {
    let w = Float::from_double(plan.geom.get().sheet_w)
    {
      ..@engine.LayoutStyle::default().with_w(Pt(w)),
      direction: Column,
      flex_shrink: 0.0,
    }
  })
  sc.effect(() => {
    let cols = plan.order.get().cols.length()
    let hrows = view.map_or(1, v => v.head_rows())
    let frows = if features is Some({ footer: Some(_), .. }) { 1 } else { 0 }
    let role = Some(@signal.AxRole::Grid(total().max(0) + hrows + frows, cols))
    self.driver.set_ax_role(sheet, role) |> ignore
  })
  let header = match view {
    Some(v) => {
      let add_band = (p : @signal.NodeHandle, band : GridBand, r : () -> Int32) => {
        let bx = self.add_box(sc, p, 0UL)
        sc.effect(() => {
          self.driver.set_ax_role(bx, Some(TableRow(r(), false))) |> ignore
        })
        v.band(self, sc, bx, band, key)
        bx
      }
      if v.features.header_groups is None && v.features.filters is None {
        add_band(sheet, Heading, () => 1)
      } else {
        let hw = self.add_box(sc, sheet, 0UL)
        hw.bind_layout(() => {
          let w = Float::from_double(v.plan.geom.get().sheet_w)
          {
            ..@engine.LayoutStyle::default().with_w(Pt(w)),
            direction: Column,
            flex_shrink: 0.0,
          }
        })
        let lvls = sc.memo(() => {
          Array::makei(v.plan.order.get().levels, l => (l + 1).to_uint64())
        })
        @signal.for_each_in(sc, hw, () => lvls.get(), (lsc, lk) => {
          let lvl = lk.to_int() - 1
          let grow = self.new_box(lsc, 0UL)
          self.driver.set_ax_role(grow, Some(TableRow(lvl + 1, false)))
          |> ignore
          v.band(self, lsc, grow, Group(lvl), key)
          grow
        })
        add_band(hw, Heading, () => v.plan.order.get().levels + 1) |> ignore
        if v.features.filters is Some(fmap) {
          self.hairline(sc, hw) |> ignore
          add_band(hw, Filter(fmap), () => v.plan.order.get().levels + 2)
          |> ignore
        }
        hw
      }
    }
    None =>
      self.data_grid_header(
        sc,
        sheet,
        key,
        layout,
        sort,
        toggle_plain,
        in_grid=true,
      )
  }
  self.hairline(sc, sheet) |> ignore
  let body = self.list(
    sc,
    sheet,
    data_grid_list_key(key),
    total,
    viewport_h~,
    enabled=features.map_or(always, f => f.enabled),
    active=active_idx,
    selected=selected_idx,
    (rsc, row, index, state) => {
      rsc.effect(() => {
        let hrows = view.map_or(1, v => v.head_rows())
        let role = @signal.AxRole::GridRow(
          index + hrows + 1,
          (state.selected)(),
          (state.active)(),
        )
        self.driver.set_ax_role(row, Some(role)) |> ignore
      })
      row.bind_layout(() => {
        let h = Float::from_double(self.metrics.get().row_h_pt)
        {
          ..@engine.LayoutStyle::default().with_h(Pt(h)),
          direction: Row,
          flex_shrink: 0.0,
        }
      })
      row.bind_paint(() => {
        let p = self.palette.get()
        let bg = if (state.selected)() {
          p.bg_selected
        } else if (state.active)() {
          p.bg_hover
        } else {
          p.bg_surface
        }
        Some({ ..@engine.PaintStyle::default(), bg, })
      })
      match view {
        Some(v) =>
          v.band(self, rsc, row, Record(index, state, render_cell), key)
        None =>
          for c in 0..<columns.length() {
            let cell = self.add_box(rsc, row, 0UL)
            cell.bind_layout(() => {
              let pad = self.metrics.get().padding_pt
              let w = layout.plan.geom.get().widths[c]
              {
                ..@engine.LayoutStyle::default().with_w(Pt(w)),
                direction: Row,
                align_items: Center,
                flex_shrink: 0.0,
                overflow: Clip,
                pad_l: pad,
                pad_r: pad,
              }
            })
            let ac = @signal.AxCell::new(index + 2, c + 1).unwrap()
            self.driver.set_ax_role(cell, Some(Cell(ac, false))) |> ignore
            render_cell(rsc, cell, index, c, state)
          }
      }
      if row_label is Some(f) {
        rsc.effect(() => self.driver.set_ax_label(row, f(index)) |> ignore)
      }
    },
    on_activate=activate,
    // A click acts on the record the row showed, wherever it is now (rule G).
    row_key~,
    index_of=k => index_of(k).filter(i => i >= 0 && i < total()),
    overscan~,
    stride~,
  )
  if height is Some(get) {
    sc.effect(() => body.set_viewport_h(get()) |> ignore)
  }
  if layout.resize is Some(r) {
    let app_fit = r.fit.val
    r.fit.val = col => {
      if app_fit(col) is Some(w) {
        return Some(r.bounded(col.id, w))
      }
      let (scene, m) = (self.scene(), self.metrics.peek())
      let pad : Float = if view is Some(_) { 12.0 } else { m.padding_pt * 2.0 }
      let hid = scene.find_unique_by_key(data_grid_header_key(key, col.id))
      let mut best = shaped_content_w(scene, hid)
      if best <= 0.0 {
        let sw : Float = if col.sortable { 16.0 } else { 0.0 }
        best = estimate_text_pt(col.title, m.label_size_pt) + sw
      }
      best += pad + 10.0
      let cell_of = (rid : @engine.StableId) => {
        guard view is Some(v) else {
          return layout.source_by_id
            .get(col.id)
            .bind(c => scene.children_ids(rid).get(c))
        }
        let ord = v.plan.order.peek()
        guard ord.by_id.get(col.id) is Some(ci) else { return None }
        let (zi, zoff) = if ci < ord.left_end {
          (0, ci)
        } else if ci >= ord.right_start {
          (2, ci - ord.right_start)
        } else {
          (1, ci - v.win.peek().0)
        }
        guard zoff >= 0 && scene.children_ids(rid).get(zi) is Some(zid) else {
          return None
        }
        scene.children_ids(zid).get(zoff)
      }
      let (r0, r1) = body.window()
      for ri in r0..<r1.min(r0 + 64) {
        if view is Some(v) && v.features.group is Some(gf) && gf(ri) is Some(_) {
          continue
        }
        let mut rw = body
          .row_id(ri)
          .bind(cell_of)
          .map_or(0.0F, id => shaped_content_w(scene, id))
        if rw <= 0.0 && view is Some(v) {
          rw = estimate_text_pt((v.features.value)(ri, col.id), m.font_size_pt)
        }
        best = best.max(rw + pad)
      }
      Some(r.bounded(col.id, best.ceil()))
    }
  }
  if view is Some(v) {
    v.body.val = Some(body)
    if v.on_toggle is None {
      let f = v.features
      if f.footer is Some(get) {
        self.hairline(sc, sheet) |> ignore
        let summary = self.add_box(sc, sheet, 0UL)
        sc.effect(() => {
          let r = total().max(0) + v.head_rows() + 1
          self.driver.set_ax_role(summary, Some(TableRow(r, false))) |> ignore
        })
        v.band(self, sc, summary, Summary(get), key)
      }
      v.track(self)
      let _ = self.driver.on_row(body, n => {
        let col = if f.range.peek() is Some(r) { r.end_col } else { 0 }
        if (f.enabled)() {
          v.visit(self, n, col, true)
        }
      })
      sc.effect(() => {
        let i = active_idx.get()
        if i >= 0 && i < total() {
          let current = f.range.peek()
          if current is Some(r) && (r.end_row == i || v.follows(i)) {
            return
          }
          let col = if current is Some(r) { r.end_col } else { 0 }
          f.range.set(Some({ row: i, end_row: i, col, end_col: col, }))
        }
      })
    }
  }
  // PageUp and PageDown move the cursor by the rows the body shows (at least one), through the
  // same cursor record, so the row is revealed like any other cursor write. With no cursor the
  // page counts from the first row.
  let page = () => {
    let row_h = self.metrics.peek().row_h_pt
    let h = match self.driver.scene().abs_rect(body.node().id()) {
      Some(r) if r.h > 0.0 => r.h.to_double()
      _ => viewport_h
    }
    if row_h > 0.0 {
      (h / row_h).floor().to_int().max(1)
    } else {
      1
    }
  }
  let page_by = (dir : Int32) => {
    let n = total()
    guard n > 0 else { return }
    let cur = self.driver.list_cursor(body).max(0)
    self.driver.set_list_cursor(
      body,
      (cur + dir * page()).clamp(min=0, max=n - 1),
    )
  }
  let _ = self.driver.on_keys(
    body.node(),
    () => {
      let keys = [
        (@engine.chord_key(0U, @engine.vk_page_down), () => page_by(1)),
        (@engine.chord_key(0U, @engine.vk_page_up), () => page_by(-1)),
      ]
      match view {
        Some(v) if v.on_toggle is None =>
          v.keys(self, body).each(k => keys.push(k))
        _ => {
          let jump = (to : () -> Int32) => {
            () => if total() > 0 { self.driver.set_list_cursor(body, to()) }
          }
          keys.push((@engine.chord_key(0U, @engine.vk_home), jump(() => 0)))
          keys.push(
            (@engine.chord_key(0U, @engine.vk_end), jump(() => total() - 1)),
          )
        }
      }
      keys
    },
    repeat=_ => true,
  )
  { root, header, body, }
}

///|
/// One geometry calculation shared by the header and the visible rows.
pub struct DataGridLayout {
  priv columns : Array[DataGridColumn]
  priv source_by_id : Map[UInt64, Int32]
  priv column_width : ((UInt64) -> Float?)?
  priv resize : GridResize?
  priv plan : ColumnPlan
  content_width : @signal.Memo[Float]
  width : @signal.Memo[Float]
  widths : @signal.Memo[Array[Float]]
}

///|
/// `width` is the space available to the grid. Fixed columns keep `width_pt`
/// unless `column_width` returns a positive override or `column_sizes` holds a
/// user width; the rest split what remains.
pub fn DataGridLayout::new(
  sc : @signal.Scope,
  columns : Array[DataGridColumn],
  width : () -> Float,
  column_width? : (UInt64) -> Float?,
  column_sizes? : @signal.Signal[Map[UInt64, Float]],
  min_column_width? : (UInt64) -> Float,
  resize_limit~ : (UInt64) -> Float = _ => 4096.0,
  fit_width? : (UInt64) -> Float?,
) -> DataGridLayout {
  let min_limit = min_column_width.unwrap_or(_ => 48.0)
  let base_fit : (DataGridColumn) -> Float? = col => {
    fit_width.bind(f => f(col.id)).filter(w => w.is_finite() && w > 0.0)
  }
  let resize : GridResize? = column_sizes.map(sizes => {
    sizes,
    preview: sc.signal(None),
    min_limit,
    limit: resize_limit,
    fit: Ref(base_fit),
  })
  let columns = columns.copy()
  let source_by_id : Map[UInt64, Int32] = Map([], capacity=columns.length())
  let default_states : Array[GridColumnState] = Array(capacity=columns.length())
  for i, c in columns {
    source_by_id[c.id] = i
    default_states.push({ id: c.id, pin: Free, hidden: false, })
  }
  let available = sc.memo(() => {
    let w = width()
    if w.is_finite() && w > 0.0 {
      w
    } else {
      0.0
    }
  })
  let order = sc.memo(() => {
    build_column_order(source_by_id, default_states, None)
  })
  let geom = sc.memo(() => {
    build_column_geom(
      columns,
      order.get(),
      available.get(),
      column_width,
      resize,
    )
  })
  let plan : ColumnPlan = { source_by_id, order, geom, }
  let widths = sc.memo(() => plan.geom.get().widths.iter().collect())
  let content_width = sc.memo(() => Float::from_double(plan.geom.get().sheet_w))
  {
    columns,
    source_by_id,
    column_width,
    resize,
    plan,
    width: available,
    widths,
    content_width,
  }
}

///|
/// A sortable header for `data_grid` or an application-specific virtual body.
/// Without a scroll reader, mounts all columns from `layout`'s plan.
pub fn Ui::data_grid_header(
  self : Ui,
  sc : @signal.Scope,
  root : @signal.NodeHandle,
  key : UInt64,
  layout : DataGridLayout,
  sort : () -> DataGridSort?,
  on_toggle : (UInt64) -> Unit,
  in_grid~ : Bool = false,
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  let header = self.add_box(sc, root, 0UL)
  if in_grid {
    self.driver.set_ax_role(header, Some(TableRow(1, false))) |> ignore
  }
  // Fixed columns wider than the grid must not paint or hit-test past its edge.
  header.bind_layout(() => {
    let w = Float::from_double(layout.plan.geom.get().sheet_w)
    {
      ..@engine.LayoutStyle::default().with_w(Pt(w)),
      direction: Row,
      flex_shrink: 0.0,
      overflow: Clip,
    }
  })
  header.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: self.palette.get().bg_elevated,
    })
  })
  let ord = layout.plan.order.peek()
  for i in 0..<ord.cols.length() {
    let col = layout.columns[ord.sources[i]]
    let resize = if col.width_pt > 0.0 { layout.resize } else { None }
    let cell_key = data_grid_header_key(key, col.id)
    // The public key targets the header action, never the two-control wrapper.
    let slot = self.add_box(
      sc,
      header,
      if resize is Some(_) {
        0UL
      } else {
        cell_key
      },
    )
    slot.bind_layout(() => {
      let pad = if resize is None { self.metrics.get().padding_pt } else { 0.0 }
      let h = Float::from_double(self.metrics.get().row_h_pt)
      let w = layout.plan.geom.get().local_w(0, i)
      {
        ..@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
        direction: Row,
        flex_shrink: 0.0,
        overflow: Clip,
        align_items: Center,
        pad_l: pad,
        pad_r: pad,
      }
    })
    let cell = if resize is Some(_) {
      self.add_box(sc, slot, cell_key)
    } else {
      slot
    }
    if resize is Some(_) {
      cell.bind_layout(() => {
        let m = self.metrics.get()
        let st = @engine.LayoutStyle::default()
          .with_w(Pt(0.0))
          .with_h(Pct(100.0))
          .with_inline(self.driver.direction(sc), pad_start=m.padding_pt)
        {
          ..st,
          flex_grow: 1.0,
          direction: Row,
          align_items: Center,
          flex_shrink: 0.0,
          overflow: Clip,
        }
      })
    }
    let dir = () => sort().filter(s => s.column == col.id).map(s => s.dir)
    let text = self.add_text(
      sc,
      cell,
      0UL,
      () => {
        match dir() {
          Some(Ascending) => col.title + " ↑"
          Some(Descending) => col.title + " ↓"
          None => col.title
        }
      },
      size=m => m.label_size_pt,
      color=p => p.text_primary,
      layout={ ..@engine.LayoutStyle::default(), overflow: Clip, },
    )
    if in_grid {
      if !col.sortable {
        self.driver.set_ax_label(cell, col.title) |> ignore
      }
      sc.effect(() => self.ax_column_at(cell, col, 1, i, dir()))
      self.driver.set_ax_hidden(text, true) |> ignore
    }
    if col.sortable {
      let toggle = () => if enabled() { on_toggle(col.id) }
      cell.bind_control_flags(() => control_flags(enabled(), 0U))
      cell.bind_style_deltas(() => {
        self.palette.get().control_style(Ghost, disabled=!enabled()).deltas(0.0)
      })
      let _ = self.driver.on_action(cell, toggle, keys=() => {
        [(return_chord(), toggle)]
      })
      if !in_grid {
        self.driver.set_ax_role(cell, Some(Button)) |> ignore
      }
      self.driver.set_ax_hidden(text, true) |> ignore
      self.bind_ax_label(sc, cell, () => {
        if in_grid {
          return col.title
        }
        dir().map_or(col.title, d => col.title + ", " + self.sort_name(col, d))
      })
    }
    if resize is Some(r) {
      let cw = () => layout.plan.geom.get().widths[i]
      self.grid_resize_handle(sc, slot, key, col, r, cw, enabled)
    }
  }
  header
}

///|
fn Ui::ax_column_at(
  self : Ui,
  node : @signal.NodeHandle,
  col : DataGridColumn,
  row_1based : Int32,
  index : Int32,
  dir : DataGridSortDir?,
) -> Unit {
  guard @signal.AxCell::new(row_1based, index + 1) is Some(c) else { return }
  let sort : @signal.AxSort = match dir {
    Some(Ascending) => Ascending
    Some(Descending) => Descending
    None => Unsorted
  }
  self.driver.set_ax_role(node, Some(ColumnHeader(c, sort))) |> ignore
  self.driver.set_ax_value(node, dir.map_or("", d => self.sort_name(col, d)))
  |> ignore
}

///|
fn Ui::sort_name(
  self : Ui,
  col : DataGridColumn,
  dir : DataGridSortDir,
) -> String {
  match dir {
    Ascending =>
      self.fallback(col.ascending_label, SortedAscending, "sorted ascending")
    Descending =>
      self.fallback(col.descending_label, SortedDescending, "sorted descending")
  }
}
