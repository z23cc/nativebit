///|
/// HTML as the clipboards of macOS and Windows hold it. What is read can be from any app, so nothing
/// in it is taken for true.

///|
/// The most bytes that a host copies out of the clipboard: enough for the HTML of a paste in UTF-8
/// and what is around it.
let max_bytes : Int32 = 6100000

///|
/// What `read` copies out of the clipboard into a buffer of the size that it is given. It says how
/// many bytes there are, or -1. None when they are too many, or others than a moment ago.
pub fn read_bytes(read : (FixedArray[Byte], Int32) -> Int32) -> Bytes {
  let size = read([], 0)
  guard size > 0 && size <= max_bytes else { return b"" }
  let buffer = FixedArray::make(size, b'\x00')
  guard read(buffer, size) == size else { return b"" }
  Bytes::from_array(buffer[:])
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
