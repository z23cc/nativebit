///|
/// Generational integer handles.
///
/// A handle is one positive `Int32`: the slot index plus one in the low 20
/// bits and an 11-bit generation above it, so the sign bit is never set and
/// `0` is never a handle. Freeing a slot bumps its generation, which turns
/// every copy of the old integer stale before the slot can be reused — a late
/// call with it answers `ERR_STALE_HANDLE` instead of reaching whatever lives
/// there now.
let handle_index_bits : Int32 = 20

///|
let handle_index_mask : Int32 = 0xFFFFF

///|
let handle_gen_max : Int32 = 0x7FF

///|
priv struct HandleSlot[T] {
  mut gen : Int32
  mut value : T?
  /// The scope handle that owns this entry, or `0` for host-owned entries.
  mut owner : Int32
}

///|
priv struct HandleTable[T] {
  slots : Array[HandleSlot[T]]
  free : Array[Int32]
  mut live : Int32
}

///|
fn[T] HandleTable::new() -> HandleTable[T] {
  { slots: [], free: [], live: 0, }
}

///|
fn encode_handle(index : Int32, gen : Int32) -> Int32 {
  (gen << handle_index_bits) | (index + 1)
}

///|
/// Allocates an entry and returns its handle, or `ERR_INVALID_ARG` when the
/// index space is exhausted.
fn[T] HandleTable::alloc(
  self : HandleTable[T],
  value : T,
  owner : Int32,
) -> Int32 {
  let index = match self.free.pop() {
    Some(i) => i
    None => {
      if self.slots.length() >= handle_index_mask {
        return ERR_INVALID_ARG
      }
      self.slots.push({ gen: 1, value: None, owner: 0, })
      self.slots.length() - 1
    }
  }
  let slot = self.slots[index]
  slot.value = Some(value)
  slot.owner = owner
  self.live = self.live + 1
  encode_handle(index, slot.gen)
}

///|
fn[T] HandleTable::index_of(self : HandleTable[T], h : Int32) -> Int32? {
  if h <= 0 {
    return None
  }
  let index = (h & handle_index_mask) - 1
  let gen = h >> handle_index_bits
  if index < 0 || index >= self.slots.length() {
    return None
  }
  let slot = self.slots[index]
  if slot.gen != gen || slot.value is None {
    return None
  }
  Some(index)
}

///|
fn[T] HandleTable::get(self : HandleTable[T], h : Int32) -> T? {
  match self.index_of(h) {
    Some(i) => self.slots[i].value
    None => None
  }
}

///|
fn[T] HandleTable::owner(self : HandleTable[T], h : Int32) -> Int32 {
  match self.index_of(h) {
    Some(i) => self.slots[i].owner
    None => -1
  }
}

///|
fn[T] HandleTable::is_live(self : HandleTable[T], h : Int32) -> Bool {
  self.index_of(h) is Some(_)
}

///|
/// Calls `f` with the handle of every occupied slot, in ascending index
/// order.
fn[T] HandleTable::each_live(
  self : HandleTable[T],
  f : (Int32) -> Unit,
) -> Unit {
  for i, slot in self.slots {
    if slot.value is Some(_) {
      f(encode_handle(i, slot.gen))
    }
  }
}

///|
/// The handle of the first occupied slot, in ascending index order, whose
/// value satisfies `pred`.
fn[T] HandleTable::find_live(
  self : HandleTable[T],
  pred : (T) -> Bool,
) -> Int32? {
  for i, slot in self.slots {
    if slot.value is Some(v) && pred(v) {
      return Some(encode_handle(i, slot.gen))
    }
  }
  None
}

///|
/// Invalidates `h` without releasing the slot: the generation moves on, so
/// the integer is stale from here, but the slot is not reusable until
/// `release`. This is step 1 of the dispose order.
fn[T] HandleTable::invalidate(self : HandleTable[T], h : Int32) -> T? {
  guard self.index_of(h) is Some(i) else { return None }
  let slot = self.slots[i]
  let v = slot.value
  // Past the last generation the slot is retired instead of wrapping: a
  // wrapped generation would revive integers handed out 2,047 uses ago.
  // `handle_gen_retired` never matches a decoded handle.
  slot.gen = slot.gen + 1
  v
}

///|
let handle_gen_retired : Int32 = handle_gen_max + 1

///|
/// Clears an invalidated slot and puts it back on the free list (step 4),
/// unless its generations are used up.
fn[T] HandleTable::release_index(self : HandleTable[T], index : Int32) -> Unit {
  let slot = self.slots[index]
  if slot.value is None {
    return
  }
  slot.value = None
  slot.owner = 0
  if slot.gen < handle_gen_retired {
    self.free.push(index)
  }
  self.live = self.live - 1
}

///|
fn handle_index(h : Int32) -> Int32 {
  (h & handle_index_mask) - 1
}
