///|
/// The place of a thread: under line `line` of a side of a file. `key` names the thread and is
/// unique. While it stays the same, so does the widget, wherever the thread moves. Several
/// threads under one line stand in the order of the list.
#derive(Eq)
pub(all) struct DiffComment {
  key : UInt64
  path : String
  side : DiffSide
  line : Int32
}

///|
/// Where a thread is now. `row` is its first row, -1 while its line is folded away. `line_row` is
/// the row of its line, or of the fold bar or file title that hides it, and -1 without a line.
priv struct CommentSpot {
  comment : DiffComment
  row : Int32
  line_row : Int32
}

///|
priv struct DiffComments {
  list : () -> Array[DiffComment]
  spots : @signal.Signal[Array[CommentSpot]]
  // The rows that a thread takes. It is not known before the thread was in view once.
  rows : Map[UInt64, Int32]
  mut current : UInt64?
  // The thread on its way into view, whether it gets the focus, and what had it when asked for.
  mut goal : (UInt64, Bool, @engine.StableId)?
}

///|
let unseen_comment_rows : Int32 = 4

///|
// Each side advances in line order, even when the two sides are interleaved.
// Keep the section rank to break ties on a shared row.
priv struct PendingComments {
  before : Array[(Int32, DiffComment)]
  after : Array[(Int32, DiffComment)]
}

///|
fn PendingComments::PendingComments(
  list : Array[DiffComment],
) -> PendingComments {
  let pending : PendingComments = { before: [], after: [], }
  for rank, c in list {
    let side = if c.side is Before { pending.before } else { pending.after }
    side.push((rank, c))
  }
  for side in [pending.before, pending.after] {
    side.sort_by_key(pair => (-pair.1.line, -pair.0))
  }
  pending
}

///|
fn PendingComments::comments_in(
  self : PendingComments,
  s : Section,
  a : Int32,
  b : Int32,
  n : Int32,
) -> Array[(Int32, DiffComment)] {
  let out = []
  let take = (side : Array[(Int32, DiffComment)], start : Int32) => {
    if start >= 0 {
      while side.last() is Some((rank, c)) {
        let i = c.line - 1 - s.at(c.side) - start
        if i >= n {
          break
        }
        side.pop() |> ignore
        out.push((i, rank, c))
      }
    }
  }
  take(self.before, a)
  take(self.after, b)
  out.sort_by_key(at => (at.0, at.1))
  out.map(at => (at.0, at.2))
}

///|
/// Where a thread comes among those of a closed file: by its place in the new text.
fn Section::order(self : Section, c : DiffComment) -> Int32 {
  let old = c.line - 1 - self.at(c.side)
  guard c.side is Before else { return old }
  let hunks = self.model.hunks
  let mut lo = 0
  let mut hi = hunks.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    if hunks[mid].old_start <= old {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  guard lo > 0 else { return old }
  let h = hunks[lo - 1]
  if old < h.old_end {
    h.new_start
  } else {
    h.new_end + old - h.old_end
  }
}

///|
/// Threads that the control in the next row hides.
fn DiffRows::hide_comments(
  self : DiffRows,
  comments : Array[DiffComment],
) -> String {
  for comment in comments {
    self.spots.push({ comment, row: -1, line_row: self.left.height, })
  }
  match comments.length() {
    0 => ""
    n =>
      "   " +
      (self.tr)(Comments(n), if n == 1 { "1 comment" } else { "\{n} comments" })
  }
}

///|
/// Leaves rows free for the threads under the line in `line_row`. Both panes leave as many, so
/// that the lines below stay beside each other.
fn DiffRows::place_comments(
  self : DiffRows,
  comments : Array[DiffComment],
  line_row : Int32,
) -> Unit {
  let start = self.left.height
  let mut left = 0
  let mut right = 0
  for comment in comments {
    let rows = self.state.comments.rows.get_or_default(
      comment.key,
      unseen_comment_rows,
    )
    if self.right is Some(_) && comment.side is After {
      self.spots.push({ comment, row: start + right, line_row, })
      right += rows
    } else {
      self.spots.push({ comment, row: start + left, line_row, })
      left += rows
    }
  }
  if left + right > 0 {
    self.left.leave_free(left.max(right))
    if self.right is Some(r) {
      r.leave_free(left.max(right))
    }
  }
}

///|
/// Opens the file and as much of the fold as it takes to see a line with two lines around it.
fn DiffState::open_line(
  self : DiffState,
  s : Section,
  side : DiffSide,
  number : Int32,
) -> Unit {
  for file in self.files.peek() {
    if file.sections.iter().any(at => at.base == s.base) {
      self.collapsed[file.path] = false
    }
  }
  guard s.header.is_empty() else { return }
  let hunks = s.model.hunks
  let last = hunks.length()
  let start = (h : @diff.Hunk) => {
    if side is Before {
      h.old_start
    } else {
      h.new_start
    }
  }
  let end = (h : @diff.Hunk) => {
    if side is Before {
      h.old_end
    } else {
      h.new_end
    }
  }
  for i in 0..<=last {
    let from = if i == 0 { 0 } else { end(hunks[i - 1]) }
    let to = if i == last { s.text(side).length() } else { start(hunks[i]) }
    let at = number - 1 - s.at(side)
    if at >= from && at < to {
      let (x, y) = self.gaps.get_or_default(i, (0, 0))
      let above = at - from - (if i == 0 { 0 } else { self.context }) - x
      let below = to - 1 - at - (if i == last { 0 } else { self.context }) - y
      if above >= 0 && below >= 0 {
        self.gaps[i] = if above <= below {
          (x + above + 3, y)
        } else {
          (x, y + below + 3)
        }
      }
      return
    }
  }
}

///|
/// Unfolds the line of a thread, and scrolls to it unless it is in view with the thread. With
/// `focus` the first control in the thread gets the keyboard, as for one that was just opened.
/// False without a thread of this key or without its line.
pub fn DiffView::go_to_comment(
  self : DiffView,
  key : UInt64,
  focus~ : Bool = false,
) -> Bool {
  let state = self.state
  // The list and not the rows: the app may have added the thread just now.
  let list = self.left.list.owner().graph().untrack(state.comments.list)
  guard list.iter().find_first(c => c.key == key) is Some(c) &&
    state.section_of(c.path, c.side, c.line) is Some(s) else {
    return false
  }
  state.open_line(s, c.side, c.line)
  state.target = None
  state.comments.current = Some(key)
  let from = self.left.list.node().scene().focused_id()
  state.comments.goal = Some((key, focus, from))
  // A scroll before this one is not a reason to drop it.
  state.y = self.left.y()
  state.refresh()
  true
}

///|
fn DiffView::step_comment(self : DiffView, delta : Int32) -> Unit {
  let comments = self.state.comments
  let keys = comments.spots
    .peek()
    .filter(s => s.line_row >= 0)
    .map(s => s.comment.key)
  let n = keys.length()
  guard n > 0 else { return }
  let at = match comments.current.bind(k => keys.search(k)) {
    Some(i) => (i + delta + n) % n
    None => if delta > 0 { 0 } else { n - 1 }
  }
  self.go_to_comment(keys[at]) |> ignore
}

///|
pub fn DiffView::next_comment(self : DiffView) -> Unit {
  self.step_comment(1)
}

///|
pub fn DiffView::previous_comment(self : DiffView) -> Unit {
  self.step_comment(-1)
}

///|
/// The threads whose line the texts do not have; a reactive read. The view shows them nowhere.
pub fn DiffView::lost_comments(self : DiffView) -> Array[UInt64] {
  self.state.comments.spots
  .get()
  .filter(s => s.line_row < 0)
  .map(s => s.comment.key)
}

///|
/// The widgets of the threads, over the rows left free for them. They are no children of the rows:
/// a row goes when it leaves the window or its content moves, and a draft, its caret and its focus
/// must not. One layer for both panes keeps them when the layout changes, too. A widget is made
/// when its row first comes near and lasts until the app takes the thread from its list.
fn Ui::comment_layer(
  self : Ui,
  sc : @signal.Scope,
  root : @signal.NodeHandle,
  view : DiffView,
  height : Double,
  width : (DiffSide) -> (Float, Float),
  build : (@signal.Scope, @signal.NodeHandle, UInt64) -> Unit,
) -> Unit {
  let state = view.state
  let { spots, rows, .. } = state.comments
  let row_h = view.left.row_h_pt
  let scene = root.scene()
  // Without a size of its own it takes no press and no wheel from the code.
  let layer = self.surface(sc, root, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(0.0)).with_h(Pt(0.0)),
    direction: Column,
    flex_shrink: 0.0,
  })
  // The box of a thread, whether the focus is in it, and whether it has the rows it needs.
  let boxes : Map[UInt64, (@signal.NodeHandle, () -> Bool, () -> Bool)] = Map([])
  let need = (h : Float) => (h.to_double() / row_h - 0.01).ceil().to_int()
  let end = (s : CommentSpot) => {
    s.row + rows.get_or_default(s.comment.key, unseen_comment_rows)
  }
  let near = (s : CommentSpot, y : Double) => {
    s.row >= 0 &&
    s.row.to_double() * row_h < y + 2.0 * height &&
    end(s).to_double() * row_h > y - height
  }
  let mounted = sc.memo(() => {
    let y = view.left.scroll.offset().1
    spots
    .get()
    .filter(s => boxes.contains(s.comment.key) || near(s, y))
    .map(s => s.comment.key)
  })
  let spot = (key : UInt64) => {
    spots.get().iter().find_first(s => s.comment.key == key)
  }
  @signal.for_each_in(sc, layer, () => mounted.get(), (child, key) => {
    let outer = self.new_box(child, self.next_key())
    let at = child.memo(() => {
      width(spot(key).map_or(DiffSide::Before, s => s.comment.side))
    })
    outer.bind_layout(() => {
      ..@engine.LayoutStyle::default().with_w(Pt(at.get().1)),
      direction: Column,
      flex_shrink: 0.0,
    })
    outer.bind_paint(() => {
      Some({
        ..@engine.PaintStyle::default(),
        bg: self.palette.get().bg_surface,
      })
    })
    let hidden = child.memo(() => spot(key).map_or(true, s => s.row < 0))
    child.effect(() => self.driver.set_hidden(outer, hidden.get()) |> ignore)
    self.driver.set_ax_role(outer, Some(Group)) |> ignore
    self.bind_ax_label(child, outer, () => {
      guard spot(key) is Some({ comment: { path, side, line, .. }, .. }) else {
        return ""
      }
      let side = if side is Before {
        self.word(Before, "Before")
      } else {
        self.word(After, "After")
      }
      self.word(Comment, "Comment") + " \{path} \{side} \{line}"
    })
    // The box around the card is placed and stretched to whole rows; this one has its own height.
    let inner = self.surface(child, outer, layout={
      ..@engine.LayoutStyle::default(),
      direction: Column,
      flex_shrink: 0.0,
      pad_l: 8.0,
      pad_r: 8.0,
      pad_t: 4.0,
      pad_b: 4.0,
    })
    let card = self.surface(child, inner, layout={
      ..@engine.LayoutStyle::default(),
      direction: Column,
      flex_shrink: 0.0,
      gap: 6.0,
      pad_l: 10.0,
      pad_r: 10.0,
      pad_t: 8.0,
      pad_b: 8.0,
      border_width: 1.0,
    })
    card.bind_paint(() => {
      let p = self.palette.get()
      Some({
        ..@engine.PaintStyle::default(),
        bg: p.bg_elevated,
        border_color: p.border,
        radius: @nb.Corners::all(6.0),
      })
    })
    build(child, card, key)
    let size = self.driver.watch_layout(inner)
    let taken = child.memo(() => need(size().h))
    child.effect(() => {
      let n = taken.get()
      if n > 0 && !hidden.get() && rows.get(key) != Some(n) {
        rows[key] = n
        state.refresh()
      }
    })
    boxes[key] = (
      outer,
      self.driver.watch_focus(outer),
      () => {
        scene
        .layout_rect(inner.id())
        .map_or(false, r => rows.get(key) == Some(need(r.h)))
      },
    )
    child.on_cleanup(() => {
      boxes.remove(key)
      rows.remove(key)
    })
    outer
  })
  let place = () => {
    let y = view.left.y()
    guard scene.layout_rect(layer.id()) is Some(origin) else { return }
    for s in spots.peek() {
      let key = s.comment.key
      guard s.row >= 0 &&
        boxes.get(key) is Some((outer, _, _)) &&
        scene.layout_rect(outer.id()) is Some(own) else {
        continue
      }
      let (x, w) = width(s.comment.side)
      let at = {
        ..own,
        x: x - origin.x,
        y: Float::from_double(s.row.to_double() * row_h - y) - origin.y,
        w,
        h: Float::from_double((end(s) - s.row).to_double() * row_h),
      }
      if at != own {
        scene.set_layout_rect(outer.id(), at)
      }
    }
  }
  // The one place that keeps something in sight: the thread that was asked for, until it and all
  // around it have their height, and otherwise what has the focus in a thread. It is looked at
  // again when it is elsewhere in the view for another reason than a scroll of the user, who is
  // left alone and drops the thread that was asked for.
  let mut last = (@engine.StableId::invalid(), @nb.Rect::zero())
  let look = () => {
    let all = state.comments
    place()
    guard scene.abs_rect(root.id()) is Some(port) else { return }
    let limit = scene.scroll_limits(view.left.list.id()).1
    let y = view.left.y()
    // A list that got shorter pulls its end down, which is no scroll.
    let by_user = if y < state.y && y == limit { 0.0 } else { y - state.y }
    state.y = y
    let held = scene.focused_id()
    // A focus that only went away, with a control that its press disabled, went to nothing else.
    if by_user != 0.0 ||
      (all.goal is Some((_, _, from)) && held.is_present() && held != from) {
      all.goal = None
    }
    let show = (r : @nb.Rect, top : Bool) => {
      let above = r.y - port.y
      let below = r.y + r.h - port.y - port.h
      let by = if above < 0.0 || r.h > port.h || (top && below > 0.0) {
        above
      } else {
        below.max(0.0)
      }
      if by != 0.0 {
        view.move_to((view.left.y() + by.to_double()).max(0.0))
        place()
      }
    }
    if all.goal is Some((key, focus, _)) &&
      spots.peek().iter().find_first(s => s.comment.key == key) is Some(s) &&
      s.row >= 0 {
      // With its line, unless too much is between them.
      let start = if (end(s) - s.line_row).to_double() * row_h <= height {
        s.line_row
      } else {
        s.row
      }
      show(
        {
          ..port,
          y: port.y + Float::from_double(start.to_double() * row_h - y),
          h: Float::from_double((end(s) - start).to_double() * row_h),
        },
        true,
      )
      if focus &&
        boxes.get(key) is Some((outer, _, _)) &&
        focusable_in(scene, outer.id()).get(0) is Some(first) &&
        self.driver.focus_id(first) {
        all.goal = None
      }
      let y = view.left.y()
      if spots
        .peek()
        .iter()
        .all(s => {
          !near(s, y) || boxes.get(s.comment.key).map_or(false, b => (b.2)())
        }) {
        all.goal = None
      }
    }
    let id = scene.focused_id()
    let at = () => {
      for _, box in boxes {
        if (box.1)() &&
          scene.abs_rect(box.0.id()) is Some(card) &&
          scene.abs_rect(id) is Some(one) {
          return if card.h <= port.h {
            card
          } else if one.h > port.h &&
            self.driver.ime_caret_rect() is Some((_, caret)) &&
            scene.accepted_node(id) is Some(shown) {
            let caret = shown.map.group().unmap_rect(caret)
            { ..caret, y: one.y + caret.y - shown.rect_in(shown.map).y, }
          } else {
            one
          }
        }
      }
      @nb.Rect::zero()
    }
    let now = at()
    if id != last.0 ||
      (now.y - last.1.y + Float::from_double(by_user)).abs() > 0.5 ||
      now.h != last.1.h {
      if now.h > 0.0 {
        show(now, false)
      }
    }
    last = (id, at())
  }
  let looking = () => {
    let y = view.left.y()
    sc.graph().untrack(look)
    Float::from_double(view.left.y() - y)
  }
  self.driver.on_layout(layer, _ => looking() != 0.0) |> ignore
  // Where a caret went is known only after the frame that shows it.
  self.driver.on_reveal(root, r => { ..r, y: r.y - looking(), }) |> ignore
  self.driver.on_press_outside(layer, () => {
    state.comments.goal = None
    false
  })
  |> ignore
}
