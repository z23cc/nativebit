///|
extern "C" fn cf_html() -> Bool = "nb_clip_cf_html"

///|
extern "C" fn start(app : Int64) -> Int64 = "nb_clip_open"

///|
extern "C" fn stop(h : Int64) -> Unit = "nb_clip_close"

///|
extern "C" fn watch(h : Int64, mode : Int32) -> Int32 = "nb_clip_watch"

///|
#borrow(name, buf)
extern "C" fn read(
  h : Int64,
  name : Bytes,
  len : Int32,
  buf : Bytes,
  cap : Int32,
) -> Int32 = "nb_clip_read"

///|
#borrow(name, data, text, html)
extern "C" fn offer(
  h : Int64,
  name : Bytes,
  len : Int32,
  data : Bytes,
  n : Int32,
  text : String,
  units : Int32,
  html : Bytes,
  size : Int32,
  ttl : Int32,
) -> Int32 = "nb_clip_offer"

///|
pub fn open(app : Int64) -> (@api.Clipboard, () -> Unit) {
  let mut h = start(app)
  let mut listener : (() -> Unit)? = None
  let mut pending : (() -> Unit)? = None
  let clipboard = @api.connect(
    write=(fmt, data, text, html, ttl, done) => {
      let name = @utf8.encode(fmt)
      let fragment = if html == "" {
        b""
      } else if cf_html() {
        @clip_codec.write_cf_html(html)
      } else {
        @clip_codec.write_public_html(html)
      }
      if h == 0L {
        done(Err(Absent(Unsupported)))
      } else if offer(
          h,
          name,
          name.length(),
          data,
          data.length(),
          text,
          text.length(),
          fragment,
          fragment.length(),
          ttl,
        ) ==
        1 {
        done(Ok(()))
      } else {
        done(Err(Blocked))
      }
    },
    read=(fmt, done) => {
      if h == 0L {
        done(Err(Absent(Unsupported)))
        return
      }
      if pending is Some(_) {
        done(Err(Busy))
        return
      }
      let name = @utf8.encode(fmt)
      let poll = () => {
        if h == 0L {
          done(Err(Closed))
          return
        }
        let n = read(h, name, name.length(), b"", 0)
        if n == -3 {
          return
        }
        pending = None
        if n == -1 {
          done(Ok(None))
          return
        }
        if n < 0 || n > 16777216 {
          done(Err(if n == -4 { Invalid } else { Blocked }))
          return
        }
        let data = Bytes::make(n, 0)
        if n == 0 || read(h, name, name.length(), data, n) == n {
          done(Ok(Some(data)))
        } else {
          done(Err(Blocked))
        }
      }
      pending = Some(poll)
      poll()
    },
    watch=f => {
      guard h != 0L && watch(h, if f is Some(_) { 1 } else { 0 }) == 1 else {
        return false
      }
      listener = f
      true
    },
    close=() => {
      if h != 0L {
        stop(h)
        h = 0L
      }
      if pending is Some(f) {
        pending = None
        f()
      }
    },
  )
  (
    clipboard,
    () => {
      if pending is Some(f) {
        f()
      }
      if h != 0L && listener is Some(f) && watch(h, 2) == 1 {
        f()
      }
    },
  )
}
