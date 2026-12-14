///|
#derive(Eq, Debug)
pub(all) enum Method {
  Get
  Post
}

///|
/// An immutable request shared by both transports. Header lines use LF,
/// with one validated name/value pair per line. GET has no payload.
#derive(Eq, Debug)
pub struct Request {
  verb : Method
  url : String
  headers : String
  body : String
}

///|
/// HTTP errors are responses too. Only transport failures use Err.
#derive(Eq, Debug)
pub(all) struct Response {
  status : Int32
  elapsed_ms : Int32
  body : String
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
fn normalize_headers(raw : String, verb : Method) -> Result[String, String] {
  guard raw.length() <= 16384 else { return Err("Headers exceed 16 KiB.") }
  let keys : Map[String, Bool] = Map([])
  let lines = []
  for line in raw.replace_all(old="\r\n", new="\n").split("\n") {
    if line.is_empty() {
      continue
    }
    guard line.split_once(":") is Some((name, value)) && valid_name(name) else {
      return Err("Use one Name: value per line.")
    }
    let key = name.to_owned().to_lower()
    if keys.contains(key) {
      return Err("Duplicate header name.")
    }
    if key.has_prefix("proxy-") ||
      key.has_prefix("sec-") ||
      [
        "host", "content-length", "transfer-encoding", "connection", "cookie", "keep-alive",
        "upgrade", "te", "trailer", "expect", "origin", "referer", "accept-encoding",
        "access-control-request-method", "access-control-request-headers",
      ].contains(key) {
      return Err("This header is managed by the transport.")
    }
    let text = value.trim(chars=" \t")
    guard !text.is_empty() && text.iter().all(c => c >= ' ' && c <= '~') else {
      return Err("Use nonempty ASCII header values.")
    }
    keys[key] = true
    lines.push("\{name}: \{text}")
  }
  if verb == Post && !keys.contains("content-type") {
    lines.push("Content-Type: application/json")
  }
  Ok(lines.join("\n"))
}

///|
fn parse_body(body : String) -> Result[Json, String] {
  guard body.length() <= 262144 && @utf8.encode(body).length() <= 262144 else {
    return Err("JSON exceeds 256 KiB.")
  }
  Ok(@json.parse(body, reject_duplicate_keys=true, preserve_number_repr=true)) catch {
    _ => Err("Invalid JSON. Check syntax, depth and duplicate keys.")
  }
}

///|
/// Explicit formatting preserves numeric literals. Sending never reformats.
pub fn format_json(body : String) -> Result[String, String] {
  match parse_body(body) {
    Err(reason) => Err(reason)
    Ok(json) => {
      let pretty = json.stringify(indent=2)
      if @utf8.encode(pretty).length() > 262144 {
        Err("Formatted JSON exceeds 256 KiB.")
      } else {
        Ok(pretty)
      }
    }
  }
}

///|
pub fn Request::new(
  verb : Method,
  address : String,
  headers~ : String = "",
  body~ : String = "",
) -> Result[Request, String] {
  let url = address.trim().to_owned()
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
    url.length() <= 8192 &&
    !url.iter().any(c => c <= ' ' || c == '\\' || c == '\u007f') else {
    return Err("Enter a full HTTP or HTTPS URL.")
  }
  for i = offset; i < url.length(); i = i + 1 {
    if url[i] == '/' || url[i] == '?' || url[i] == '#' {
      if i == offset {
        return Err("The URL needs a host.")
      }
      break
    }
    if url[i] == '@' {
      return Err("Remove credentials from the URL.")
    }
  }
  match verb {
    Get => if !body.is_empty() { return Err("GET cannot have a body.") }
    Post => if parse_body(body) is Err(reason) { return Err(reason) }
  }
  match normalize_headers(headers, verb) {
    Err(reason) => Err(reason)
    Ok(headers) => Ok({ verb, url, headers, body, })
  }
}
