///|
#borrow(key, data, out)
extern "C" fn exchange(
  op : Int32,
  key : String,
  n : Int32,
  data : Bytes,
  size : Int32,
  out : FixedArray[Byte],
) -> Int32 = "nb_secret"

///|
pub fn secrets(service : String) -> @api.Secrets {
  @api.connect((op, name, data) => {
    guard @launch.identifier(service) else { return Err(Invalid) }
    let key = service + "/" + name
    let out = FixedArray::make(2560, b'\x00')
    match exchange(op, key, key.length(), data, data.length(), out) {
      -1 => Ok(None)
      -2 => Err(Locked)
      -3 => Err(Refused)
      -4 => Err(Cancelled)
      -5 => Err(Invalid)
      n if n >= 0 && n <= 2560 && op == 0 => {
        let bytes = Bytes::from_array(out[:n])
        out.fill(b'\x00')
        Ok(Some(bytes))
      }
      n => Err(Os(n))
    }
  })
}
