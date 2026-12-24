///|
extern "C" fn available() -> Bool = "nb_search_available"

///|
#borrow(text)
extern "C" fn submit(
  bus : Int64,
  ticket : Int32,
  op : Int32,
  text : String,
  n : Int32,
) -> Unit = "nb_search_submit"

///|
pub fn search(bus : @desktop.Desktop) -> @services.Op[@api.Request, Unit] {
  guard available() else { return @api.unsupported() }
  @api.connect((op, text, done) => {
    if bus.handle == 0L {
      done(Err(Closed))
      return () => ()
    }
    bus.pump.submit(
      ticket => submit(bus.handle, ticket, op, text, text.length()),
      code => if code == 0 { Ok(()) } else { Err(Os(code)) },
      done,
    )
  })
}
