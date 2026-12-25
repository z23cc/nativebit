///|
#derive(Eq, Debug)
pub(all) enum WebDownloadState {
  Asking
  /// The bytes so far.
  Running(Int64)
  Done
  Failed(WebError)
}

///|
/// A file that a page offers. Nothing is written until the application names a
/// place, and it can do that later, for example after a save panel.
pub struct WebDownload {
  /// Where the file comes from, after all redirects.
  url : String
  /// Safe as the name of a file on every system.
  name : String
  total : Int64?
  state : Memo[WebDownloadState]
  priv id : Int32
  priv now : Signal[WebDownloadState]
  // Ends with the last state and not with the page: a computed value stops with its scope.
  priv scope : Scope
  priv files : Map[Int32, WebDownload]
  priv command : (WebCommand) -> Bool
}

///|
/// Start writing. False if the path is relative, a folder or a file that is
/// there already without `overwrite`. The application can then name another one.
pub fn WebDownload::save(
  self : WebDownload,
  path : String,
  overwrite~ : Bool = false,
) -> Bool {
  guard self.now.peek() is Asking &&
    path.length() <= 8192 &&
    !path.contains("\u{0}") &&
    (self.command)(Save(self.id, path, overwrite)) else {
    return false
  }
  self.now.set(Running(0L))
  true
}

///|
/// Before or after `save`. What is written so far is deleted. A file that has
/// its place already stays there, and the download is `Done`.
pub fn WebDownload::cancel(self : WebDownload) -> Unit {
  if self.now.peek() is (Asking | Running(_)) {
    let placed = (self.command)(Drop(self.id))
    self.finish(if placed { Done } else { Failed(Cancelled) })
  }
}

///|
fn WebDownload::finish(self : WebDownload, state : WebDownloadState) -> Unit {
  guard self.now.peek() is (Asking | Running(_)) else { return }
  self.files.remove(self.id)
  self.now.set(state)
  self.state.peek() |> ignore
  self.scope.dispose()
}

///|
/// The host asks about an address that would become a file. Unlike `decide`,
/// this leaves a navigation that waits for its answer alone.
pub fn WebPage::permits(
  self : WebPage,
  kind : WebNavigation,
  raw : String,
) -> Bool {
  self.live &&
  web_address(raw) is Some((url, _)) &&
  url == raw &&
  (self.allow)(url, kind) &&
  self.live
}

///|
/// The host holds a file with this number and waits for `Save` or `Drop`.
pub fn WebPage::offer(
  self : WebPage,
  id : Int32,
  url : String,
  name : String,
  total : Int64?,
) -> Unit {
  guard self.live && self.on_download is Some(handler) else { return }
  let scope = Scope::root(self.scope.graph)
  let now = scope.signal(WebDownloadState::Asking)
  let file : WebDownload = {
    url,
    name: web_file_name(name),
    total,
    state: scope.memo(() => now.get()),
    id,
    now,
    scope,
    files: self.files,
    command: self.port.command,
  }
  self.files[id] = file
  handler(file)
}

///|
/// Everything after `save`. A final state ends the number.
pub fn WebPage::advance(
  self : WebPage,
  id : Int32,
  state : WebDownloadState,
) -> Unit {
  guard self.live && self.files.get(id) is Some(file) else { return }
  if state is (Done | Failed(_)) {
    file.finish(state)
  } else if file.now.peek() is Running(_) {
    file.now.set_if_changed(state) |> ignore
  }
}

///|
/// The last part of a name from the network. It cannot leave its folder, hide,
/// look like another type or name a Windows device.
fn web_file_name(raw : String) -> String {
  let mut from = 0
  for i in 0..<raw.length() {
    if raw[i] is (47 | 92) {
      from = i + 1
    }
  }
  let out = StringBuilder()
  for c in raw[from:].to_owned() {
    let n = c.to_int()
    // Control characters, and those that turn the direction of the text.
    if n < 32 ||
      (n >= 127 && n < 160) ||
      n == 0x61c ||
      n == 0xfeff ||
      (n >= 0x200b && n <= 0x200f) ||
      (n >= 0x2028 && n <= 0x202e) ||
      (n >= 0x2060 && n <= 0x206f) ||
      (n >= 0xd800 && n < 0xe000) {
      continue
    }
    out.write_char(
      if c is ('<' | '>' | ':' | '"' | '|' | '?' | '*') {
        '_'
      } else {
        c
      },
    )
  }
  let mut s = out.to_string()
  let mut from = 0
  while from < s.length() && s[from] is (32 | 46) {
    from += 1
  }
  s = web_file_end(s[from:].to_owned(), s.length())
  // A long name keeps a short extension.
  if s.length() > 199 {
    let dot = s.rev_find(".").unwrap_or(0)
    let tail = if s.length() - dot <= 20 { s[dot:].to_owned() } else { "" }
    s = web_file_end(s, 199 - tail.length()) + tail
  }
  let stem = s.split(".").to_array()[0].to_owned().to_upper().trim().to_owned()
  let device = stem is ("CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$") ||
    (
      stem.length() == 4 &&
      (stem.has_prefix("COM") || stem.has_prefix("LPT")) &&
      (stem[3] is (48..<=57) || stem[3] is (0xb9 | 0xb2 | 0xb3))
    )
  if s == "" {
    "download"
  } else if device {
    "_" + s
  } else {
    s
  }
}

///|
/// At most `max` units, without a dot, a space or half a character at the end.
fn web_file_end(s : String, max : Int32) -> String {
  let mut end = if s.length() < max { s.length() } else { max }
  if end > 0 && end < s.length() && (s[end - 1] & 0xfc00) == 0xd800 {
    end -= 1
  }
  while end > 0 && s[end - 1] is (32 | 46) {
    end -= 1
  }
  s[:end].to_owned()
}
