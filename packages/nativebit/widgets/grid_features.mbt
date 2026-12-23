///|
#derive(Eq, Debug)
pub(all) enum GridPin {
  Left
  Free
  Right
}

///|
#derive(Eq, Debug)
pub(all) struct GridColumnState {
  id : UInt64
  pin : GridPin
  hidden : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct GridRange {
  row : Int32
  col : Int32
  end_row : Int32
  end_col : Int32
}

///|
/// Controlled display order. The caller projects group headers and visible
/// records into the same row_key/index_of space as the virtual cursor.
/// Commit receives a stable row key, column id, text and completion callback.
/// Complete with None on success or Some(message) to keep editing.
pub struct GridFeatures {
  columns : @signal.Signal[Array[GridColumnState]]
  sorts : @signal.Signal[Array[DataGridSort]]
  range : @signal.Signal[GridRange?]
  priv value : (Int32, UInt64) -> String
  priv commit : ((UInt64, UInt64, String, (String?) -> Unit) -> Unit)?
  priv group : ((Int32) -> (String, Bool)?)?
  priv toggle : (Int32) -> Unit
  priv footer : ((UInt64) -> String)?
  priv enabled : () -> Bool
}

///|
pub fn GridFeatures::new(
  sc : @signal.Scope,
  columns : Array[DataGridColumn],
  value : (Int32, UInt64) -> String,
  commit? : (UInt64, UInt64, String, (String?) -> Unit) -> Unit,
  group? : (Int32) -> (String, Bool)?,
  toggle~ : (Int32) -> Unit = _ => (),
  footer? : (UInt64) -> String,
  enabled~ : () -> Bool = always,
) -> GridFeatures {
  {
    columns: sc.signal(
      columns.map(c => { id: c.id, pin: Free, hidden: false, }),
    ),
    sorts: sc.signal([]),
    range: sc.signal(None),
    value,
    commit,
    group,
    toggle,
    footer,
    enabled,
  }
}

///|
pub fn GridFeatures::pin(
  self : GridFeatures,
  id : UInt64,
  pin : GridPin,
) -> Unit {
  self.columns.set(
    self.columns.peek().map(c => if c.id == id { { ..c, pin, } } else { c }),
  )
}

///|
pub fn GridFeatures::hide(
  self : GridFeatures,
  id : UInt64,
  hidden : Bool,
) -> Unit {
  self.columns.set(
    self.columns.peek().map(c => if c.id == id { { ..c, hidden, } } else { c }),
  )
}

///|
pub fn GridFeatures::reorder(
  self : GridFeatures,
  id : UInt64,
  to : UInt64,
) -> Unit {
  let cols = self.columns.peek().copy()
  guard cols.search_by(c => c.id == id) is Some(i) &&
    cols.search_by(c => c.id == to) is Some(j) &&
    i != j else {
    return
  }
  let pin = cols[j].pin
  let col = cols.remove(i)
  cols.insert(j, { ..col, pin, })
  self.columns.set(cols)
}

///|
fn GridFeatures::visible(self : GridFeatures) -> Array[GridColumnState] {
  let cols = self.columns.get()
  let result = []
  for pin in [GridPin::Left, Free, Right] {
    for c in cols {
      if !c.hidden && c.pin == pin {
        result.push(c)
      }
    }
  }
  result
}

///|
pub fn GridFeatures::tsv(self : GridFeatures, total : Int32) -> String {
  guard self.range.get() is Some(r) else { return "" }
  let cols = self.visible()
  let out = StringBuilder()
  let start = r.row.min(r.end_row).max(0)
  let left = r.col.min(r.end_col).max(0)
  for i = start; i <= r.row.max(r.end_row).min(total - 1); i = i + 1 {
    if i > start {
      out.write_char('\n')
    }
    for j = left; j <= r.col.max(r.end_col).min(cols.length() - 1); j = j + 1 {
      if j > left {
        out.write_char('\t')
      }
      let text = (self.value)(i, cols[j].id)
      for ch in text {
        out.write_char(
          if ch == '\t' || ch == '\n' || ch == '\r' {
            ' '
          } else {
            ch
          },
        )
      }
    }
  }
  out.to_string()
}

///|
priv struct GridView {
  features : GridFeatures
  layout : DataGridLayout
  scroll : @signal.Scroll
  order : @signal.Memo[Array[GridColumnState]]
  widths : @signal.Memo[Array[Float]]
  width : @signal.Memo[Float]
  edit : @signal.Signal[(UInt64, UInt64)?]
  body : Ref[@signal.VirtualListHandle?]
  row_key : (Int32) -> UInt64
  total : () -> Int32
}

///|
fn GridView::new(
  sc : @signal.Scope,
  features : GridFeatures,
  layout : DataGridLayout,
  scroll : @signal.Scroll,
  row_key : (Int32) -> UInt64,
  total : () -> Int32,
) -> GridView {
  let order = sc.memo(() => {
    features.visible().filter(c => layout.columns.any(col => col.id == c.id))
  })
  let widths = sc.memo(() => {
    let cols = order
      .get()
      .map(c => {
        let i = layout.columns.search_by(col => col.id == c.id).unwrap()
        let col = layout.columns[i]
        if col.width_pt > 0.0 {
          { ..col, width_pt: layout.widths.get()[i], }
        } else {
          col
        }
      })
    data_grid_column_widths(cols, layout.width.get())
  })
  let width = sc.memo(() => {
    widths
    .get()
    .fold(init=(0.0 : Float), (a, b) => a + b)
    .max(layout.width.get())
  })
  let count = sc.memo(total)
  let body = Ref(None)
  sc.on_cleanup(() => body.val = None)
  {
    features,
    layout,
    scroll,
    order,
    widths,
    width,
    edit: sc.signal(None),
    body,
    row_key,
    total: () => count.get(),
  }
}

///|
fn GridView::choose(
  self : GridView,
  ui : Ui,
  row : Int32,
  col : Int32,
  expand_range : Bool,
) -> Unit {
  let n = (self.total)()
  let cols = self.order.get()
  guard n > 0 && !cols.is_empty() && self.body.val is Some(body) else { return }
  let row = row.clamp(min=0, max=n - 1)
  let col = col.clamp(min=0, max=cols.length() - 1)
  let range = if expand_range && self.features.range.peek() is Some(old) {
    { ..old, end_row: row, end_col: col, }
  } else if expand_range {
    {
      row: ui.driver.list_cursor(body).max(0),
      col: 0,
      end_row: row,
      end_col: col,
    }
  } else {
    { row, col, end_row: row, end_col: col, }
  }
  self.features.range.set(Some(range))
  ui.driver.set_list_cursor(body, row)
  if cols[col].pin == Free {
    let mut left : Float = 0.0
    let mut right = self.layout.width.get()
    let mut x : Float = 0.0
    for i, c in cols {
      let w = self.widths.get()[i]
      if c.pin == Left {
        left += w
      }
      if c.pin == Right {
        right -= w
      }
      if i < col {
        x += w
      }
    }
    let offset = Float::from_double(self.scroll.offset().0)
    let dx = if x - offset < left {
      x - offset - left
    } else {
      (x - offset + self.widths.get()[col] - right).max(0.0)
    }
    self.scroll.scroll_by(dx.to_double(), 0.0)
  }
}

///|
fn GridView::start(self : GridView, ui : Ui, row : Int32, col : Int32) -> Unit {
  guard (self.features.enabled)() && row >= 0 && row < (self.total)() else {
    return
  }
  if self.features.group is Some(group) && group(row) is Some(_) {
    (self.features.toggle)(row)
    return
  }
  let cols = self.order.get()
  guard self.features.commit is Some(_) && col >= 0 && col < cols.length() else {
    return
  }
  self.choose(ui, row, col, false)
  self.edit.set(Some(((self.row_key)(row), cols[col].id)))
}

///|
fn GridView::editor(
  self : GridView,
  ui : Ui,
  sc : @signal.Scope,
  cell : @signal.NodeHandle,
  row : Int32,
  id : UInt64,
) -> Unit {
  let f = self.features
  guard f.commit is Some(commit) else { return }
  let key = (self.row_key)(row)
  let buf = @signal.TextBuffer::new(sc, initial=(f.value)(row, id))
  let error = sc.signal("")
  let pending = Ref(false)
  let input = ui.driver
    .mount_text_field(sc, cell, ui.next_key(), buf, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(0.0)).with_h(Pct(100.0)),
      flex_grow: 1.0,
    })
    .unwrap()
  ui.driver.set_ax_label(input, "Edit " + id.to_string()) |> ignore
  let message = ui.text(sc, cell, () => error.get(), size=11.0, color=p => {
    p.text_error
  })
  ui.driver.set_ax_error_message(message, Some(input)) |> ignore
  let finish = (step : Int32) => {
    self.edit.set(None)
    if self.body.val is Some(body) {
      ui.driver.focus_id(body.id()) |> ignore
    }
    if step != 0 && self.order.get().search_by(c => c.id == id) is Some(i) {
      let n = self.order.get().length()
      let next = row * n + i + step
      if next >= 0 && next < n * (self.total)() {
        self.start(ui, next / n, next % n)
      }
    }
  }
  let save = (step : Int32) => {
    guard !pending.val && (f.enabled)() else { return }
    pending.val = true
    let draft = buf.text()
    commit(key, id, draft, result => {
      guard !sc.is_disposed() && self.edit.peek() == Some((key, id)) else {
        return
      }
      pending.val = false
      if buf.text() != draft {
        return
      }
      match result {
        Some(msg) => {
          error.set(msg)
          ui.driver.set_ax_invalid(input, true) |> ignore
          ui.driver.set_ax_label(message, msg) |> ignore
        }
        None => finish(step)
      }
    })
  }
  ui.driver.on_keys(input, () => {
    [
      (return_chord(), () => save(0)),
      (@engine.chord_key(0U, @engine.vk_escape), () => finish(0)),
      // Tab is reserved for traversal in engine keymaps. Only the mounted
      // editor consumes the normalized native event during a cell edit.
      (@engine.normalize_chord(@engine.vk_tab, 0U, ""), () => save(1)),
      (
        @engine.normalize_chord(@engine.vk_tab, @engine.mod_shift, ""),
        () => save(-1),
      ),
    ]
  })
  |> ignore
  buf.select_all() |> ignore
  sc.effect(() => ui.driver.focus_id(input.id()) |> ignore)
}

///|
fn GridView::keys(
  self : GridView,
  ui : Ui,
  body : @signal.VirtualListHandle,
) -> Array[(UInt32, () -> Unit)] {
  let f = self.features
  guard (f.enabled)() && self.edit.peek() is None else { return [] }
  let col = () => if f.range.peek() is Some(r) { r.end_col } else { 0 }
  let row = () => ui.driver.list_cursor(body).max(0)
  let copy = () => ui.driver.request_copy(f.tsv((self.total)()), _ => ())
  let out = [
    (@engine.chord_char(ui.driver.primary_mod(), 'c'), copy),
    (@engine.chord_key(0U, @engine.vk_f2), () => self.start(ui, row(), col())),
  ]
  for
    (key, dx, dy) in [
      (@engine.vk_left, -1, 0),
      (@engine.vk_right, 1, 0),
      (@engine.vk_up, 0, -1),
      (@engine.vk_down, 0, 1),
    ] {
    for expand_range in [false, true] {
      out.push(
        (
          @engine.chord_key(
            if expand_range {
              @engine.mod_shift
            } else {
              0U
            },
            key,
          ),
          () => self.choose(ui, row() + dy, col() + dx, expand_range),
        ),
      )
    }
  }
  out
}
