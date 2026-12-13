///|
/// Merge runs into fresh blocks. Neither the visible order nor a previous
/// state's partially sorted rows can be mutated by the next frame.
priv struct SortJob {
  order : @base.DataGridSort
  width : Int32
  input : Array[Array[Int32]]
  output : Array[Array[Int32]]
  left : Int32
  right : Int32
}

///|
let sort_block = 4096

///|
fn sort_progress(job : SortJob, n : Int32) -> Float {
  let mut passes = 0
  let mut finished = 0
  for width = 1; width < n; width = width * 2 {
    passes += 1
    if width < job.width {
      finished += 1
    }
  }
  Float::from_int(finished * n + job.output.length() * sort_block) /
  Float::from_int(passes * n)
}

///|
fn commit_sort(
  s : State,
  order : @base.DataGridSort,
  rows : Array[Int32],
) -> State {
  let cursor = match s.grid.active_key {
    Some(k) => rows.search(k.to_int() - 1).unwrap_or(0)
    None => 0
  }
  let grid = { ..s.grid, sort: Some(order), }
  reveal({ ..s, sort: None, rows, grid, cursor, })
}

///|
fn start_sort(s : State, order : @base.DataGridSort) -> State {
  guard s.batch is None else { return s }
  let s = { ..s, search: None, notice: "", menu: @base.MenuModel::closed(), }
  if s.rows.length() <= 128 {
    let rows = s.rows.copy()
    rows.sort_by((a, b) => compare_rows(s, order, a, b))
    return commit_sort(s, order, rows)
  }
  let sort = Some({ order, width: 1, input: [], output: [], left: 0, right: 0, })
  { ..s, sort, }
}

///|
fn SortJob::row(self : SortJob, rows : Array[Int32], index : Int32) -> Int32 {
  if self.width == 1 {
    rows[index]
  } else {
    self.input[index / sort_block][index % sort_block]
  }
}

///|
fn advance_sort(s : State) -> State {
  guard s.sort is Some(job) else { return s }
  let n = s.rows.length()
  let span = 2 * job.width
  let start = job.output.length() * sort_block
  let end = (start + sort_block).min(n)
  let block = Array(capacity=end - start)
  let mut left = job.left
  let mut right = job.right
  let mut k = start
  while k < end {
    let base = k - k % span
    let middle = (base + job.width).min(n)
    let limit = (base + span).min(n)
    if k == base {
      left = base
      right = middle
    }
    // Keep both read heads if the current pair spans the block boundary.
    while k < limit && k < end {
      if right == limit ||
        (
          left < middle &&
          compare_rows(
            s,
            job.order,
            job.row(s.rows, left),
            job.row(s.rows, right),
          ) <=
          0
        ) {
        block.push(job.row(s.rows, left))
        left += 1
      } else {
        block.push(job.row(s.rows, right))
        right += 1
      }
      k += 1
    }
  }
  let output = job.output + [block]
  if end < n {
    return { ..s, sort: Some({ ..job, output, left, right, }), }
  }
  if span < n {
    return {
      ..s,
      sort: Some({
        ..job,
        width: span,
        input: output,
        output: [],
        left: 0,
        right: 0,
      }),
    }
  }
  let rows = Array(capacity=n)
  for part in output {
    rows.append(part)
  }
  commit_sort(s, job.order, rows)
}
