///|
#derive(Eq, Debug)
struct Method {
  raw : String
}

///|
pub fn Method::get() -> Method {
  { raw: "GET", }
}

///|
pub fn Method::post() -> Method {
  { raw: "POST", }
}

///|
pub fn Method::put() -> Method {
  { raw: "PUT", }
}

///|
pub fn Method::patch() -> Method {
  { raw: "PATCH", }
}

///|
pub fn Method::delete() -> Method {
  { raw: "DELETE", }
}

///|
pub fn Method::as_str(self : Method) -> String {
  self.raw
}

///|
pub fn Method::allows_body(self : Method) -> Bool {
  self.raw is ("POST" | "PUT" | "PATCH")
}

///|
fn valid_name(name : StringView) -> Bool {
  !name.is_empty() &&
  name
  .iter()
  .all(c => {
    (c >= 'a' && c <= 'z') ||
    (c >= 'A' && c <= 'Z') ||
    (c >= '0' && c <= '9') ||
    "!#$%&'*+-.^_|~".contains_char(c) ||
    c.to_int() == 96
  })
}

///|
/// The offending UTF-16 position is absent for non-positional limits.
pub struct JsonIssue {
  message : String
  offset : Int32?
}

///|
fn issue_at(body : String, offset : Int32, reason : String) -> JsonIssue {
  let mut line = 1
  let mut start = 0
  for i in 0..<offset {
    if body[i] == '\n' {
      line += 1
      start = i + 1
    }
  }
  let col = body.char_length(start~, end=offset) + 1
  {
    message: "\{reason} at line \{line}, column \{col}.",
    offset: Some(offset),
  }
}

///|
fn json_error(body : String, error : @json.ParseError) -> JsonIssue {
  // ParseError constructors are becoming abstract. Consume the structured
  // ToJson diagnostic and never put the key or input fragment into the UI.
  match @json.ToJson::to_json(error) {
    "InvalidEof" => issue_at(body, body.length(), "Unexpected end of JSON")
    "DepthLimitExceeded" =>
      { message: "JSON nesting is too deep.", offset: None, }
    [
      String(kind),
      { "line": Number(row, ..), "column": Number(col, ..), .. },
      ..,
    ] => {
      let reason = match kind {
        "DuplicateKey" => "Duplicate key"
        "InvalidNumber" => "Invalid number"
        "InvalidIdentEscape" => "Invalid escape"
        _ => "Unexpected character"
      }
      // The parser counts lines from one and UTF-16 columns from zero.
      let mut line = 1
      let mut start = 0
      while start < body.length() && line < row.to_int() {
        if body[start] == '\n' {
          line += 1
        }
        start += 1
      }
      issue_at(body, (start + col.to_int()).min(body.length()), reason)
    }
    _ => { message: "Invalid JSON.", offset: None, }
  }
}

///|
/// Parse a POST body using the same size, duplicate and numeric rules as send.
pub fn parse_json_body(body : String) -> Result[Json, JsonIssue] {
  guard body.length() <= 262144 && @utf8.encode(body).length() <= 262144 else {
    return Err({ message: "JSON exceeds 256 KiB.", offset: None, })
  }
  Ok(@json.parse(body, reject_duplicate_keys=true, preserve_number_repr=true)) catch {
    err => Err(json_error(body, err))
  }
}

///|
/// Explicit formatting preserves numeric literals. Sending never reformats.
pub fn format_json(body : String) -> Result[String, String] {
  format_json_detailed(body).map_err(issue => issue.message)
}

///|
pub fn format_json_detailed(body : String) -> Result[String, JsonIssue] {
  match parse_json_body(body) {
    Err(issue) => Err(issue)
    Ok(json) => {
      let pretty = json.stringify(indent=2)
      if @utf8.encode(pretty).length() > 262144 {
        Err({ message: "Formatted JSON exceeds 256 KiB.", offset: None, })
      } else {
        Ok(pretty)
      }
    }
  }
}

///|
fn check_url(url : String) -> Bool {
  guard url.length() <= 8192 else { return false }
  let lower = url.to_lower()
  let offset = if lower.has_prefix("https://") {
    8
  } else if lower.has_prefix("http://") {
    7
  } else {
    0
  }
  guard offset > 0 &&
    offset < url.length() &&
    !url.iter().any(c => c <= ' ' || c == '\\' || c == '\u007f') else {
    return false
  }
  for i = offset; i < url.length(); i = i + 1 {
    if url[i] == '/' || url[i] == '?' || url[i] == '#' {
      if i == offset {
        return false
      }
      break
    }
    if url[i] == '@' {
      return false
    }
  }
  true
}

///|
fn managed(key : String, value : String) -> Bool {
  (key == "accept-encoding" && value != "identity") ||
  key.has_prefix("proxy-") ||
  key.has_prefix("sec-") ||
  [
    "host", "content-length", "transfer-encoding", "connection", "cookie", "keep-alive",
    "upgrade", "te", "trailer", "expect", "origin", "referer", "access-control-request-method",
    "access-control-request-headers",
  ].contains(key)
}
