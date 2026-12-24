///|
extern "C" fn open(q : Int64) -> Int64 = "nb_families_new"

///|
extern "C" fn arm(h : Int64, ticket : Int32) = "nb_families_arm"

///|
#borrow(out)
extern "C" fn read(h : Int64, out : FixedArray[Byte], n : Int32) -> Int32 = "nb_families_read"

///|
/// Listen until the scope or desktop queue is closed.
pub fn installed_families(
  bus : @desktop.Desktop,
  sc : @signal.Scope,
  done : (@signal.FontNames) -> Unit,
) -> Unit {
  guard !sc.is_disposed() else { return }
  let h = if bus.handle == 0L { 0L } else { open(bus.handle) }
  guard h != 0L else { return done(@signal.decode_font_names("")) }
  let mut live = true
  let mut first = true
  let close = () => {
    if live {
      live = false
      arm(h, 0)
    }
  }
  sc.on_cleanup(close)
  bus.on_close(close)
  if bus.watch(t => {
      guard live else { return false }
      let result = if first {
        first = false
        None
      } else {
        let n = read(h, [], 0)
        let buf = FixedArray::make(n, b'\x00')
        read(h, buf, n) |> ignore
        Some(
          @signal.decode_font_names(
            @utf8.decode_lossy(Bytes::from_array(buf[:])),
          ),
        )
      }
      arm(h, t)
      if result is Some(r) {
        done(r)
      }
      true
    })
    is Err(_) {
    close()
    done(@signal.decode_font_names(""))
  }
}
