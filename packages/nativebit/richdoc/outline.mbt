///|
/// A container around a block, as the block shows it.
#derive(Eq, Debug)
pub struct OutlineLevel {
  /// The container, an item with the marker of its head.
  level : Level
  /// Whether the block is the first one in it. An item draws its marker there.
  first : Bool
  /// The number of an item with `Ordered`, else 0.
  number : Int32
}

///|
/// The containers around the blocks from `from` to before `to`, one list for each block. It looks
/// at these blocks and at those back to the start of the list or quote the first of them is in.
fn Blocks::outline(
  self : Blocks,
  from : Int32,
  to : Int32,
) -> Array[Array[OutlineLevel]] {
  let from = from.max(0)
  let to = to.min(self.list.length())
  let out = []
  if from >= to {
    return out
  }
  let start = self.outline_start(from)
  let saved = self.outlines.get(start)
  let mut open = saved.unwrap_or([])
  for i in start..<to {
    open = self.next_levels(open, i, i == start && saved is None)
    // Callers own the returned arrays. Save a separate copy for the next read.
    if (i + 1) % 64 == 0 && !open.is_empty() {
      self.outlines[i + 1] = open.copy()
    }
    if i >= from {
      out.push(open)
    }
  }
  out
}

///|
/// The levels of block `i` where the block before it has `before`.
fn Blocks::next_levels(
  self : Blocks,
  before : Array[OutlineLevel],
  i : Int32,
  fresh : Bool,
) -> Array[OutlineLevel] {
  let block = self.list[i]
  let kept = if fresh { 0 } else { shared(self.list[i - 1], block) }
  let now = []
  for d, level in block.levels {
    if d < kept {
      now.push({ ..before[d], first: false, })
    } else {
      let number = match level {
        Item(_, Ordered(n)) =>
          match before.get(d) {
            Some({ level: Item(_, Ordered(m)), number, .. }) if d == kept &&
              n == m => number + 1
            _ => n
          }
        _ => 0
      }
      now.push({ level, first: true, number, })
    }
  }
  now
}

///|
/// Whether nothing before block `i` matters for its levels.
fn Blocks::is_fresh(self : Blocks, i : Int32) -> Bool {
  if i <= 0 {
    return true
  }
  let block = self.list[i]
  match block.levels.get(0) {
    None => true
    Some(level) =>
      shared(self.list[i - 1], block) == 0 &&
      !(level is Item(_, Ordered(_)) &&
      self.list[i - 1].levels.get(0) is Some(Item(_, _)))
  }
}

///|
/// Where the container of block `i` at depth `d` starts.
fn Blocks::head_of(self : Blocks, i : Int32, d : Int32) -> Int32 {
  let mut at = i
  while at > 0 && shared(self.list[at - 1], self.list[at]) > d {
    at -= 1
  }
  at
}

///|
/// The block after the container of block `i` at depth `d`.
fn Blocks::end_of(self : Blocks, i : Int32, d : Int32) -> Int32 {
  let mut at = i + 1
  while at < self.list.length() && shared(self.list[at - 1], self.list[at]) > d {
    at += 1
  }
  at
}

///|
/// The container of block `i` at depth `d`, an item with the marker of its head.
fn Blocks::level_of(self : Blocks, i : Int32, d : Int32) -> Level {
  self.list[self.head_of(i, d)].levels[d]
}

///|
fn Blocks::outline_start(self : Blocks, from : Int32) -> Int32 {
  let mut start = from
  while !self.is_fresh(start) && !self.outlines.contains(start) {
    start -= 1
  }
  start
}
