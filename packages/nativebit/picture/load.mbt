///|
/// What has come of the file of a picture. `total` is there when the server
/// said how long the file is and the bytes come as they are.
#derive(Eq, Debug)
pub struct Received {
  bytes : Int64
  total : Int64?
}

///|
/// How a prefetch ended. The text says why it failed, as in
/// `ImageError::NotLoaded`.
#derive(Eq, Debug)
pub(all) enum Prefetched {
  Ready
  Failed(String)
  GivenUp
}

///|
priv struct Waiter {
  mut live : Bool
  done : (Prefetched) -> Unit
}

///|
/// One address on its way, from the queue to the answer.
priv struct Load {
  mut received : Received?
  mut answer : Prefetched
  waiters : Array[Waiter]
}

///|
/// What the readers and callers of a loader wait for.
priv struct Board {
  loads : Map[String, Load]
  /// Counts the changes of `loads` that `progress` reads.
  moved : @signal.Signal[Int32]
  /// Runs while changes are held back.
  pause : @signal.Timer
  held : Ref[Bool]
  /// Answers wait for a turn of their own, so that a caller may ask again from
  /// one without a load being half way through its end.
  answers : Array[() -> Unit]
  turn : @signal.Timer
}

///|
fn Board::new(driver : @signal.SceneDriver, owner : @signal.Scope) -> Board {
  let moved = owner.signal(0)
  let held = Ref(false)
  let mut again = () => ()
  let pause = driver.timer(owner, () => {
    if held.val {
      held.val = false
      moved.update(n => n + 1)
      again()
    }
  })
  again = () => pause.start(100)
  let answers = []
  let flush = () => {
    let due = answers.copy()
    answers.clear()
    for answer in due {
      answer()
    }
  }
  let turn = driver.timer(owner, flush)
  owner.on_cleanup(flush)
  { loads: Map([]), moved, pause, held, answers, turn, }
}

///|
fn Board::later(self : Board, answer : () -> Unit) -> Unit {
  self.answers.push(answer)
  self.turn.start(0)
}

///|
fn Board::settle(self : Board, waiter : Waiter, answer : Prefetched) -> Unit {
  if waiter.live {
    waiter.live = false
    self.later(() => (waiter.done)(answer))
  }
}

///|
/// More of the file is here: readers hear of it at most every 100 ms.
fn Board::arrived(
  self : Board,
  load : Load,
  bytes : Int32,
  total : Int64?,
) -> Unit {
  let bytes = bytes.to_int64()
  load.received = Some({
    bytes,
    // A browser may hide that it unpacked the bytes.
    total: total.filter(n => n >= bytes),
  })
  if self.pause.is_pending() {
    self.held.val = true
  } else {
    self.moved.update(n => n + 1)
    self.pause.start(100)
  }
}

///|
/// Nothing of the file is under way any more. Readers hear of it at once.
fn Board::rest(self : Board, load : Load) -> Unit {
  if load.received is Some(_) {
    load.received = None
    self.moved.update(n => n + 1)
  }
}

///|
fn Board::open(self : Board, url : String, scope : @signal.Scope) -> Load {
  let load : Load = { received: None, answer: GivenUp, waiters: [], }
  self.loads[url] = load
  scope.on_cleanup(() => {
    if self.loads.get(url) is Some(now) && physical_equal(now, load) {
      self.loads.remove(url)
    }
    self.rest(load)
    for waiter in load.waiters {
      self.settle(waiter, load.answer)
    }
  })
  load
}

///|
/// How much of the picture has come: a tracked read that changes at most every
/// 100 ms, and `None` while no bytes of it are on their way. That is so in the
/// queue, before the server answered, between two tries, for a picture from
/// memory or disk, and as soon as the last byte is there.
pub fn Pictures::progress(self : Pictures, url : String) -> Received? {
  self.board.moved.get() |> ignore
  self.board.loads.get(url).bind(load => load.received)
}

///|
/// `prefetch` that tells how it ended: `done` is called once, in a later turn
/// of the window or when the owner goes. It says `Ready` for a picture that is
/// there already, and `Failed` for an address that is not accepted and for a
/// full queue. The function that comes back gives up this one call.
pub fn Pictures::prefetch_then(
  self : Pictures,
  url : String,
  done : (Prefetched) -> Unit,
) -> () -> Unit {
  let board = self.board
  let waiter = { live: true, done, }
  if self.owner.is_disposed() {
    done(GivenUp)
    return () => ()
  }
  let full = self.queue.length() >= 32
  let stop = self.prefetch(url)
  match (stop, board.loads.get(url)) {
    (None, _) =>
      board.settle(
        waiter,
        Failed(
          if !allowed(url, self.loopback) {
            "Picture URL unavailable"
          } else if full {
            "Picture queue full"
          } else {
            "Picture failed before"
          },
        ),
      )
    (_, None) => board.settle(waiter, Ready)
    (_, Some(load)) => load.waiters.push(waiter)
  }
  () => {
    board.settle(waiter, GivenUp)
    if stop is Some(stop) {
      stop()
    }
  }
}

///|
/// The size of a picture that no node has to show, upright. The file comes
/// from the cache, the disk or the network as for a node, whole, and stays in
/// the cache. It is decoded only where its header does not tell the size.
/// `done` is called once, in a later turn, and not after the function that
/// comes back or the end of the owner.
pub fn Pictures::measure(
  self : Pictures,
  url : String,
  done : (Result[@signal.ImageInfo, @engine.ImageError]) -> Unit,
) -> () -> Unit {
  let scope = self.owner.child()
  guard !scope.is_disposed() else { return () => () }
  // Never in the tree: only its wish for a size counts.
  let node = @signal.NodeHandle::box(scope, self.driver.scene(), 0UL)
  let status = self.driver.bind_image(
    node,
    () => self.source(url),
    auto_size=true,
  )
  let mut asked = true
  scope.effect(() => {
    let answer = match status() {
      Loading(None) => return
      Loading(Some(info)) | Shown(info) => Ok(info)
      Failed(error) => Err(error)
    }
    if asked {
      asked = false
      self.board.later(() => {
        if !scope.is_disposed() {
          scope.dispose()
          done(answer)
        }
      })
    }
  })
  () => scope.dispose()
}
