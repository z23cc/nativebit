///|
pub(all) enum Upload {
  Stream(Source)
  File(String)
  Range(String, Int64, Int32)
  Form(Array[FormPart])
}

///|
pub struct Source {
  read : (Int32, Int32, () -> Unit) -> Result[Bytes?, Failure]
  length : Int32?
  replayable : Bool
}

///|
/// Called on the UI thread with offset, capacity and a one-shot wake.
/// Return Ok(None) to wait, Ok(Some(b"")) for EOF. Never block.
/// A replay starts again at offset zero only if explicitly allowed.
pub fn Source::new(
  read : (Int32, Int32, () -> Unit) -> Result[Bytes?, Failure],
  length? : Int32,
  replayable~ : Bool = false,
) -> Source {
  { read, length, replayable, }
}

///|
pub(all) enum FormPart {
  Field(String, String)
  File(String, String, String)
}

///|
fn crlf(s : String) -> String {
  s
  .replace_all(old="\r\n", new="\n")
  .replace_all(old="\r", new="\n")
  .replace_all(old="\n", new="\r\n")
}

///|
fn escape_name(s : String) -> String {
  s
  .replace_all(old="\r", new="%0D")
  .replace_all(old="\n", new="%0A")
  .replace_all(old="\"", new="%22")
}

///|
/// Only descriptors and text cross the bridge. The host resolves file sizes
/// and substitutes a fresh boundary for each B record before the first write.
pub fn Call::payload(self : Call) -> Bytes {
  guard self.upload is Some(u) else { return self.body }
  let parts : Array[String] = []
  match u {
    Stream(s) =>
      parts.push(
        (if s.replayable { "R" } else { "S" }) +
        s.length.unwrap_or(-1).to_string(),
      )
    File(path) => parts.push("F0:-1:" + path)
    Range(path, off, len) => parts.push("F\{off}:\{len}:" + path)
    Form(form) => {
      for part in form {
        parts.push("B")
        let name = match part {
          Field(n, _) | File(n, _, _) => escape_name(crlf(n))
        }
        let h = "T\r\nContent-Disposition: form-data; name=\"\{name}\""
        match part {
          Field(_, v) => parts.push(h + "\r\n\r\n" + crlf(v))
          File(_, filename, path) => {
            parts.push(
              h +
              "; filename=\"" +
              escape_name(filename) +
              "\"\r\nContent-Type: application/octet-stream\r\n\r\n",
            )
            parts.push("F0:-1:" + path)
          }
        }
        parts.push("T\r\n")
      }
      parts.push("B")
      parts.push("T--\r\n")
    }
  }
  @utf8.encode(parts.join("\u0000") + "\u0000")
}

///|
fn Upload::valid(self : Upload, headers : Headers) -> Bool {
  fn source(s : String) {
    !s.is_empty() && !s.contains("\u0000")
  }
  match self {
    Stream(s) => s.length.unwrap_or(0) >= 0
    File(path) => source(path)
    Range(path, off, len) => source(path) && off >= 0 && len >= 0
    Form(parts) =>
      parts.length() <= 128 &&
      !headers.iter().any(h => h.0.to_lower() == "content-type") &&
      parts
      .iter()
      .all(p => {
        match p {
          Field(n, v) => !n.contains("\u0000") && !v.contains("\u0000")
          File(n, f, path) =>
            !n.contains("\u0000") && !f.contains("\u0000") && source(path)
        }
      })
  }
}
