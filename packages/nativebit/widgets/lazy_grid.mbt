///|
/// A vertical window of equal cells. The cursor, selection, labels and callbacks
/// use item indices. The returned list handle and item_pt refer to physical rows.
pub fn Ui::lazy_grid(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  total : () -> Int32,
  item_pt~ : Double,
  viewport_h~ : Double = 200.0,
  page? : @signal.Scroll,
  min_cell_width~ : Float,
  item_label~ : (Int32) -> String,
  active~ : @signal.Signal[Int32],
  selected~ : @signal.Signal[Int32],
  render_cell : (@signal.Scope, @signal.NodeHandle, Int32, RowState) -> Unit,
  on_activate? : (Int32) -> Unit,
  row_key? : (Int32) -> UInt64,
  index_of? : (UInt64) -> Int32?,
  enabled~ : () -> Bool = always,
  label~ : String = "",
) -> @signal.LazyListHandle {
  let (host, scroll) = match page {
    Some(p) => (parent, p)
    _ => {
      let height = if viewport_h.is_finite() {
        viewport_h.max(0.0)
      } else {
        0.0
      }
      let box = self.add_box(sc, parent, part_key(key, 0x4c415a59UL), layout={
        ..@engine.LayoutStyle::default().with_h(Pt(Float::from_double(height))),
        direction: Column,
        flex_shrink: 0.0,
        overflow: Clip,
      })
      (box, self.driver.watch_scroll(box))
    }
  }
  let cursor = () => @signal.normalize_list_cursor(active.get(), total())
  let pick = (i : Int32) => {
    guard enabled() && i >= 0 && i < total() else { return }
    selected.set(i)
    active.set(i)
    if on_activate is Some(f) {
      f(i)
    }
  }
  let bounds = self.driver.watch_layout(host)
  // A first layout with no viewport must not consume the initial reveal request.
  let ready = sc.memo(() => bounds().w > 0)
  let cols = self.adaptive_columns(
    sc,
    min_width=min_cell_width,
    width=() => bounds().w,
    max_columns=1024,
  )
  let rows = () => {
    let n = total()
    if n <= 0 || !ready.get() {
      0
    } else {
      1 + (n - 1) / cols.get()
    }
  }
  let list = @signal.mount_lazy_list(
    sc,
    host,
    key,
    scroll,
    rows,
    item_pt~,
    row_items=false,
    (s, row, r) => {
      let grid = self.add_box(
        s,
        row,
        part_key_at(key, 0x47524944UL, r.to_uint64()),
        layout=@engine.LayoutStyle::default(),
      )
      grid.bind_layout(() => {
        @engine.LayoutStyle::default()
        .with_h(Pct(100))
        .with_grid(Array::make(cols.get(), Fraction(1)), rows=[Fraction(1)])
      })
      @signal.for_each_in(
        s,
        grid,
        () => {
          let count = cols.get()
          let start = r.to_int64() * count.to_int64()
          let left = total().to_int64() - start
          let size = left.clamp(min=0, max=count.to_int64()).to_int()
          Array::makei(size, i => (start.to_int() + i).to_uint64())
        },
        (cell_scope, k) => {
          let i = k.to_int()
          let cell = @signal.NodeHandle::box(
            cell_scope,
            self.driver.scene(),
            part_key_at(key, 0x43454c4cUL, k),
            layout={ ..@engine.LayoutStyle::default(), overflow: Clip, },
          )
          self.bind_list_row(cell, i, total, enabled, row_key, index_of, pick)
          cell_scope.effect(() => {
            let n = total()
            if i < n {
              self.driver.set_ax_role(
                cell,
                @signal.AxPosition::new(i + 1, n).map(p => ListItem(p)),
              )
              |> ignore
              self.driver.set_ax_label(cell, item_label(i)) |> ignore
            }
          })
          render_cell(cell_scope, cell, i, {
            active: () => cursor() == i,
            selected: () => selected.get() == i,
          })
          cell
        },
      )
    },
  )
  let shared = page is Some(_)
  let node = if shared { list.node } else { host }
  node.bind_control_flags(() => control_flags(enabled(), 0U))
  self.bind_focus_ring(node)
  self.driver.set_ax_role(node, Some(List)) |> ignore
  self.driver.set_ax_label(node, label) |> ignore
  let mut previous : Int32? = None
  sc.effect(() => {
    let i = active.get()
    let n = cols.get()
    if ready.get() && i >= 0 && (!shared || (previous is Some(old) && old != i)) {
      list.into_view(i / n)
    }
    previous = Some(i)
  })
  let go = (i : Int32) => {
    guard enabled() && total() > 0 else { return }
    let target = i.clamp(min=0, max=total() - 1)
    active.set(target)
    list.into_view(target / cols.get())
  }
  let step = (delta : Int32, horizontal : Bool) => {
    let i = cursor()
    if i < 0 {
      go(0)
      return
    }
    let n = cols.get()
    if horizontal {
      let d = if self.driver.direction(sc) is Rtl { -delta } else { delta }
      if i % n + d >= 0 && i % n + d < n {
        go(i + d)
      }
    } else {
      let row = (i / n + delta).clamp(min=0, max=(rows() - 1).max(0))
      go(row * n + (i % n).min(total() - 1 - row * n))
    }
  }
  self.driver.on_keys(
    node,
    () => {
      guard enabled() else { return [] }
      [
        (@engine.chord_key(0U, @engine.vk_left), () => step(-1, true)),
        (@engine.chord_key(0U, @engine.vk_right), () => step(1, true)),
        (@engine.chord_key(0U, @engine.vk_up), () => step(-1, false)),
        (@engine.chord_key(0U, @engine.vk_down), () => step(1, false)),
        (
          @engine.chord_key(0U, @engine.vk_page_up),
          () => step(-list.page_rows(), false),
        ),
        (
          @engine.chord_key(0U, @engine.vk_page_down),
          () => step(list.page_rows(), false),
        ),
        (@engine.chord_key(0U, @engine.vk_home), () => go(0)),
        (@engine.chord_key(0U, @engine.vk_end), () => go(total() - 1)),
        (@engine.chord_key(0U, @engine.vk_return), () => pick(cursor())),
        (@engine.chord_key(0U, @engine.vk_space), () => pick(cursor())),
      ]
    },
    repeat=_ => true,
  )
  |> ignore
  let find = TypeAhead::new()
  self.driver.on_typed(node, text => {
    enabled() &&
    find.find(self.driver.frame_ms(), text, total(), cursor(), item_label, go)
  })
  |> ignore
  list
}
