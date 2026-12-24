///|
/// The application owns this clock. A host arms changed(delay) for the next
/// service turn even with zero visible windows. Seek and retry are signals.
pub fn Media::bind_track(
  self : Media,
  sc : Scope,
  port : MediaPort,
  app : Int64,
  read : () -> MediaWish,
  now_ns~ : () -> UInt64,
  hold~ : () -> () -> Unit,
) -> () -> Unit {
  guard self.sync is None && !sc.is_disposed() else { return () => () }
  let v = MediaSession::new(self, port)
  let token : Ref[(() -> Unit)?] = Ref(None)
  let release = () => {
    if token.val is Some(f) {
      token.val = None
      f()
    }
  }
  let pump = () => {
    if sc.is_disposed() {
      return
    }
    let state = self.report.peek()
    let blocked = state.error is Some(AutoplayBlocked)
    if (!blocked && state.error is Some(_)) || v.wish.src.is_empty() {
      release()
      return
    }
    let starting = !v.wish.paused && (!state.ended || v.pending is Some(_))
    if starting && !blocked && token.val is None {
      token.val = Some(hold())
    }
    let now = now_ns()
    if v.last is None ||
      (!blocked && now >= v.progress) ||
      (v.player is Some(p) && (p.changed)(0)) {
      v.advance(now, app, None, None, false) |> ignore
    }
    if sc.is_disposed() {
      return
    }
    if self.report.peek().error is Some(AutoplayBlocked) {
      release()
      return
    }
    if !v.active || v.wish.paused {
      release()
    }
    if v.active && v.player is Some(p) {
      (p.changed)(if v.pending is Some(_) { 16 } else { 250 }) |> ignore
    }
  }
  sc.on_cleanup(() => {
    self.sync = None
    v.close()
    release()
  })
  self.sync = Some(() => {
    sc.graph().untrack(() => v.change(read(), None))
    pump()
  })
  self.sync_track()
  pump
}

///|
/// Apply the latest track wish on the caller's UI turn, before a final window closes.
pub fn Media::sync_track(self : Media) -> Unit {
  if self.sync is Some(f) {
    f()
  }
}
