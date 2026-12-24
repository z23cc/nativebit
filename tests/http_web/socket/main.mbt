///|
let tick : Ref[(Int32) -> Bool] = Ref(_ => false)

///|
#export_name("start")
pub fn start(base : String, mode : Int32) -> Unit {
  tick.val = @suite.scenario(@web_http.sockets(), base, mode, web=true)
}

///|
#export_name("frame")
pub fn frame(ms : Int32) -> Bool {
  (tick.val)(ms)
}
