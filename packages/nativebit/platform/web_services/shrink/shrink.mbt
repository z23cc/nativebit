///|
fn start(
  file : String,
  size : Int32,
  mime : String,
  max_side : Int32,
  quality : Int32,
  done : FuncRef[(Int32, Int32, String) -> Unit],
) -> Int32 = "host" "nb_shrink_start"

///|
fn cancel(id : Int32) -> Unit = "host" "nb_shrink_cancel"

///|
fn read_file(
  key : String,
  max_bytes : Int32,
  done : FuncRef[(Int32, Int32, String) -> Unit],
) -> Int32 = "host" "nb_shrink_read"

///|
fn unpack(file : String, size : Int32) -> Bytes {
  Bytes::makei(size, i => {
    (file.code_unit_at(i / 2).to_int() >> (8 * (i % 2))).to_byte()
  })
}

///|
let reads : Map[Int32, (@signal.Scope, (Bytes?) -> Unit)] = Map([])

///|
/// The bytes of a file from the file dialog, a paste or a drop, by its key.
/// `None` when the key was used before, the file cannot be read or has more
/// than `max_bytes`. Nothing is answered once `scope` is gone.
pub fn read(
  scope : @signal.Scope,
  key : String,
  done : (Bytes?) -> Unit,
  max_bytes~ : Int32 = 67108864,
) -> Unit {
  guard !scope.is_disposed() else { return }
  let work = scope.child()
  let id = read_file(key, max_bytes, fn(id, size, file) {
    if reads.remove_and_get(id) is Some((work, done)) {
      work.dispose()
      done(if size < 0 { None } else { Some(unpack(file, size)) })
    }
  })
  reads[id] = (work, done)
  work.on_cleanup(() => reads.remove(id))
}

///|
let answers : Map[Int32, @api.Answer] = Map([])

///|
/// Shrinks pictures in a worker of the page. Pair with `setup: connectShrink`
/// from `shrink.mjs`.
pub fn open() -> @api.Port {
  @api.Port::new((request, done) => {
    // Nothing in a browser tells the size before the pixels are there.
    guard request.mime != "" else {
      done(Err(UnknownFormat))
      return () => ()
    }
    let id = start(
      @web.pack_bytes_view_u16(request.bytes[:]),
      request.bytes.length(),
      request.mime,
      request.max_side,
      request.quality,
      fn(id, code, file) {
        if answers.remove_and_get(id) is Some(done) {
          done(
            match code {
              2 => Err(Corrupt)
              3 => Err(UnknownFormat)
              4 => Err(OutOfMemory)
              n if n < 0 => Ok(unpack(file, -n))
              _ => Err(Unavailable)
            },
          )
        }
      },
    )
    answers[id] = done
    () => cancel(id)
  })
}
