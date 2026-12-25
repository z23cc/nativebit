///|
/// `bench/web/verify_pictures.mjs` makes pictures smaller with the real `shrink.mjs` and exports
/// a card with the real `node_reader.mjs`.
let port : @shrink.Port = @web_shrink.open()

///|
let scope : @signal.Scope = @signal.Scope::root(@signal.Graph::new())

///|
priv struct Job {
  mut stop : () -> Unit
  mut answers : Int32
  mut fault : String
  mut picture : @shrink.Picture?
}

///|
let jobs : Array[Job] = []

///|
/// `quality` 0 asks for a PNG.
#export_name("shrink")
pub fn shrink(
  file : String,
  size : Int32,
  max_side : Int32,
  quality : Int32,
) -> Int32 {
  let bytes = Bytes::makei(size, i => {
    (file.code_unit_at(i / 2).to_int() >> (8 * (i % 2))).to_byte()
  })
  let job = { stop: () => (), answers: 0, fault: "", picture: None, }
  jobs.push(job)
  job.stop = port.shrink(
    scope,
    bytes,
    max_side~,
    encoding=if quality == 0 { Png } else { Jpeg(quality) },
    answer => {
      job.answers += 1
      match answer {
        Ok(picture) => job.picture = Some(picture)
        Err(UnknownFormat) => job.fault = "unknown"
        Err(Unsupported(_)) => job.fault = "unsupported"
        Err(Corrupt) => job.fault = "corrupt"
        Err(TooLarge(w, h)) => job.fault = "too large: \{w} by \{h}"
        Err(_) => job.fault = "other"
      }
    },
  )
  jobs.length() - 1
}

///|
#export_name("stop")
pub fn stop(id : Int32) -> Unit {
  (jobs[id].stop)()
}

///|
#export_name("answers")
pub fn answers(id : Int32) -> Int32 {
  jobs[id].answers
}

///|
/// What went wrong, or the size of the picture.
#export_name("told")
pub fn told(id : Int32) -> String {
  match jobs[id].picture {
    Some(p) => "\{p.width_px} by \{p.height_px}"
    None => jobs[id].fault
  }
}

///|
#export_name("made_size")
pub fn made_size(id : Int32) -> Int32 {
  jobs[id].picture.map_or(0, p => p.bytes.length())
}

///|
#export_name("made")
pub fn made(id : Int32) -> String {
  jobs[id].picture.map_or("", p => @web_core.pack_bytes_view_u16(p.bytes[:]))
}

///|
/// Bytes read by `read`, -1 when there are none, -2 before the answer.
#export_name("read_size")
pub fn read_size() -> Int32 {
  size.val
}

///|
let size : Ref[Int32] = Ref(-2)

///|
#export_name("read")
pub fn read(key : String, gone : Bool) -> Unit {
  let owner = scope.child()
  size.val = -2
  @web_shrink.read(owner, key, max_bytes=100, file => {
    size.val = file.map_or(-1, b => b.length())
  })
  if gone {
    owner.dispose()
  }
}
