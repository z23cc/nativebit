///|
extern "C" fn now() -> Int64 = "nb_update_now"

///|
#borrow(hash)
extern "C" fn begin(hash : Bytes) -> Int64 = "nb_stage_new"

///|
#borrow(data)
extern "C" fn append(h : Int64, data : Bytes, size : Int32) -> Bool = "nb_stage_write"

///|
extern "C" fn finish(h : Int64) -> Bool = "nb_stage_finish"

///|
#borrow(buf)
extern "C" fn poll(h : Int64, buf : Bytes) -> Int32 = "nb_stage_poll"

///|
extern "C" fn discard(h : Int64) = "nb_stage_drop"

///|
/// No requests until check(). Scope disposal also discards any pending release.
pub fn desktop(
  driver : @signal.SceneDriver,
  owner : @signal.Scope,
  send : @http.Send,
  rollback? : String,
) -> Result[@policy.Client, @policy.Failure] {
  let pkg = match current() {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  let stage = fn(
    life : @signal.Scope,
    offer : @policy.Offer,
  ) -> Result[@policy.Stage, @policy.Failure] {
    let h = begin(offer.sha256)
    guard h != 0L else { return Err(Storage) }
    Ok({
      write: b => append(h, b, b.length()),
      discard: () => discard(h),
      finish: done => {
        guard finish(h) else { return done(Err(Storage)) }
        let out = Bytes::make(16384, 0)
        let mut timer : @signal.Timer? = None
        let tick = driver.timer(life, () => {
          match poll(h, out) {
            0 => timer.unwrap().start(30)
            -1 => done(Err(Integrity))
            -2 => done(Err(BadArchive))
            n if n > 0 => done(@policy.Package::read(out[:n].to_owned()))
            _ => done(Err(Storage))
          }
        })
        timer = Some(tick)
        tick.start(1)
      },
    })
  }
  Ok(@policy.connect(owner, { pkg, send, verify, now, stage, rollback, }))
}
