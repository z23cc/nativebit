///|
extern "C" fn activate(app : Int64, on : Bool) -> Unit = "nb_pad_active"

///|
extern "C" fn ready() -> Bool = "nb_pad_ready"

///|
#borrow(values, name)
extern "C" fn read(
  slot : Int32,
  values : FixedArray[Float],
  name : Bytes,
) -> Int32 = "nb_pad_read"

///|
extern "C" fn motors(slot : Int32, low : Float, high : Float) -> Bool = "nb_pad_motors"

///|
pub fn gamepad(app : Int64) -> @api.Port {
  let buf = Bytes::make(512, 0)
  {
    active: on => activate(app, on),
    ready,
    poll: () => (),
    read: (slot, values) => {
      let n = read(slot, values, buf)
      (@utf16.decode_lossy(buf[:(n & 255) * 2], endianness=Little), n >> 8)
    },
    motors,
  }
}
