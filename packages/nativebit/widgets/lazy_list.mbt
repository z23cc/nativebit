///|
/// A virtual column (or a row of fixed-width items with vertical=false).
/// item_pt is the pitch, or the estimated height with measured=true.
/// headers returns sorted section starts. Supply page to share an ancestor's vertical
/// scroll instead of creating a viewport of height viewport_h.
pub fn Ui::lazy_list(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  total : () -> Int32,
  item_pt~ : Double,
  viewport_h~ : Double = 200.0,
  page? : @signal.Scroll,
  vertical~ : Bool = true,
  measured~ : Bool = false,
  anchor_mode~ : @engine.VarListAnchorMode = TopAnchor,
  headers~ : () -> Array[Int32] = () => [],
  active~ : @signal.Signal[Int32],
  selected~ : @signal.Signal[Int32],
  render_row : (@signal.Scope, @signal.NodeHandle, Int32, RowState) -> Unit,
  on_activate? : (Int32) -> Unit,
  row_key? : (Int32) -> UInt64,
  index_of? : (UInt64) -> Int32?,
  enabled~ : () -> Bool = always,
  label~ : String = "",
) -> @signal.LazyListHandle {
  let (host, scroll) = match page {
    Some(p) if vertical => (parent, p)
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
  let bottom = page is None && vertical && anchor_mode is BottomAnchor
  let list = @signal.mount_lazy_list(
    sc,
    host,
    key,
    scroll,
    total,
    item_pt~,
    vertical~,
    measured~,
    anchor_mode=if bottom { BottomAnchor } else { TopAnchor },
    headers~,
    (s, row, i) => {
      self.bind_list_row(row, i, total, enabled, row_key, index_of, pick)
      render_row(s, row, i, {
        active: () => cursor() == i,
        selected: () => selected.get() == i,
      })
    },
  )
  let shared = page is Some(_) && vertical
  let node = if shared { list.node } else { host }
  node.bind_control_flags(() => control_flags(enabled(), 0U))
  self.bind_focus_ring(node)
  self.driver.set_ax_role(node, Some(List)) |> ignore
  self.driver.set_ax_label(node, label) |> ignore
  let mut previous : Int32? = None
  sc.effect(() => {
    let i = active.get()
    if i >= 0 && (!shared || (previous is Some(old) && old != i)) {
      list.into_view(i)
    }
    previous = Some(i)
  })
  let go = (i : Int32) => {
    guard enabled() && total() > 0 else { return }
    let target = i.clamp(min=0, max=total() - 1)
    active.set(target)
    list.into_view(target)
  }
  let turn = (direction : Int32) => {
    let i = cursor()
    go(if i < 0 { 0 } else { i + direction * list.page_rows() })
  }
  self.driver.on_keys(
    node,
    () => {
      guard enabled() else { return [] }
      let back = if vertical {
        if bottom {
          @engine.vk_down
        } else {
          @engine.vk_up
        }
      } else {
        self.inline_arrow(sc, false, false)
      }
      let next = if vertical {
        if bottom {
          @engine.vk_up
        } else {
          @engine.vk_down
        }
      } else {
        self.inline_arrow(sc, true, false)
      }
      [
        (@engine.chord_key(0U, back), () => go(cursor() - 1)),
        (@engine.chord_key(0U, next), () => go(cursor() + 1)),
        (
          @engine.chord_key(0U, @engine.vk_page_up),
          () => turn(if bottom { 1 } else { -1 }),
        ),
        (
          @engine.chord_key(0U, @engine.vk_page_down),
          () => turn(if bottom { -1 } else { 1 }),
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
  list
}
