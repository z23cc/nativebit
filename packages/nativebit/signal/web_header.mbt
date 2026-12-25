///|
/// The name of an HTTP header, or another token of the protocol.
pub fn header_name(name : StringView) -> Bool {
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
/// Whether a request header, its name in lower case, belongs to the client and
/// not to the application.
pub fn header_reserved(key : String, value : String) -> Bool {
  (key == "accept-encoding" && value != "identity") ||
  key.has_prefix("proxy-") ||
  key.has_prefix("sec-") ||
  [
    "host", "content-length", "transfer-encoding", "connection", "cookie", "keep-alive",
    "upgrade", "te", "trailer", "expect", "origin", "referer", "access-control-request-method",
    "access-control-request-headers",
  ].contains(key)
}

///|
/// `load` with request headers, for example a token. They go out with this
/// request and with redirects to the same scheme, host and port. The first
/// redirect elsewhere drops them for good. Neither the parts of the page nor
/// `reload`, `back` and `forward` send them.
///
/// `Unsupported` stands for a host that cannot do it, a header that belongs to
/// the browser, more than 32 KiB of them, and an address that differs from the
/// document only in its fragment, which makes no request. Other errors are those
/// of the address. After an error there was no request.
pub fn WebPage::load_with_headers(
  self : WebPage,
  raw : String,
  headers : Array[(String, String)],
) -> Result[Unit, WebError] {
  let seen : Map[String, Unit] = Map([])
  let mut left = 32768
  for header in headers {
    let (name, value) = header
    let key = name.to_lower()
    left -= name.length() + value.length() + 4
    guard left >= 0 &&
      header_name(name) &&
      !header_reserved(key, value) &&
      !seen.contains(key) &&
      value.iter().all(c => c is (' '..<='~')) else {
      return Err(Unsupported)
    }
    seen[key] = ()
  }
  guard self.port.capabilities.controls_navigation && self.fragment(raw) is None else {
    return Err(Unsupported)
  }
  self.open(raw, url => LoadWith(url, headers.copy()))
}
