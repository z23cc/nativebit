///|
/// Only the committed table is interactive. Partial matches belong to this
/// search, in immutable per-frame chunks, until all documents have been read.
priv struct SearchJob {
  query : String
  prefix : Array[Int32]
  doc : Int32
  line : Int32
  offset : Int32
  matched : Int32
  scanned : Int32
  total : Int32
  chunks : Array[Array[Int32]]
  hits : Int32
}

///|
/// Pure demand query. No work or result is enqueued across a state change.
pub fn frame_task(s : State) -> Msg? {
  if s.search is Some(_) {
    Some(AdvanceSearch)
  } else {
    None
  }
}

///|
fn start_search(s : State, query : String) -> State {
  guard s.batch is None else { return s }
  if query.is_empty() {
    return commit_rows({ ..s, query, }, Matches, s.current, [])
  }
  // KMP lets a slice stop even in the middle of a match on a very long
  // line. Use code units throughout, including across surrogate pairs.
  let prefix = Array::make(query.length(), 0)
  let mut matched = 0
  for i in 1..<query.length() {
    while matched > 0 && query[i] != query[matched] {
      matched = prefix[matched - 1]
    }
    if query[i] == query[matched] {
      matched += 1
    }
    prefix[i] = matched
  }
  let job : SearchJob = {
    query,
    prefix,
    doc: 0,
    line: 0,
    offset: 0,
    matched: 0,
    scanned: 0,
    total: s.docs.fold(init=0, (n, doc) => n + doc.lines.length()),
    chunks: [],
    hits: 0,
  }
  {
    ..s,
    search: Some(job),
    notice: "",
    copy_status: s.copy_status.clear_result(),
    menu: @base.MenuModel::closed(),
  }
}

///|
fn search_progress(s : State, job : SearchJob) -> Float {
  let length = s.docs[job.doc].lines[job.line].length().max(1)
  let part = Float::from_int(job.offset) / Float::from_int(length)
  (Float::from_int(job.scanned) + part) / Float::from_int(job.total)
}

///|
fn advance_search(s : State) -> State {
  guard s.search is Some(job) else { return s }
  let mut d = job.doc
  let mut line = job.line
  let mut offset = job.offset
  let mut matched = job.matched
  let mut scanned = job.scanned
  let found = []
  // Count failed prefix transitions too. A file full of empty lines needs
  // a separate row budget because those lines consume no comparisons.
  let mut remaining = 131_072
  while d < s.docs.length() && scanned - job.scanned < 4096 && remaining > 0 {
    let lines = s.docs[d].lines
    let text = lines[line]
    while offset < text.length() && remaining > 0 {
      remaining -= 1
      if text[offset] == job.query[matched] {
        offset += 1
        matched += 1
        if matched == job.query.length() {
          found.push(d * stride + line)
          break
        }
      } else if matched > 0 {
        matched = job.prefix[matched - 1]
      } else {
        offset += 1
      }
    }
    if offset < text.length() && matched < job.query.length() {
      break
    }
    scanned += 1
    matched = 0
    offset = 0
    line += 1
    if line == lines.length() {
      d += 1
      line = 0
    }
  }
  let hits = job.hits + found.length()
  if d == s.docs.length() {
    let rows = Array(capacity=hits)
    for chunk in job.chunks {
      rows.append(chunk)
    }
    rows.append(found)
    return commit_rows({ ..s, query: job.query, }, Matches, s.current, rows)
  }
  let chunks = if found.is_empty() { job.chunks } else { job.chunks + [found] }
  let search = Some({
    ..job,
    doc: d,
    line,
    offset,
    matched,
    scanned,
    hits,
    chunks,
  })
  { ..s, search, }
}
