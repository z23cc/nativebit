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
  priv finalizers : Array[() -> Unit]
  priv watches : Map[Int32, (Int32) -> Bool]
  priv post : (() -> Unit) -> Unit
  priv code : FixedArray[Int32]
}

///|
pub fn Desktop::new(post : (() -> Unit) -> Unit) -> Desktop {
  {
    post,
    finalizers: [],
    watches: {},
    pump: @svc.Pump::new(),
    handle: 0L,
    code: FixedArray::make(1, 0),
  }
}

///|
pub fn Desktop::on_close(self : Desktop, f : () -> Unit) -> Unit {
  self.finalizers.push(f)
}

///|
pub fn Desktop::attach(self : Desktop, app : Int64) -> (() -> Unit, () -> Unit) {
  guard self.handle == 0L else { return (() => (), () => ()) }
  self.handle = create(app)
  let stop = () => {
    if self.handle != 0L {
      for f in self.finalizers {
        f()
      }
      self.finalizers.clear()
      self.watches.clear()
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
    if self.watches.get(ticket) is Some(rearm) {
      if rearm(ticket) {
        continue
      }
      self.watches.remove(ticket)
      self.pump.finish(ticket, self.code[0])
      continue
    }
    self.pump.finish(ticket, self.code[0], post=self.post)
  }
}

///|
/// Reserve a recurring worker notification. Return true only after acquiring
/// a new native hold on this ticket. Runs inline before any app posts.
pub fn Desktop::watch(
  self : Desktop,
  arm : (Int32) -> Bool,
) -> Result[Unit, @svc.Failure] {
  guard self.handle != 0L else { return Err(Closed) }
  let mut result = Ok(())
  self.pump.submit(
    id => if arm(id) { self.watches[id] = arm } else { self.pump.finish(id, 0) },
    _ => Ok(()),
    r => result = r,
  )
  |> ignore
  result
}
