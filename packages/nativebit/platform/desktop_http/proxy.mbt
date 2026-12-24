///|
/// Routing is fixed when a client is created. No printable credential fields.
struct Proxy {
  config : Bytes?
}

///|
pub fn Proxy::system() -> Proxy {
  { config: Some(b""), }
}

///|
pub fn Proxy::direct() -> Proxy {
  { config: Some(b"D"), }
}

///|
fn explicit_proxy(
  kind : String,
  host : String,
  port : Int32,
  username : String,
  password : String,
  bypass : Array[String],
) -> Proxy {
  fn address(s : String) {
    !s.is_empty() &&
    s.length() <= 253 &&
    s
    .iter()
    .all(c => {
      (c >= 'a' && c <= 'z') ||
      (c >= 'A' && c <= 'Z') ||
      (c >= '0' && c <= '9') ||
      ".-:".contains_char(c)
    })
  }
  fn userinfo(s : String) {
    s.length() <= 255 && s.iter().all(c => c >= ' ' && c < '\u007f')
  }
  guard address(host) &&
    port > 0 &&
    port <= 65535 &&
    userinfo(username) &&
    !username.contains(":") &&
    userinfo(password) &&
    (!username.is_empty() || password.is_empty()) &&
    bypass.length() <= 128 &&
    bypass.iter().all(x => x == "*" || address(x)) else {
    return { config: None, }
  }
  let text = kind +
    [host, port.to_string(), username, password, bypass.join("\u0000")].join(
      "\u0000",
    )
  {
    config: if text.length() <= 8190 {
      Some(@utf8.encode(text))
    } else {
      None
    },
  }
}

///|
pub fn Proxy::http(
  host : String,
  port : Int32,
  username~ : String = "",
  password~ : String = "",
  bypass~ : Array[String] = [],
) -> Proxy {
  explicit_proxy("H", host, port, username, password, bypass)
}

///|
pub fn Proxy::socks5(
  host : String,
  port : Int32,
  username~ : String = "",
  password~ : String = "",
  bypass~ : Array[String] = [],
) -> Proxy {
  explicit_proxy("S", host, port, username, password, bypass)
}
