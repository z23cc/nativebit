///|
priv type Handle

///|
#borrow(app, url, data)
extern "C" fn start(
  bus : Int64,
  ticket : Int32,
  app : Bytes,
  url : Bytes,
  limit : Int32,
  budget : Int32,
  data : Bytes,
) -> Handle = "nb_picture_start"

///|
#borrow(job)
extern "C" fn result(job : Handle) -> Bytes = "nb_picture_result"

///|
fn decode(bytes : Bytes, limit : Int32) -> @picture.Entry? {
  guard bytes.find(b"\x00") is Some(i) && bytes.length() - i - 1 <= limit else {
    return None
  }
  guard @utf8.decode_lossy(bytes[:i]).split("\n").to_array()
    is [tag, modified, control] else {
    return None
  }
  Some({
    tag: tag.to_owned(),
    modified: modified.to_owned(),
    control: control.to_owned(),
    data: bytes[i + 1:].to_owned(),
  })
}

///|
pub fn disk(
  bus : @desktop.Desktop,
  app : String,
  budget~ : Int32 = 67108864,
) -> @picture.Disk {
  let name = @utf8.encode("nb-" + app + ".pictures") + b"\x00"
  fn submit(
    url : String,
    limit : Int32,
    data : Bytes,
    done : (@picture.Entry?, Int32) -> Unit,
  ) {
    guard bus.handle != 0L && @launch.identifier(app) && budget > 16 else {
      return done(None, 0)
    }
    let mut job = None
    bus.pump.submit(
      id => {
        job = Some(
          start(bus.handle, id, name, @utf8.encode(url), limit, budget, data),
        )
      },
      age => Ok(age),
      outcome => {
        guard outcome is Ok(age) &&
          age >= 0 &&
          limit >= 0 &&
          job is Some(handle) else {
          return done(None, 0)
        }
        done(decode(result(handle), limit), age)
      },
    )
    |> ignore
  }
  {
    read: (url, limit, done) => submit(url, limit.max(0), b"", done),
    write: (url, entry) => {
      let bytes = match entry {
        Some(e) =>
          @utf8.encode("\{e.tag}\n\{e.modified}\n\{e.control}\u0000") + e.data
        None => b""
      }
      submit(url, -1, bytes, (_, _) => ())
    },
  }
}
