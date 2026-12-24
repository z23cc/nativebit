///|
priv struct ImageProbe {
  format : @engine.ImageFormat
  mut result : Bool?
  mut active : (&@engine.ImagePort, Int32)?
  waiting : Array[(Bool) -> Unit]
}

///|
let probes : Array[ImageProbe] = []

///|
fn ImageProbe::finish(
  self : ImageProbe,
  answer : Bool,
  cache~ : Bool = true,
) -> Unit {
  if self.active is Some((port, id)) {
    port.close(id)
  }
  self.active = None
  if cache {
    self.result = Some(answer)
  }
  let callbacks = self.waiting.copy()
  self.waiting.clear()
  for done in callbacks {
    done(answer)
  }
}

///|
/// Ask on the window's UI turn. Concurrent requests share a single decode.
/// SVG support depends on the driver, rather than an installed codec.
pub fn SceneDriver::supports_image(
  self : SceneDriver,
  format : @engine.ImageFormat,
  done : (Bool) -> Unit,
) -> Unit {
  let board = self.picture_board()
  let probe = match probes.search_by(p => p.format == format) {
    Some(i) => probes[i]
    None => {
      let p : ImageProbe = { format, result: None, active: None, waiting: [], }
      if !(format is Svg) {
        probes.push(p)
      }
      p
    }
  }
  probe.waiting.push(done)
  if probe.waiting.length() > 1 {
    return
  }
  let ready = fn(_ : SceneDriver) {
    probe.active is None ||
    (probe.active is Some((port, id)) && !(port.poll(id) is Pending))
  }
  let remove = () => board.works.retain(w => !physical_equal(w.ready, ready))
  board.works.push({
    desk: None,
    suspend: () => (),
    work: _ => (),
    pending: _ => true,
    ready,
    close: () => {
      remove()
      probe.finish(false, cache=false)
    },
    settle: d => {
      guard ready(d) else { return false }
      if probe.result is Some(result) {
        remove()
        probe.finish(result)
        return true
      }
      guard board.host is Some({ images: Some(port), .. }) else {
        remove()
        probe.finish(false, cache=false)
        return true
      }
      if probe.active is Some((images, id)) {
        remove()
        probe.finish(images.poll(id) is Ready(_))
        return true
      }
      let bytes = match format {
        Avif =>
          b"\x00\x00\x00\x20\x66\x74\x79\x70\x61\x76\x69\x66\x00\x00\x00\x00\x61\x76\x69\x66\x6d\x69\x66\x31\x6d\x69\x61\x66\x4d\x41\x31\x42\x00\x00\x00\xeb\x6d\x65\x74\x61\x00\x00\x00\x00\x00\x00\x00\x21\x68\x64\x6c\x72\x00\x00\x00\x00\x00\x00\x00\x00\x70\x69\x63\x74\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x0e\x70\x69\x74\x6d\x00\x00\x00\x00\x00\x01\x00\x00\x00\x1e\x69\x6c\x6f\x63\x00\x00\x00\x00\x44\x00\x00\x01\x00\x01\x00\x00\x00\x01\x00\x00\x01\x13\x00\x00\x00\x1e\x00\x00\x00\x28\x69\x69\x6e\x66\x00\x00\x00\x00\x00\x01\x00\x00\x00\x1a\x69\x6e\x66\x65\x02\x00\x00\x00\x00\x01\x00\x00\x61\x76\x30\x31\x43\x6f\x6c\x6f\x72\x00\x00\x00\x00\x6a\x69\x70\x72\x70\x00\x00\x00\x4b\x69\x70\x63\x6f\x00\x00\x00\x14\x69\x73\x70\x65\x00\x00\x00\x00\x00\x00\x00\x01\x00\x00\x00\x01\x00\x00\x00\x10\x70\x69\x78\x69\x00\x00\x00\x00\x03\x08\x08\x08\x00\x00\x00\x0c\x61\x76\x31\x43\x81\x00\x0c\x00\x00\x00\x00\x13\x63\x6f\x6c\x72\x6e\x63\x6c\x78\x00\x01\x00\x0d\x00\x06\x80\x00\x00\x00\x17\x69\x70\x6d\x61\x00\x00\x00\x00\x00\x00\x00\x01\x00\x01\x04\x01\x02\x83\x04\x00\x00\x00\x26\x6d\x64\x61\x74\x12\x00\x0a\x08\x18\x00\x06\x08\x08\x68\x34\x20\x32\x10\x10\x00\x00\x00\x07\xc8\x2f\x88\x5b\x98\x1c\x9a\x47\xaa\xd4\x6f"
        Jxl =>
          b"\xff\x0a\x00\x10\x10\x09\x08\x00\x01\x00\x34\x00\x4b\x18\x8b\x15\xc2\x49\xda\xe5\x01\x9c\x40\x6d\x4f"
        Webp =>
          b"\x52\x49\x46\x46\x1e\x00\x00\x00\x57\x45\x42\x50\x56\x50\x38\x4c\x11\x00\x00\x00\x2f\x00\x00\x00\x00\x07\x50\xc0\xc2\xf4\xbf\xff\x81\x88\xe8\x7f\x00\x00"
        _ => {
          remove()
          probe.finish(!(format is Svg) || port.draws_svg())
          return true
        }
      }
      let id = port.open(bytes, format)
      if id == 0 {
        remove()
        probe.finish(false, cache=false)
      } else {
        probe.active = Some((port, id))
        port.decode(id, frame=0, max_side=1)
      }
      false
    },
  })
  self.adopt_pictures()
  self.owe_paint()
}
