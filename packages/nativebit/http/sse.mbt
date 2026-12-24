///|
#derive(Eq, Debug)
pub struct SseEvent {
  id : String
  event : String
  data : String
}

///|
priv struct Cursor {
  mut id : String
  mut delay : Int32
}

///|
priv struct Parser {
  cursor : Cursor
  receive : (SseEvent) -> Unit
  line : StringBuilder
  data : StringBuilder
  mut bytes : Int32
  mut size : Int32
  mut event : String
  mut id : String
  mut has_data : Bool
  mut first : Bool
  mut comment : Bool
  mut cr : Bool
}

///|
fn Parser::field(self : Parser) -> Unit {
  let line = self.line.to_string()
  self.line.reset()
  if line.is_empty() {
    if self.has_data {
      (self.receive)({
        id: self.id,
        event: if self.event.is_empty() {
          "message"
        } else {
          self.event
        },
        data: self.data.to_string(),
      })
      self.data.reset()
    }
    self.cursor.id = self.id
    self.event = ""
    self.has_data = false
    self.size = 0
    return
  }
  let (key, text) = line.split_once(":").unwrap_or((line[:], ""))
  let value = text.strip_prefix(" ").unwrap_or(text)
  match key {
    "data" => {
      if self.has_data {
        self.data.write_char('\n')
      }
      self.data.write_view(value)
      self.has_data = true
    }
    "event" => self.event = value.to_owned()
    "id" => if !value.contains_char('\u0000') { self.id = value.to_owned() }
    "retry" => {
      if value.is_empty() {
        return
      }
      let mut ms = 0
      for c in value {
        guard c >= '0' && c <= '9' else { return }
        ms = (ms * 10 + c.to_int() - 48).min(30000)
      }
      self.cursor.delay = ms.max(250)
    }
    _ => ()
  }
}

///|
fn Parser::feed(self : Parser, text : String, life : @signal.Scope) -> Bool {
  for c in text {
    if self.first {
      self.first = false
      if c == '\uFEFF' {
        continue
      }
    }
    let skip = c == '\n' && self.cr
    self.cr = c == '\r'
    if skip {
      continue
    }
    if c == '\n' || self.cr {
      self.field()
      self.bytes = 0
      if life.is_disposed() {
        break
      }
    } else {
      let width = utf8_width(c)
      self.bytes += width
      if self.bytes == width {
        self.comment = c == ':'
      }
      if !self.comment {
        self.size += width
      }
      guard self.bytes <= 65536 && self.size <= 1048576 else { return false }
      self.line.write_char(c)
    }
  }
  true
}

///|
fn event_type(headers : Headers) -> Bool {
  headers
  .iter()
  .any(h => {
    let media = h.1.split_once(";").map(p => p.0).unwrap_or(h.1[:])
    h.0.to_lower() == "content-type" &&
    media.trim().to_owned().to_lower() == "text/event-stream"
  })
}

///|
/// Each attempt uses the same scoped sender as a normal request. A blank
/// line commits the cursor. Disconnect discards the pending event.
pub fn subscribe(
  send : Send,
  driver : @signal.SceneDriver,
  owner : @signal.Scope,
  url : String,
  receive : (SseEvent) -> Unit,
  done : (Result[Unit, Failure]) -> Unit,
  headers~ : Headers = [],
  last_event_id~ : String = "",
  idle_ms~ : Int32 = 60000,
  redirects~ : Int32 = 5,
) -> () -> Unit {
  guard driver.owns_scope(owner) else {
    done(Err(Closed))
    return () => ()
  }
  let life = owner.child()
  let base = headers.filter(h => {
    !(h.0.to_lower() is ("accept" | "last-event-id"))
  })
  base.push(("Accept", "text/event-stream"))
  let cursor = { id: last_event_id, delay: 3000, }
  fn finish(result) {
    if !life.is_disposed() {
      life.dispose()
      done(result)
    }
  }
  fn connect() -> Unit {
    let fields = base.copy()
    if !cursor.id.is_empty() {
      fields.push(("Last-Event-ID", cursor.id))
    }
    let request = Call::new(
      Method::get(),
      url,
      headers=fields,
      idle_ms~,
      redirects~,
    )
    let parser : Parser = {
      cursor,
      receive,
      line: StringBuilder(),
      data: StringBuilder(),
      bytes: 0,
      size: 0,
      event: "",
      id: cursor.id,
      has_data: false,
      first: true,
      cr: false,
      comment: false,
    }
    let decoder = @streams.Utf8Decoder::new(262144)
    let offer = fn(update : Update) {
      match update {
        Data(_, OpaqueRedirect) => finish(Err(Protocol))
        Data(_, Head(204, _)) => finish(Ok(()))
        Data(_, Head(status, h)) =>
          if status != 200 || !event_type(h) {
            finish(Err(Protocol))
          }
        Data(_, Chunk(bytes)) => {
          let text = decoder.push(bytes) catch {
            _ => {
              finish(Err(Protocol))
              return
            }
          }
          if !parser.feed(text, life) {
            finish(Err(Limit))
          }
        }
        End(Ok(_) | Err(Network | Timeout(Idle))) => {
          if update is End(Ok(_)) {
            decoder.finish() catch {
              _ => {
                finish(Err(Protocol))
                return
              }
            }
          }
          let wait = life.child()
          let timer = driver.timer(wait, () => {
            wait.dispose()
            connect()
          })
          timer.start(cursor.delay)
        }
        End(Err(e)) => finish(Err(e))
        Progress(_) => ()
      }
    }
    if send(life, { ..request, event_stream: true, }, offer) is Err(e) {
      finish(Err(e))
    }
  }
  connect()
  () => life.dispose()
}

///|
fn utf8_width(c : Char) -> Int32 {
  match c.to_int() {
    0..<=127 => 1
    128..<=2047 => 2
    2048..<=65535 => 3
    _ => 4
  }
}
