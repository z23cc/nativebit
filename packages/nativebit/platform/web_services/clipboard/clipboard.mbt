///|
fn write(
  name : String,
  text : String,
  html : String,
  data : String,
  n : Int32,
  cb : FuncRef[(Int32) -> Unit],
) -> Unit = "host" "nb_clip_write"

///|
fn read(name : String, cb : FuncRef[(Int32, String) -> Unit]) -> Unit = "host" "nb_clip_read"

///|
fn watch(on : Bool, cb : FuncRef[() -> Unit]) -> Int32 = "host" "nb_clip_watch"

///|
fn cancel() -> Unit = "host" "nb_clip_cancel"

///|
let listening : Ref[(() -> Unit)?] = Ref(None)

///|
let pending : Ref[((Int32, String) -> Unit)?] = Ref(None)

///|
fn finish(n : Int32, s : String) -> Unit {
  if pending.val is Some(f) {
    pending.val = None
    f(n, s)
  }
}

///|
fn failure(code : Int32) -> @services.Failure {
  match code {
    -5 => Absent(Unsupported)
    -4 => Invalid
    -6 => Closed
    _ => Blocked
  }
}

///|
pub fn open() -> @api.Clipboard {
  @api.connect(
    write=(fmt, data, text, html, ttl, done) => {
      if ttl > 0 {
        done(Err(Absent(Unsupported)))
        return
      }
      if pending.val is Some(_) {
        done(Err(Busy))
        return
      }
      pending.val = Some((n, _) => {
        done(if n == 1 { Ok(()) } else { Err(failure(n)) })
      })
      write(fmt, text, html, @web.pack_bytes_view_u16(data[:]), data.length(), fn(
        code,
      ) {
        finish(code, "")
      })
    },
    read=(fmt, done) => {
      if pending.val is Some(_) {
        done(Err(Busy))
        return
      }
      pending.val = Some((n, s) => {
        if n == -1 {
          done(Ok(None))
        } else if n < 0 {
          done(Err(failure(n)))
        } else {
          done(
            Ok(
              Some(
                Bytes::makei(n, i => {
                  (s.code_unit_at(i / 2).to_int() >> (8 * (i % 2))).to_byte()
                }),
              ),
            ),
          )
        }
      })
      read(fmt, fn(n, s) { finish(n, s) })
    },
    watch=f => {
      if watch(f is Some(_), fn() { if listening.val is Some(send) { send() } }) ==
        0 {
        return false
      }
      listening.val = f
      true
    },
    close=() => {
      cancel()
      finish(-6, "")
    },
  )
}
