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
  priv header_groups : ((UInt64) -> Array[String])?
  priv filters : @signal.Signal[Map[UInt64, String]]?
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
  header_groups? : (UInt64) -> Array[String],
  filters? : @signal.Signal[Map[UInt64, String]],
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
    header_groups,
    filters,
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
pub fn GridFeatures::pin_group(
  self : GridFeatures,
  id : UInt64,
  level : Int32,
  pin : GridPin,
) -> Unit {
  guard level >= 0 && self.header_groups is Some(groups) else {
    return self.pin(id, pin)
  }
  let all = self.columns.peek()
  guard all.search_by(c => c.id == id && !c.hidden) is Some(at) else { return }
  let vis = all.filter(c => !c.hidden && c.pin == all[at].pin)
  let path = groups(id)
  guard vis.search_by(c => c.id == id) is Some(vi) &&
    path.length() > level &&
    !path[level].is_empty() else {
    return self.pin(id, pin)
  }
  let mut lo = vi
  let mut hi = vi + 1
  while lo > 0 && same_group_prefix(path, groups(vis[lo - 1].id), level) {
    lo -= 1
  }
  while hi < vis.length() && same_group_prefix(path, groups(vis[hi].id), level) {
    hi += 1
  }
  let ids = Array::makei(hi - lo, k => vis[lo + k].id)
  self.columns.set(
    all.map(c => if ids.contains(c.id) { { ..c, pin, } } else { c }),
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
fn GridFeatures::move_span(
  self : GridFeatures,
  ord : ColumnOrder,
  a : Int32,
  b : Int32,
  target : Int32,
  level : Int32,
) -> Unit {
  let n = ord.cols.length()
  guard a >= 0 && a < b && b <= n else { return }
  let z = match ord.cols[a].pin {
    Left => (0, ord.left_end)
    Free => (ord.left_end, ord.right_start)
    Right => (ord.right_start, n)
  }
  let mut lo = z.0
  let mut hi = z.1
  let pl = level - 1
  if pl >= 0 && ord.paths[a].length() > pl && !ord.paths[a][pl].is_empty() {
    for r in ord.runs[pl] {
      if r.start <= a && b <= r.end {
        lo = r.start
        hi = r.end
      }
    }
  }
  let mut t = target.clamp(min=lo, max=hi - 1)
  if level >= 0 && level < ord.levels {
    for r in ord.runs[level] {
      if t >= r.start && t < r.end {
        t = if t >= b { r.end - 1 } else { r.start }
      }
    }
  }
  guard t < a || t >= b else { return }
  let (pin, anchor, after) = (ord.cols[t].pin, ord.cols[t].id, t >= b)
  let block = Array::makei(b - a, k => { ..ord.cols[a + k], pin, })
  let next = []
  for c in self.columns.peek() {
    if block.search_by(m => m.id == c.id) is None {
      if !after && c.id == anchor {
        block.each(m => next.push(m))
      }
      next.push(c)
      if after && c.id == anchor {
        block.each(m => next.push(m))
      }
    }
  }
  self.columns.set(next)
}

///|
fn GridFeatures::visible(self : GridFeatures) -> Array[GridColumnState] {
  let (l, f, r) = ([], [], [])
  for c in self.columns.get() {
    if !c.hidden {
      (if c.pin is Left { l } else if c.pin is Free { f } else { r }).push(c)
    }
  }
  l + f + r
}

///|
pub fn GridFeatures::tsv(self : GridFeatures, total : Int32) -> String {
  guard self.range.get() is Some(r) && total > 0 else { return "" }
  let cols = self.visible()
  guard !cols.is_empty() else { return "" }
  let out = StringBuilder()
  let (start, left) = (r.row.min(r.end_row).max(0), r.col.min(r.end_col).max(0))
  let end_r = r.row.max(r.end_row).min(total - 1)
  let end_c = r.col.max(r.end_col).min(cols.length() - 1)
  for i = start; i <= end_r; i = i + 1 {
    if i > start {
      out.write_char('\n')
    }
    for j = left; j <= end_c; j = j + 1 {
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
  plan : ColumnPlan
  inline_sx : () -> Double
  kicked : @signal.Signal[Int32]
  win : @signal.Memo[(Int32, Int32)]
  zone_ids : FixedArray[@signal.Memo[Array[UInt64]]]
  edit : @signal.Signal[GridEdit?]
  filter_focus : @signal.Signal[UInt64?]
  scope : @signal.Scope
  index_of : (UInt64) -> Int32?
  activate : (Int32) -> Unit
  on_toggle : ((UInt64) -> Unit)?
  anchors : Ref[(UInt64, UInt64, UInt64, UInt64)?]
  last : Ref[GridRange?]
  body : Ref[@signal.VirtualListHandle?]
  row_key : (Int32) -> UInt64
  total : () -> Int32
}

///|
fn GridView::new(
  sc : @signal.Scope,
  ui : Ui,
  features : GridFeatures,
  layout : DataGridLayout,
  scroll : @signal.Scroll,
  row_key : (Int32) -> UInt64,
  total : () -> Int32,
  index_of : (UInt64) -> Int32?,
  activate : (Int32) -> Unit,
  on_toggle~ : ((UInt64) -> Unit)? = None,
) -> GridView {
  let order = sc.memo(() => {
    build_column_order(
      layout.source_by_id,
      features.columns.get(),
      features.header_groups,
    )
  })
  let geom = sc.memo(() => {
    build_column_geom(
      layout.columns,
      order.get(),
      layout.width.get(),
      layout.column_width,
      layout.resize,
    )
  })
  let plan : ColumnPlan = { source_by_id: layout.source_by_id, order, geom, }
  let kicked = sc.signal(0)
  let inline_sx = () => {
    let _ = kicked.get()
    let s0 = scroll.offset().0
    guard ui.scene().scroll_offset_d(scroll.node.id()) is Some((px, _)) else {
      return s0
    }
    let mx = (geom.get().sheet_w - layout.width.get().to_double()).max(0.0)
    ui.driver.direction(sc).offset(px, mx).clamp(min=0.0, max=mx)
  }
  let win = sc.memo(() => {
    plan.window(inline_sx(), layout.width.get().to_double())
  })
  let slice_ids = (get_span : (ColumnOrder) -> (Int32, Int32)) => {
    sc.memo(() => {
      let ord = plan.order.get()
      let (a, b) = get_span(ord)
      Array::makei((b - a).max(0), k => ord.cols[a + k].id)
    })
  }
  let zone_ids : FixedArray[@signal.Memo[Array[UInt64]]] = [
    slice_ids(ord => (0, ord.left_end)),
    slice_ids(_ => win.get()),
    slice_ids(ord => (ord.right_start, ord.cols.length())),
  ]
  let count = sc.memo(total)
  let body = Ref(None)
  sc.on_cleanup(() => body.val = None)
  {
    features,
    layout,
    scroll,
    plan,
    inline_sx,
    kicked,
    win,
    zone_ids,
    edit: sc.signal(None),
    filter_focus: sc.signal(None),
    scope: sc,
    index_of,
    activate,
    on_toggle,
    anchors: Ref(None),
    last: Ref(None),
    body,
    row_key,
    total: () => count.get(),
  }
}

///|
fn GridView::head_rows(self : GridView) -> Int32 {
  let frow = if self.features.filters is Some(_) { 1 } else { 0 }
  self.plan.order.get().levels + 1 + frow
}

///|
fn GridView::reveal_col(self : GridView, col : Int32) -> Unit {
  let (sx, vw) = ((self.inline_sx)(), self.layout.width.get().to_double())
  let dx = self.plan.reveal_delta(col, sx, vw)
  if dx != 0.0 {
    self.scroll.scroll_by(dx, 0.0)
    self.kicked.set(self.kicked.peek() + 1)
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
  let (n, cols) = ((self.total)(), self.plan.order.get().cols)
  guard n > 0 && !cols.is_empty() && self.body.val is Some(body) else { return }
  let (row, col) = (
    row.clamp(min=0, max=n - 1),
    col.clamp(min=0, max=cols.length() - 1),
  )
  let range = if expand_range && self.features.range.peek() is Some(old) {
    { ..old, end_row: row, end_col: col, }
  } else if expand_range {
    let cur_r = ui.driver.list_cursor(body).max(0)
    { row: cur_r, col: 0, end_row: row, end_col: col, }
  } else {
    { row, col, end_row: row, end_col: col, }
  }
  self.features.range.set(Some(range))
  ui.driver.set_list_cursor(body, row)
  self.reveal_col(col)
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
  let cols = self.plan.order.get().cols
  guard self.features.commit is Some(_) && col >= 0 && col < cols.length() else {
    return
  }
  guard self.edit.peek() is None else { return }
  self.choose(ui, row, col, false)
  let owner = self.scope.child()
  let id = cols[col].id
  let init = (self.features.value)(row, id)
  let buf = @signal.TextBuffer::new(
    owner,
    initial=init,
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
    self.plan.order.get().by_id.get(id) is Some(j) else {
    return None
  }
  Some((i, j))
}

///|
fn GridView::focus_body(self : GridView, ui : Ui) -> Unit {
  if self.body.val is Some(body) {
    ui.driver.focus_id(body.id()) |> ignore
  }
}

///|
fn GridView::close(self : GridView, ui : Ui, e : GridEdit) -> Unit {
  self.edit.set(None)
  e.input = None
  self.focus_body(ui)
  e.owner.dispose()
}

///|
fn GridView::lost(self : GridView, ui : Ui, e : GridEdit) -> Bool {
  if (self.features.enabled)() && self.locate(e.key, e.id) is Some(_) {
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
    let (cols, n) = (self.plan.order.get().cols, (self.total)())
    if current != self.last.val {
      let m = cols.length()
      let ok = (r : GridRange) => {
        r.row >= 0 &&
        r.end_row >= 0 &&
        r.row < n &&
        r.end_row < n &&
        r.col >= 0 &&
        r.end_col >= 0 &&
        r.col < m &&
        r.end_col < m
      }
      self.anchors.val = current
        .filter(ok)
        .map(r => {
          (
            (self.row_key)(r.row),
            cols[r.col].id,
            (self.row_key)(r.end_row),
            cols[r.end_col].id,
          )
        })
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
  let cols = self.plan.order.get().cols
  guard col >= 0 && col < cols.length() && self.body.val is Some(_) else {
    return
  }
  let (key, id) = ((self.row_key)(row), cols[col].id)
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
  self.focus_body(ui)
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
    guard e.buf.text() == draft else { return }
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
          let n = self.plan.order.get().cols.length().to_int64()
          let next = i.to_int64() * n + j.to_int64() + delta.to_int64()
          if n > 0L && next >= 0L && next < n * (self.total)().to_int64() {
            self.start(ui, (next / n).to_int(), (next % n).to_int())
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
  let ilay = {
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(0.0)),
    flex_grow: 1.0,
  }
  let input = ui.driver
    .mount_text_field(sc, cell, ui.next_key(), e.buf, layout=ilay)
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
    let h : Float = if e.error.get().is_empty() { 0.0 } else { 12.0 }
    {
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pt(h)),
      overflow: Clip,
    }
  })
  ui.driver.set_ax_error_message(message, Some(input)) |> ignore
  sc.effect(() => {
    let msg = e.error.get()
    ui.driver.set_ax_invalid(input, !msg.is_empty()) |> ignore
    ui.driver.set_ax_label(message, msg) |> ignore
    if e.focus {
      // A nested grid can still be detached during this effect. Retry at layout.
      let _ = bounds()
      if ui.driver.focus_id(input.id()) {
        e.focus = false
      }
    }
  })
  let _ = ui.driver.on_keys(input, () => {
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
  let last_c = () => (self.plan.order.peek().cols.length() - 1).max(0)
  let last_r = () => ((self.total)() - 1).max(0)
  let pmod = ui.driver.primary_mod()
  let copy = () => ui.driver.request_copy(f.tsv((self.total)()), _ => ())
  let out = [
    (@engine.chord_char(pmod, 'c'), copy),
    (@engine.chord_key(0U, @engine.vk_f2), () => self.start(ui, row(), col())),
  ]
  let back = ui.inline_arrow(self.scope, false, false)
  let ahead = ui.inline_arrow(self.scope, true, false)
  let moves : Array[(UInt32, UInt32, () -> (Int32, Int32))] = [
    (0U, back, () => (row(), col() - 1)),
    (0U, ahead, () => (row(), col() + 1)),
    (0U, @engine.vk_up, () => (row() - 1, col())),
    (0U, @engine.vk_down, () => (row() + 1, col())),
    (0U, @engine.vk_home, () => (row(), 0)),
    (0U, @engine.vk_end, () => (row(), last_c())),
  ]
  let jumps : Array[(UInt32, () -> (Int32, Int32))] = [
    (back, () => (row(), 0)),
    (ahead, () => (row(), last_c())),
    (@engine.vk_up, () => (0, col())),
    (@engine.vk_down, () => (last_r(), col())),
    (@engine.vk_home, () => (0, 0)),
    (@engine.vk_end, () => (last_r(), last_c())),
  ]
  jumps.each(j => moves.push((pmod, j.0, j.1)))
  if pmod != @engine.mod_ctrl {
    jumps.each(j => moves.push((@engine.mod_ctrl, j.0, j.1)))
  }
  for item in moves {
    let (bm, vk, dest) = item
    for expand in [false, true] {
      let mods = if expand { bm | @engine.mod_shift } else { bm }
      let go = () => self.choose(ui, dest().0, dest().1, expand)
      out.push((@engine.chord_key(mods, vk), go))
    }
  }
  out
}
