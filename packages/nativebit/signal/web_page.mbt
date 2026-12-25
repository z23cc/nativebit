///|
pub(all) struct WebCapabilities {
  controls_navigation : Bool
  reports_blocked_actions : Bool
  document_messages : Bool
  history : Bool
  private_mode : Bool
  scripts_off : Bool
  history_swipe : Bool
  downloads : Bool
}

///|
pub fn WebCapabilities::desktop() -> WebCapabilities {
  {
    controls_navigation: true,
    reports_blocked_actions: true,
    document_messages: true,
    history: true,
    private_mode: true,
    scripts_off: true,
    history_swipe: true,
    downloads: true,
  }
}

///|
pub fn WebCapabilities::browser() -> WebCapabilities {
  {
    controls_navigation: false,
    reports_blocked_actions: false,
    document_messages: false,
    history: false,
    private_mode: false,
    scripts_off: true,
    history_swipe: false,
    downloads: false,
  }
}

///|
#derive(Eq, Debug)
pub(all) enum WebNavigation {
  Initial
  Link
  Redirect
  History
  Reload
}

///|
#derive(Eq, Debug)
pub(all) enum WebError {
  Unsupported
  Denied
  Popup
  Download
  External
  LoadFailed
  Cancelled
  NoContent
  TimedOut
  ProcessEnded
}

///|
#derive(Eq, Debug)
pub struct WebState {
  url : String
  pending : String?
  title : String
  loading : Bool
  can_back : Bool
  can_forward : Bool
  error : WebError?
  received : Int32
}

///|
pub(all) enum WebCommand {
  Load(String)
  /// A load with headers of the application, which no redirect to another origin,
  /// no reload and no step in the history repeats. A host that cannot keep that
  /// answers false.
  LoadWith(String, Array[(String, String)])
  Fragment(String)
  Inline(String)
  Refused(WebError, String)
  Send(Int32, String)
  Back
  Forward
  Reload
  Stop
  /// Write the download with this number to a path, over a file that is there or not.
  Save(Int32, String, Bool)
  /// Give a download up. True only if its file is in its place already.
  Drop(Int32)
  /// Run an expression for a question in the document of a generation. The first
  /// number names the question. The third is how many milliseconds until the host
  /// answers it with `t`, or 0 if that clock runs already. False only if this host
  /// cannot do it: a document that has changed since then gives no answer.
  Evaluate(Int32, Int32, Int32, String)
}

///|
/// One adapter per leaf. Callbacks run on the window thread.
pub(all) struct WebPort {
  capabilities : WebCapabilities
  origin : String
  factory : HostViewFactory
  mount : (HostViewId, WebPage) -> Bool
  command : (WebCommand) -> Bool
  close : () -> Unit
}

///|
struct WebPage {
  port : WebPort
  allow : (String, WebNavigation) -> Bool
  report : Signal[WebState]
  messages : Bool
  private_mode : Bool
  scripts : Bool
  swipe : Bool
  on_download : ((WebDownload) -> Unit)?
  files : Map[Int32, WebDownload]
  questions : Map[Int32, WebQuestion]
  mut asked : Int32
  scope : Scope
  queue : Array[String]
  mut generation : Int32
  mut live : Bool
  mut closed : Bool
  mut decision : Ref[Bool]
  mut origin : String
}

///|
/// Restrict the wire spelling so NSURL and URL cannot reinterpret the
/// authority. In particular, reject legacy IPv4, userinfo and dot segments.
fn web_address(raw : String) -> (String, String)? {
  guard raw.length() > 8 &&
    raw.length() <= 8192 &&
    raw[:8].to_owned().to_lower() == "https://" else {
    return None
  }
  let mut end = raw.length()
  for i in 8..<raw.length() {
    let c = raw[i].to_int()
    guard c > 32 &&
      c < 127 &&
      c != 92 &&
      c != 34 &&
      c != 60 &&
      c != 62 &&
      c != 96 else {
      return None
    }
    if end == raw.length() && (c == 47 || c == 63 || c == 35) {
      end = i
    }
  }
  let pair = raw[8:end].to_owned().to_lower().split(":").to_array()
  guard pair.length() <= 2 else { return None }
  let name = pair[0].to_owned()
  guard name.length() > 0 && name.length() <= 253 else { return None }
  let labels = name.split(".").to_array()
  let mut numeric = true
  for part in labels {
    guard part.length() > 0 &&
      part.length() <= 63 &&
      !part.has_prefix("-") &&
      !part.has_suffix("-") else {
      return None
    }
    let mut digits = true
    for c in part {
      if c is ('a'..<='z') || c == '-' {
        digits = false
      } else if !(c is ('0'..<='9')) {
        return None
      }
    }
    numeric = numeric && digits
  }
  let last = labels[labels.length() - 1]
  if numeric {
    guard labels.length() == 4 else { return None }
    for part in labels {
      guard part.length() <= 3 &&
        !(part.length() > 1 && part.has_prefix("0")) &&
        (part.length() < 3 || part.to_owned() <= "255") else {
        return None
      }
    }
  } else {
    guard last[0].to_int() >= 97 else { return None }
  }
  let mut origin = "https://" + name
  if pair.length() == 2 {
    let port = pair[1]
    guard port.length() > 0 && port.length() <= 5 && !port.has_prefix("0") else {
      return None
    }
    let mut n = 0
    for c in port {
      guard c is ('0'..<='9') else { return None }
      n = n * 10 + c.to_int() - 48
    }
    guard n <= 65535 else { return None }
    if n != 443 {
      origin = origin + ":" + port.to_owned()
    }
  }
  let rest = raw[end:].to_owned()
  let path = if rest.has_prefix("/") { rest } else { "/" + rest }
  for part in path.split("?").to_array()[0].split("#").to_array()[0].split("/") {
    let s = part.to_owned().to_lower()
    if s == "." || s == ".." || s.contains("%2e") {
      return None
    }
  }
  Some((origin + path, origin))
}

///|
fn web_space(c : UInt16) -> Bool {
  c is (9 | 10 | 12 | 13 | 32)
}

///|
/// Where the raw text of `name` ends in a browser. No other markup counts.
fn web_raw_end(raw : String, from : Int32, name : String) -> Int32 {
  let m = name.length()
  for i in from..<(raw.length() - m - 2) {
    let c = raw[i + 2 + m]
    if raw[i] == 60 && raw[i + 1] == 47 && (web_space(c) || c == 47 || c == 62) {
      let mut k = 0
      while k < m && (raw[i + 2 + k] | 32) == name[k] {
        k += 1
      }
      if k == m {
        return i
      }
    }
  }
  raw.length()
}

///|
/// Rebuild the tag at `from` and return what follows it. One scan finds both
/// its attributes and its end, in the states of the HTML standard. No
/// inherited base, event handlers or live links, no raw angle bracket.
fn web_tag(out : StringBuilder, raw : String, from : Int32) -> Int32 {
  let closing = raw[from] == 47
  let begin = if closing { from + 1 } else { from }
  let n = raw.length()
  let mut i = begin
  while i < n && !web_space(raw[i]) && raw[i] != 47 && raw[i] != 62 {
    i += 1
  }
  let name = raw[begin:i].to_owned().to_lower()
  let kept = StringBuilder()
  while i < n && raw[i] != 62 {
    if web_space(raw[i]) || raw[i] == 47 {
      i += 1
      continue
    }
    let key = i
    i += 1
    while i < n && !web_space(raw[i]) && !(raw[i] is (47 | 61 | 62)) {
      i += 1
    }
    let attr = raw[key:i].to_owned().to_lower()
    while i < n && web_space(raw[i]) {
      i += 1
    }
    if i == n || raw[i] != 61 {
      continue
    }
    i += 1
    while i < n && web_space(raw[i]) {
      i += 1
    }
    if i == n || raw[i] == 62 {
      break
    }
    let quote = if raw[i] is (34 | 39) { raw[i] } else { 0 }
    if quote != 0 {
      i += 1
    }
    let value = i
    while i < n &&
          (if quote == 0 {
            !web_space(raw[i]) && raw[i] != 62
          } else {
            raw[i] != quote
          }) {
      i += 1
    }
    let text = raw[value:i].to_owned()
    if quote != 0 {
      i += 1
    }
    let keep = match attr {
      "class"
      | "style"
      | "colspan"
      | "rowspan"
      | "width"
      | "height"
      | "align"
      | "alt" => true
      "src" => name == "img" && text.has_prefix("data:image/")
      _ => false
    }
    if keep && !text.contains("\"") {
      let safe = text
        .replace_all(old="<", new="&lt;")
        .replace_all(old=">", new="&gt;")
      kept.write_string(" " + attr + "=\"" + safe + "\"")
    }
  }
  // A browser drops a tag that the input ends in.
  guard i < n else { return n }
  i += 1
  let allowed = " p br hr h1 h2 h3 i b em strong code pre ol ul li blockquote style img table tr td th thead tbody tfoot div span "
  if allowed.contains(" " + name + " ") {
    if closing {
      out.write_string("</" + name + ">")
    } else {
      out.write_string("<" + name + kept.to_string() + ">")
    }
  }
  if !closing && name is ("script" | "title" | "style") {
    let end = web_raw_end(raw, i, name)
    if name == "style" {
      out.write_view(raw[i:end])
    }
    return end
  }
  i
}

///|
fn web_static_html(raw : String) -> String {
  let out = StringBuilder()
  out.write_string(
    "<!doctype html><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; img-src data:; base-uri 'none'; form-action 'none'\">",
  )
  let n = raw.length()
  let mut i = 0
  while i < n {
    let start = i
    while i < n && raw[i] != 60 {
      i += 1
    }
    out.write_view(raw[start:i])
    if i == n {
      break
    }
    i += 1
    let c = if i < n { raw[i] } else { 0 }
    let first = if c == 47 && i + 1 < n { raw[i + 1] } else { c }
    if (first | 32) is (97..<=122) {
      i = web_tag(out, raw, i)
    } else if c is (33 | 47 | 63) {
      // A comment may close on its own opening dashes, as in <!-->.
      let body = i + 3
      let comment = raw[i:].has_prefix("!--")
      if comment {
        i = body
      }
      while i < n &&
            !(raw[i] == 62 &&
            (
              !comment ||
              (raw[i - 1] == 45 && raw[i - 2] == 45) ||
              (
                i >= body + 3 &&
                raw[i - 1] == 33 &&
                raw[i - 2] == 45 &&
                raw[i - 3] == 45
              )
            )) {
        i += 1
      }
      i += 1
    } else {
      out.write_string("&lt;")
    }
  }
  out.to_string()
}

///|
pub fn WebPage::new(
  sc : Scope,
  port : WebPort,
  allow~ : (String, WebNavigation) -> Bool = (_, _) => false,
  messages~ : Bool = false,
  private_mode~ : Bool = false,
  scripts~ : Bool = true,
  swipe~ : Bool = false,
  on_download? : (WebDownload) -> Unit,
) -> Result[WebPage, WebError] {
  let can = port.capabilities
  // Without scripts there is nobody to talk to.
  if sc.is_disposed() ||
    (messages && !(can.document_messages && scripts)) ||
    (private_mode && !can.private_mode) ||
    (!scripts && !can.scripts_off) ||
    (swipe && !can.history_swipe) ||
    (on_download is Some(_) && !can.downloads) {
    return Err(Unsupported)
  }
  let p : WebPage = {
    port,
    allow,
    messages,
    private_mode,
    scripts,
    swipe,
    on_download,
    files: Map([]),
    questions: Map([]),
    asked: 0,
    scope: sc,
    report: sc.signal({
      url: "",
      pending: None,
      title: "",
      loading: false,
      can_back: false,
      can_forward: false,
      error: None,
      received: 0,
    }),
    queue: [],
    generation: 0,
    live: false,
    closed: false,
    decision: Ref(false),
    origin: "",
  }
  sc.on_cleanup(() => p.close())
  Ok(p)
}

///|
/// All options as bits for a host: 1 messages, 2 private, 4 scripts off, 8 swipe,
/// 16 downloads.
pub fn WebPage::switches(self : WebPage) -> Int32 {
  self.messages.to_int() +
  2 * self.private_mode.to_int() +
  4 * (!self.scripts).to_int() +
  8 * self.swipe.to_int() +
  16 * (self.on_download is Some(_)).to_int()
}

///|
pub fn WebPage::factory(self : WebPage) -> HostViewFactory {
  let f = self.port.factory
  let bound : Ref[HostViewId?] = Ref(None)
  {
    ..f,
    create: id => {
      if self.closed || self.live {
        return Failed(Unsupported)
      }
      bound.val = Some(id)
      let result = (f.create)(id)
      if result is Failed(_) {
        return result
      }
      guard (self.port.mount)(id, self) else {
        self.close()
        return Failed(Unsupported)
      }
      self.live = true
      result
    },
    destroy: id => {
      if bound.val == Some(id) {
        self.close()
        (f.destroy)(id)
      }
    },
  }
}

///|
pub fn WebPage::state(self : WebPage) -> WebState {
  self.report.get()
}

///|
pub fn WebPage::close(self : WebPage) -> Unit {
  guard !self.closed else { return }
  self.closed = true
  self.live = false
  if self.report.peek().loading {
    self.report.set({
      ..self.report.peek(),
      pending: None,
      loading: false,
      error: Some(Cancelled),
    })
  }
  self.queue.clear()
  for file in self.files.values().to_array() {
    file.cancel()
  }
  (self.port.close)()
  self.leave(-1)
}

///|
pub fn WebPage::terminate(self : WebPage) -> Unit {
  guard self.live else { return }
  self.publish(0, "", "", None, Some(ProcessEnded), false, false)
  self.close()
}

///|
/// A nested command or a close invalidates an outstanding application call.
pub fn WebPage::decide(
  self : WebPage,
  kind : WebNavigation,
  raw : String,
) -> Result[String, WebError] {
  guard self.live else { return Err(Cancelled) }
  guard web_address(raw) is Some((url, origin)) && origin != self.port.origin else {
    return Err(External)
  }
  self.decision.val = false
  let current = Ref(true)
  self.decision = current
  let ok = (self.allow)(url, kind)
  guard current.val && self.live else { return Err(Cancelled) }
  if ok {
    Ok(url)
  } else {
    Err(Denied)
  }
}

///|
fn WebPage::navigate(self : WebPage, cmd : WebCommand) -> Bool {
  self.decision.val = false
  self.live && (self.port.command)(cmd)
}

///|
/// The application wants another document, so nobody waits for this one.
fn WebPage::replace(self : WebPage, cmd : WebCommand) -> Bool {
  guard self.navigate(cmd) else { return false }
  self.leave(-1)
  true
}

///|
/// The address, if it differs from the document only in its fragment.
fn WebPage::fragment(self : WebPage, raw : String) -> String? {
  if self.port.capabilities.controls_navigation &&
    raw.contains("#") &&
    web_address(raw) is Some((url, _)) &&
    url.split("#").to_array()[0] ==
    self.report.peek().url.split("#").to_array()[0] {
    Some(url)
  } else {
    None
  }
}

///|
pub fn WebPage::load(self : WebPage, raw : String) -> Bool {
  if self.fragment(raw) is Some(url) {
    return self.navigate(Fragment(url))
  }
  self.open(raw, url => Load(url)) is Ok(_)
}

///|
fn WebPage::open(
  self : WebPage,
  raw : String,
  command : (String) -> WebCommand,
) -> Result[Unit, WebError] {
  match self.decide(Initial, raw) {
    Ok(url) =>
      if self.replace(command(url)) {
        Ok(())
      } else {
        Err(Unsupported)
      }
    Err(reason) => {
      if !(reason is Cancelled) {
        let address = match web_address(raw) {
          Some((url, _)) => url
          None => ""
        }
        self.navigate(Refused(reason, address)) |> ignore
      }
      Err(reason)
    }
  }
}

///|
pub fn WebPage::inline_html(self : WebPage, text : String) -> Bool {
  self.live &&
  text.length() <= 524288 &&
  self.replace(Inline(web_static_html(text)))
}

///|
/// The host owns the committed document and any provisional navigation.
/// A failed replacement never revokes the displayed document's channel.
pub fn WebPage::publish(
  self : WebPage,
  n : Int32,
  url : String,
  title : String,
  pending : String?,
  error : WebError?,
  back : Bool,
  forward : Bool,
) -> Unit {
  guard self.live else { return }
  if n != self.generation {
    self.queue.clear()
    self.generation = n
    self.origin = match web_address(url) {
      Some((_, origin)) => origin
      None => ""
    }
  }
  self.report.set({
    url,
    title,
    pending,
    error,
    can_back: back,
    can_forward: forward,
    loading: pending is Some(_),
    received: self.report.peek().received,
  })
  self.leave(self.generation)
}

///|
fn WebPage::channel(self : WebPage, s : String) -> Bool {
  self.live &&
  self.messages &&
  self.generation > 0 &&
  self.origin != "" &&
  s.length() <= 16384
}

///|
pub fn WebPage::receive(
  self : WebPage,
  n : Int32,
  origin : String,
  main : Bool,
  text : String,
) -> Bool {
  guard main &&
    self.channel(text) &&
    self.generation == n &&
    self.origin == origin &&
    self.queue.length() < 32 else {
    return false
  }
  self.queue.push(text)
  let old = self.report.peek()
  self.report.set({ ..old, received: old.received + 1, })
  true
}

///|
pub fn WebPage::take_message(self : WebPage) -> String? {
  if self.queue.is_empty() {
    None
  } else {
    Some(self.queue.remove(0))
  }
}

///|
pub fn WebPage::send(self : WebPage, s : String) -> Bool {
  self.channel(s) && (self.port.command)(Send(self.generation, s))
}

///|
pub fn WebPage::back(self : WebPage) -> Bool {
  self.live && self.port.capabilities.history && self.navigate(Back)
}

///|
pub fn WebPage::forward(self : WebPage) -> Bool {
  self.live && self.port.capabilities.history && self.navigate(Forward)
}

///|
pub fn WebPage::stop(self : WebPage) -> Unit {
  self.navigate(Stop) |> ignore
}

///|
pub fn WebPage::reload(self : WebPage) -> Bool {
  guard self.live && self.report.peek().url != "" else { return false }
  if self.port.capabilities.controls_navigation {
    self.navigate(Reload)
  } else {
    self.load(self.report.peek().url)
  }
}
