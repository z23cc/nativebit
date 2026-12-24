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
/// If the row or column disappears, on_edit_dropped receives its key, id and draft.
pub struct GridFeatures {
  columns : @signal.Signal[Array[GridColumnState]]
  sorts : @signal.Signal[Array[DataGridSort]]
  range : @signal.Signal[GridRange?]
  priv value : (Int32, UInt64) -> String
  priv commit : ((UInt64, UInt64, String, (String?) -> Unit) -> Unit)?
  priv on_edit_dropped : (UInt64, UInt64, String) -> Unit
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
  on_edit_dropped~ : (UInt64, UInt64, String) -> Unit = (_, _, _) => (),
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
    on_edit_dropped,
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
      let quote = text.has_prefix("\"") ||
        text.contains("\t") ||
        text.contains("\n") ||
        text.contains("\r")
      if quote {
        out.write_char('"')
      }
      for ch in text {
        if quote && ch == '"' {
          out.write_char('"')
        }
        out.write_char(ch)
      }
      if quote {
        out.write_char('"')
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
  edit : @signal.Signal[GridEdit?]
  scope : @signal.Scope
  index_of : (UInt64) -> Int32?
  activate : (Int32) -> Unit
  anchors : Ref[(UInt64, UInt64, UInt64, UInt64)?]
  last : Ref[GridRange?]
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
  index_of : (UInt64) -> Int32?,
  activate : (Int32) -> Unit,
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
    scope: sc,
    index_of,
    activate,
    anchors: Ref(None),
    last: Ref(None),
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
  if self.edit.peek() is Some(_) {
    return
  }
  self.choose(ui, row, col, false)
  let owner = self.scope.child()
  let id = cols[col].id
  let buf = @signal.TextBuffer::new(
    owner,
    initial=(self.features.value)(row, id),
    submit_composition=true,
  )
  buf.select_all() |> ignore
  self.edit.set(
    Some({
      owner,
      buf,
      key: (self.row_key)(row),
      id,
      error: owner.signal(""),
      pending: false,
      focus: true,
      input: None,
    }),
  )
}

///|
priv struct GridEdit {
  owner : @signal.Scope
  key : UInt64
  id : UInt64
  buf : @signal.TextBuffer
  error : @signal.Signal[String]
  mut pending : Bool
  mut focus : Bool
  mut input : @signal.NodeHandle?
}

///|
priv enum GridExit {
  Step(Int32)
  Visit(UInt64, UInt64, Bool)
}

///|
fn GridView::locate(
  self : GridView,
  key : UInt64,
  id : UInt64,
) -> (Int32, Int32)? {
  let n = (self.total)()
  guard (self.index_of)(key) is Some(i) &&
    i >= 0 &&
    i < n &&
    (self.row_key)(i) == key &&
    self.order.get().search_by(c => c.id == id) is Some(j) else {
    return None
  }
  Some((i, j))
}

///|
fn GridView::close(self : GridView, ui : Ui, e : GridEdit) -> Unit {
  self.edit.set(None)
  e.input = None
  if self.body.val is Some(body) {
    ui.driver.focus_id(body.id()) |> ignore
  }
  e.owner.dispose()
}

///|
fn GridView::lost(self : GridView, ui : Ui, e : GridEdit) -> Bool {
  let pos = self.locate(e.key, e.id)
  if (self.features.enabled)() && pos is Some(_) {
    return false
  }
  e.buf.unmark() |> ignore
  let draft = e.buf.text()
  self.close(ui, e)
  (self.features.on_edit_dropped)(e.key, e.id, draft)
  true
}

///|
fn GridView::track(self : GridView, ui : Ui) -> Unit {
  self.scope.effect(() => {
    if self.edit.get() is Some(e) {
      self.lost(ui, e) |> ignore
    }
  })
  self.scope.effect(() => {
    let current = self.features.range.get()
    let cols = self.order.get()
    let n = (self.total)()
    if current != self.last.val {
      self.anchors.val = if current is Some(r) &&
        r.row >= 0 &&
        r.end_row >= 0 &&
        r.row < n &&
        r.end_row < n &&
        r.col >= 0 &&
        r.end_col >= 0 &&
        r.col < cols.length() &&
        r.end_col < cols.length() {
        Some(
          (
            (self.row_key)(r.row),
            cols[r.col].id,
            (self.row_key)(r.end_row),
            cols[r.end_col].id,
          ),
        )
      } else {
        None
      }
      self.last.val = current
    }
    if self.anchors.val is Some((a, b, c, d)) {
      let next = if self.locate(a, b) is Some((row, col)) &&
        self.locate(c, d) is Some((end_row, end_col)) {
        Some(GridRange::{ row, col, end_row, end_col, })
      } else {
        None
      }
      self.last.val = next
      self.features.range.set_if_changed(next) |> ignore
    }
  })
}

///|
fn GridView::follows(self : GridView, i : Int32) -> Bool {
  self.anchors.val is Some((_, _, key, _)) && (self.row_key)(i) == key
}

///|
fn GridView::visit(
  self : GridView,
  ui : Ui,
  row : Int32,
  col : Int32,
  open : Bool,
) -> Unit {
  let cols = self.order.get()
  guard col >= 0 && col < cols.length() && self.body.val is Some(body) else {
    return
  }
  let key = (self.row_key)(row)
  let id = cols[col].id
  if self.edit.peek() is Some(e) {
    if e.key == key && e.id == id {
      if open && e.input is Some(input) {
        ui.driver.focus_id(input.id()) |> ignore
      }
    } else {
      self.save(ui, e, Visit(key, id, open))
    }
    return
  }
  ui.driver.focus_id(body.id()) |> ignore
  self.choose(ui, row, col, false)
  (self.activate)(row)
  if open && self.locate(key, id) is Some((i, j)) {
    self.start(ui, i, j)
  }
}

///|
fn GridView::save(
  self : GridView,
  ui : Ui,
  e : GridEdit,
  exit : GridExit,
) -> Unit {
  guard !e.pending &&
    !e.owner.is_disposed() &&
    self.features.commit is Some(commit) &&
    !self.lost(ui, e) else {
    return
  }
  e.buf.unmark() |> ignore
  let draft = e.buf.text()
  e.pending = true
  commit(e.key, e.id, draft, result => {
    guard !e.owner.is_disposed() && e.pending && !self.lost(ui, e) else {
      return
    }
    e.pending = false
    if e.buf.text() != draft {
      return
    }
    if result is Some(msg) {
      e.error.set(msg)
      if e.input is Some(input) {
        ui.driver.focus_id(input.id()) |> ignore
      }
      return
    }
    self.close(ui, e)
    match exit {
      Visit(key, id, open) =>
        if self.locate(key, id) is Some((i, j)) {
          self.visit(ui, i, j, open)
        }
      Step(delta) =>
        if delta != 0 && self.locate(e.key, e.id) is Some((i, j)) {
          let n = self.order.get().length()
          let next = i * n + j + delta
          if next >= 0 && next < n * (self.total)() {
            self.start(ui, next / n, next % n)
          }
        }
    }
  })
}

///|
fn GridView::editor(
  self : GridView,
  ui : Ui,
  sc : @signal.Scope,
  cell : @signal.NodeHandle,
  title : String,
) -> Unit {
  guard self.edit.peek() is Some(e) else { return }
  let input = ui.driver
    .mount_text_field(sc, cell, ui.next_key(), e.buf, layout={
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(0.0)),
      flex_grow: 1.0,
    })
    .unwrap()
  let bounds = ui.driver.watch_layout(input)
  e.input = Some(input)
  sc.on_cleanup(() => {
    if e.input is Some(current) && current.id() == input.id() {
      e.input = None
    }
  })
  ui.bind_ax_label(sc, input, () => ui.word(EditCell(title), "Edit " + title))
  let message = ui.text(sc, cell, () => e.error.get(), size=11.0, color=p => {
    p.text_error
  })
  message.bind_layout(() => {
    ..@engine.LayoutStyle::default()
    .with_w(Pct(100.0))
    .with_h(Pt(if e.error.get().is_empty() { 0.0 } else { 12.0 })),
    overflow: Clip,
  })
  ui.driver.set_ax_error_message(message, Some(input)) |> ignore
  sc.effect(() => {
    let msg = e.error.get()
    ui.driver.set_ax_invalid(input, !msg.is_empty()) |> ignore
    ui.driver.set_ax_label(message, msg) |> ignore
    if e.focus {
      // A nested grid can still be detached during this effect. Retry at layout.
      e.focus = !ui.driver.focus_id(input.id())
      if e.focus {
        ignore(bounds())
      }
    }
  })
  ui.driver.on_keys(input, () => {
    [
      (return_chord(), () => self.save(ui, e, Step(0))),
      (@engine.chord_key(0U, @engine.vk_escape), () => self.close(ui, e)),
      (
        @engine.normalize_chord(@engine.vk_tab, 0U, ""),
        () => self.save(ui, e, Step(1)),
      ),
      (
        @engine.normalize_chord(@engine.vk_tab, @engine.mod_shift, ""),
        () => self.save(ui, e, Step(-1)),
      ),
    ]
  })
  |> ignore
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
      (ui.inline_arrow(self.scope, false, false), -1, 0),
      (ui.inline_arrow(self.scope, true, false), 1, 0),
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
