///|
#cfg(not(platform="windows"))
#borrow(c, s)
extern "C" fn sample(c : FixedArray[Int64], s : String) = "nb_sample"

///|
#borrow(c, s)
extern "C" fn share(c : FixedArray[Int64], s : String) = "nb_share"

///|
#cfg(not(platform="windows"))
#borrow(c, s)
extern "C" fn preview(c : FixedArray[Int64], s : String) = "nb_preview"

///|
#borrow(c, s)
extern "C" fn alert(c : FixedArray[Int64], s : String) = "nb_alert"

///|
pub(all) struct Panels {
  app : Int64
  window : UInt32
  bus : @desktop.Desktop
}

///|
fn Panels::wire(
  self : Panels,
  send : (FixedArray[Int64], String) -> Unit,
) -> @api.Wire {
  let bus = self.bus
  guard bus.handle != 0L && self.app != 0L else { return None }
  let window = self.window.to_int64()
  Some((s, done) => {
    let start = (id : Int32) => {
      let t = id.to_int64()
      send([bus.handle, t, self.app, window, s.length().to_int64()], s)
    }
    bus.pump.submit(start, @api.decode, done)
  })
}

///|
pub fn Panels::message(self : Panels) -> @services.Op[@api.Message, Int32] {
  @api.message(self.wire(alert))
}

///|
pub fn Panels::share(
  self : Panels,
) -> @services.Op[(@api.Share, @nb.Rect), @api.Receipt] {
  @api.share(self.wire(share))
}

///|
#cfg(not(platform="windows"))
pub fn Panels::pick(self : Panels) -> (((@nb.Color?) -> Unit) -> Unit)? {
  @api.picker(self.wire(sample))
}

///|
#cfg(platform="windows")
pub fn Panels::pick(_self : Panels) -> (((@nb.Color?) -> Unit) -> Unit)? {
  None
}

///|
pub type PreviewOp = @services.Op[@api.Preview, @api.Receipt]

///|
#cfg(not(platform="windows"))
pub fn Panels::preview(self : Panels) -> PreviewOp {
  @api.preview(self.wire(preview))
}

///|
#cfg(platform="windows")
pub fn Panels::preview(_self : Panels) -> PreviewOp {
  @services.Op::absent()
}

///|
#borrow(c, data)
extern "C" fn print_pdf(c : FixedArray[Int64], data : Bytes) = "nb_print"

///|
#cfg(platform="windows")
fn payload(pdf : @pdf.PreparedPdf) -> Bytes? {
  pdf.vectors()
}

///|
#cfg(not(platform="windows"))
fn payload(pdf : @pdf.PreparedPdf) -> Bytes? {
  Some(pdf.bytes)
}

///|
pub fn Panels::printer(self : Panels) -> @api.Printer {
  let bus = self.bus
  guard bus.handle != 0L && self.app != 0L else {
    return @services.Op::absent()
  }
  {
    status: () => Available,
    call: (pdf, done) => {
      guard payload(pdf) is Some(data) else {
        done(Err(Invalid))
        return () => ()
      }
      let send = (t : Int32) => {
        print_pdf(
          [
            bus.handle,
            t.to_int64(),
            self.app,
            self.window.to_int64(),
            data.length().to_int64(),
          ],
          data,
        )
      }
      bus.pump.submit(
        send,
        code => @api.decode(code).map(_ => @api.Receipt::Submitted),
        done,
      )
    },
  }
}
