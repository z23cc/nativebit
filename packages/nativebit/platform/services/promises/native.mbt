///|
#borrow(buf, size)
extern "C" fn call(
  key : Int64,
  op : Int32,
  i : Int32,
  limit : Int64,
  buf : FixedArray[Byte],
  size : FixedArray[Int64],
) -> Int32 = "nb_promise"

///|
#borrow(name, kind)
extern "C" fn offer(
  key : Int64,
  op : Int32,
  wid : UInt32,
  name : String,
  n : Int32,
  kind : String,
  t : Int32,
  size : Int64,
) -> Int64 = "nb_offer"

///|
/// Called by the app's service hook. A second open replaces the previous listener.
pub fn open(app : Int64) -> @api.Port {
  let buf = FixedArray::make(32768, b'\x00')
  let size = FixedArray::make(1, -1L)
  let read = (key, op, i) => call(key, op, i, 0L, buf, size)
  guard read(0L, 0, 0) > 0 else { return @api.Port::unsupported() }
  let text = n => @utf8.decode(Bytes::from_array(buf)[:n]) catch { _ => "" }
  @api.connect(
    @effects.listen_promises,
    key => {
      Array::makei(read(key, 1, 0), i => {
        let name = text(read(key, 2, i))
        let known = if size[0] < 0L { None } else { Some(size[0]) }
        @api.Info::new(name, file_type=text(read(key, 3, i)), size?=known)
      })
    },
    (key, limit) => call(key, 4, 0, limit, buf, size),
    (key, i) => {
      match read(key, 5, i) {
        0 => None
        -2 => Some(Err(Invalid))
        -3 => Some(Err(Cancelled))
        n if n < 0 => Some(Err(Os(n)))
        n => Some(Ok(text(n)))
      }
    },
    key => ignore(read(key, 6, 0)),
    begin=(wid, info) => {
      offer(
        app,
        2,
        wid,
        info.name,
        info.name.length(),
        info.file_type,
        info.file_type.length(),
        info.size.unwrap_or(-1L),
      )
    },
    step=(key, op, path) => {
      offer(key, op, 0U, path, path.length(), "", 0, -1L).to_int()
    },
  )
}
