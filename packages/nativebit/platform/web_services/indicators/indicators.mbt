///|
fn supported() -> Int32 = "host" "badge_supported"

///|
fn send(id : Int32, n : Int32, done : FuncRef[(Int32, Int32) -> Unit]) -> Unit = "host" "badge_send"

///|
let pump : @services.Pump = @services.Pump::new()

///|
pub fn indicators() -> @api.Indicators {
  @api.connect(supported() == 1, false, (op, n, done) => {
    if op == 3 {
      pump.close()
      if supported() == 1 {
        send(0, 0, fn(_, _) { () })
      }
      return
    }
    pump.submit(
      id => send(id, n, fn(i, c) { pump.finish(i, c) }),
      code => if code == 0 { Ok(@api.Applied) } else { Err(Os(code)) },
      done,
    )
    |> ignore
  })
}
