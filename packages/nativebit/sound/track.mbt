///|
pub fn Audio::track(self : Audio) -> @signal.Media {
  self.media
}

///|
pub fn Audio::set_track(self : Audio, wish : @signal.MediaWish) -> Unit {
  if self.scope.is_disposed() {
    return
  }
  if self.wish.src != wish.src {
    self.source += 1
  }
  self.wish = wish
  self.event(
    Track(
      if wish.src.is_empty() {
        0
      } else {
        self.source
      },
      wish.paused,
      wish.muted,
      wish.volume,
      wish.rate,
      wish.repeat,
    ),
    Ok(()),
  )
  |> ignore
  self.media.sync_track()
}

///|
/// Attach once at the app boundary. Drain on UI turns and detach before the host dies.
pub fn Audio::attach_track(
  self : Audio,
  port : @signal.MediaPort,
  app : Int64,
  now_ns~ : () -> UInt64,
  hold~ : () -> () -> Unit,
) -> (() -> Unit, () -> Unit) {
  if self.attached || self.scope.is_disposed() || self.port.alert is None {
    return (() => (), () => ())
  }
  self.bind(self.video_port(port), app, now_ns, hold)
}

///|
fn Audio::bind(
  self : Audio,
  port : @signal.MediaPort,
  app : Int64,
  now_ns : () -> UInt64,
  hold : () -> () -> Unit,
) -> (() -> Unit, () -> Unit) {
  self.attached = true
  let sc = self.scope.child()
  let drain = self.media.bind_track(
    sc,
    self.record_track(port),
    app,
    () => self.wish,
    now_ns~,
    hold=() => {
      let end = hold()
      if self.bank.host is Some(h) {
        (h.track)(true)
      }
      () => {
        if !self.scope.is_disposed() && self.bank.host is Some(h) {
          (h.track)(false)
        }
        end()
      }
    },
  )
  (
    () => {
      drain()
      self.pump_clips()
    },
    () => {
      if !sc.is_disposed() {
        sc.dispose()
        self.attached = false
      }
    },
  )
}

///|
fn Audio::record_track(
  self : Audio,
  port : @signal.MediaPort,
) -> @signal.MediaPort {
  if self.record is None && self.expected is None {
    return port
  }
  {
    ..port,
    open: (app, src, gen) => {
      guard (port.open)(app, src, gen) is Some(p) else { return None }
      Some({
        ..p,
        seek: (n, t) => {
          self.event(Seek(n, t), Ok(())) |> ignore
          (p.seek)(n, t)
        },
        sample: () => {
          let tick = (p.sample)()
          self.event(Sample(tick), Ok(())) |> ignore
          tick
        },
      })
    },
  }
}

///|
/// Deterministic transport for previews. Advance the injected clock, then call step().
pub fn Audio::simulate_track(self : Audio, duration : Double) -> Unit {
  if self.attached || self.port.alert is Some(_) || self.scope.is_disposed() {
    return
  }
  let now = self.clock
  let port : @signal.MediaPort = {
    base: Page,
    open: (_, _, gen) => {
      let position = Ref(0.0)
      let rate = Ref(0.0)
      let last = Ref(now())
      let completed = Ref(0)
      let advance = () => {
        let t = now()
        if t > last.val {
          position.val += (t - last.val).to_double() / 1000000000.0 * rate.val
        }
        last.val = t
      }
      Some({
        control: (play, _, speed) => {
          advance()
          rate.val = if play { speed } else { 0.0 }
        },
        changed: _ => true,
        seek: (n, t) => {
          position.val = t
          completed.val = n
        },
        sample: () => {
          if self.expected is Some(entries) &&
            self.cursor < entries.length() &&
            entries[self.cursor].command is Sample(tick) {
            return tick
          }
          advance()
          {
            generation: gen,
            width: 0,
            height: 0,
            time: position.val.min(duration),
            duration,
            completed: completed.val,
            picture: NoPicture,
            buffering: false,
            network_wait: false,
            ended: position.val >= duration,
            error: None,
          }
        },
        place: _ => false,
        close: () => (),
      })
    },
  }
  let (step, _) = self.bind(port, 0L, now, () => () => ())
  self.step = step
}

///|
pub fn Audio::step(self : Audio) -> Unit {
  self.pump_clips()
  if self.expected is Some(t) {
    if self.cursor >= t.length() ||
      t[self.cursor].time_ns != (self.clock)() ||
      !(t[self.cursor].command is Sample(_)) {
      return
    }
  }
  (self.step)()
}
