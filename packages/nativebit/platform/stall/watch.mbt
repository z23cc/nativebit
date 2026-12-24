///|
extern "C" fn start(ms : Int32) -> Int32 = "nb_stall_start"

///|
extern "C" fn stop() -> Unit = "nb_stall_stop"

///|
extern "C" fn begin(stage : Int32) -> Unit = "nb_stall_begin"

///|
extern "C" fn mark(stage : Int32) -> Unit = "nb_stall_mark"

///|
extern "C" fn finish() -> Int32 = "nb_stall_end"

///|
extern "C" fn time(elapsed : Int32) -> Int64 = "nb_stall_time"

///|
pub struct Stall {
  stage : @signal.TurnStage
  resumed_ms : Int64
  duration_ms : Int64
}

///|
#derive(Eq, Debug)
pub enum Failure {
  Busy
  BadLimit
  Unavailable
}

///|
let watching : Ref[Bool] = Ref(false)

///|
/// Install and stop on the UI thread. Timestamps are monotonic milliseconds.
pub fn watch(
  limit_ms~ : Int32,
  on_resume : (Stall) -> Unit,
) -> Result[() -> Unit, Failure] {
  guard limit_ms >= 50 else { return Err(BadLimit) }
  guard !watching.val else { return Err(Busy) }
  guard start(limit_ms) == 1 else { return Err(Unavailable) }
  watching.val = true
  let mut stage : @signal.TurnStage = Idle
  let mut closed = false
  @signal.set_turn_monitor(
    Some(next => {
      let prev = stage
      if next == prev {
        return prev
      }
      stage = next
      if next is Idle {
        let code = finish()
        if code != 0 {
          let stalled : @signal.TurnStage = match code {
            1 => Input
            2 => App
            3 => Layout
            4 => Paint
            _ => Submit
          }
          on_resume({
            stage: stalled,
            resumed_ms: time(0),
            duration_ms: time(1),
          })
        }
      } else {
        let code = match next {
          Idle => 0
          Input => 1
          App => 2
          Layout => 3
          Paint => 4
          Submit => 5
        }
        if prev is Idle {
          begin(code)
        } else {
          mark(code)
        }
      }
      prev
    }),
  )
  Ok(() => {
    if !closed {
      closed = true
      @signal.set_turn_monitor(None)
      stop()
      watching.val = false
    }
  })
}

///|
/// Exclude a custom synchronous native modal loop, even on an error exit.
pub fn[T] modal(run : () -> T raise) -> T raise {
  let prev = @signal.turn_stage(Idle)
  defer @signal.turn_stage(prev) |> ignore
  run()
}
