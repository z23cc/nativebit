///|
extern "C" fn stream_open(
  rate : Int32,
  channels : Int32,
  frames : Int32,
  gain : Double,
) -> Int64 = "nb_stream_open"

///|
extern "C" fn stream_cmd(h : Int64, op : Int32, arg : Int32) -> Int32 = "nb_stream_cmd"

///|
extern "C" fn stream_gain(h : Int64, gain : Double) -> Unit = "nb_stream_gain"

///|
#borrow(samples)
extern "C" fn stream_write(
  h : Int64,
  samples : FixedArray[Float],
  frames : Int32,
) -> Unit = "nb_stream_write"

///|
/// The output of `Audio::stream`. A stream is a device of the clip host that
/// pulls from a ring in place of its voices.
pub fn streams() -> @api.StreamPort {
  @api.stream_port((rate, channels, frames, gain) => {
    let h = stream_open(rate, channels, frames, gain)
    guard h != 0 else { return None }
    Some({
      output: () => output(h),
      run: on => {
        stream_cmd(h, 4, if on { 0 } else { 1 }) |> ignore
        send(h, 5, if on { 1 } else { 0 }) |> ignore
        if on {
          send(h, 1, 0) |> ignore
        }
      },
      room: () => stream_cmd(h, 0, 0),
      underruns: () => stream_cmd(h, 1, 0),
      ended: () => stream_cmd(h, 3, 0) != 0,
      write: samples => stream_write(h, samples, samples.length() / channels),
      finish: () => stream_cmd(h, 2, 0) |> ignore,
      gain: v => stream_gain(h, v),
      close: () => send(h, 6, 0) |> ignore,
    })
  })
}
