///|
#borrow(op, path, other, data)
extern "C" fn create(
  op : String,
  path : String,
  other : String,
  data : Bytes,
  length : Int32,
  limit : Int32,
  count : Int32,
  offset : Int64,
) -> Int64 = "nb_files_create"

///|
extern "C" fn pull(id : Int64, bus : Int64, ticket : Int32) = "nb_files_pull"

///|
#borrow(out)
extern "C" fn result(id : Int64, out : Bytes, size : Int32) -> Int32 = "nb_files_result"

///|
extern "C" fn drop(id : Int64) = "nb_files_drop"

///|
pub fn files(bus : @desktop.Desktop, identifier~ : String = "") -> @api.Port {
  let active : Map[Int64, () -> Unit] = Map([])
  bus.on_close(() => {
    for cancel in active.values().to_array() {
      cancel()
    }
  })
  @api.connect((q, emit) => {
    let other = if q.action == "folder" { identifier } else { q.other }
    let mut cancel = () => ()
    let mut id = 0L
    let close = () => {
      if id != 0L {
        cancel()
        active.remove(id)
        drop(id)
        id = 0L
      }
    }
    let start = () => {
      if bus.handle == 0L {
        return emit(Err(Closed))
      }
      if q.action == "folder" &&
        (!@launch.identifier(other) || other is ("." | "..")) {
        return emit(Err(Invalid))
      }
      if id == 0L {
        id = create(
          q.action + "\u0000",
          q.path + "\u0000",
          other + "\u0000",
          q.data,
          q.data.length(),
          q.max_bytes,
          q.count,
          q.offset,
        )
        active[id] = close
      }
      cancel = bus.pump.submit(
        ticket => pull(id, bus.handle, ticket),
        code => Ok(code),
        fn(reply) {
          guard reply is Ok(code) else { return emit(Err(Busy)) }
          if code < 0 {
            return emit(Err(@api.failure(code)))
          }
          let n = result(id, b"", 0)
          if n < 0 {
            return emit(Err(Limit))
          }
          let bytes = Bytes::make(n, 0)
          result(id, bytes, n) |> ignore
          if q.action is ("read" | "range") {
            emit(Ok((bytes, "", false)))
          } else {
            let text = @utf16.decode_lossy(bytes[:], endianness=Little)
            emit(Ok((b"", text, code == 1)))
          }
        },
      )
    }
    (start, close)
  })
}
