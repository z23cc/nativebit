///|
fn create(
  op : String,
  path : String,
  other : String,
  data : String,
  n : Int32,
  limit : Int32,
  count : Int32,
  offset : Int64,
  emit : FuncRef[(Int32, Int32, String) -> Unit],
) -> Int32 = "host" "files_create"

///|
fn pull(id : Int32) = "host" "files_pull"

///|
fn cancel(id : Int32) = "host" "files_cancel"

///|
let active : Map[Int32, (Int32, String) -> Unit] = Map([])

///|
pub fn files() -> @api.Port {
  @api.connect((q, emit) => {
    let id = create(
      q.action,
      q.path,
      q.other,
      @web.pack_bytes_view_u16(q.data[:]),
      q.data.length(),
      q.max_bytes,
      q.count,
      q.offset,
      fn(id, code, s) { if active.get(id) is Some(send) { send(code, s) } },
    )
    active[id] = (code, s) => {
      if code < 0 {
        emit(Err(@api.failure(code)))
      } else if q.action is ("read" | "range") {
        let b = Bytes::makei(s.length(), i => {
          s.code_unit_at(i).to_int().to_byte()
        })
        emit(Ok((b, "", false)))
      } else {
        emit(Ok((b"", s, code == 1)))
      }
    }
    (
      () => pull(id),
      () => {
        active.remove(id)
        cancel(id)
      },
    )
  })
}
