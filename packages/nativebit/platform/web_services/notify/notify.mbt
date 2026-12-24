///|
fn supported() -> Int32 = "host" "notify_supported"

///|
fn send(op : Int32, s : String, done : FuncRef[(Int32) -> Unit]) -> Unit = "host" "notify_send"

///|
let pending : Ref[((Int32) -> Unit)?] = Ref(None)

///|
pub fn notifications() -> @api.Notifications {
  center().notifications
}

///|
fn ids() -> String = "host" "notify_ids"

///|
pub fn center() -> @api.Center {
  let status = if supported() == 1 { @services.Available } else { Unsupported }
  @api.connect_center(
    history=Some(ids),
    focus=false,
    status,
    false,
    (op, s, done) => {
      if pending.val is Some(_) {
        done(Err(Busy))
        return
      }
      pending.val = Some(code => {
        done(
          if code == 3 {
            Err(Absent(Unsupported))
          } else if code == 4 {
            Err(Blocked)
          } else {
            Ok(code)
          },
        )
      })
      send(op, s, fn(code) {
        if pending.val is Some(f) {
          pending.val = None
          f(code)
        }
      })
    },
    () => {
      pending.val = None
      send(5, "", fn(_) { () })
    },
  )
}
