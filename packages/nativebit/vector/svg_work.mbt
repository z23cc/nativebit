///|
const WorkLimit = "more work than one file may cost"

///|
priv struct Work {
  mut left : Int64
}

///|
fn Work::spend(w : Work, n : Int32) -> Bool {
  w.left -= n.to_int64()
  w.left >= 0
}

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
type Draw = (SvgJob, View) -> Unit raise SvgError

///|
/// The drawing of an SVG in steps.
///
/// What is left to do is a stack of closures, the next one last. A closure gets the job as an
/// argument and never captures it: counted references would keep both alive.
struct SvgJob {
  /// The document being drawn: an image in it may be another one.
  mut svg : Svg
  /// Shares its pixels with `target`, which only learns what changed.
  canvas : Canvas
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
  if !j.work.spend(n) {
    raise Limit(j.pos, WorkLimit)
  }
}

///|
/// Draw until `stop` answers true or nothing is left. True means finished.
///
/// `stop` is asked after about every half millisecond of work. When this raises, the job is over;
/// the canvas can be used again, with whatever was drawn so far on it.
pub fn SvgJob::step(j : SvgJob, stop : () -> Bool) -> Bool raise SvgError {
  let mut next = j.work.left - StepUnits
  while j.tasks.pop() is Some(task) {
    let error = try {
      task(j)
      if j.work.left < 0 {
        Some(SvgError::Limit(j.pos, WorkLimit))
      } else {
        None
      }
    } catch {
      e => Some(e)
    }
    if error is Some(e) {
      j.tasks.clear()
      j.canvas.raster.reset()
      j.target.dirty = j.canvas.dirty
      raise e
    }
    if j.work.left <= next && !j.tasks.is_empty() {
      if stop() {
        j.target.dirty = j.canvas.dirty
        return false
      }
      next = j.work.left - StepUnits
    }
  }
  j.target.dirty = j.canvas.dirty
  true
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
/// Draw the rows of `s` in bands. Nothing else may use the scratch rows in between.
fn SvgJob::shape_rows(j : SvgJob, c : Canvas, s : Shape, top : Int32) -> Unit {
  let end = band(top, s.bottom, c.bitmap.width_px)
  if end < s.bottom {
    j.push(j => j.shape_rows(c, s, end))
  }
  c.draw_rows(s, top, end)
}

///|
/// A canvas for a layer or a tile, with the scratch rows of `c` when they are large enough.
fn SvgJob::surface(
  j : SvgJob,
  c : Canvas,
  width : Int32,
  height : Int32,
) -> Canvas raise SvgError {
  let bytes = width.to_int64() * height.to_int64() * 4
  if j.layer_bytes + bytes > j.max_layer_bytes {
    raise Limit(j.pos, "more pixels in layers than one file may use")
  }
  j.spend(width * height)
  let bitmap = Bitmap::new(width, height) catch {
    _ => raise Limit(j.pos, "a layer larger than an image may be")
  }
  j.layer_bytes += bytes
  let raster = if width <= c.raster.width && height <= c.raster.height {
    c.raster
  } else {
    Raster::new(width, height)
  }
  {
    ..c,
    bitmap,
    raster,
    dirty: None,
    masks: [],
    stack: [],
    state: { matrix: Affine::identity(), opacity: 1, clip: None, },
  }
}

///|
fn SvgJob::release(j : SvgJob, c : Canvas) -> Unit {
  j.layer_bytes -= c.bitmap.bytes.length().to_int64()
}
