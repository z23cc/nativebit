///|
/// Expiry is an absolute Unix time in seconds. Use only content suitable for system search.
pub(all) struct Item {
  id : String
  group : String
  title : String
  text : String
  keywords : Array[String]
  thumbnail : Bytes?
  expires : Double?
}

///|
pub(all) enum Request {
  Index(Array[Item])
  Delete(Array[String])
  DeleteGroup(String)
}

///|
fn valid(s : String) -> Bool {
  !s.is_empty() && @utf8.encode(s).length() <= 512
}

///|
fn encode(request : Request) -> (Int32, String)? {
  match request {
    Index(items) => {
      guard items.length() <= 1000 else { return None }
      for item in items {
        guard valid(item.id) &&
          valid(item.group) &&
          @utf8.encode(item.title).length() <= 1024 &&
          @utf8.encode(item.text).length() <= 65536 else {
          return None
        }
        if item.thumbnail is Some(bytes) && bytes.length() > 262144 {
          return None
        }
        if item.expires is Some(t) && !t.is_finite() {
          return None
        }
      }
      let payload : Array[Json] = items.map(i => {
        "id": Json::string(i.id),
        "group": Json::string(i.group),
        "title": Json::string(i.title),
        "text": Json::string(i.text),
        "keywords": Json::array(i.keywords.map(s => Json::string(s))),
        "thumbnail": i.thumbnail
        .map(b => Json::string(@base64.encode(b)))
        .unwrap_or(Json::null()),
        "expires": i.expires.map(t => Json::number(t)).unwrap_or(Json::null()),
      })
      Some((0, Json::array(payload).stringify()))
    }
    Delete(ids) => {
      guard ids.length() <= 1000 && ids.iter().all(valid) else { return None }
      Some((1, Json::array(ids.map(s => Json::string(s))).stringify()))
    }
    DeleteGroup(group) =>
      if valid(group) {
        Some((2, Json::array([Json::string(group)]).stringify()))
      } else {
        None
      }
  }
}

///|
pub fn unsupported() -> @services.Op[Request, Unit] {
  @services.Op::absent()
}

///|
pub fn connect(
  send : (Int32, String, (Result[Unit, @services.Failure]) -> Unit) -> () -> Unit,
) -> @services.Op[Request, Unit] {
  {
    status: () => Available,
    call: (request, done) => {
      match encode(request) {
        Some((op, text)) => send(op, text, done)
        None => {
          done(Err(Invalid))
          () => ()
        }
      }
    },
  }
}
