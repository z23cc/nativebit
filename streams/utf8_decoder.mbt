///|
#derive(Eq, Debug)
pub suberror Utf8Error {
  ChunkTooLarge
  InvalidUtf8
  IncompleteUtf8
}

///|
/// A strict UTF-8 decoder with storage for at most three carried bytes.
pub struct Utf8Decoder {
  priv max_chunk_bytes : Int32
  priv mut tail : Bytes
}

///|
pub fn Utf8Decoder::new(max_chunk_bytes : Int32) -> Utf8Decoder {
  { max_chunk_bytes: max_chunk_bytes.max(0), tail: b"", }
}

///|
/// Locate the start of a legal but incomplete scalar at the end.
fn complete_length(bytes : Bytes) -> Int32 {
  let length = bytes.length()
  let mut start = length - 1
  while start >= 0 && length - start < 3 && bytes[start] is (0x80..<=0xBF) {
    start -= 1
  }
  if start < 0 {
    return length
  }
  match bytes[start:] {
    [0xC2..<=0xF4]
    | [0xE0, 0xA0..<=0xBF]
    | [0xE1..<=0xEC | 0xEE..<=0xEF, 0x80..<=0xBF]
    | [0xED, 0x80..<=0x9F]
    | [0xF0, 0x90..<=0xBF]
    | [0xF1..<=0xF3, 0x80..<=0xBF]
    | [0xF4, 0x80..<=0x8F]
    | [0xF0, 0x90..<=0xBF, 0x80..<=0xBF]
    | [0xF1..<=0xF3, 0x80..<=0xBF, 0x80..<=0xBF]
    | [0xF4, 0x80..<=0x8F, 0x80..<=0xBF] => start
    _ => length
  }
}

///|
/// Returns complete text and preserves incomplete trailing bytes for the
/// next push. Rejected pushes leave the decoder unchanged.
pub fn Utf8Decoder::push(
  self : Utf8Decoder,
  chunk : Bytes,
) -> String raise Utf8Error {
  guard chunk.length() <= self.max_chunk_bytes &&
    chunk.length() <= 2_147_483_647 - self.tail.length() else {
    raise ChunkTooLarge
  }
  let bytes = if self.tail.is_empty() { chunk } else { self.tail + chunk }
  let end = complete_length(bytes)
  let text = @utf8.decode(bytes[:end], ignore_bom=true) catch {
    _ => raise InvalidUtf8
  }
  self.tail = bytes[end:].to_owned()
  text
}

///|
/// Check the end-of-stream boundary. A successful check leaves no pending
/// bytes. An incomplete scalar is an error.
pub fn Utf8Decoder::finish(self : Utf8Decoder) -> Unit raise Utf8Error {
  if !self.tail.is_empty() {
    raise IncompleteUtf8
  }
}
