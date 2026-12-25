///|
pub(all) struct Entry {
  data : Bytes
  tag : String
  modified : String
  control : String
}

///|
/// Reads return the record and its age in seconds. Writing None invalidates it.
pub(all) struct Disk {
  read : (String, Int32, (Entry?, Int32) -> Unit) -> Unit
  write : (String, Entry?) -> Unit
}

///|
priv struct Job {
  scope : @signal.Scope
  visible : () -> Bool
  start : () -> Unit
}

///|
struct Pictures {
  driver : @signal.SceneDriver
  owner : @signal.Scope
  send : @http.Send
  disk : Disk?
  limit : Int32
  loopback : Bool
  queue : Map[String, Job]
  schedule : () -> Unit
  board : Board
}

///|
pub fn Pictures::new(
  driver : @signal.SceneDriver,
  owner : @signal.Scope,
  send : @http.Send,
  disk? : Disk,
  limit~ : Int32 = 8388608,
  loopback~ : Bool = false,
  capacity~ : Int32 = 4,
) -> Pictures {
  let queue : Map[String, Job] = Map([])
  let mut active = 0
  let timer = driver.timer(owner, () => {
    while active < capacity.max(1) && !queue.is_empty() {
      let url = queue
        .keys()
        .find_first(k => (queue[k].visible)())
        .unwrap_or(queue.keys().next().unwrap())
      let job = queue.remove_and_get(url).unwrap()
      active += 1
      job.scope.on_cleanup(() => active -= 1)
      (job.start)()
    }
  })
  {
    driver,
    owner,
    send,
    disk,
    limit,
    loopback,
    queue,
    schedule: () => if !timer.is_pending() { timer.start(16) },
    board: Board::new(driver, owner),
  }
}

///|
fn allowed(url : String, loopback : Bool) -> Bool {
  guard url.length() <= 8192 else { return false }
  if url.has_prefix("https://") {
    return true
  }
  guard loopback && url.has_prefix("http://127.0.0.1") else { return false }
  let tail = url[16:]
  tail.is_empty() ||
  tail.has_prefix("/") ||
  (
    tail.has_prefix(":") &&
    tail[1:].split("/").next() is Some(port) &&
    !port.is_empty() &&
    port.iter().all(c => c >= '0' && c <= '9')
  )
}

///|
pub fn Pictures::source(self : Pictures, url : String) -> @signal.ImageSource {
  self.driver
  .image_cache()
  .loader("url:" + url, (visible, done) => {
    guard !self.owner.is_disposed() && allowed(url, self.loopback) else {
      done(Err("Picture URL unavailable"))
      return () => ()
    }
    let scope = self.owner.child()
    let load = self.board.open(url, scope)
    scope.on_cleanup(() => {
      // The address may be in the queue again by now.
      if self.queue.get(url) is Some(job) && physical_equal(job.scope, scope) {
        self.queue.remove(url)
      }
      if self.owner.is_disposed() {
        done(Err("Picture owner disposed"))
      }
      if !self.queue.is_empty() {
        (self.schedule)()
      }
    })
    let start = () => {
      let finish = result => {
        if !scope.is_disposed() {
          load.answer = match result {
            Ok(_) => Ready
            Err(message) => Failed(message)
          }
          scope.dispose()
          done(result)
        }
      }
      let read = fn(entry : Entry?, age : Int32) {
        guard !scope.is_disposed() else { return }
        if entry is Some(e) && age < max_age(e.control) {
          finish(Ok(e.data))
        } else {
          self.fetch(scope, load, url, entry, 0, finish)
        }
      }
      match self.disk {
        Some(d) => (d.read)(url, self.limit, read)
        None => read(None, 0)
      }
    }
    self.queue[url] = { scope, visible, start, }
    (self.schedule)()
    () => scope.dispose()
  })
}

///|
pub fn Pictures::retry(self : Pictures, url : String) -> Unit {
  self.driver.image_cache().reload("url:" + url)
}

///|
fn max_age(control : String) -> Int32 {
  let mut seconds = 0
  for field in control.split(",") {
    let part = field.trim()
    if part.has_prefix("no-cache") || part == "no-store" {
      return 0
    }
    if part.has_prefix("max-age=") {
      seconds = @string.parse_int(part[8:]) catch { _ => 0 }
    }
  }
  seconds
}

///|
fn Pictures::fetch(
  self : Pictures,
  scope : @signal.Scope,
  load : Load,
  url : String,
  cached : Entry?,
  attempt : Int32,
  finish : (Result[Bytes, String]) -> Unit,
) -> Unit {
  let headers = []
  if cached is Some(e) {
    if e.tag != "" {
      headers.push(("If-None-Match", e.tag))
    }
    if e.modified != "" {
      headers.push(("If-Modified-Since", e.modified))
    }
  }
  let call = @http.Call::new(
    @http.Method::get(),
    url,
    headers~,
    max_download=self.limit,
    browser_cache=true,
  )
  let mut status = 0
  let mut wildcard = false
  let mut total : Int64? = None
  let fields : Map[String, String] = Map([])
  let data = @buffer.Buffer()
  let offer = fn(update : @http.Update) {
    match update {
      Data(_, OpaqueRedirect) => ()
      Data(_, Head(n, h)) => {
        status = n
        for (key, value) in h {
          let name = key.to_lower()
          if name == "vary" && value.split(",").any(v => v.trim() == "*") {
            wildcard = true
          }
          fields[name] = if name == "cache-control" && fields.contains(name) {
            fields[name] + "," + value
          } else {
            value
          }
        }
        if status == 200 {
          total = if fields.contains("content-encoding") {
            None
          } else {
            fields
            .get("content-length")
            .bind(n => Some(@string.parse_int64(n)) catch { _ => None })
          }
          self.board.arrived(load, 0, total)
        }
      }
      Data(_, Chunk(chunk)) =>
        if status == 200 {
          data.write_bytesview(chunk[:])
          self.board.arrived(load, data.length(), total)
        }
      Progress(_) => ()
      End(result) => {
        self.board.rest(load)
        if attempt < 2 &&
          (
            status >= 500 ||
            (status < 400 && result is Err(Network | Timeout(_)))
          ) {
          self.driver
          .timer(scope, () => {
            self.fetch(scope, load, url, cached, attempt + 1, finish)
          })
          .start(250 << attempt)
          return
        }
        guard result is Ok(_) else {
          return finish(Err("Picture request failed"))
        }
        let empty : Entry = { data: b"", tag: "", modified: "", control: "", }
        let old = if status == 304 { cached.unwrap_or(empty) } else { empty }
        let bytes = if status == 200 { data.to_bytes() } else { old.data }
        let mime = fields.get("content-type").unwrap_or("").to_lower()
        guard !bytes.is_empty() && !mime.has_prefix("text/html") else {
          return finish(Err("HTTP \{status}"))
        }
        let _ = @engine.read_image_header(bytes) catch {
          _ => return finish(Err("Invalid picture"))
        }
        if self.disk is Some(d) {
          let control = fields
            .get("cache-control")
            .unwrap_or(old.control)
            .to_lower()
          let tag = fields.get("etag").unwrap_or(old.tag)
          let modified = fields.get("last-modified").unwrap_or(old.modified)
          let keep = !control.contains("no-store") &&
            !wildcard &&
            (max_age(control) > 0 || tag != "" || modified != "")
          (d.write)(
            url,
            if keep {
              Some({ data: bytes, tag, modified, control, })
            } else {
              None
            },
          )
        }
        finish(Ok(bytes))
      }
    }
  }
  if (self.send)(scope, call, offer) is Err(_) {
    finish(Err("Picture unavailable"))
  }
}

///|
/// Read the file ahead of display. Visible nodes have priority. No slot
/// is taken for a duplicate URL or a memory hit.
pub fn Pictures::prefetch(self : Pictures, url : String) -> (() -> Unit)? {
  guard !self.owner.is_disposed() && allowed(url, self.loopback) else {
    return None
  }
  self.driver
  .image_cache()
  .prefetch(self.source(url), admit=self.queue.length() < 32)
}
