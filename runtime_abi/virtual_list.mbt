///|
priv enum RowSource {
  Rows(Array[RowRecord])
  Synthetic(Int32)
}

///|
priv struct RowRecord {
  key : String
  values : Map[String, String]
}

///|
priv struct ListRec {
  list : @signal.VirtualListHandle
  template_id : String
  source : @signal.Signal[RowSource]
  selected : @signal.Signal[String]
  fields : Array[String]
}

///|
/// Longest row key and selected key accepted.
let max_row_key_len : Int32 = 1024

///|
/// Upper bound on a synthetic or JSON row count.
let max_rows : Int32 = 10_000_000

///|
fn row_count(src : RowSource) -> Int32 {
  match src {
    Rows(a) => a.length()
    Synthetic(n) => n
  }
}

///|
fn row_key(src : RowSource, idx : Int32) -> String {
  match src {
    Rows(a) => if idx >= 0 && idx < a.length() { a[idx].key } else { "" }
    Synthetic(n) => if idx >= 0 && idx < n { "syn-\{idx}" } else { "" }
  }
}

///|
/// Deterministic synthetic data, generated per mounted row on demand so a
/// 100,000-row list allocates nothing per row it does not show.
fn synthetic_value(field : String, kind : SlotKind, idx : Int32) -> String {
  match kind {
    Text => "\{field} \{idx}"
    Badge => (idx % 4).to_string()
    BoolBadge => if idx % 3 == 0 { "true" } else { "false" }
  }
}

///|
fn slot_text(src : RowSource, idx : Int32, slot : RowSlot) -> String {
  let v : String? = match src {
    Rows(a) =>
      if idx >= 0 && idx < a.length() {
        a[idx].values.get(slot.field)
      } else {
        None
      }
    Synthetic(n) =>
      if idx >= 0 && idx < n {
        Some(synthetic_value(slot.field, slot.kind, idx))
      } else {
        None
      }
  }
  match slot.kind {
    Text => v.unwrap_or(slot.fallback)
    Badge =>
      match v {
        Some(s) if !s.is_empty() => slot.prefix + s
        _ => slot.fallback
      }
    BoolBadge =>
      match v {
        Some("true") => slot.true_label
        Some(_) => slot.false_label
        None => slot.fallback
      }
  }
}

///|
fn for_mounted_row(
  list : @signal.VirtualListHandle,
  visit : (Int32, @engine.StableId) -> Unit,
) -> Unit {
  let (first, end) = list.window()
  for idx in first..<end {
    if list.row_id(idx) is Some(row) {
      visit(idx, row)
    }
  }
}

///|
fn row_style_id(
  tpl : RowTemplate,
  src : RowSource,
  idx : Int32,
  key : String,
) -> Int32 {
  if tpl.style_id != tpl.selected_style_id &&
    !key.is_empty() &&
    key == row_key(src, idx) {
    tpl.selected_style_id
  } else {
    tpl.style_id
  }
}

///|
fn RuntimeHost::bind_mounted_rows(
  self : RuntimeHost,
  list : @signal.VirtualListHandle,
  tpl : RowTemplate,
  source : @signal.Signal[RowSource],
  selected : @signal.Signal[String],
) -> Unit {
  // New rows read the current values when they mount. Only revisit the
  // committed window when its data, selection or styles change.
  let sc = list.owner()
  let scene = list.node().scene()
  fn for_slots(visit : (Int32, Array[@engine.StableId]) -> Unit) -> Unit {
    for_mounted_row(list, (idx, row) => {
      guard scene.children_ids(row) is [inner] else { return }
      let ids = scene.children_ids(inner)
      guard ids.length() == tpl.slots.length() else { return }
      visit(idx, ids)
    })
  }
  sc.effect(() => {
    let src = source.get()
    for_slots((idx, ids) => {
      for i, slot in tpl.slots {
        scene.set_text(ids[i], slot_text(src, idx, slot)) |> ignore
      }
    })
  })
  sc.effect(() => {
    let normal = self.style_or_default(tpl.style_id).paint
    let key = if tpl.style_id == tpl.selected_style_id {
      ""
    } else {
      selected.get()
    }
    let highlight = if key.is_empty() {
      normal
    } else {
      self.style_or_default(tpl.selected_style_id).paint
    }
    let src = if key.is_empty() { source.peek() } else { source.get() }
    for_mounted_row(list, (idx, row) => {
      let paint = if row_style_id(tpl, src, idx, key) == tpl.style_id {
        normal
      } else {
        highlight
      }
      scene.set_paint(row, paint) |> ignore
    })
  })
  // Collect dependencies even when the window is empty. Shared styles then
  // invalidate a single pass over the mounted rows.
  sc.effect(() => {
    let styles = tpl.slots.map(slot => self.style_or_default(slot.style_id))
    for_slots((_, ids) => {
      for i, spec in styles {
        let id = ids[i]
        scene.set_layout(id, spec.layout) |> ignore
        scene.set_paint(id, spec.paint) |> ignore
        scene.set_text_style(id, spec.text) |> ignore
      }
    })
  })
}

///|
let row_content_layout : @engine.LayoutStyle = {
  ..@engine.LayoutStyle::default(),
  direction: Row,
  align_items: Center,
  flex_grow: 1.0,
  gap: 8.0,
}

///|
/// Builds one row of a template list. Runs inside the list's window commit —
/// in MoonBit, with no call into script — whenever a row enters the window.
fn RuntimeHost::render_row(
  self : RuntimeHost,
  row : @signal.NodeHandle,
  idx : Int32,
  tpl : RowTemplate,
  source : @signal.Signal[RowSource],
  selected : @signal.Signal[String],
  action_id : Int32,
) -> Unit {
  let scene = row.scene()
  let src = source.peek()
  let style_id = row_style_id(tpl, src, idx, selected.peek())
  if self.style(style_id) is Some({ paint: Some(paint), .. }) {
    scene.set_paint(row.id(), Some(paint)) |> ignore
  }
  let row_key_base = row.key()
  // A template has a fixed child structure. The row owns the whole subtree,
  // including on a rejected window commit. Only the row needs a scoped handle.
  let inner = scene.create_box(
    @signal.virtual_list_row_key(row_key_base, 0),
    row_content_layout,
  )
  guard scene.append_child(row.id(), inner) else {
    scene.remove_subtree(inner) |> ignore
    return
  }
  for i, slot in tpl.slots {
    let spec = self.style(slot.style_id).unwrap_or_else(StyleSpec::default)
    let t = scene.create_text(
      @signal.virtual_list_row_key(row_key_base, i + 1),
      spec.layout,
      slot_text(src, idx, slot),
      spec.text,
      paint?=spec.paint,
    )
    if !scene.append_child(inner, t) {
      scene.remove_subtree(t) |> ignore
    }
  }
  if action_id > 0 {
    self.driver.register_action(row, action_id, payload=() => {
      row_key(source.get(), idx)
    })
    |> ignore
  }
}

///|
/// Mounts a template-driven `VirtualList`. Rows are rendered natively from
/// the loaded `RowTemplateIR`; scrolling and bucket reuse never call script.
pub fn RuntimeHost::nb_rt_mount_vlist(
  self : RuntimeHost,
  scope : Int32,
  parent_node : Int32,
  key_lo : Int32,
  key_hi : Int32,
  template_id : String,
  viewport_h : Double,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  let (sr, pr) = match self.check_parent(scope, parent_node) {
    Ok(p) => p
    Err(e) => return e
  }
  let key = pack_key(key_lo, key_hi)
  guard key != 0UL else { return ERR_INVALID_ARG }
  guard viewport_h.is_finite() && viewport_h > 0.0 && viewport_h <= 100000.0 else {
    return ERR_INVALID_ARG
  }
  guard self.templates is Some(table) else { return ERR_CONTRACT_MISMATCH }
  guard table.find(template_id) is Some(tpl) else { return ERR_INVALID_ARG }
  let sc = sr.scope
  let source : @signal.Signal[RowSource] = sc.signal(Synthetic(0))
  let selected : @signal.Signal[String] = sc.signal("")
  let action_id = if tpl.on_click_action is Some(_) {
    self.alloc_action_id()
  } else {
    -1
  }
  let list = @signal.mount_virtual_list(
    sc,
    pr.node,
    key,
    row_h=tpl.row_height_pt,
    viewport_h~,
    () => row_count(source.get()),
    (_, row, idx) => self.render_row(row, idx, tpl, source, selected, action_id),
  )
  self.bind_mounted_rows(list, tpl, source, selected)
  self.driver.track_virtual_list(list)
  // The list container takes focus for its rows: a click on a row focuses
  // it, and Up/Down then move the cursor.
  make_focusable(list.node())
  let h = self.adopt(
    sr,
    scope,
    ListObj({
      list,
      template_id,
      source,
      selected,
      fields: tpl.slots.map(s => s.field),
    }),
  )
  if h > 0 && tpl.on_click_action is Some(name) {
    self.targets[action_id] = Script(name, h)
  }
  h
}

///|
fn json_scalar_text(v : Json) -> String? {
  match v {
    String(s) => Some(s)
    True => Some("true")
    False => Some("false")
    Number(d, ..) =>
      if d.is_finite() && d.floor() == d && d.abs() < 9007199254740992.0 {
        Some(d.to_int64().to_string())
      } else if d.is_finite() {
        Some(d.to_string())
      } else {
        None
      }
    _ => None
  }
}

///|
/// Every live `VirtualList` handle, in ascending slot order. A host whose
/// bundle mounts its lists through a binding it cannot observe (QuickJS
/// binds `nb_rt_*` straight to the host) finds them here.
pub fn RuntimeHost::vlist_handles(self : RuntimeHost) -> Array[Int32] {
  let out = []
  self.table.each_live(h => if self.list_rec(h) is Some(_) { out.push(h) })
  out
}

///|
/// The live list mounted from `template_id`, the lowest slot first when
/// several are (slots are reused, so this is not mount order). `None` once
/// its scope is disposed.
pub fn RuntimeHost::vlist_handle_by_template(
  self : RuntimeHost,
  template_id : String,
) -> Int32? {
  self.table.find_live(obj => {
    obj is ListObj(rec) &&
    rec.template_id == template_id &&
    rec.list.node().is_alive()
  })
}

///|
/// Replaces a list's rows: a JSON array of objects, each with an `"id"`
/// (string or integer) that becomes its `stable_row_key`. Only the fields the
/// template reads are kept. Ids must be unique.
pub fn RuntimeHost::nb_rt_vlist_set_rows_json(
  self : RuntimeHost,
  vl_h : Int32,
  rows_json : String,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.list_rec(vl_h) is Some(rec) else { return ERR_STALE_HANDLE }
  let root = @json.parse(rows_json, reject_duplicate_keys=true) catch {
    _ => return ERR_INVALID_ARG
  }
  guard root is Array(items) && items.length() <= max_rows else {
    return ERR_INVALID_ARG
  }
  let rows : Array[RowRecord] = Array(capacity=items.length())
  let seen : Map[String, Bool] = Map([])
  for item in items {
    guard item is Object(obj) else { return ERR_INVALID_ARG }
    let key = match obj.get("id") {
      Some(String(s)) if !s.is_empty() && s.length() <= max_row_key_len => s
      Some(Number(d, ..)) if d.is_finite() &&
        d.floor() == d &&
        d.abs() < 9007199254740992.0 => d.to_int64().to_string()
      _ => return ERR_INVALID_ARG
    }
    if seen.contains(key) {
      return ERR_INVALID_ARG
    }
    seen[key] = true
    let values : Map[String, String] = Map([])
    for f in rec.fields {
      if obj.get(f) is Some(v) && json_scalar_text(v) is Some(s) {
        values[f] = s
      }
    }
    rows.push({ key, values, })
  }
  rec.source.set(Rows(rows))
  OK
}

///|
/// Switches a list to `count` generated rows (the 100,000-row stress mode).
pub fn RuntimeHost::nb_rt_vlist_set_synthetic_count(
  self : RuntimeHost,
  vl_h : Int32,
  count : Int32,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.list_rec(vl_h) is Some(rec) else { return ERR_STALE_HANDLE }
  guard count >= 0 && count <= max_rows else { return ERR_INVALID_ARG }
  if rec.source.peek() is Synthetic(n) && n == count {
    return OK
  }
  rec.source.set(Synthetic(count))
  OK
}

///|
/// Resizes a mounted list from the host's layout, in logical points.
pub fn RuntimeHost::set_vlist_viewport_height(
  self : RuntimeHost,
  list_h : Int32,
  height : Double,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.list_rec(list_h) is Some(rec) else { return ERR_STALE_HANDLE }
  guard height.is_finite() && height > 0.0 && height <= 100000.0 else {
    return ERR_INVALID_ARG
  }
  if rec.list.set_viewport_h(height) {
    OK
  } else {
    ERR_STALE_HANDLE
  }
}

///|
/// Marks the row with `row_key` selected (`""` clears). Only the rows whose
/// selection state changes repaint.
pub fn RuntimeHost::nb_rt_vlist_set_selected(
  self : RuntimeHost,
  vl_h : Int32,
  row_key : String,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.list_rec(vl_h) is Some(rec) else { return ERR_STALE_HANDLE }
  guard row_key.length() <= max_row_key_len else { return ERR_INVALID_ARG }
  rec.selected.set_if_changed(row_key) |> ignore
  OK
}
