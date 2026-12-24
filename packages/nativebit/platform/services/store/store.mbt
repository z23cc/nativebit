///|
#borrow(path, buf)
extern "C" fn read(path : Bytes, buf : FixedArray[Byte]) -> Int32 = "nb_store_read"

///|
#borrow(path, data)
extern "C" fn save(path : Bytes, data : Bytes, n : Int32) -> Int32 = "nb_store_save"

///|
/// One shared store in an existing private app data directory.
pub fn open(directory : String) -> @api.Store raise @api.StoreError {
  guard @links.valid_target(directory) else { raise @api.Invalid }
  let path = @utf8.encode(directory + "/nativebit-store.json") + b"\x00"
  let buf = FixedArray::make(65537, b'\x00')
  let text = match read(path, buf) {
    -1 => "{}"
    -2 => raise @api.Io
    n => @utf8.decode(Bytes::from_array(buf[:n])[:]) catch { _ => "" }
  }
  @api.connect(text, s => {
    let b = @utf8.encode(s)
    save(path, b, if s.is_empty() { -1 } else { b.length() })
  })
}
