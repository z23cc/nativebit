///|
/// Metadata available before drop. Unknown names and types are empty and unknown sizes are None.
pub struct Info {
  name : String
  file_type : String
  size : Int64?
}

///|
/// Construct metadata for one file, with the size in bytes when known.
pub fn Info::new(
  name : String,
  file_type~ : String = "",
  size? : Int64,
) -> Info {
  { name, file_type, size, }
}

///|
/// Enter ends with either Leave (no drop) or Drop. After Drop the receiver
/// sends one File per zero-based index until the batch or its owner closes.
pub enum Event {
  Enter(Array[Info])
  Leave
  Drop(Batch)
  File(Int32, Result[String, @services.Failure])
}

///|
/// The owner of one drop's temporary directory. Copy files out before closing.
struct Batch {
  stop : () -> Unit
  mut closed : Bool
}

///|
/// Cancel unfinished reads and remove all files of this batch. Safe to repeat.
pub fn Batch::close(self : Batch) -> Unit {
  if !self.closed {
    self.closed = true
    (self.stop)()
  }
}

///|
priv struct Zone {
  driver : @signal.SceneDriver
  node : @signal.NodeHandle
  owner : @signal.Scope
  limit : Int64
  send : (Event) -> Unit
}

///|
/// Open once per desktop app. Opening another port replaces the current hover listener.
struct Port {
  begin : (UInt32, Info) -> Int64
  step : (Int64, Int32, String) -> Int32
  jobs : Array[() -> Bool]
  queue : Array[() -> Unit]
  zones : Array[Zone]
  mut hover : Zone?
  mut closed : Bool
  tickets : Array[Batch]
  detach : () -> Unit
}

///|
/// Use this port on hosts without file promises. Operations return Absent(Unsupported).
pub fn Port::unsupported() -> Port {
  {
    jobs: [],
    begin: (_, _) => 0L,
    step: (_, _, _) => 0,
    queue: [],
    zones: [],
    hover: None,
    closed: true,
    tickets: [],
    detach: () => (),
  }
}

///|
/// Register a target until its node, window or port closes. The innermost target wins.
/// At most 128 items share max_bytes, which defaults to 1 GiB.
pub fn Port::receive(
  self : Port,
  driver : @signal.SceneDriver,
  node : @signal.NodeHandle,
  send : (Event) -> Unit,
  max_bytes~ : Int64 = 1073741824L,
) -> Result[Unit, @services.Failure] {
  if self.closed {
    return Err(Absent(Unsupported))
  }
  guard max_bytes > 0 && driver.reserve_promises(node) is Some(owner) else {
    return Err(Invalid)
  }
  let z = { driver, node, owner, limit: max_bytes, send, }
  self.zones.push(z)
  owner.on_cleanup(() => {
    self.zones.retain(other => !physical_equal(other, z))
    if self.hover is Some(old) && physical_equal(old, z) {
      self.hover = None
    }
  })
  Ok(())
}

///|
/// Call on the UI thread each service turn to deliver queued events and completions.
pub fn Port::drain(self : Port) -> Unit {
  let events = self.queue.copy()
  self.queue.clear()
  for f in events {
    if !self.closed {
      f()
    }
  }
  let jobs = self.jobs.copy()
  self.jobs.clear()
  for job in jobs {
    if !self.closed && job() {
      self.jobs.push(job)
    }
  }
  self.tickets.retain(b => !b.closed)
}

///|
/// Close before the application host shuts down. This also closes all live batches.
pub fn Port::close(self : Port) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  (self.detach)()
  for z in self.zones.copy() {
    z.owner.dispose()
  }
  for batch in self.tickets {
    batch.close()
  }
  self.tickets.clear()
  self.jobs.clear()
  self.queue.clear()
  self.zones.clear()
  self.hover = None
}

///|
/// Host adapter entry point. Only the drop claims a ticket. Release it once on close.
pub fn connect(
  listen : (((UInt32, Float, Float, Int64, Int32) -> Bool)?) -> Unit,
  describe : (Int64) -> Array[Info],
  claim : (Int64, Int64) -> Int32,
  next : (Int64, Int32) -> Result[String, @services.Failure]?,
  release : (Int64) -> Unit,
  begin~ : (UInt32, Info) -> Int64 = (_, _) => 0L,
  step~ : (Int64, Int32, String) -> Int32 = (_, _, _) => 0,
) -> Port {
  let p = {
    ..Port::unsupported(),
    begin,
    step,
    closed: false,
    detach: () => listen(None),
  }
  listen(
    Some((wid, x, y, key, mode) => {
      let mut hit : Zone? = None
      if mode != -3 && wid != 0U {
        for z in p.zones.rev_iter() {
          if z.driver.window_id() == wid && z.node.is_alive() {
            let path = z.driver.drop_path(x, y)
            for id in path {
              if p.zones.search_by(q => {
                  physical_equal(q.driver, z.driver) &&
                  q.node.id() == id &&
                  q.node.is_alive()
                })
                is Some(i) {
                hit = Some(p.zones[i])
                break
              }
            }
            break
          }
        }
      }
      if p.hover is Some(old) && !(hit is Some(z) && physical_equal(z, old)) {
        p.hover = None
        p.queue.push(() => if !old.owner.is_disposed() { (old.send)(Leave) })
      }
      guard hit is Some(z) else { return false }
      if p.hover is None {
        let info = describe(key)
        if info.is_empty() || info.length() > 128 {
          return false
        }
        p.hover = hit
        p.queue.push(() => if !z.owner.is_disposed() { (z.send)(Enter(info)) })
      }
      if mode != -2 {
        return true
      }
      p.hover = None
      let n = claim(key, z.limit)
      if n <= 0 {
        return false
      }
      let scope = z.owner.child()
      let b = {
        closed: false,
        stop: () => {
          release(key)
          scope.dispose()
        },
      }
      p.tickets.push(b)
      scope.on_cleanup(() => b.close())
      p.queue.push(() => if !b.closed { (z.send)(Drop(b)) })
      let pending = Array::make(n, true)
      p.jobs.push(() => {
        if !z.node.is_alive() || z.driver.window_id() != wid {
          b.close()
        }
        for i in 0..<n {
          if !b.closed && pending[i] && next(key, i) is Some(result) {
            pending[i] = false
            (z.send)(File(i, result))
          }
        }
        !b.closed && pending.contains(true)
      })
      true
    }),
  )
  p
}
