///|
fn without(
  levels : ReadOnlyArray[Level],
  depth : Int32,
) -> ReadOnlyArray[Level] {
  ReadOnlyArray::from_array([..levels[:depth], ..levels[depth + 1:]])
}

///|
/// The levels with another one at `depth`.
fn with_level(
  levels : ReadOnlyArray[Level],
  depth : Int32,
  level : Level,
) -> ReadOnlyArray[Level] {
  ReadOnlyArray::from_array([..levels[:depth], level, ..levels[depth + 1:]])
}

///|
/// The levels with one more, which those from `depth` on are in.
fn with_new_level(
  levels : ReadOnlyArray[Level],
  depth : Int32,
  level : Level,
) -> ReadOnlyArray[Level] {
  ReadOnlyArray::from_array([..levels[:depth], level, ..levels[depth:]])
}

///|
fn Level::list_kind(self : Level) -> ListKind? {
  match self {
    Quote(_) | Fold(_) => None
    Item(_, Bullet) => Some(Bullet)
    Item(_, Ordered(_)) => Some(Ordered)
    Item(_, Task(_)) => Some(Task)
  }
}

///|
/// An item like this one, for the block that comes after it.
fn Editor::next_item(self : Editor, level : Level) -> Level raise Stop {
  let marker = match level {
    Item(_, Task(_)) => Marker::Task(false)
    Item(_, marker) => marker
    Quote(_) | Fold(_) => Bullet
  }
  Item(self.fresh_id(), marker)
}

///|
/// Gives a block other levels or another kind. The text and the id have to be those it has.
fn Editor::remark(self : Editor, i : Int32, block : Block) -> Unit raise Stop {
  let old = self.blocks.list[i]
  let blocks : ReadOnlyArray[Block] = [block.mark()]
  if old.body.is_text() {
    self.edit(Before(old.id), At({ text: old.id, offset: 0, }), {
      ..no_slice,
      blocks,
    })
  } else {
    self.edit(Before(old.id), self.blocks.boundary(i + 1), {
      ..no_slice,
      blocks,
    })
  }
}

///|
fn Editor::set_levels(
  self : Editor,
  i : Int32,
  levels : ReadOnlyArray[Level],
) -> Unit raise Stop {
  self.remark(i, { ..self.blocks.list[i], levels, })
}

///|
/// Changes the levels of each block in the container of block `i` at `depth`.
fn Editor::change_levels(
  self : Editor,
  i : Int32,
  depth : Int32,
  f : (ReadOnlyArray[Level]) -> ReadOnlyArray[Level],
) -> Unit raise Stop {
  let from = self.blocks.head_of(i, depth)
  let to = self.blocks.end_of(i, depth)
  for j in from..<to {
    self.set_levels(j, f(self.blocks.list[j].levels))
  }
}

///|
/// Takes a container away from around its blocks.
fn Editor::drop_level(
  self : Editor,
  i : Int32,
  depth : Int32,
) -> Unit raise Stop {
  self.change_levels(i, depth, levels => without(levels, depth))
}

///|
/// Brings the blocks from `i` on that are in the container `old` at `depth` into `next`, or out of
/// it when that is `None`. They were in it with a block before them that has left it.
fn Editor::rehome(
  self : Editor,
  i : Int32,
  depth : Int32,
  old : Level,
  next : Level?,
) -> Unit raise Stop {
  let mut j = i
  while self.blocks.list.get(j) is Some(block) &&
        block.levels.get(depth) is Some(level) &&
        level.is_same(old) {
    self.set_levels(
      j,
      match next {
        Some(next) => with_level(block.levels, depth, next)
        None => without(block.levels, depth)
      },
    )
    j += 1
  }
}

///|
/// Makes the block the head of an item of its own, which the rest of its item goes with.
fn Editor::part_item(
  self : Editor,
  i : Int32,
  depth : Int32,
) -> Unit raise Stop {
  let old = self.blocks.list[i].levels[depth]
  self.rehome(
    i,
    depth,
    old,
    Some(self.next_item(self.blocks.level_of(i, depth))),
  )
}

///|
/// Takes the item of block `i` at `depth` out by one level. From an item in an item it becomes the
/// one after that, and what followed it in there is in it now. From a list on its own its blocks
/// are in no item any more.
///
/// The items beside it up to block `last` are to go out as well, so they do not go into it.
fn Editor::lift(
  self : Editor,
  i : Int32,
  depth : Int32,
  last~ : Int32 = -1,
) -> Unit raise Stop {
  let blocks = self.blocks
  if depth > 0 && blocks.list[i].levels[depth - 1] is Item(_, _) {
    let outer = blocks.list[i].levels[depth - 1]
    let item = blocks.level_of(i, depth)
    let end = blocks.end_of(i, depth)
    self.drop_from(i, depth, depth - 1)
    let next_too = end <= last &&
      blocks.list[end].item_depth() == Some(depth) &&
      blocks.list[end].levels[depth - 1].is_same(outer)
    if !next_too {
      self.rehome(end, depth - 1, outer, Some(item))
    }
  } else {
    self.drop_level(i, depth)
  }
}

///|
/// Takes the level at `at` from the blocks of the container at `depth`.
fn Editor::drop_from(
  self : Editor,
  i : Int32,
  depth : Int32,
  at : Int32,
) -> Unit raise Stop {
  self.change_levels(i, depth, levels => without(levels, at))
}

///|
/// The depth of the innermost item around a block.
fn Block::item_depth(self : Block) -> Int32? {
  let mut depth = self.levels.length() - 1
  while depth >= 0 {
    if self.levels[depth] is Item(_, _) {
      return Some(depth)
    }
    depth -= 1
  }
  None
}

///|
/// Calls `f` for the innermost item of each selected block, but once for an item, and not for the
/// items that are in it.
fn Editor::each_item(
  self : Editor,
  f : (Int32, Int32) -> Unit raise Stop,
) -> Unit raise Stop {
  let span = self.blocks.span(self.state.selection)
  let mut i = span.first
  while i <= span.last {
    if self.blocks.list[i].item_depth() is Some(depth) {
      let end = self.blocks.end_of(i, depth)
      f(i, depth)
      i = end
    } else {
      i += 1
    }
  }
}

///|
fn Editor::outdent(self : Editor) -> Unit raise Stop {
  let last = self.blocks.span(self.state.selection).last
  let mut done = 0UL
  self.each_item((i, depth) => {
    // What follows the last one may be in it by now.
    let id = self.blocks.list[i].levels[depth].id()
    if id != done {
      self.lift(i, depth, last~)
      done = id
    }
  })
}

///|
fn Editor::indent(self : Editor) -> Unit raise Stop {
  let blocks = self.blocks
  let span = blocks.span(self.state.selection)
  if span.first == span.last {
    let i = span.first
    let block = blocks.list[i]
    if block.body is Code(_, _) {
      raise Refused
    }
    // A block right after a list goes into its last item.
    let depth = block.levels.length()
    if block.item_depth() is None &&
      i > 0 &&
      shared(blocks.list[i - 1], block) == depth &&
      depth < max_levels &&
      blocks.list[i - 1].levels.get(depth) is Some(Item(_, _)) {
      let item = blocks.level_of(i - 1, depth)
      self.set_levels(i, with_new_level(block.levels, depth, item))
      return
    }
  }
  self.each_item((i, depth) => {
    let head = blocks.head_of(i, depth)
    guard head > 0 &&
      shared(blocks.list[head - 1], blocks.list[head]) == depth &&
      blocks.list[head - 1].levels.get(depth) is Some(Item(_, _)) else {
      return
    }
    for j in head..<blocks.end_of(i, depth) {
      if blocks.list[j].levels.length() >= max_levels {
        return
      }
    }
    // Not `level_of`, which walks over all that went into it before.
    let item = blocks.list[head - 1].levels[depth]
    self.change_levels(i, depth, levels => with_new_level(levels, depth, item))
  })
}

///|
fn Editor::toggle_list(self : Editor, kind : ListKind) -> Unit raise Stop {
  let blocks = self.blocks
  let span = blocks.span(self.state.selection)
  let own = (i : Int32) => {
    let depth = blocks.list[i].levels.length() - 1
    if depth >= 0 && blocks.list[i].levels[depth] is Item(_, _) {
      Some(depth)
    } else {
      None
    }
  }
  // The levels of the block as their heads have them, brought along instead of looked up for each.
  let mut heads : Array[Level] = []
  let mut all = true
  for i in span.first..<=span.last {
    let levels = blocks.list[i].levels
    heads = if i == span.first {
      Array::makei(levels.length(), depth => blocks.level_of(i, depth))
    } else {
      let kept = shared(blocks.list[i - 1], blocks.list[i])
      [..heads[:kept], ..levels[kept:]]
    }
    all = all && own(i) is Some(depth) && heads[depth].list_kind() == Some(kind)
  }
  let mut i = span.first
  while i <= span.last {
    match own(i) {
      Some(depth) => {
        let end = blocks.end_of(i, depth)
        if all {
          self.drop_level(i, depth)
        } else if blocks.level_of(i, depth).list_kind() != Some(kind) {
          let head = blocks.head_of(i, depth)
          let marker = self.marker_at(head, depth, kind)
          let item = Level::Item(blocks.list[i].levels[depth].id(), marker)
          self.change_levels(i, depth, levels => with_level(levels, depth, item))
        }
        i = end
      }
      None => {
        let levels = blocks.list[i].levels
        let depth = levels.length()
        if depth < max_levels {
          let item = Level::Item(
            self.fresh_id(),
            self.marker_at(i, depth, kind),
          )
          self.set_levels(i, with_new_level(levels, depth, item))
        }
        i += 1
      }
    }
  }
}

///|
/// The marker for an item of this kind that starts at block `i`. It counts on in the list before
/// it, and starts one at `number` else.
fn Editor::marker_at(
  self : Editor,
  i : Int32,
  depth : Int32,
  kind : ListKind,
  number~ : Int32 = 1,
) -> Marker {
  match kind {
    Bullet => Bullet
    Task => Task(false)
    Ordered =>
      if i > 0 &&
        self.blocks.list[i - 1].levels.get(depth) is Some(Item(_, _)) &&
        shared(self.blocks.list[i - 1], self.blocks.list[i]) >= depth &&
        self.blocks.level_of(i - 1, depth) is Item(_, Ordered(n)) {
        Ordered(n)
      } else {
        Ordered(number)
      }
  }
}

///|
/// How many containers the blocks of a span share, and the blocks from the first to after the last,
/// with the whole of each container that starts deeper.
fn Blocks::unit(self : Blocks, span : Span) -> (Int32, Int32, Int32) {
  let mut depth = self.list[span.first].levels.length()
  for i in (span.first + 1)..<=span.last {
    depth = depth.min(shared(self.list[i - 1], self.list[i]))
  }
  let from = if self.list[span.first].levels.length() > depth {
    self.head_of(span.first, depth)
  } else {
    span.first
  }
  let to = if self.list[span.last].levels.length() > depth {
    self.end_of(span.last, depth)
  } else {
    span.last + 1
  }
  (depth, from, to)
}

///|
fn Editor::toggle_quote(self : Editor) -> Unit raise Stop {
  let blocks = self.blocks
  let span = blocks.span(self.state.selection)
  let quote_depth = (i : Int32) => {
    let levels = blocks.list[i].levels
    let mut depth = levels.length() - 1
    while depth >= 0 && !(levels[depth] is Quote(_)) {
      depth -= 1
    }
    depth
  }
  let mut all = true
  for i in span.first..<=span.last {
    all = all && quote_depth(i) >= 0
  }
  if all {
    let mut i = span.first
    while i <= span.last {
      let depth = quote_depth(i)
      if blocks.list[i].levels.length() > depth + 1 {
        // The whole item, which would come apart else.
        let end = blocks.end_of(i, depth + 1)
        self.drop_from(i, depth + 1, depth)
        i = end
      } else {
        self.set_levels(i, without(blocks.list[i].levels, depth))
        i += 1
      }
    }
    return
  }
  let (depth, from, to) = blocks.unit(span)
  let quote = if from > 0 &&
    shared(blocks.list[from - 1], blocks.list[from]) >= depth &&
    blocks.list[from - 1].levels.get(depth) is Some(Quote(_) as quote) {
    quote
  } else {
    Quote(self.fresh_id())
  }
  self.wrap(depth, from, to, quote)
}

///|
/// Puts blocks that `Blocks::unit` gave into one more container.
fn Editor::wrap(
  self : Editor,
  depth : Int32,
  from : Int32,
  to : Int32,
  level : Level,
) -> Unit raise Stop {
  let { list, .. } = self.blocks
  for i in from..<to {
    if list[i].levels.length() >= max_levels {
      raise Refused
    }
  }
  for i in from..<to {
    self.set_levels(i, with_new_level(list[i].levels, depth, level))
  }
}

///|
/// Takes the innermost details with all of the selection apart, or makes it one.
fn Editor::toggle_details(self : Editor) -> Unit raise Stop {
  let span = self.blocks.span(self.state.selection)
  let (depth, from, to) = self.blocks.unit(span)
  for d = depth - 1; d >= 0; d = d - 1 {
    if self.blocks.list[from].levels[d] is Fold(_) {
      return self.drop_level(from, d)
    }
  }
  self.wrap(depth, from, to, Fold(self.fresh_id()))
}

///|
fn Editor::set_checked(
  self : Editor,
  id : UInt64,
  item : UInt64,
  done : Bool,
) -> Unit raise Stop {
  let blocks = self.blocks
  guard blocks.find(id) is Some(i) &&
    blocks.list[i].levels.search_by(level => level.id() == item) is Some(depth) &&
    blocks.level_of(i, depth) is Item(_, Task(_)) else {
    raise Refused
  }
  let level = Level::Item(item, Task(done))
  self.change_levels(i, depth, levels => with_level(levels, depth, level))
}

///|
/// What moves when the blocks of a span do, as `unit` gives it: the first block of an item or of
/// details takes them along, the outermost ones that it starts, with the quotes in that.
fn Blocks::moving(self : Blocks, span : Span) -> (Int32, Int32, Int32) {
  let (depth, from, to) = self.unit(span)
  for d in 0..<depth {
    if !(self.list[from].levels[d] is Quote(_)) && self.head_of(from, d) == from {
      return (d, from, to.max(self.end_of(from, d)))
    }
  }
  (depth, from, to)
}

///|
fn Editor::move_to(self : Editor, id : UInt64, gap : Gap) -> Unit raise Stop {
  let blocks = self.blocks
  let list = blocks.list
  guard blocks.find(id) is Some(i) &&
    blocks.place(gap) is Some({ block: at, offset: None, .. }) else {
    raise Refused
  }
  let (depth, from, to) = blocks.moving({ first: i, from: 0, last: i, to: 0, })
  guard at < from || at > to else { raise Refused }
  // It comes into the containers that go on over the gap, with its own in them.
  let around = if at > 0 && at < list.length() {
    let kept = shared(list[at - 1], list[at])
    list[at].levels[:kept].iter().collect()
  } else {
    []
  }
  let moved = []
  for block in list[from:to] {
    let levels = [..around, ..block.levels[depth:]]
    if levels.length() > max_levels {
      raise Refused
    }
    moved.push({ ..block, levels: ReadOnlyArray::from_array(levels), })
  }
  let (start, end, come) = if at < from {
    (at, to, [..moved, ..list[at:from]])
  } else {
    (from, at, [..list[to:at], ..moved])
  }
  self.edit(Before(list[start].id), blocks.boundary(end), {
    ..no_slice,
    blocks: ReadOnlyArray::from_array(come),
  })
}

///|
fn Editor::move_blocks(self : Editor, up : Bool) -> Unit raise Stop {
  let blocks = self.blocks
  let list = blocks.list
  let (depth, from, to) = blocks.moving(blocks.span(self.state.selection))
  // The neighbor in the same container, as large as it is.
  let (start, middle, end) = if up {
    guard from > 0 && shared(list[from - 1], list[from]) >= depth else {
      raise Refused
    }
    let start = if list[from - 1].levels.length() > depth {
      blocks.head_of(from - 1, depth)
    } else if list[from].levels.get(depth) is Some(Item(_, _)) &&
      depth > 0 &&
      list[from].levels[depth - 1] is Item(_, _) &&
      blocks.head_of(from - 1, depth - 1) == from - 1 {
      // An item is not to come before the text of the item it is in.
      raise Refused
    } else {
      from - 1
    }
    if depth > 0 &&
      list[from].levels[depth - 1] is Fold(_) &&
      blocks.head_of(start, depth - 1) == start {
      // The summary stays the first.
      raise Refused
    }
    (start, from, to)
  } else {
    guard to < list.length() && shared(list[to - 1], list[to]) >= depth else {
      raise Refused
    }
    let end = if list[to].levels.length() > depth {
      blocks.end_of(to, depth)
    } else {
      to + 1
    }
    (from, to, end)
  }
  let moved = [..list[middle:end], ..list[start:middle]]
  self.edit(Before(list[start].id), blocks.boundary(end), {
    ..no_slice,
    blocks: ReadOnlyArray::from_array(moved),
  })
}
