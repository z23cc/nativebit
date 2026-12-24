///|
extern "C" fn now() -> Int64 = "nb_update_now"

///|
#borrow(hash, version)
extern "C" fn begin(hash : Bytes, version : Bytes, length : Int32) -> Int64 = "nb_stage_new"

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
#borrow(out)
extern "C" fn previous(out : Bytes) -> Int32 = "nb_update_previous"

///|
extern "C" fn retain(h : Int64) = "nb_update_retain"

///|
extern "C" fn install(h : Int64, restart : Bool, expires : Int64) = "nb_update_install"

///|
/// No requests until check(). Only explicitly scheduled installs survive window teardown.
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
  let saved = Bytes::make(32, 0)
  let n = previous(saved)
  guard n >= 0 else { return Err(Storage) }
  let floor = if n > 0 {
    Some(@utf8.decode(saved[:n]) catch { _ => return Err(Storage) })
  } else {
    None
  }
  let mut handle = 0L
  let stage = fn(
    life : @signal.Scope,
    offer : @policy.Offer,
  ) -> Result[@policy.Stage, @policy.Failure] {
    let h = begin(
      offer.sha256,
      @utf8.encode(offer.version),
      offer.version.length(),
    )
    guard h != -1L else { return Err(Translocated) }
    guard h != 0L else { return Err(NotWritable) }
    handle = h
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
            -4 => done(Err(CodeSignature))
            -5 => done(Err(WrongApp))
            n if n > 0 => done(@policy.Package::read(out[:n].to_owned()))
            _ => done(Err(Storage))
          }
        })
        timer = Some(tick)
        tick.start(1)
      },
    })
  }
  let source : @policy.Source = { pkg, send, verify, now, stage, rollback, }
  if pkg.target != "macos-arm64" && pkg.target != "macos-x64" {
    return Ok(@policy.connect(owner, source))
  }
  Ok(
    @policy.connect(owner, source, floor?, prepare=(offer, restart) => {
      let h = handle
      retain(h)
      normal => {
        if normal {
          install(h, restart, offer.expires.unwrap_or(0L))
        }
        discard(h)
      }
    }),
  )
}

///|
/// Confirm startup explicitly once usable if no window will present a frame.
/// Calling twice or outside a pending installation is harmless.
pub extern "C" fn confirm() = "nb_update_confirm"
