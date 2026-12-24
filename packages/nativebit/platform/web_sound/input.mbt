///|
fn begin(limit : Int32) -> Int32 = "host" "mic_open"

///|
fn control(h : Int32, op : Int32) -> Int32 = "host" "mic_cmd"

///|
fn pull(h : Int32) -> String = "host" "mic_pull"

///|
pub fn microphone() -> @api.InputPort {
  @api.input_port(
    () => {
      match control(0, 0) {
        0 => Unknown
        1 => Granted
        2 => Denied
        _ => Unavailable
      }
    },
    limit => {
      let h = begin(limit)
      {
        state: () => @api.recording_state(control(h, 0)),
        rate: () => control(h, 1),
        pull: () => {
          let data = pull(h)
          Bytes::makei(data.length() * 2, i => {
            (data[i / 2].to_int() >> (8 * (i % 2))).to_byte()
          })
        },
        stop: () => control(h, 2) |> ignore,
        close: () => control(h, 3) |> ignore,
      }
    },
  )
}
