///|
#borrow(out)
extern "C" fn display(
  app : Int64,
  id : UInt32,
  mode : Int32,
  out : FixedArray[Float],
) -> Unit = "nb_host_display"

///|
#borrow(data)
extern "C" fn upload(
  app : Int64,
  w : Int32,
  h : Int32,
  data : FixedArray[UInt16],
  len : Int32,
) -> UInt64 = "nb_host_linear"

///|
pub fn port(app : () -> Int64, id : UInt32) -> @signal.WidePort {
  {
    probe: mode => {
      let out = FixedArray::make(7, -1.0F)
      display(app(), id, mode, out)
      out
    },
    upload: (w, h, data) => upload(app(), w, h, data, data.length()),
  }
}
