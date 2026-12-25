///|
fn page_origin() -> String = "host" "page_origin"

///|
fn page_key() -> Int32 = "host" "page_key"

///|
fn page_command(
  key : Int32,
  kind : Int32,
  generation : Int32,
  text : String,
) -> Int32 = "host" "page_command"

///|
/// One registry per startApp invocation. A retired frame never reuses its key.
struct WebPages {
  mounted : Map[Int32, (Int32) -> Unit]
}

///|
pub fn WebPages::new() -> WebPages {
  { mounted: Map([]), }
}

///|
/// Deliver the iframe load event through SignalWebEntry::post. This records
/// completion only. The browser cannot confirm the HTTP result or final URL.
pub fn WebPages::loaded(
  self : WebPages,
  key : Int32,
  generation : Int32,
) -> Unit {
  if self.mounted.get(key) is Some(finish) {
    finish(generation)
  }
}

///|
pub fn WebPages::web_port(
  self : WebPages,
  sc : @signal.Scope,
) -> @signal.WebPort {
  let key = page_key()
  let mut owner : @signal.WebPage? = None
  let mut serial = 0
  let mut pending : String? = None
  {
    capabilities: @signal.WebCapabilities::browser(),
    origin: page_origin(),
    factory: web_view_factory(sc, "nativebit.page." + key.to_string()),
    mount: (_, page) => {
      owner = Some(page)
      self.mounted[key] = n => {
        if serial == n && pending is Some(url) {
          pending = None
          page.publish(n, url, "", None, None, false, false)
        }
      }
      true
    },
    close: () => {
      owner = None
      self.mounted.remove(key)
      page_command(key, 0, 0, "") |> ignore
    },
    command: cmd => {
      guard owner is Some(page) else { return false }
      let (kind, text) = match cmd {
        Load(url) => (if (page.switches() & 4) != 0 { 4 } else { 1 }, url)
        Inline(html) => (2, html)
        Stop => (3, "")
        Refused(reason, _) => {
          let state = page.state()
          page.publish(
            serial,
            state.url,
            "",
            pending,
            Some(reason),
            false,
            false,
          )
          return false
        }
        _ => return false
      }
      serial += 1
      let ok = page_command(key, kind, serial, text) != 0
      pending = if !ok || kind == 3 {
        None
      } else if kind != 2 {
        Some(text)
      } else {
        Some("")
      }
      page.publish(
        serial,
        "",
        "",
        pending,
        if ok {
          None
        } else {
          Some(LoadFailed)
        },
        false,
        false,
      )
      ok
    },
  }
}
