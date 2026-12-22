///|
#derive(Eq, Debug)
pub(all) enum Key {
  Text(String)
  Enter
  Backspace
  Tab
  Escape
  Up
  Down
  Right
  Left
  Home
  End
  Delete
  PageUp
  PageDown
  Control(Char)
}

///|
pub fn encode_key(key : Key) -> Bytes {
  match key {
    Text(text) => @utf8.encode(text)
    Enter => b"\r"
    Backspace => b"\x7f"
    Tab => b"\t"
    Escape => b"\x1b"
    Up => b"\x1b[A"
    Down => b"\x1b[B"
    Right => b"\x1b[C"
    Left => b"\x1b[D"
    Home => b"\x1b[H"
    End => b"\x1b[F"
    Delete => b"\x1b[3~"
    PageUp => b"\x1b[5~"
    PageDown => b"\x1b[6~"
    Control(ch) => {
      let n = ch.to_int()
      if (n >= 0x40 && n <= 0x5f) || (n >= 0x61 && n <= 0x7a) {
        Bytes::make(1, (n & 0x1f).to_byte())
      } else if ch == '?' {
        b"\x7f"
      } else {
        b""
      }
    }
  }
}
