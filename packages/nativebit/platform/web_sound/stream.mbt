///|
fn stream_open(
  rate : Int32,
  channels : Int32,
  frames : Int32,
  gain : Double,
) -> Int32 = "host" "stream_open"

///|
fn stream_cmd(h : Int32, op : Int32, arg : Double) -> Int32 = "host" "stream_cmd"

///|
fn stream_write(h : Int32, data : String) -> Unit = "host" "stream_write"

///|
/// The output of `Audio::stream`, on an audio worklet. Install connectSound in
/// setup.
pub fn streams() -> @api.StreamPort {
  @api.stream_port((rate, channels, frames, gain) => {
    let h = stream_open(rate, channels, frames, gain)
    guard h != 0 else { return None }
    Some({
      output: () => output(h),
      run: on => {
        stream_cmd(h, 4, if on { 0 } else { 1 }) |> ignore
        cmd(h, 5, if on { 1 } else { 0 }) |> ignore
        if on {
          cmd(h, 1, 0) |> ignore
        }
      },
      room: () => stream_cmd(h, 0, 0),
      underruns: () => stream_cmd(h, 1, 0),
      ended: () => stream_cmd(h, 3, 0) != 0,
      write: samples => {
        let b = Buffer(capacity=samples.length() * 4)
        for v in samples {
          b.write_float_le(v)
        }
        stream_write(h, @web.pack_bytes_view_u16(b.to_bytes()[:]))
      },
      finish: () => stream_cmd(h, 2, 0) |> ignore,
      gain: v => stream_cmd(h, 5, v) |> ignore,
      close: () => cmd(h, 6, 0) |> ignore,
    })
  })
}
