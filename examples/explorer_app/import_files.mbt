///|
priv struct ImportBatch {
  count : Int32
  docs : Array[Document]
  queue : Array[(String, String)]
  offset : Int32
  start : Int32
  end : Int32
  chunks : Array[Array[String]]
  lines : Int32
}

///|
fn import_batch(
  count : Int32,
  docs : Array[Document],
  queue : Array[(String, String)],
) -> ImportBatch {
  { count, docs, queue, offset: 0, start: 0, end: 0, chunks: [], lines: 0, }
}

///|
fn ImportBatch::all_received(self : ImportBatch) -> Bool {
  self.docs.length() + self.queue.length() == self.count
}

///|
fn import_progress(batch : ImportBatch) -> Float {
  let fraction = if batch.queue.is_empty() {
    0.0F
  } else {
    Float::from_int(batch.offset) /
    Float::from_int(batch.queue[0].1.length().max(1))
  }
  (Float::from_int(batch.docs.length()) + fraction) /
  Float::from_int(batch.count)
}

///|
fn receive_file(
  s : State,
  ticket : Int32,
  name : String,
  text : String,
) -> State {
  guard ticket == s.ticket && s.batch is Some(batch) else { return s }
  guard batch.docs.length() + batch.queue.length() < batch.count else {
    return s
  }
  let queue = batch.queue + [(name, text)]
  let next = { ..s, batch: Some({ ..batch, queue, }), }
  if batch.queue.is_empty() && text.length() < 16384 {
    advance_import(next)
  } else {
    next
  }
}

///|
/// Scan raw UTF-16 offsets but materialize only whole lines. A cut in a
/// surrogate pair or CRLF does not end the line. Track the last non-CR
/// boundary so trimming a long run of CR never requires a second scan.
fn advance_import(s : State) -> State {
  guard s.batch is Some(b) && !b.queue.is_empty() else { return s }
  let (name, text) = b.queue[0]
  let mut start = b.start
  let mut end = b.end
  let mut offset = b.offset
  let limit = (offset + 65536).min(text.length())
  let chunk = []
  while offset < limit && chunk.length() < 4096 {
    let u = text[offset]
    offset += 1
    if u == '\n' {
      chunk.push(text.unsafe_substring(start~, end~))
      start = offset
      end = offset
    } else if u != '\r' {
      end = offset
    }
  }
  let lines = b.lines + chunk.length()
  if lines + 1 >= stride {
    return with_error(s, "Too many lines")
  }
  if offset < text.length() {
    let chunks = if chunk.is_empty() { b.chunks } else { b.chunks + [chunk] }
    return { ..s, batch: Some({ ..b, chunks, lines, offset, start, end, }), }
  }
  let all = Array(capacity=lines + 1)
  for part in b.chunks {
    all.append(part)
  }
  all.append(chunk)
  all.push(text.unsafe_substring(start~, end~))
  let docs = b.docs + [{ name, lines: all, }]
  if docs.length() == b.count {
    replace_docs(s, docs)
  } else {
    { ..s, batch: Some(import_batch(b.count, docs, b.queue[1:].to_owned())), }
  }
}
