///|
extern "C" fn permission() -> Int32 = "nb_mic_permission"

///|
extern "C" fn begin(limit : Int32) -> Int64 = "nb_mic_open"

///|
extern "C" fn control(h : Int64, op : Int32) -> Int32 = "nb_mic_cmd"

///|
#borrow(data)
extern "C" fn pull(h : Int64, data : Bytes, frames : Int32) -> Int32 = "nb_mic_pull"

///|
pub fn microphone() -> @api.InputPort {
  @api.input_port(
    () => {
      match permission() {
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
          let n = pull(h, b"", 0)
          if n == 0 {
            b""
          } else {
            let data = Bytes::make(n * 2, 0)
            pull(h, data, n) |> ignore
            data
          }
        },
        stop: () => control(h, 2) |> ignore,
        close: () => control(h, 3) |> ignore,
      }
    },
  )
}
