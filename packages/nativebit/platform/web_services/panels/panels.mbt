///|
fn available(mode : Int32) -> Bool = "host" "panel_supported"

///|
fn send(
  mode : Int32,
  t : Int32,
  s : String,
  done : FuncRef[(Int32, Int32) -> Unit],
) -> Unit = "host" "panel_send"

///|
let pump : @services.Pump = @services.Pump::new()

///|
fn wire(mode : Int32) -> @api.Wire {
  guard available(mode) else { return None }
  Some((s, done) => {
    let start = t => send(mode, t, s, fn(i, c) { pump.finish(i, c) })
    pump.submit(start, @api.decode, done)
  })
}

///|
pub fn pick() -> (((@nb.Color?) -> Unit) -> Unit)? {
  @api.picker(wire(0))
}

///|
pub fn share() -> @services.Op[(@api.Share, @nb.Rect), @api.Receipt] {
  @api.share(wire(1))
}

///|
fn print_pdf(
  t : Int32,
  data : String,
  n : Int32,
  done : FuncRef[(Int32, Int32) -> Unit],
) -> Unit = "host" "panel_print"

///|
pub fn printer() -> @api.Printer {
  guard available(2) else { return @services.Op::absent() }
  {
    status: () => Available,
    call: (doc, done) => {
      let start = t => {
        print_pdf(
          t,
          @web.pack_bytes_view_u16(doc.bytes[:]),
          doc.bytes.length(),
          fn(i, c) { pump.finish(i, c) },
        )
      }
      pump.submit(
        start,
        code => @api.decode(code).map(_ => @api.Receipt::Submitted),
        done,
      )
    },
  }
}
