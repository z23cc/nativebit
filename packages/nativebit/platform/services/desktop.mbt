///|
extern "C" fn create(app : Int64) -> Int64 = "nb_services_new"

///|
extern "C" fn close(handle : Int64) = "nb_services_close"

///|
#borrow(code)
extern "C" fn take(handle : Int64, code : FixedArray[Int32]) -> Int32 = "nb_services_take"

///|
pub struct Desktop {
  pump : @svc.Pump
  mut handle : Int64
  priv post : (() -> Unit) -> Unit
  priv code : FixedArray[Int32]
}

///|
pub fn Desktop::new(post : (() -> Unit) -> Unit) -> Desktop {
  { post, pump: @svc.Pump::new(), handle: 0L, code: FixedArray::make(1, 0), }
}

///|
pub fn Desktop::attach(self : Desktop, app : Int64) -> (() -> Unit, () -> Unit) {
  guard self.handle == 0L else { return (() => (), () => ()) }
  self.handle = create(app)
  let stop = () => {
    if self.handle != 0L {
      self.pump.close()
      close(self.handle)
      self.handle = 0L
    }
  }
  (() => self.drain(), stop)
}

///|
fn Desktop::drain(self : Desktop) -> Unit {
  while self.handle != 0L {
    let ticket = take(self.handle, self.code)
    if ticket == 0 {
      break
    }
    self.pump.finish(ticket, self.code[0], post=self.post)
  }
}
