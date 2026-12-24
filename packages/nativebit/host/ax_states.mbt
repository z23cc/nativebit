///|
#derive(Eq, Debug)
pub(all) enum AxCurrent {
  Page
  Step
  Date
  True
}

///|
#derive(Eq, Debug)
pub(all) enum AxCheck {
  Off
  On
  Mixed
}

///|
#derive(Eq, Debug)
pub(all) enum AxSort {
  Unsorted
  Ascending
  Descending
}

///|
#derive(Eq, Debug)
pub struct AxPosition {
  index : Int32
  size : Int32
}

///|
pub fn AxPosition::new(index : Int32, size : Int32) -> AxPosition? {
  if index > 0 && index <= size {
    Some({ index, size, })
  } else {
    None
  }
}

///|
#derive(Eq, Debug)
pub struct AxCell {
  row : Int32
  column : Int32
  rows : Int32
  columns : Int32
}

///|
pub fn AxCell::new(
  row : Int32,
  column : Int32,
  rows~ : Int32 = 1,
  columns~ : Int32 = 1,
) -> AxCell? {
  if row > 0 && column > 0 && rows > 0 && columns > 0 {
    Some({ row, column, rows, columns, })
  } else {
    None
  }
}

///|
#derive(Eq, Debug)
pub struct AxRange {
  value : Double
  min : Double
  max : Double
  step : Double
  missing_bounds : Int32
}

///|
pub fn AxRange::new(
  value : Double,
  min : Double,
  max : Double,
  step : Double,
) -> AxRange? {
  if min <= value &&
    value <= max &&
    step > 0 &&
    !min.is_inf() &&
    !max.is_inf() &&
    !step.is_inf() {
    Some({ value, min, max, step, missing_bounds: 0, })
  } else {
    None
  }
}

///|
#derive(Eq, Debug)
pub(all) enum AxExtension {
  Empty
  Siblings(AxPosition?)
  Span(AxCell, AxSort?)
  Range(AxRange)
}

///|
pub fn ax_extension_size(role : UInt32) -> Int32 {
  match role {
    36U | AX_ROLE_ROW_HEADER | AX_ROLE_CELL => 8
    AX_ROLE_COLUMN_HEADER => 12
    AX_ROLE_SPIN_BUTTON => 32
    _ => 0
  }
}

///|
pub fn AxExtension::write(
  self : AxExtension,
  bytes : FixedArray[Byte],
  off : Int32,
) -> Int32 {
  match self {
    Empty => off
    Siblings(pos) => {
      if pos is Some(p) {
        nbax_write_i32_le(bytes, off, p.index)
        nbax_write_i32_le(bytes, off + 4, p.size)
      }
      off + 8
    }
    Span(c, sort) => {
      nbax_write_i32_le(bytes, off, c.rows)
      nbax_write_i32_le(bytes, off + 4, c.columns)
      if sort is Some(s) {
        nbax_write_i32_le(
          bytes,
          off + 8,
          match s {
            Unsorted => 0
            Ascending => 1
            Descending => 2
          },
        )
        off + 12
      } else {
        off + 8
      }
    }
    Range(r) => {
      nbax_write_u64_le(bytes, off, r.value.reinterpret_as_uint64())
      nbax_write_u64_le(bytes, off + 8, r.min.reinterpret_as_uint64())
      nbax_write_u64_le(bytes, off + 16, r.max.reinterpret_as_uint64())
      nbax_write_u64_le(bytes, off + 24, r.step.reinterpret_as_uint64())
      off + 32
    }
  }
}

///|
fn ax_read_extension(
  bytes : FixedArray[Byte],
  off : Int32,
  role : UInt32,
  row : Int32,
  col : Int32,
  parent : Int32,
  nodes : Array[DecodedNbaxNode],
) -> AxExtension? {
  match role {
    7U | 9U | 16U | 20U | AX_ROLE_MENU_CHECK | AX_ROLE_MENU_RADIO =>
      if (row == 0 && col == 0) || (row > 0 && row <= col) {
        Some(Empty)
      } else {
        None
      }
    36U => {
      let index = nbax_read_i32_le(bytes, off)
      let size = nbax_read_i32_le(bytes, off + 4)
      if index == 0 && size == 0 {
        return Some(Siblings(None))
      }
      guard AxPosition::new(index, size) is Some(p) else { return None }
      Some(Siblings(Some(p)))
    }
    AX_ROLE_GRID | AX_ROLE_TABLE =>
      if row >= 0 && col > 0 {
        Some(Empty)
      } else {
        None
      }
    AX_ROLE_TABLE_ROW
    | AX_ROLE_COLUMN_HEADER
    | AX_ROLE_ROW_HEADER
    | AX_ROLE_CELL => {
      guard parent >= 0 else { return None }
      let table = if role == AX_ROLE_TABLE_ROW {
        parent
      } else {
        guard nodes[parent].role is TableRow(_) &&
          nodes[parent].row_index == row else {
          return None
        }
        nodes[parent].parent_idx
      }
      guard table >= 0 && nodes[table].role is (Grid | Table) else {
        return None
      }
      let t = nodes[table]
      guard row > 0 && row <= t.row_index else { return None }
      if role == AX_ROLE_TABLE_ROW {
        return if col == 0 { Some(Empty) } else { None }
      }
      guard AxCell::new(
          row,
          col,
          rows=nbax_read_i32_le(bytes, off),
          columns=nbax_read_i32_le(bytes, off + 4),
        )
        is Some(c) else {
        return None
      }
      guard c.rows - 1 <= t.row_index - row &&
        c.columns - 1 <= t.row_count - col else {
        return None
      }
      let sort = if role == AX_ROLE_COLUMN_HEADER {
        match nbax_read_i32_le(bytes, off + 8) {
          0 => Some(Unsorted)
          1 => Some(Ascending)
          2 => Some(Descending)
          _ => return None
        }
      } else {
        None
      }
      Some(Span(c, sort))
    }
    AX_ROLE_SPIN_BUTTON => {
      let read = fn(i) {
        nbax_read_u64_le(bytes, off + i).reinterpret_as_double()
      }
      guard AxRange::new(read(0), read(8), read(16), read(24)) is Some(r) else {
        return None
      }
      guard col >= 0 && col <= 3 else { return None }
      Some(Range({ ..r, missing_bounds: col, }))
    }
    _ => Some(Empty)
  }
}

///|
pub fn AxCurrent::flags(self : AxCurrent) -> UInt32 {
  match self {
    Page => 0x4000U
    Step => 0x8000U
    Date => 0xC000U
    True => 0x10000U
  }
}

///|
pub fn AxRange::optional(
  value : Double,
  min : Double?,
  max : Double?,
  step : Double,
) -> AxRange? {
  let missing_bounds = (if min is None { 1 } else { 0 }) +
    (if max is None { 2 } else { 0 })
  AxRange::new(value, min.unwrap_or(value), max.unwrap_or(value), step).map(r => {
    ..r,
    missing_bounds,
  })
}
