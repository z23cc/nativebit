///|
#borrow(block)
extern "C" fn absolute(block : String) -> Bool = "nb_proc_absolute"

///|
#borrow(block)
extern "C" fn start(
  block : String,
  n : Int32,
  argc : Int32,
  use_parent : Bool,
  max : Int64,
) -> Int64 = "nb_proc_start"

///|
extern "C" fn pull(id : Int64, bus : Int64, ticket : Int32) = "nb_proc_next"

///|
#borrow(buf)
extern "C" fn result(id : Int64, buf : Bytes) -> Int32 = "nb_proc_result"

///|
#borrow(data)
extern "C" fn input(id : Int64, data : Bytes, n : Int32) -> Bool = "nb_proc_input"

///|
extern "C" fn drop(id : Int64) = "nb_proc_drop"

///|
pub fn processes(bus : @desktop.Desktop) -> @api.Port {
  let live : Map[Int64, () -> Unit] = Map([])
  bus.on_close(() => live.values().to_array().each(f => f()))
  @api.connect((scope, block, argc, use_parent, max, receive) => {
    guard bus.handle != 0L else { return Err(Closed) }
    guard absolute(block) else { return Err(Invalid) }
    let child = scope.child()
    let mut id = 0L
    let mut cancel = () => ()
    child.on_cleanup(() => {
      cancel()
      if id != 0L {
        live.remove(id)
        drop(id)
        id = 0L
      }
    })
    fn next() -> Unit {
      cancel = bus.pump.submit(
        ticket => {
          if id == 0L {
            id = start(block, block.length(), argc, use_parent, max)
            if id == 0L {
              bus.pump.finish(ticket, -1)
              return
            }
            live[id] = () => child.dispose()
          }
          pull(id, bus.handle, ticket)
        },
        code => Ok(code),
        fn(reply) {
          let event : @api.Event = match reply {
            Ok(1 | 2) => {
              let buf = Bytes::make(65536, 0)
              let data = buf[:result(id, buf)].to_owned()
              if reply is Ok(1) {
                Stdout(data)
              } else {
                Stderr(data)
              }
            }
            Ok(3) => Writable
            Ok(4) => Exited(result(id, b""))
            Ok(5) => InputClosed
            Ok(-2) => Limit
            _ => Failed
          }
          let started = id != 0L
          if event is (Exited(_) | Limit | Failed) {
            child.dispose()
          }
          if started {
            receive(event)
          }
          if !child.is_disposed() {
            next()
          }
        },
      )
    }
    next()
    guard id != 0L else { return Err(Busy) }
    Ok({
      write: b => id != 0L && input(id, b, b.length()),
      close_stdin: () => if id != 0L { input(id, b"", -1) |> ignore },
      kill: () => if id != 0L { input(id, b"", -2) |> ignore },
    })
  })
}
