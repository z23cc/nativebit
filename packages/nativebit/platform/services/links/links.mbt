///|
#borrow(value)
extern "C" fn send(
  queue : Int64,
  ticket : Int32,
  action : Int32,
  value : String,
  length : Int32,
) = "nb_links_send"

///|
fn decode(code : Int32) -> Result[@api.Receipt, @services.Failure] {
  match code {
    0 => Ok(Submitted)
    -2147483648 => Err(Invalid)
    _ => Err(Os(code))
  }
}

///|
pub fn links(bus : @desktop.Desktop) -> @api.Links {
  let status = () => {
    if bus.handle == 0L {
      @services.Unsupported
    } else {
      Available
    }
  }
  let submit = (
    action,
    value : String,
    done : (Result[@api.Receipt, @services.Failure]) -> Unit,
  ) => {
    if bus.handle == 0L {
      done(Err(Absent(Unsupported)))
      return () => ()
    }
    if !@api.valid_target(value) {
      done(Err(Invalid))
      return () => ()
    }
    bus.pump.submit(
      id => send(bus.handle, id, action, value, value.length()),
      decode,
      done,
    )
  }
  {
    open_url: @api.Url::checked({
      status,
      call: (q, f) => submit(0, q.value, f),
    }),
    open: { status, call: (q, f) => submit(1, q, f), },
    reveal: { status, call: (p, f) => submit(3, p, f), },
    trash: { status, call: (p, f) => submit(4, p, f), },
  }
}
