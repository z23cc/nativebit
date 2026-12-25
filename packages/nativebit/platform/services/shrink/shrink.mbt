///|
priv type Handle

///|
#borrow(file)
extern "C" fn start(
  bus : Int64,
  ticket : Int32,
  file : Bytes,
  max_side : Int32,
  quality : Int32,
  max_pixels : Int64,
) -> Handle = "nb_shrink_start"

///|
#borrow(job)
extern "C" fn cancel(job : Handle) -> Unit = "nb_shrink_cancel"

///|
#borrow(job)
extern "C" fn result(job : Handle) -> Bytes = "nb_shrink_result"

///|
#borrow(job)
extern "C" fn side(job : Handle, high : Int32) -> Int32 = "nb_shrink_side"

///|
/// Shrinks pictures with ImageIO, WIC or GdkPixbuf on a thread of their own.
/// `bus` is the service bus of the window.
pub fn open(bus : @desktop.Desktop) -> @api.Port {
  let mut closed = false
  let mut active : @api.Answer? = None
  // The queue of the bus drops its answers, and the port waits for this one.
  bus.on_close(() => {
    closed = true
    if active is Some(done) {
      active = None
      done(Err(Unavailable))
    }
  })
  @api.Port::new((request, done) => {
    guard !closed && bus.handle != 0L else {
      done(Err(Unavailable))
      return () => ()
    }
    let mut job : Handle? = None
    active = Some(done)
    bus.pump.submit(
      id => {
        job = Some(
          start(
            bus.handle,
            id,
            request.bytes,
            request.max_side,
            request.quality,
            request.max_pixels,
          ),
        )
      },
      code => Ok(code),
      answer => {
        let made = job
        job = None
        guard active is Some(done) else { return }
        active = None
        done(
          match (answer, made) {
            (Ok(1), Some(job)) => Ok(result(job))
            (Ok(2), _) => Err(Corrupt)
            (Ok(3), _) => Err(UnknownFormat)
            (Ok(5), Some(job)) => Err(TooLarge(side(job, 0), side(job, 1)))
            (Ok(_), _) => Err(OutOfMemory)
            _ => Err(Unavailable)
          },
        )
      },
    )
    |> ignore
    () => if job is Some(job) { cancel(job) }
  })
}
