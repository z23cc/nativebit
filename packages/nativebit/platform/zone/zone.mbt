///|
#borrow(name, buf)
extern "C" fn load_raw(
  name : String,
  len : Int32,
  buf : FixedArray[Byte],
  cap : Int32,
) -> Int32 = "nb_zone_load"

///|
#borrow(name)
extern "C" fn offset(name : String, len : Int32, t : Double) -> Int32 = "nb_zone_offset"

///|
/// Read the system zone database by IANA identifier.
pub fn load(name : String) -> @api.Zone raise @api.ZoneError {
  guard @api.valid_name(name) else { raise InvalidName }
  let buf : FixedArray[Byte] = FixedArray::make(1048576, 0)
  match load_raw(name, name.length(), buf, buf.length()) {
    -1 => raise UnknownZone
    -2 => raise Unsupported
    0 => @api.provider(name, (id, t) => offset(id, id.length(), t))
    n if n > 0 => @api.parse(Bytes::from_array(buf[:n].to_owned()))
    _ => raise BadFile
  }
}
