///|
fn active(on : Bool) -> Unit = "host" "pad_active"

///|
fn ready() -> Bool = "host" "pad_ready"

///|
fn poll() -> Unit = "host" "pad_poll"

///|
fn name(slot : Int32) -> String = "host" "pad_name"

///|
fn value(slot : Int32, i : Int32) -> Float = "host" "pad_value"

///|
fn motors(slot : Int32, low : Float, high : Float) -> Bool = "host" "pad_motors"

///|
pub fn gamepad() -> @api.Port {
  {
    active,
    ready,
    poll,
    read: (slot, values) => {
      let label = name(slot)
      let n = value(slot, 85).to_int()
      for i in 0..<(21 + n) {
        values[i] = value(slot, i)
      }
      (label, n)
    },
    motors,
  }
}
