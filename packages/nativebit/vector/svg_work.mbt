///|
const WorkLimit = "more work than one file may cost"

///|
priv struct Work {
  mut left : Int64
  /// About the memory that the document takes.
  mut bytes : Int64
}

///|
fn Work::new(left : Int64) -> Work {
  { left, bytes: 0, }
}

///|
fn Work::spend(w : Work, n : Int32) -> Bool {
  w.left -= n.to_int64()
  w.left >= 0
}

///|
/// Charge work that is about to be done for what is at `pos`.
fn Work::charge(w : Work, pos : Int32, n : Int32) -> Unit raise SvgError {
  if !w.spend(n) {
    raise Limit(pos, WorkLimit)
  }
}

///|
/// Count memory that a document keeps. One that keeps too much has no work left.
fn Work::keep(w : Work, bytes : Int32) -> Unit {
  w.bytes += bytes.to_int64()
  if w.bytes > MaxBytes {
    w.left = -1
  }
}

///|
const MaxBytes : Int64 = 134217728

///|
fn Canvas::spend(c : Canvas, n : Int32) -> Bool {
  match c.work {
    Some(work) => work.spend(n)
    None => true
  }
}

///|
type Step = (SvgJob) -> Unit raise SvgError

///|
/// The box that relative units refer to. Like a step it gets the job and does not capture it.
type Bounds = (SvgJob) -> VectorRect? raise SvgError

///|
type Draw = (SvgJob, View) -> Unit raise SvgError

///|
/// The drawing of an SVG in steps.
///
/// What is left to do is a stack of closures, the next one last. A closure gets the job as an
/// argument and never captures it: counted references would keep both alive.
///
/// Everything that is not finished belongs to the job: `target` gives its scratch rows away at the
/// start and gets them back at the end, and in between it only learns which pixels changed. So a
/// job that is dropped or that failed leaves nothing behind in it.
struct SvgJob {
  /// The document being drawn: an image in it may be another one.
  mut svg : Svg
  /// Shares its pixels with `target`.
  canvas : Canvas
  mut raster : Raster
  target : Canvas
  work : Work
  tasks : Array[Step]
  mut color : @nb.Color
  /// The tables of `light_table`.
  mut lights : (FixedArray[Byte], FixedArray[Byte])?
  tiles : Array[Tile]
  /// The element that is being drawn.
  mut pos : Int32
  mut layer_bytes : Int64
  max_layer_bytes : Int64
}

///|
fn SvgJob::push(j : SvgJob, task : Step) -> Unit {
  j.tasks.push(task)
}

///|
/// Run `steps` in this order before everything that already waits.
fn SvgJob::run(j : SvgJob, steps : Array[Step]) -> Unit {
  for i in 0..<steps.length() {
    j.tasks.push(steps[steps.length() - 1 - i])
  }
}

///|
/// Charge work that is about to be done.
fn SvgJob::spend(j : SvgJob, n : Int32) -> Unit raise SvgError {
  j.work.charge(j.pos, n)
}

///|
/// Draw until `stop` answers true or nothing is left. True means finished.
///
/// `stop` is asked after about every half millisecond of work. When this raises, the job is over;
/// the canvas can be used again, with whatever was drawn so far on it. After its end a job does
/// nothing.
pub fn SvgJob::step(j : SvgJob, stop : () -> Bool) -> Bool raise SvgError {
  if j.tasks.is_empty() {
    return true
  }
  let mut next = j.work.left - StepUnits
  while j.tasks.pop() is Some(task) {
    let error = try {
      task(j)
      j.spend(0)
      None
    } catch {
      e => Some(e)
    }
    if error is Some(e) {
      j.tasks.clear()
      j.tiles.clear()
      j.tell()
      raise e
    }
    if j.work.left <= next && !j.tasks.is_empty() {
      if stop() {
        j.tell()
        return false
      }
      next = j.work.left - StepUnits
    }
  }
  j.tell()
  while j.tiles.pop() is Some(t) {
    j.release(t.canvas)
  }
  j.target.raster = j.raster
  true
}

///|
/// Pass on which pixels changed since the last time.
fn SvgJob::tell(j : SvgJob) -> Unit {
  if j.canvas.dirty is Some(d) {
    let (x, y) = (d.x.to_int(), d.y.to_int())
    j.target.mark(x, y, x + d.w.to_int(), y + d.h.to_int())
    j.canvas.dirty = None
  }
}

///|
const StepUnits : Int64 = 50000

///|
/// Rows of `width` pixels from `y` on that make one task.
fn band(y : Int32, bottom : Int32, width : Int32) -> Int32 {
  bottom.min(y + (65536 / width.max(1)).max(1))
}

///|
/// Do `rows` for the rows from `top` to `bottom` in bands. Each row costs `cost` units.
fn SvgJob::rows(
  j : SvgJob,
  top : Int32,
  bottom : Int32,
  cost : Int32,
  rows : (Int32, Int32) -> Unit,
) -> Unit raise SvgError {
  if top >= bottom {
    return
  }
  let end = band(top, bottom, cost)
  if end < bottom {
    j.push(j => j.rows(end, bottom, cost, rows))
  }
  j.spend((end - top) * cost)
  rows(top, end)
}

///|
/// Give `c` the scratch rows for its next shape.
fn SvgJob::lend(j : SvgJob, c : Canvas) -> Unit raise SvgError {
  let b = c.bitmap
  if !j.raster.fits(b) {
    let old = j.raster
    let cells = ((b.width_px + 1) * b.height_px).max(old.coverage.length())
    j.hold((cells - old.coverage.length()).to_int64() * 8)
    j.raster = Raster::sized(
      b.width_px.max(old.indices.length()),
      b.height_px.max(old.rows.length()),
      cells,
    )
  }
  c.raster = j.raster
}

///|
/// Count memory that is about to be used.
fn SvgJob::hold(j : SvgJob, bytes : Int64) -> Unit raise SvgError {
  if j.layer_bytes + bytes > j.max_layer_bytes {
    raise Limit(j.pos, "more pixels in layers than one file may use")
  }
  j.layer_bytes += bytes
}

///|
/// Add the edges of `t` to `c` and then do `after`.
fn SvgJob::trace(
  j : SvgJob,
  c : Canvas,
  t : Trace,
  after : Step,
) -> Unit raise SvgError {
  let stop = j.work.left - StepUnits
  while t.next(c) {
    if j.work.left < stop {
      j.push(j => j.trace(c, t, after))
      return
    }
  }
  after(j)
}

///|
/// Draw the rows of `s` in bands. Nothing else may use the scratch rows in between.
fn SvgJob::shape_rows(j : SvgJob, c : Canvas, s : Shape, top : Int32) -> Unit {
  let end = c.draw_rows(s, top, band(top, s.bottom, c.bitmap.width_px))
  if end < s.bottom {
    j.push(j => j.shape_rows(c, s, end))
  } else {
    c.raster = no_rows
  }
}

///|
/// A canvas for a layer or a tile.
fn SvgJob::surface(
  j : SvgJob,
  c : Canvas,
  width : Int32,
  height : Int32,
) -> Canvas raise SvgError {
  j.hold(width.to_int64() * height.to_int64() * 4)
  j.spend(width * height)
  let bitmap = Bitmap::new(width, height) catch {
    _ => raise Limit(j.pos, "a layer larger than an image may be")
  }
  {
    ..c,
    bitmap,
    raster: no_rows,
    dirty: None,
    masks: [],
    stack: [],
    state: { matrix: Affine::identity(), opacity: 1, clip: None, },
  }
}

///|
/// The end of a layer and of the masks made for it.
fn SvgJob::release(j : SvgJob, c : Canvas) -> Unit {
  j.layer_bytes -= c.masks.fold(init=c.bitmap.bytes.length().to_int64(), (n, k) => {
    n + k.bytes.length().to_int64()
  })
}
