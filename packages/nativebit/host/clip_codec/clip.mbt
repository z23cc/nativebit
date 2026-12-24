///|
/// HTML as the clipboards of macOS and Windows hold it. What is read can be from any app, so nothing
/// in it is taken for true.

///|
/// The most bytes of HTML that a host copies out of the clipboard: enough for that of a paste in
/// UTF-8 and what is around it.
let max_html_bytes : Int32 = 6100000

///|
/// Positive byte counts denote PNG, negative counts a NUL-separated UTF-8 path list.
pub fn[A] read_data(
  read : (FixedArray[Byte], Int32, Int32) -> Int32,
  limit : Int32,
  png : (Bytes) -> A,
  files : (Array[String]) -> A,
) -> A? {
  let n = read([], 0, limit)
  guard limit > 0 && n != 0 && n >= -limit && n <= limit else { return None }
  let buf = FixedArray::make(n.abs(), b'\x00')
  guard read(buf, buf.length(), limit) == n else { return None }
  let bytes = Bytes::from_array(buf)
  if n > 0 {
    guard bytes.has_prefix(b"\x89PNG\r\n\x1a\n") else { return None }
    return Some(png(bytes))
  }
  let list = @utf8.decode(bytes) catch { _ => return None }
  let paths = list.split("\u{0}").map(p => p.to_owned()).to_array()
  guard !paths.any(p => p.is_empty()) else { return None }
  Some(files(paths))
}

///|
/// The UTF-16 text of the clipboard and the bytes of its HTML, from one call of the host, so that
/// they are of one version. Each call of `read(buffer, size, max_html_bytes)` says how many bytes it
/// has for both and fills the buffer when that has room for them, see `nb_host_clipboard_get_rich`.
/// What was read before does not count.
pub fn read_rich(
  read : (FixedArray[Byte], Int32, Int32) -> Int32,
) -> (BytesView, BytesView) {
  let mut buffer : FixedArray[Byte] = []
  for _ in 0..<4 {
    let size = read(buffer, buffer.length(), max_html_bytes)
    guard size >= 4 else { break }
    if size > buffer.length() {
      buffer = FixedArray::make(size, b'\x00')
    } else if Bytes::from_array(buffer[:size]) is [u32le(units), .. rest] {
      let text = units.reinterpret_as_int() * 2
      return (rest[:text], rest[text:])
    }
  }
  (b"", b"")
}

///|
/// HTML for `public.html`. A reader that is not told takes the bytes for Latin letters.
pub fn write_public_html(html : String) -> Bytes {
  @utf8.encode("<meta charset=\"utf-8\">\{html}")
}

///|
/// What `public.html` has. Bytes that are no UTF-8 become `U+FFFD`.
pub fn read_public_html(bytes : BytesView) -> String {
  @utf8.decode_lossy(bytes, ignore_bom=true)
}

///|
/// HTML in the `HTML Format` of Windows (`CF_HTML`): a header that says at which bytes of the whole
/// the page and the copied part of it are.
pub fn write_cf_html(html : String) -> Bytes {
  let before = "<html><body>\r\n<!--StartFragment-->"
  let after = "<!--EndFragment-->\r\n</body></html>"
  let html = @utf8.encode(html)
  let header = (start : Int32, from : Int32, to : Int32, end : Int32) => {
    let at = (n : Int32) => n.to_string().pad_start(10, '0')
    "Version:0.9\r\nStartHTML:\{at(start)}\r\nEndHTML:\{at(end)}\r\nStartFragment:\{at(from)}\r\nEndFragment:\{at(to)}\r\n"
  }
  let start = header(0, 0, 0, 0).length()
  let from = start + before.length()
  let to = from + html.length()
  let out = @utf8.encode(header(start, from, to, to + after.length()) + before)
  out + html + @utf8.encode(after)
}

///|
/// The copied part of a text in `HTML Format`. "" when its header does not say where that is, or
/// says something that is not so.
pub fn read_cf_html(bytes : BytesView) -> String {
  let mut from : Int32? = None
  let mut to : Int32? = None
  let mut at = 0
  // The header ends where the page starts.
  while at < bytes.length() && bytes[at] != b'<' {
    let start = at
    while at < bytes.length() && !(bytes[at] is (b'\r' | b'\n')) {
      at += 1
    }
    let line = bytes[start:at]
    if from is None {
      from = number_after(line, "StartFragment:")
    }
    if to is None {
      to = number_after(line, "EndFragment:")
    }
    while at < bytes.length() && bytes[at] is (b'\r' | b'\n') {
      at += 1
    }
  }
  guard bytes.length() >= 8 &&
    bytes[:8] == b"Version:"[:] &&
    from is Some(from) &&
    to is Some(to) &&
    at <= from &&
    from <= to &&
    to <= bytes.length() else {
    return ""
  }
  @utf8.decode(bytes[from:to]) catch {
    _ => ""
  }
}

///|
/// The number of a line of the header that starts with `name`.
fn number_after(line : BytesView, name : String) -> Int32? {
  let n = name.length()
  guard line.length() is found &&
    found > n &&
    found <= n + 10 &&
    line[:n] == @utf8.encode(name)[:] else {
    return None
  }
  let mut out = 0L
  for b in line[n:] {
    guard b is (b'0'..<=b'9') else { return None }
    out = out * 10L + (b.to_int() - 48).to_int64()
  }
  if out > 0x7FFFFFFFL {
    None
  } else {
    Some(out.to_int())
  }
}
