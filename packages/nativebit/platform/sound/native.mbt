///|
extern "C" fn create() -> Int64 = "nb_sound_new"

///|
extern "C" fn send(h : Int64, op : Int32, arg : Int32) -> Int32 = "nb_sound_cmd"

///|
#borrow(b)
extern "C" fn upload(
  h : Int64,
  id : Int32,
  b : Bytes,
  start : Int32,
  frames : Int32,
  channels : Int32,
  hz : Int32,
) -> Int32 = "nb_sound_upload"

///|
extern "C" fn play(
  h : Int64,
  slot : Int32,
  id : Int32,
  volume : Double,
  rate : Double,
  pan : Double,
  looping : Int32,
) -> Int32 = "nb_sound_play"

///|
fn output(h : Int64) -> @api.Output {
  match send(h, 0, 0) {
    0 => Cold
    1 => Warming
    2 => Ready
    3 => Resting
    _ => NoDevice
  }
}

///|
fn clips() -> @api.ClipPort {
  let h = create()
  {
    output: () => output(h),
    enable: () => send(h, 1, 0) |> ignore,
    active: i => send(h, 2, i) != 0,
    stop: i => send(h, 3, i) |> ignore,
    drop: id => send(h, 4, id) |> ignore,
    unplug: () => send(h, 7, 0) != 0,
    track: on => send(h, 5, if on { 1 } else { 0 }) |> ignore,
    close: () => send(h, 6, 0) |> ignore,
    decoded: () => @api.clip_metadata(send(h, 8, 0), send(h, 9, 0)),
    load: (id, b, off, n, ch, hz) => upload(h, id, b, off, n, ch, hz) != 0,
    play: (i, id, m) => {
      play(h, i, id, m.volume, m.rate, m.pan, if m.looping { 1 } else { 0 }) !=
      0
    },
    gain: (i, v) => play(h, i, 0, v, 1, 0, 0) |> ignore,
  }
}
