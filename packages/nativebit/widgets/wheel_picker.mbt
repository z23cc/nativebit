///|
/// About how many rows a column that goes round has, so that no fling reaches its ends.
let wheel_wrap_rows : Int32 = 2000

///|
/// One wheel of a `Ui::wheel_picker`. The caller owns `value`, an index below `count`; `on_change`
/// gets the one a person turned the wheel to, or the keyboard went to. A wheel that turns because
/// `value` changed tells nothing.
///
/// `disabled` rows are drawn as such and never come to rest in the middle, unless the caller puts
/// one there. `wrap` joins the last row to the first. `count` and `text` may change with other
/// columns, as the days of a month do; for a value past the end `on_change` then gets the enabled row
/// nearest to it, and nothing when there is none.
pub struct WheelColumn {
  label : String
  count : () -> Int32
  text : (Int32) -> String
  value : () -> Int32
  on_change : (Int32) -> Unit
  disabled : (Int32) -> Bool
  wrap : Bool
  width : Float
}

///|
pub fn WheelColumn::new(
  label : String,
  count : () -> Int32,
  text : (Int32) -> String,
  value : () -> Int32,
  on_change : (Int32) -> Unit,
  disabled~ : (Int32) -> Bool = _ => false,
  wrap~ : Bool = false,
  width~ : Float = 72.0,
) -> WheelColumn {
  { label, count, text, value, on_change, disabled, wrap, width, }
}

///|
/// The enabled row nearest to `from` in `[0, total)`, the lower one of two; `-1` for none.
fn nearest_row(from : Int32, total : Int32, ok : (Int32) -> Bool) -> Int32 {
  let from = from.clamp(min=0, max=(total - 1).max(0))
  for d in 0..<total {
    if from - d >= 0 && ok(from - d) {
      return from - d
    }
    if from + d < total && ok(from + d) {
      return from + d
    }
  }
  -1
}

///|
/// Wheels side by side, such as the hours and minutes of a time. Each shows an odd number of `rows`
/// with its value in the middle: turn it with the wheel or a trackpad, drag it, or press a row. It
/// comes to rest on a row before it reports, so a fling reports once.
///
/// Every wheel is a Tab stop: Up and Down move by a row, Page Up and Page Down by a screenful, Home
/// and End to the ends, all past disabled rows, and Left and Right go to the wheel beside it. AX
/// reads each as a list box of options named by the column's `label`, in a group named `label`.
///
/// Reduced motion makes it jump where it would glide. Returns the node around the wheels.
pub fn Ui::wheel_picker(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  columns : Array[WheelColumn],
  rows~ : Int32 = 5,
  enabled~ : () -> Bool = always,
) -> @signal.NodeHandle {
  let side = (rows.max(1) - 1) / 2
  let row_h = self.metrics.peek().row_h_pt
  let root = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    flex_shrink: 0.0,
    gap: 4.0,
  })
  self.driver.set_ax_role(root, Some(Group)) |> ignore
  self.driver.set_ax_label(root, label) |> ignore
  let nodes : Array[@signal.NodeHandle] = []
  for i, column in columns {
    let node = self.wheel_column(
      sc,
      root,
      part_key_at(key, 0x5748434CUL, i.to_uint64()),
      column,
      side,
      row_h,
      enabled,
      by => {
        if nodes.get(i + by) is Some(next) {
          self.driver.focus_id(next.id()) |> ignore
        }
      },
    )
    nodes.push(node)
  }
  root
}

///|
fn Ui::wheel_column(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  column : WheelColumn,
  side : Int32,
  row_h : Double,
  enabled : () -> Bool,
  beside : (Int32) -> Unit,
) -> @signal.NodeHandle {
  let graph = sc.graph()
  let band_h = Float::from_double(row_h)
  let count = sc.memo(() => (column.count)().max(0))
  let turns = () => {
    if column.wrap && count.get() > 1 {
      // Odd, so that there is a middle one.
      wheel_wrap_rows / count.get() / 2 * 2 + 3
    } else {
      1
    }
  }
  let value = () => (column.value)().clamp(min=0, max=(count.get() - 1).max(0))
  let node = self.add_box(sc, parent, key, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(column.width)),
    direction: Column,
    flex_shrink: 0.0,
    overflow: Clip,
  })
  // The middle row stays where it is and the text turns over it.
  let band = self.add_box(sc, node, part_key(key, 0x42414E44UL), layout={
    ..@engine.LayoutStyle::default().with_h(Pt(band_h)),
    flex_shrink: 0.0,
    margin_t: band_h * Float::from_int(side),
    margin_b: -band_h * Float::from_int(side + 1),
  })
  band.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: self.palette.get().bg_hover,
      radius: @nb.Corners::all(self.metrics.get().radius(Md)),
    })
  })
  self.driver.set_ax_hidden(band, true) |> ignore
  // The row in the middle, counted over all turns.
  let middle = sc.signal(-1)
  let press : Ref[(Int32) -> Unit] = Ref(_ => ())
  let list = @signal.mount_virtual_list(
    sc,
    node,
    part_key(key, 0x4C495354UL),
    row_h~,
    viewport_h=row_h * (side * 2 + 1).to_double(),
    () => if count.get() == 0 { 0 } else { count.get() * turns() + side * 2 },
    (s, row, at) => {
      self.wheel_row(
        s,
        row,
        column,
        () => {
          let row = at - side
          if row < 0 || row >= count.get() * turns() {
            -1
          } else {
            row % count.get()
          }
        },
        () => middle.get() == at - side,
        value,
        enabled,
        () => (press.val)(at - side),
      )
    },
    overscan=2,
    stride=1,
  )
  list.keep_focus(self.driver)
  self.driver.track_virtual_list(list)
  let on = () => enabled() && count.get() > 0
  list
  .node()
  .bind_control_flags(() => {
    control_flags(on(), @engine.ctrl_virtual_list, focusable=false)
  })
  // Not the list itself, whose own keys would move its cursor instead.
  node.bind_control_flags(() => control_flags(on(), 0U))
  node.bind_style_deltas(() => {
    [
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(
          2.0,
          self.palette.get().focus_ring,
          offset_pt=-2.0,
        ),
      },
    ]
  })
  self.driver.set_ax_role(node, Some(ListBox)) |> ignore
  self.driver.set_ax_label(node, column.label) |> ignore
  let scroll = self.driver.watch_scroll(list.node())
  let dragging = sc.signal(false)
  // Where the wheel is meant to come to rest: what the caller has, or was last told.
  let mut aim = -1
  // Whether a person turned it last, by the wheel or a drag: only such a turn chooses the row it
  // comes to rest on. `heard` is how many of their scrolls it has taken note of.
  let mut turned = false
  let mut heard = 0
  let offset_of = (row : Int32) => row.to_double() * row_h
  // The row for `index` in the turn that is nearest to where the wheel is.
  let row_of = (index : Int32) => {
    let n = count.peek()
    let here = scroll.offset().1 / row_h
    let turn = ((here - index.to_double()) / n.to_double()).round().to_int()
    index + n * turn.clamp(min=0, max=graph.untrack(turns) - 1)
  }
  // What `scroll` told when it was last moved from here. It tells the same until the next frame,
  // which must not pass for a wheel that came to rest there.
  let mut stale : Double? = None
  let turn_to = (row : Int32, smooth : Bool) => {
    let (y, still) = graph.untrack(() => (scroll.offset().1, scroll.at_rest()))
    if y != offset_of(row) || !still || stale is Some(_) {
      stale = Some(y)
      scroll.set_offset(0.0, offset_of(row), smooth~)
      // The frame has already chosen its rows when the effect below jumps.
      list.converge() |> ignore
    }
  }
  let go = (index : Int32) => {
    turned = false
    aim = index
    turn_to(row_of(index), true)
  }
  let usable = (index : Int32) => !(column.disabled)(index)
  let choose = (index : Int32) => {
    guard enabled() && index != graph.untrack(column.value) else { return }
    (column.on_change)(index)
  }
  // The caller has the last word: what it did not take is turned back.
  let follow = () => {
    let kept = graph.untrack(value)
    if kept != aim {
      go(kept)
    }
  }
  // Runs after the wheel has come to rest, never inside the effect that saw it.
  let report = self.driver.timer(sc, () => {
    let n = count.peek()
    guard n > 0 && turned && scroll.at_rest() && !dragging.peek() else {
      return
    }
    turned = false
    // The row may have been disabled since.
    let own = graph.untrack(column.value)
    let row = nearest_row(aim, n, at => at == own || usable(at))
    if row >= 0 {
      if row != aim {
        go(row)
      }
      choose(row)
    }
    follow()
  })
  // The number of rows it was laid out for, and the value it last followed.
  let mut size = 0
  let mut seen = -1
  sc.effect(() => {
    let n = count.get()
    let own = value()
    let y = scroll.offset().1
    let still = scroll.at_rest() && !dragging.get()
    let laid_out = scroll.viewport().1 > 0.0 &&
      scroll.content().1 >= offset_of(n * turns() + side * 2) - 1.0
    graph.untrack(() => {
      if n <= 0 {
        // Emptying it took it back to the top, so the same rows start afresh.
        size = 0
        turned = false
        return
      }
      guard laid_out else { return }
      let home = turns() / 2 * n
      if heard != scroll.user_scrolls() {
        heard = scroll.user_scrolls()
        turned = true
      }
      if n != size {
        size = n
        seen = own
        // What the caller has is gone: it is told the enabled row that is nearest, if there is one.
        turned = own != (column.value)()
        aim = if turned { nearest_row(own, n, usable) } else { own }
        if aim < 0 {
          turned = false
          aim = own
        }
        middle.set_if_changed(home + aim) |> ignore
        turn_to(home + aim, false)
        if turned {
          report.start(0)
        }
        return
      }
      if own != seen {
        seen = own
        if own != aim {
          go(own)
        } else {
          turned = false
        }
      }
      if stale is Some(old) && old == y && still {
        return
      }
      stale = None
      let near = (y / row_h).round().to_int()
      middle.set_if_changed(near) |> ignore
      guard still else { return }
      let row = if turned {
        nearest_row(near, n * turns(), row => row % n == own || usable(row % n))
      } else {
        row_of(own)
      }
      guard row >= 0 else { return }
      aim = row % n
      if (y - offset_of(row)).abs() > 0.5 {
        turn_to(row, true)
        return
      }
      // Back to the middle turn, where the same rows show at the same place.
      turn_to(home + aim, false)
      if aim != own {
        report.start(0)
      }
    })
  })
  let move_to = (index : Int32) => {
    if index >= 0 && enabled() {
      go(index)
      choose(index)
      follow()
    }
  }
  // Steps count from where the wheel is going, so that a held key does not wait for it.
  let step = (by : Int32) => {
    let n = count.peek()
    let from = if aim >= 0 { aim } else { graph.untrack(value) }
    let way = if by < 0 { -1 } else { 1 }
    let far = from + by
    let first = if column.wrap {
      (far % n + n) % n
    } else {
      far.clamp(min=0, max=n - 1)
    }
    // Past disabled rows onwards, and else back to the last one before them.
    for i in 0..<n {
      let at = first + i * way
      let at = if column.wrap { (at % n + n) % n } else { at }
      if at < 0 || at >= n {
        break
      }
      if usable(at) {
        move_to(at)
        return
      }
    }
    for at = first; at != from && at >= 0 && at < n; at = at - way {
      if usable(at) {
        move_to(at)
        return
      }
    }
  }
  press.val = row => {
    if count.peek() > 0 && usable(row % count.peek()) {
      let index = row % count.peek()
      turned = false
      aim = index
      turn_to(row, true)
      choose(index)
      follow()
    }
  }
  sc.on_cleanup(() => press.val = _ => ())
  let mut from = 0.0
  self.driver.on_drag(node, event => {
    match event.phase {
      Down => from = graph.untrack(() => scroll.offset().1)
      Move =>
        if dragging.peek() || (event.y - event.start_y).abs() > 4.0 {
          self.driver.claim_drag() |> ignore
          turned = true
          dragging.set_if_changed(true) |> ignore
          scroll.set_offset(0.0, from - (event.y - event.start_y).to_double())
        }
      Up | Cancel => dragging.set_if_changed(false) |> ignore
    }
  })
  |> ignore
  self.driver.on_keys(
    node,
    () => {
      guard enabled() && count.get() > 0 else { return [] }
      let chord = (code : UInt32) => @engine.chord_key(0U, code)
      let n = count.get()
      [
        (chord(@engine.vk_up), () => step(-1)),
        (chord(@engine.vk_down), () => step(1)),
        (chord(@engine.vk_page_up), () => step(-(side * 2 + 1))),
        (chord(@engine.vk_page_down), () => step(side * 2 + 1)),
        (chord(@engine.vk_home), () => move_to(nearest_row(0, n, usable))),
        (chord(@engine.vk_end), () => move_to(nearest_row(n - 1, n, usable))),
        (chord(@engine.vk_left), () => beside(-1)),
        (chord(@engine.vk_right), () => beside(1)),
      ]
    },
    repeat=arrow_repeats,
  )
  |> ignore
  node
}

///|
/// One row; `index` is `-1` for the blank ones that let the first and the last reach the middle.
fn Ui::wheel_row(
  self : Ui,
  sc : @signal.Scope,
  row : @signal.NodeHandle,
  column : WheelColumn,
  index : () -> Int32,
  in_middle : () -> Bool,
  value : () -> Int32,
  enabled : () -> Bool,
  on_press : () -> Unit,
) -> Unit {
  let off = () => !enabled() || index() < 0 || (column.disabled)(index())
  let text = () => if index() < 0 { "" } else { (column.text)(index()) }
  let line = self.add_box(sc, row, 0UL, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    justify_content: Center,
    flex_grow: 1.0,
  })
  let face = self.add_text(sc, line, 0UL, text, size=m => m.font_size_pt, color=p => {
    if off() {
      p.text_disabled
    } else if in_middle() {
      p.text_primary
    } else {
      p.text_muted
    }
  })
  self.driver.set_ax_hidden(face, true) |> ignore
  row.bind_control_flags(() => control_flags(!off(), 0U, focusable=false))
  self.driver.on_action(row, () => if !off() { on_press() }) |> ignore
  sc.effect(() => {
    let blank = index() < 0
    self.driver.set_ax_hidden(row, blank) |> ignore
    if !blank {
      self.driver.set_ax_role(
        row,
        // A wheel that goes round shows a short list more than once.
        Some(
          ListOption(
            value() == index() && (in_middle() || !column.wrap),
            in_middle(),
          ),
        ),
      )
      |> ignore
      self.driver.set_ax_label(row, text()) |> ignore
    }
  })
}
