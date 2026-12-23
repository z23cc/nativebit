///|
#derive(Eq, Debug)
pub enum Status {
  Modified
  Created
  Deleted
  Renamed
  Copied
  ModeOnly
}

///|
#derive(Eq, Debug)
pub suberror PatchError {
  BadPatch(Int32, String)
  SourceMismatch(Int32, String)
}

///|
/// Starts are zero-based insertion points. Patch line numbers are one-based.
/// The two arrays include context, so application can check it without a fuzzy search.
pub struct PatchHunk {
  line : Int32
  header : String
  old_start : Int32
  new_start : Int32
  old : Array[String]
  new : Array[String]
}

///|
pub struct FilePatch {
  line : Int32
  old_path : String
  new_path : String
  status : Status
  binary : Bool
  old_mode : String?
  new_mode : String?
  hunks : Array[PatchHunk]
}

///|
pub fn FilePatch::apply(
  self : FilePatch,
  text : String,
) -> String raise PatchError {
  guard !self.binary else { raise SourceMismatch(self.line, "binary patch") }
  if self.status == Created && !text.is_empty() {
    raise SourceMismatch(self.line, "expected empty input")
  }
  let a = lines(text)
  let out = StringBuilder()
  let mut i = 0
  let mut j = 0
  let mut ended = false
  for h in self.hunks {
    guard h.old_start >= i &&
      h.old_start <= a.length() &&
      h.old.length() <= a.length() - h.old_start &&
      h.old_start - i == h.new_start - j else {
      raise SourceMismatch(h.line, "inconsistent hunk position")
    }
    while i < h.old_start {
      if ended {
        raise SourceMismatch(h.line, "text after final line")
      }
      out.write_string(a[i])
      ended = !a[i].has_suffix("\n")
      i += 1
      j += 1
    }
    for s in h.old {
      if s != a[i] {
        raise SourceMismatch(h.line, "source mismatch")
      }
      i += 1
    }
    for s in h.new {
      if ended {
        raise SourceMismatch(h.line, "text after final line")
      }
      out.write_string(s)
      ended = !s.has_suffix("\n")
      j += 1
    }
  }
  if ended && i < a.length() {
    raise SourceMismatch(self.line, "text after final line")
  }
  while i < a.length() {
    out.write_string(a[i])
    i += 1
  }
  let result = out.to_string()
  if self.status == Deleted && !result.is_empty() {
    raise SourceMismatch(self.line, "incomplete deletion")
  }
  result
}

///|
fn strip_lf(s : String) -> String {
  if s.has_suffix("\n") {
    s[:s.length() - 1].to_owned()
  } else {
    s
  }
}

///|
fn quoted(s : String, line : Int32) -> (String, Int32) raise PatchError {
  let bytes : Array[Byte] = []
  let mut start = 1
  let mut i = 1
  while i < s.length() {
    if s[i] != 34 && s[i] != 92 {
      i += 1
      continue
    }
    for b in @utf8.encode(s[start:i]) {
      bytes.push(b)
    }
    if s[i] == 34 {
      return (@utf8.decode_lossy(Bytes::from_array(bytes)), i + 1)
    }
    i += 1
    guard i < s.length() else { break }
    let code = s[i].to_int()
    let value = match code {
      34 | 92 => code
      97 => 7
      98 => 8
      116 => 9
      110 => 10
      118 => 11
      102 => 12
      114 => 13
      48..<=51 if i + 2 < s.length() => {
        let a = s[i + 1].to_int() - 48
        let b = s[i + 2].to_int() - 48
        if a < 0 || a > 7 || b < 0 || b > 7 {
          raise BadPatch(line, "bad octal escape")
        }
        i += 2
        (code - 48) * 64 + a * 8 + b
      }
      _ => raise BadPatch(line, "bad path escape")
    }
    bytes.push(value.to_byte())
    i += 1
    start = i
  }
  raise BadPatch(line, "unterminated quoted path")
}

///|
fn path(s : String, line : Int32) -> String raise PatchError {
  let p = if s.has_prefix("\"") {
    quoted(s, line).0
  } else if s.find("\t") is Some(i) {
    s[:i].to_owned()
  } else {
    s
  }
  guard !p.is_empty() else { raise BadPatch(line, "missing path") }
  p
}

///|
fn git_paths(
  s : String,
  line : Int32,
) -> (String, String, Bool) raise PatchError {
  // For metadata-only changes the paths are equal. Splitting at the middle
  // disambiguates spaces (including a literal " b/") inside the path.
  let mid = s.length() / 2
  let end = if s.has_prefix("\"") {
    quoted(s, line).1
  } else if mid > 0 &&
    s[mid] == 32 &&
    (
      s[:mid] == s[mid + 1:] ||
      (mid > 2 && s[1] == 47 && s[mid + 2] == 47 && s[2:mid] == s[mid + 3:])
    ) {
    mid
  } else {
    s.find(" b/").unwrap_or(s.find(" ").unwrap_or(-1))
  }
  guard end > 0 && end < s.length() && s[end] == 32 else {
    raise BadPatch(line, "missing git paths")
  }
  let a = path(s[:end].to_owned(), line)
  let b = path(s[end + 1:].to_owned(), line)
  let prefixed = a.has_prefix("a/") && b.has_prefix("b/")
  if prefixed {
    (a[2:].to_owned(), b[2:].to_owned(), true)
  } else {
    (a, b, false)
  }
}

///|
fn number(s : StringView, line : Int32) -> Int32 raise PatchError {
  if s.is_empty() {
    raise BadPatch(line, "missing number")
  }
  let mut n = 0
  for c in s {
    let d = c.to_int() - 48
    if d < 0 || d > 9 || n > (2147483647 - d) / 10 {
      raise BadPatch(line, "invalid number")
    }
    n = n * 10 + d
  }
  n
}

///|
fn interval(s : StringView, line : Int32) -> (Int32, Int32) raise PatchError {
  let parts = s.split(",").to_array()
  guard parts.length() == 1 || parts.length() == 2 else {
    raise BadPatch(line, "bad range")
  }
  let n = number(parts[0], line)
  let count = if parts.length() == 2 { number(parts[1], line) } else { 1 }
  let start = if count == 0 { n } else { n - 1 }
  if start < 0 || start > 2147483647 - count {
    raise BadPatch(line, "range overflow")
  }
  (start, count)
}

///|
fn parse_hunk(
  input : Array[String],
  at : Int32,
) -> (PatchHunk, Int32) raise PatchError {
  let header = strip_lf(input[at])
  let parts = header.split(" ").take(4).to_array()
  let line = at + 1
  guard parts.length() == 4 &&
    parts[0] == "@@" &&
    parts[1].has_prefix("-") &&
    parts[2].has_prefix("+") &&
    parts[3] == "@@" else {
    raise BadPatch(line, "bad hunk header")
  }
  let (old_start, n) = interval(parts[1][1:], line)
  let (new_start, m) = interval(parts[2][1:], line)
  let old : Array[String] = []
  let new : Array[String] = []
  let mut i = at + 1
  while old.length() < n || new.length() < m {
    guard i < input.length() && !input[i].is_empty() else {
      raise BadPatch(i + 1, "short hunk")
    }
    // Git's diff.suppressBlankEmpty omits the space on blank context lines.
    let blank = input[i] == "\n"
    let sign = if blank { 32 } else { input[i][0].to_int() }
    guard sign == 32 || sign == 43 || sign == 45 else {
      raise BadPatch(i + 1, "invalid hunk line")
    }
    let content = if blank { input[i] } else { input[i][1:].to_owned() }
    i += 1
    let body = if i < input.length() &&
      strip_lf(input[i]) == "\\ No newline at end of file" {
      i += 1
      strip_lf(content)
    } else {
      content
    }
    if sign != 43 {
      old.push(body)
    }
    if sign != 45 {
      new.push(body)
    }
    if old.length() > n || new.length() > m {
      raise BadPatch(i, "too many lines")
    }
  }
  ({ line, header, old_start, new_start, old, new, }, i)
}

///|
fn mail_from(s : String) -> Bool {
  s.has_prefix("From ") && strip_lf(s).has_suffix(" Mon Sep 17 00:00:00 2001")
}

///|
/// Skip message text even when it quotes a patch. Without a diffstat separator,
/// the first git header starts the payload.
fn mail_payload(input : Array[String], start : Int32) -> Int32 {
  let mut first : Int32? = None
  let mut i = start
  while i < input.length() && !mail_from(input[i]) {
    if input[i] == "---\n" {
      return i + 1
    }
    if first is None && input[i].has_prefix("diff --git ") {
      first = Some(i)
    }
    i += 1
  }
  first.unwrap_or(i)
}

///|
pub fn parse_patch(text : String) -> Array[FilePatch] raise PatchError {
  let input = lines(text)
  // Only strip CR when the transport also used CRLF for the file headers.
  for s in input {
    if s.has_prefix("diff --git ") || s.has_prefix("--- ") {
      if s.has_suffix("\r\n") {
        for i, row in input {
          if row.has_suffix("\r\n") {
            input[i] = row[:row.length() - 2].to_owned() + "\n"
          }
        }
      }
      break
    }
  }
  let files = []
  let mut i = 0
  while i < input.length() {
    let line = i + 1
    let first = strip_lf(input[i])
    if mail_from(first) {
      i = mail_payload(input, i + 1)
      continue
    }
    let git = first.has_prefix("diff --git ")
    if first.has_prefix("Binary files ") && first.has_suffix(" differ") {
      let paths = first[13:first.length() - 7]
      guard paths.find(" and ") is Some(split) else {
        raise BadPatch(line, "missing binary paths")
      }
      files.push(FilePatch::{
        line,
        old_path: path(paths[:split].to_owned(), line),
        new_path: path(paths[split + 5:].to_owned(), line),
        status: Modified,
        binary: true,
        old_mode: None,
        new_mode: None,
        hunks: [],
      })
      i += 1
      continue
    }
    if !git && !first.has_prefix("--- ") {
      i += 1
      continue
    }
    let (a, b, prefixed) = if git {
      git_paths(first[11:].to_owned(), line)
    } else {
      ("", "", false)
    }
    let mut old_path = a
    let mut new_path = b
    let mut status = Modified
    let mut binary = false
    let mut old_mode = None
    let mut new_mode = None
    let hunks = []
    let mut headers = false
    if git {
      i += 1
    }
    while i < input.length() {
      let s = strip_lf(input[i])
      if mail_from(s) ||
        s.has_prefix("diff --git ") ||
        (!git && s.has_prefix("Binary files ")) {
        break
      }
      if s.has_prefix("--- ") {
        if headers || !hunks.is_empty() {
          break
        }
        guard i + 1 < input.length() && input[i + 1].has_prefix("+++ ") else {
          raise BadPatch(i + 2, "expected +++")
        }
        let before = path(s[4:].to_owned(), i + 1)
        let after = path(strip_lf(input[i + 1])[4:].to_owned(), i + 2)
        // Rename and copy records use bare names even with --no-prefix.
        let bare = (status == Renamed || status == Copied) &&
          before == old_path &&
          after == new_path
        old_path = before
        new_path = after
        if prefixed && !bare {
          if old_path.has_prefix("a/") {
            old_path = old_path[2:].to_owned()
          }
          if new_path.has_prefix("b/") {
            new_path = new_path[2:].to_owned()
          }
        }
        if old_path == "/dev/null" {
          status = Created
        }
        if new_path == "/dev/null" {
          status = Deleted
        }
        headers = true
        i += 2
        continue
      }
      if s.has_prefix("@@") {
        let (h, next) = parse_hunk(input, i)
        hunks.push(h)
        i = next
        continue
      }
      if s.has_prefix("rename from ") {
        status = Renamed
        old_path = path(s[12:].to_owned(), i + 1)
      } else if s.has_prefix("rename to ") {
        status = Renamed
        new_path = path(s[10:].to_owned(), i + 1)
      } else if s.has_prefix("copy from ") {
        status = Copied
        old_path = path(s[10:].to_owned(), i + 1)
      } else if s.has_prefix("copy to ") {
        status = Copied
        new_path = path(s[8:].to_owned(), i + 1)
      } else if s.has_prefix("new file mode ") {
        status = Created
        new_mode = Some(s[14:].to_owned())
      } else if s.has_prefix("deleted file mode ") {
        status = Deleted
        old_mode = Some(s[18:].to_owned())
      } else if s.has_prefix("old mode ") {
        old_mode = Some(s[9:].to_owned())
      } else if s.has_prefix("new mode ") {
        new_mode = Some(s[9:].to_owned())
      } else if s.has_prefix("Binary files ") || s == "GIT binary patch" {
        binary = true
      } else if s == "-- " {
        i += 1
        break
      } else if !binary &&
        (s.has_prefix("+") || s.has_prefix("-") || s.has_prefix("\\")) {
        raise BadPatch(i + 1, "unexpected patch line")
      }
      i += 1
    }
    if status == Modified && hunks.is_empty() && !binary {
      if old_mode is Some(_) && new_mode is Some(_) {
        status = ModeOnly
      } else {
        raise BadPatch(line, "missing hunks")
      }
    }
    files.push({
      line,
      old_path,
      new_path,
      status,
      binary,
      old_mode,
      new_mode,
      hunks,
    })
  }
  if files.is_empty() && !text.is_empty() {
    raise BadPatch(1, "missing file header")
  }
  files
}
